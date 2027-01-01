package network

import (
	"context"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestPKCESignInStoresSessionAndFetchesUser(t *testing.T) {
	store := &MemorySessionStore{}
	auth := NewAuthService("https://api.example.test")
	auth.Store = store
	var opened string
	auth.OpenURL = func(u string) error { opened = u; return nil }
	auth.WaitCallback = func(ctx context.Context, redirectURI, state string) (url.Values, error) {
		if redirectURI != auth.RedirectURI() {
			t.Errorf("redirect = %q, want %q", redirectURI, auth.RedirectURI())
		}
		return url.Values{"code": {"code-123"}, "state": {state}}, nil
	}
	auth.HTTP = &http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		switch {
		case r.Method == "GET" && r.URL.Path == "/.well-known/openid-configuration":
			return jsonResponse(200, `{"authorization_endpoint":"https://auth.example.test/authorize","token_endpoint":"https://auth.example.test/token","device_authorization_endpoint":"https://auth.example.test/device"}`), nil
		case r.Method == "POST" && r.URL.String() == "https://auth.example.test/token":
			data, _ := io.ReadAll(r.Body)
			form, _ := url.ParseQuery(string(data))
			if form.Get("grant_type") != "authorization_code" || form.Get("code") != "code-123" || form.Get("code_verifier") == "" {
				t.Errorf("token form = %v", form)
			}
			return jsonResponse(200, `{"access_token":"tok-access","refresh_token":"tok-refresh","expires_in":3600,"token_type":"Bearer"}`), nil
		case r.Method == "GET" && r.URL.Path == "/stargate/accounts/me":
			if r.Header.Get("Authorization") != "Bearer tok-access" {
				t.Errorf("authorization = %q", r.Header.Get("Authorization"))
			}
			return jsonResponse(200, `{"name":"sheep","nick":"Sheep","profile":{"picture":{"id":"pic1","url":"https://img.example/pic1"}}}`), nil
		}
		return jsonResponse(404, `{"message":"not found"}`), nil
	})}
	user, err := auth.SignIn(context.Background())
	if err != nil {
		t.Fatalf("SignIn: %v", err)
	}
	if user.Name != "Sheep" || user.Handle != "sheep" || user.PictureID != "pic1" {
		t.Fatalf("user = %+v", user)
	}
	if opened == "" || !strings.Contains(opened, "code_challenge=") || !strings.Contains(opened, "state=") {
		t.Fatalf("authorization url = %q", opened)
	}
	sess, err := store.Load()
	if err != nil || sess == nil || sess.AccessToken != "tok-access" || sess.RefreshToken != "tok-refresh" {
		t.Fatalf("session = %+v err=%v", sess, err)
	}
	got, ok, err := auth.CurrentUser(context.Background())
	if err != nil || !ok || got.Name != "Sheep" {
		t.Fatalf("CurrentUser = %+v %v %v", got, ok, err)
	}
}

func TestRefreshRotatesTokenAndMarkSignedOutNotifies(t *testing.T) {
	expired := time.Now().Add(-time.Hour)
	store := &MemorySessionStore{}
	_ = store.Save(Session{AccessToken: "old", RefreshToken: "refresh-old", ExpiresAt: &expired})
	auth := NewAuthService("https://api.example.test")
	auth.Store = store
	auth.HTTP = &http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		switch {
		case r.Method == "GET" && r.URL.Path == "/.well-known/openid-configuration":
			return jsonResponse(200, `{"token_endpoint":"https://auth.example.test/token"}`), nil
		case r.Method == "POST" && r.URL.String() == "https://auth.example.test/token":
			return jsonResponse(200, `{"access_token":"tok-access","expires_in":3600}`), nil
		}
		return jsonResponse(404, `{}`), nil
	})}
	tok, err := auth.AccessToken(context.Background())
	if err != nil || tok != "tok-access" {
		t.Fatalf("AccessToken = %q, %v", tok, err)
	}
	sess, _ := store.Load()
	if sess == nil || sess.AccessToken != "tok-access" || sess.RefreshToken != "refresh-old" {
		t.Fatalf("refreshed session = %+v", sess)
	}
	expiredCalls := 0
	auth.OnAuthExpired = func() { expiredCalls++ }
	auth.MarkSignedOut()
	if expiredCalls != 1 {
		t.Fatalf("OnAuthExpired calls = %d", expiredCalls)
	}
	if sess, _ := store.Load(); sess != nil {
		t.Fatalf("session kept after MarkSignedOut: %+v", sess)
	}
}

func TestFallbackSessionStoreFallsBackToFile(t *testing.T) {
	dir := t.TempDir()
	fallback := FileSessionStore{Path: dir + "/session.json"}
	_ = fallback.Save(Session{AccessToken: "fallback-token"})
	store := &FallbackSessionStore{Primary: failingStore{}, Fallback: fallback}
	sess, err := store.Load()
	if err != nil || sess == nil || sess.AccessToken != "fallback-token" {
		t.Fatalf("Load = %+v, %v", sess, err)
	}
}

type failingStore struct{}

func (failingStore) Load() (*Session, error) { return nil, (&APIError{Message: "keychain locked"}) }
func (failingStore) Save(Session) error      { return (&APIError{Message: "keychain locked"}) }
func (failingStore) Delete() error           { return nil }
