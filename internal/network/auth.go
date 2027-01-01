package network

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"

	"src.solsynth.dev/islandui/iuf"
	"src.solsynth.dev/islandui/iuf/oauth"
	"src.solsynth.dev/islandui/iuf/secrets"
)

// Session is the stored Solar Network OAuth session.
type Session struct {
	AccessToken  string     `json:"access_token"`
	RefreshToken string     `json:"refresh_token,omitempty"`
	ExpiresAt    *time.Time `json:"expires_at,omitempty"`
}

// NeedsRefresh reports whether the access token is expired or about to be.
func (s Session) NeedsRefresh() bool {
	return s.ExpiresAt != nil && time.Now().After(s.ExpiresAt.Add(-time.Minute))
}

// SessionStore persists the OAuth session.
type SessionStore interface {
	Load() (*Session, error)
	Save(Session) error
	Delete() error
}

// MemorySessionStore keeps a session only in memory.
type MemorySessionStore struct {
	mu sync.Mutex
	s  *Session
}

func (m *MemorySessionStore) Load() (*Session, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.s == nil {
		return nil, nil
	}
	cp := *m.s
	return &cp, nil
}

func (m *MemorySessionStore) Save(s Session) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	cp := s
	m.s = &cp
	return nil
}

func (m *MemorySessionStore) Delete() error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.s = nil
	return nil
}

// FileSessionStore stores the session as a 0600 JSON file.
type FileSessionStore struct{ Path string }

func (f FileSessionStore) Load() (*Session, error) {
	if f.Path == "" {
		return nil, nil
	}
	data, err := os.ReadFile(f.Path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, nil
		}
		return nil, err
	}
	var s Session
	if err := json.Unmarshal(data, &s); err != nil {
		_ = os.Remove(f.Path)
		return nil, nil
	}
	if strings.TrimSpace(s.AccessToken) == "" {
		return nil, nil
	}
	return &s, nil
}

func (f FileSessionStore) Save(s Session) error {
	if f.Path == "" {
		return nil
	}
	if err := os.MkdirAll(filepath.Dir(f.Path), 0o700); err != nil {
		return err
	}
	raw, err := json.MarshalIndent(s, "", "  ")
	if err != nil {
		return err
	}
	tmp := f.Path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, f.Path)
}

func (f FileSessionStore) Delete() error {
	if f.Path == "" {
		return nil
	}
	err := os.Remove(f.Path)
	if os.IsNotExist(err) {
		return nil
	}
	return err
}

// SecretSessionStore keeps the session in the system credential store.
type SecretSessionStore struct {
	Service string
	Key     string
}

func (s SecretSessionStore) module() secrets.SecretsModule {
	svc := s.Service
	if svc == "" {
		svc = "snya"
	}
	return secrets.Secrets.Service(svc)
}

func (s SecretSessionStore) Load() (*Session, error) {
	key := s.Key
	if key == "" {
		key = "solar_oauth_session"
	}
	data, err := s.module().Get(key)
	if err != nil {
		return nil, err
	}
	var out Session
	if err := json.Unmarshal(data, &out); err != nil {
		return nil, err
	}
	if strings.TrimSpace(out.AccessToken) == "" {
		return nil, nil
	}
	return &out, nil
}

func (s SecretSessionStore) Save(sess Session) error {
	key := s.Key
	if key == "" {
		key = "solar_oauth_session"
	}
	raw, err := json.Marshal(sess)
	if err != nil {
		return err
	}
	return s.module().Set(key, raw)
}

func (s SecretSessionStore) Delete() error {
	key := s.Key
	if key == "" {
		key = "solar_oauth_session"
	}
	return s.module().Delete(key)
}

// FallbackSessionStore prefers the primary store and falls back when the
// system credential store is unavailable.
type FallbackSessionStore struct {
	Primary  SessionStore
	Fallback SessionStore
}

func (f *FallbackSessionStore) Load() (*Session, error) {
	if f.Primary != nil {
		if s, err := f.Primary.Load(); err == nil && s != nil {
			return s, nil
		}
	}
	if f.Fallback != nil {
		return f.Fallback.Load()
	}
	return nil, nil
}

func (f *FallbackSessionStore) Save(s Session) error {
	if f.Primary != nil {
		if err := f.Primary.Save(s); err == nil {
			if f.Fallback != nil {
				_ = f.Fallback.Delete()
			}
			return nil
		}
	}
	if f.Fallback != nil {
		return f.Fallback.Save(s)
	}
	return errors.New("secure session storage is unavailable")
}

func (f *FallbackSessionStore) Delete() error {
	var first error
	if f.Primary != nil {
		if err := f.Primary.Delete(); err != nil {
			first = err
		}
	}
	if f.Fallback != nil {
		if err := f.Fallback.Delete(); err != nil && first == nil {
			first = err
		}
	}
	return first
}

// AuthService performs Solar Network OAuth and holds the session.
type AuthService struct {
	BaseURL   string
	ClientID  string
	HTTP      *http.Client
	Store     SessionStore
	UserAgent string

	// OpenURL opens a browser at a URL. Nil uses IUF's external opener.
	OpenURL func(url string) error
	// WaitCallback waits for the OAuth callback after the browser is opened.
	// Nil uses the default: a loopback HTTP listener for http redirect URIs,
	// or the deep link channel for scheme callbacks. When nil on macOS and
	// iOS, the native ASWebAuthenticationSession flow is tried first.
	WaitCallback func(ctx context.Context, redirectURI, state string) (url.Values, error)
	// NativeAuthorize runs the system authentication session for the browser
	// step of Authorization Code + PKCE. Nil uses IUF's native oauth module
	// (ASWebAuthenticationSession) on macOS and iOS when it is available; other
	// platforms and non-native builds keep the browser/deep-link flow.
	NativeAuthorize func(ctx context.Context, cfg oauth.Config) (oauth.Code, error)
	// DeviceFlow signs in with RFC 8628 (used by browsers and wherever a
	// callback is impossible).
	DeviceFlow bool
	// OnDeviceCode publishes the code a waiting device-flow sign-in shows.
	OnDeviceCode func(DeviceAuthorization)
	// OnAuthExpired is called when a request's 401 could not be refreshed and
	// the stored session was dropped.
	OnAuthExpired func()
	// LoopbackPort overrides 42872 in tests.
	LoopbackPort int

	cbMu sync.Mutex
	cbCh chan *url.URL
}

// NewAuthService builds an auth service for baseURL.
func NewAuthService(baseURL string) *AuthService {
	baseURL = strings.TrimRight(strings.TrimSpace(baseURL), "/")
	if baseURL == "" {
		baseURL = DefaultServer
	}
	id := strings.TrimSpace(os.Getenv("SNYA_OAUTH_CLIENT_ID"))
	if id == "" {
		id = strings.TrimSpace(os.Getenv("SOLAR_OAUTH_CLIENT_ID"))
	}
	if id == "" {
		id = DefaultClientID
	}
	return &AuthService{
		BaseURL:  baseURL,
		ClientID: id,
		HTTP:     &http.Client{Timeout: 30 * time.Second},
		Store:    &MemorySessionStore{},
		cbCh:     make(chan *url.URL, 4),
	}
}

// RedirectURI is the callback the signed-in platform uses.
func (a *AuthService) RedirectURI() string {
	if a.DeviceFlow {
		return ""
	}
	switch runtime.GOOS {
	case "linux", "windows":
		port := a.LoopbackPort
		if port <= 0 {
			port = 42872
		}
		return fmt.Sprintf("http://127.0.0.1:%d/oauth/callback", port)
	default:
		return "snya://oauth/callback"
	}
}

func (a *AuthService) httpClient() *http.Client {
	if a.HTTP == nil {
		a.HTTP = &http.Client{Timeout: 30 * time.Second}
	}
	return a.HTTP
}

func (a *AuthService) setUserAgent(req *http.Request) {
	if a.UserAgent != "" {
		req.Header.Set("User-Agent", a.UserAgent)
	}
}

// HandleCallbackURL feeds a `snya://oauth/callback?...` URL from the app's
// deep-link handler to a waiting sign-in.
func (a *AuthService) HandleCallbackURL(raw string) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Scheme != "snya" {
		return
	}
	a.cbMu.Lock()
	ch := a.cbCh
	a.cbMu.Unlock()
	if ch == nil {
		return
	}
	select {
	case ch <- u:
	default:
	}
}

func (a *AuthService) openBrowser(u string) error {
	if a.OpenURL != nil {
		return a.OpenURL(u)
	}
	return iuf.Shell.OpenExternal(u)
}

type oidcConfig struct {
	AuthorizationEndpoint       string
	TokenEndpoint               string
	DeviceAuthorizationEndpoint string
}

func (a *AuthService) discover(ctx context.Context) (oidcConfig, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, a.BaseURL+"/.well-known/openid-configuration", nil)
	if err != nil {
		return oidcConfig{}, err
	}
	a.setUserAgent(req)
	resp, err := a.httpClient().Do(req)
	if err != nil {
		return oidcConfig{}, &APIError{Message: "Could not reach Solar Network: " + err.Error()}
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return oidcConfig{}, apiErrorFrom(resp.StatusCode, data)
	}
	var m map[string]any
	if err := json.Unmarshal(data, &m); err != nil || m == nil {
		return oidcConfig{}, errors.New("invalid OAuth discovery response")
	}
	return oidcConfig{
		AuthorizationEndpoint:       str(m["authorization_endpoint"]),
		TokenEndpoint:               str(m["token_endpoint"]),
		DeviceAuthorizationEndpoint: str(m["device_authorization_endpoint"]),
	}, nil
}

func (a *AuthService) CurrentUser(ctx context.Context) (User, bool, error) {
	sess, err := a.validSession(ctx)
	if err != nil {
		return User{}, false, err
	}
	if sess == nil {
		return User{}, false, nil
	}
	u, err := a.fetchUser(ctx, sess.AccessToken)
	if err != nil {
		return User{}, false, err
	}
	return u, true, nil
}

func (a *AuthService) fetchUser(ctx context.Context, token string) (User, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, a.BaseURL+"/stargate/accounts/me", nil)
	if err != nil {
		return User{}, err
	}
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(token))
	req.Header.Set("Accept", "application/json")
	a.setUserAgent(req)
	resp, err := a.httpClient().Do(req)
	if err != nil {
		return User{}, err
	}
	defer resp.Body.Close()
	data, _ := io.ReadAll(resp.Body)
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return User{}, apiErrorFrom(resp.StatusCode, data)
	}
	var m map[string]any
	if err := json.Unmarshal(data, &m); err != nil {
		return User{}, errors.New("invalid Solar Network response")
	}
	if m == nil {
		return User{}, nil
	}
	return ParseUser(m), nil
}

func (a *AuthService) AccessToken(ctx context.Context) (string, error) {
	sess, err := a.validSession(ctx)
	if err != nil || sess == nil {
		return "", err
	}
	return sess.AccessToken, nil
}

func (a *AuthService) ForceRefresh(ctx context.Context) (string, error) {
	sess, err := a.readSession()
	if err != nil || sess == nil {
		return "", err
	}
	if strings.TrimSpace(sess.RefreshToken) == "" {
		return "", nil
	}
	cfg, err := a.discover(ctx)
	if err != nil {
		return "", err
	}
	refreshed, err := a.exchange(ctx, cfg.TokenEndpoint, url.Values{
		"grant_type":    {"refresh_token"},
		"client_id":     {a.ClientID},
		"refresh_token": {sess.RefreshToken},
	}, sess)
	if err != nil {
		_ = a.Store.Delete()
		return "", nil
	}
	if err := a.Store.Save(refreshed); err != nil {
		return "", err
	}
	return refreshed.AccessToken, nil
}

// MarkSignedOut is called by the API client when a 401 could not be refreshed.
func (a *AuthService) MarkSignedOut() {
	if a.Store != nil {
		_ = a.Store.Delete()
	}
	if a.OnAuthExpired != nil {
		a.OnAuthExpired()
	}
}

func (a *AuthService) validSession(ctx context.Context) (*Session, error) {
	sess, err := a.readSession()
	if err != nil || sess == nil {
		return nil, err
	}
	if !sess.NeedsRefresh() {
		return sess, nil
	}
	if strings.TrimSpace(sess.RefreshToken) == "" {
		return nil, nil
	}
	cfg, err := a.discover(ctx)
	if err != nil {
		return nil, err
	}
	refreshed, err := a.exchange(ctx, cfg.TokenEndpoint, url.Values{
		"grant_type":    {"refresh_token"},
		"client_id":     {a.ClientID},
		"refresh_token": {sess.RefreshToken},
	}, sess)
	if err != nil {
		_ = a.Store.Delete()
		return nil, nil
	}
	if err := a.Store.Save(refreshed); err != nil {
		return nil, err
	}
	return &refreshed, nil
}

func (a *AuthService) readSession() (*Session, error) {
	if a.Store == nil {
		return nil, nil
	}
	return a.Store.Load()
}

// SignIn runs the OAuth flow and returns the signed-in account.
func (a *AuthService) SignIn(ctx context.Context) (User, error) {
	var sess Session
	var err error
	if a.DeviceFlow {
		sess, err = a.authorizeDevice(ctx)
	} else {
		sess, err = a.authorizePKCE(ctx)
	}
	if err != nil {
		return User{}, err
	}
	user, err := a.fetchUser(ctx, sess.AccessToken)
	if err != nil {
		return User{}, err
	}
	return user, nil
}

func (a *AuthService) SignOut() error {
	if a.Store == nil {
		return nil
	}
	return a.Store.Delete()
}

func (a *AuthService) authorizePKCE(ctx context.Context) (Session, error) {
	cfg, err := a.discover(ctx)
	if err != nil {
		return Session{}, err
	}
	redirect := a.RedirectURI()
	request := oauth.Config{
		AuthorizationEndpoint: cfg.AuthorizationEndpoint,
		ClientID:              a.ClientID,
		RedirectURI:           redirect,
		Scopes:                []string{"*"},
	}
	// Native first on macOS and iOS: ASWebAuthenticationSession presents the
	// authorization page in the system browser sheet and hands back the
	// callback URL directly. Public clients use PKCE; no client secret exists.
	if a.WaitCallback == nil {
		authorize := a.NativeAuthorize
		if authorize == nil && oauth.Available() == nil {
			authorize = oauth.AuthorizeCode
		}
		if authorize != nil {
			code, err := authorize(ctx, request)
			if err != nil {
				if errors.Is(err, oauth.ErrFailed) {
					return Session{}, errors.New("Could not start the system sign-in session.")
				}
				return Session{}, err
			}
			return a.exchangeCode(ctx, cfg.TokenEndpoint, code)
		}
	}
	pkce, err := oauth.NewPKCE()
	if err != nil {
		return Session{}, err
	}
	authURL, err := pkce.AuthorizationURL(request)
	if err != nil {
		return Session{}, err
	}

	wait := a.WaitCallback
	if wait == nil {
		wait = a.defaultWaitCallback
	}
	// Start waiting before opening the browser so a fast callback is never
	// missed.
	resultCh := make(chan struct {
		values url.Values
		err    error
	}, 1)
	go func() {
		v, err := wait(ctx, redirect, pkce.State)
		resultCh <- struct {
			values url.Values
			err    error
		}{v, err}
	}()
	if err := a.openBrowser(authURL); err != nil {
		return Session{}, &APIError{Message: "Could not open the browser for sign-in: " + err.Error()}
	}
	res := <-resultCh
	if res.err != nil {
		return Session{}, res.err
	}
	values := res.values
	if values.Get("state") != pkce.State {
		return Session{}, errors.New("OAuth state verification failed.")
	}
	if e := values.Get("error"); e != "" {
		if d := values.Get("error_description"); d != "" {
			return Session{}, errors.New(d)
		}
		return Session{}, errors.New(e)
	}
	code := values.Get("code")
	if code == "" {
		return Session{}, errors.New("OAuth did not return an authorization code.")
	}
	return a.exchangeCode(ctx, cfg.TokenEndpoint, oauth.Code{
		Value:       code,
		Verifier:    pkce.Verifier,
		RedirectURI: redirect,
	})
}

func (a *AuthService) exchangeCode(ctx context.Context, tokenEndpoint string, code oauth.Code) (Session, error) {
	sess, err := a.exchange(ctx, tokenEndpoint, url.Values{
		"grant_type":    {"authorization_code"},
		"client_id":     {a.ClientID},
		"code":          {code.Value},
		"redirect_uri":  {code.RedirectURI},
		"code_verifier": {code.Verifier},
	}, nil)
	if err != nil {
		return Session{}, err
	}
	if err := a.Store.Save(sess); err != nil {
		return Session{}, err
	}
	return sess, nil
}

func (a *AuthService) defaultWaitCallback(ctx context.Context, redirectURI, state string) (url.Values, error) {
	if strings.HasPrefix(redirectURI, "snya://") {
		for {
			select {
			case <-ctx.Done():
				return nil, ctx.Err()
			case u := <-a.cbCh:
				if u == nil {
					continue
				}
				return u.Query(), nil
			}
		}
	}
	u, err := url.Parse(redirectURI)
	if err != nil {
		return nil, err
	}
	addr := u.Host
	srv := &http.Server{Addr: addr}
	values := make(chan url.Values, 1)
	mux := http.NewServeMux()
	mux.HandleFunc(u.Path, func(w http.ResponseWriter, r *http.Request) {
		q := r.URL.Query()
		select {
		case values <- q:
		default:
		}
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = io.WriteString(w, "<!doctype html><html><body style=\"font-family:sans-serif;text-align:center;padding:48px\"><h2>Snya</h2><p>You can close this window and return to the app.</p></body></html>")
		if f, ok := w.(http.Flusher); ok {
			f.Flush()
		}
		go func() {
			time.Sleep(200 * time.Millisecond)
			_ = srv.Shutdown(context.Background())
		}()
	})
	errCh := make(chan error, 1)
	go func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()
	select {
	case <-ctx.Done():
		_ = srv.Shutdown(context.Background())
		return nil, ctx.Err()
	case err := <-errCh:
		return nil, err
	case v := <-values:
		return v, nil
	}
}

func (a *AuthService) authorizeDevice(ctx context.Context) (Session, error) {
	cfg, err := a.discover(ctx)
	if err != nil {
		return Session{}, err
	}
	if cfg.DeviceAuthorizationEndpoint == "" {
		return Session{}, errors.New("this Solar Network deployment does not offer device sign-in")
	}
	form := url.Values{"client_id": {a.ClientID}, "scope": {"*"}}
	body, err := a.postForm(ctx, cfg.DeviceAuthorizationEndpoint, form)
	if err != nil {
		return Session{}, err
	}
	m, _ := body.(map[string]any)
	if m == nil {
		return Session{}, errors.New("invalid device authorization response")
	}
	deviceCode := str(m["device_code"])
	userCode := str(m["user_code"])
	verification := str(m["verification_uri"])
	if deviceCode == "" || userCode == "" || verification == "" {
		return Session{}, errors.New("invalid device authorization response")
	}
	complete := str(m["verification_uri_complete"])
	if complete == "" {
		complete = verification
	}
	expiresIn := intVal(m["expires_in"])
	if expiresIn <= 0 {
		expiresIn = 600
	}
	deadline := time.Now().Add(time.Duration(expiresIn) * time.Second)
	interval := intVal(m["interval"])
	if interval <= 0 {
		interval = 5
	}
	if a.OnDeviceCode != nil {
		a.OnDeviceCode(DeviceAuthorization{
			UserCode: userCode, VerificationURI: verification, VerificationURIComplete: complete,
			ExpiresAt: deadline,
		})
	}
	sess, err := a.awaitDeviceApproval(ctx, cfg.TokenEndpoint, deviceCode, interval, deadline)
	if err != nil {
		return Session{}, err
	}
	if err := a.Store.Save(sess); err != nil {
		return Session{}, err
	}
	return sess, nil
}

func (a *AuthService) awaitDeviceApproval(ctx context.Context, tokenEndpoint, deviceCode string, interval int, deadline time.Time) (Session, error) {
	wait := interval
	for time.Now().Before(deadline) {
		select {
		case <-ctx.Done():
			return Session{}, ctx.Err()
		case <-time.After(time.Duration(wait) * time.Second):
		}
		resp, err := a.postFormRaw(ctx, tokenEndpoint, url.Values{
			"grant_type": {"urn:ietf:params:oauth:grant-type:device_code"}, "device_code": {deviceCode}, "client_id": {a.ClientID},
		})
		if err != nil {
			return Session{}, err
		}
		if resp.status >= 200 && resp.status < 300 {
			return a.sessionFrom(resp.body, nil)
		}
		m, _ := resp.body.(map[string]any)
		code := str(m["error"])
		switch code {
		case "authorization_pending":
			continue
		case "slow_down":
			wait += 5
			continue
		case "expired_token":
			return Session{}, errors.New("the sign-in code expired before it was approved")
		case "access_denied":
			return Session{}, errors.New("the sign-in was declined")
		}
		if msg := str(m["error_description"]); msg != "" {
			return Session{}, errors.New(msg)
		}
		return Session{}, &APIError{Status: resp.status, Message: fmt.Sprintf("Solar Network sign-in failed (HTTP %d).", resp.status)}
	}
	return Session{}, errors.New("the sign-in code expired before it was approved")
}

type formResponse struct {
	status int
	body   any
}

func (a *AuthService) postFormRaw(ctx context.Context, endpoint string, form url.Values) (formResponse, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return formResponse{}, err
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")
	a.setUserAgent(req)
	resp, err := a.httpClient().Do(req)
	if err != nil {
		return formResponse{}, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return formResponse{}, err
	}
	var parsed any
	_ = json.Unmarshal(data, &parsed)
	return formResponse{status: resp.StatusCode, body: parsed}, nil
}

func (a *AuthService) postForm(ctx context.Context, endpoint string, form url.Values) (any, error) {
	resp, err := a.postFormRaw(ctx, endpoint, form)
	if err != nil {
		return nil, err
	}
	if resp.status < 200 || resp.status >= 300 {
		if m, ok := resp.body.(map[string]any); ok {
			if msg := str(m["error_description"]); msg != "" {
				return nil, &APIError{Status: resp.status, Message: msg}
			}
			if msg := str(m["detail"]); msg != "" {
				return nil, &APIError{Status: resp.status, Message: msg}
			}
		}
		return nil, &APIError{Status: resp.status}
	}
	return resp.body, nil
}

func (a *AuthService) exchange(ctx context.Context, endpoint string, form url.Values, previous *Session) (Session, error) {
	body, err := a.postForm(ctx, endpoint, form)
	if err != nil {
		return Session{}, err
	}
	return a.sessionFrom(body, previous)
}

func (a *AuthService) sessionFrom(body any, previous *Session) (Session, error) {
	m, ok := body.(map[string]any)
	if !ok || m == nil {
		return Session{}, errors.New("invalid OAuth token response")
	}
	access := str(m["access_token"])
	if access == "" {
		access = str(m["token"])
	}
	if access == "" {
		return Session{}, errors.New("OAuth token response had no access token")
	}
	s := Session{AccessToken: access, RefreshToken: str(m["refresh_token"])}
	if s.RefreshToken == "" && previous != nil {
		s.RefreshToken = previous.RefreshToken
	}
	if exp, ok := floatVal(m["expires_in"]); ok && exp > 0 {
		t := time.Now().Add(time.Duration(exp) * time.Second)
		s.ExpiresAt = &t
	}
	return s, nil
}

// EnableSessionPersistence makes the service keep its session in the system
// credential store, with a 0600 file fallback at path when the credential
// store is unavailable.
func (a *AuthService) EnableSessionPersistence(path string) {
	var fallback SessionStore
	if strings.TrimSpace(path) != "" {
		fallback = FileSessionStore{Path: path}
	}
	a.Store = &FallbackSessionStore{Primary: SecretSessionStore{Service: "snya", Key: "solar_oauth_session"}, Fallback: fallback}
}
