package network

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

// DefaultServer is the Solar Network / Personality Core deployment Snya talks
// to unless another is configured.
const DefaultServer = "https://api.solian.app"

// DefaultClientID is the Solar Network OAuth client the app signs in as.
const DefaultClientID = "persona"

// TokenSource supplies the bearer token for requests and handles refresh and
// expiry. AuthService implements it; tests substitute a stub.
type TokenSource interface {
	AccessToken(ctx context.Context) (string, error)
	ForceRefresh(ctx context.Context) (string, error)
	MarkSignedOut()
}

// Client is the typed Personality Core / Solar Network API client.
type Client struct {
	Server    string
	HTTP      *http.Client
	Auth      TokenSource
	UserAgent string
	proxy     func() (baseURL, token string)
}

// SetProxy installs a daemon proxy used for authenticated requests when it
// reports an active base URL. Requests that fail to reach the proxy fall back
// to the direct server once.
func (c *Client) SetProxy(fn func() (baseURL, token string)) { c.proxy = fn }

// NewClient builds a client for server with stdlib HTTP.
func NewClient(server string) *Client {
	server = strings.TrimRight(strings.TrimSpace(server), "/")
	if server == "" {
		server = DefaultServer
	}
	return &Client{Server: server, HTTP: &http.Client{Timeout: 60 * time.Second}}
}

// SetAuth installs the token source requests authenticate with.
func (c *Client) SetAuth(a TokenSource) { c.Auth = a }

// SetHTTPClient replaces the transport (tests inject a canned RoundTripper).
func (c *Client) SetHTTPClient(h *http.Client) {
	if h != nil {
		c.HTTP = h
	}
}

// DriveBaseURL is the Solar Network drive beside the configured server.
func (c *Client) DriveBaseURL() string { return c.Server + "/drive" }

func (c *Client) httpClient() *http.Client {
	if c.HTTP == nil {
		c.HTTP = &http.Client{Timeout: 60 * time.Second}
	}
	return c.HTTP
}

func (c *Client) buildURL(path string, query url.Values) string {
	if strings.HasPrefix(path, "http://") || strings.HasPrefix(path, "https://") {
		if len(query) == 0 {
			return path
		}
		u, err := url.Parse(path)
		if err == nil {
			q := u.Query()
			for k, vs := range query {
				for _, v := range vs {
					q.Add(k, v)
				}
			}
			u.RawQuery = q.Encode()
			return u.String()
		}
		return path
	}
	u := c.Server + path
	if len(query) > 0 {
		u += "?" + query.Encode()
	}
	return u
}

type requestOptions struct {
	headers map[string]string
	noAuth  bool
}

// rawRequest performs one HTTP request, attaching auth and retrying once on
// 401 after a forced token refresh. Non-2xx responses become *APIError and
// their bodies are closed; 2xx responses are returned with body open.
func (c *Client) rawRequest(ctx context.Context, method, path string, query url.Values, body any, opts requestOptions) (*http.Response, error) {
	var payload []byte
	var err error
	if body != nil {
		switch b := body.(type) {
		case []byte:
			payload = b
		case url.Values:
			payload = []byte(b.Encode())
		default:
			payload, err = json.Marshal(body)
			if err != nil {
				return nil, err
			}
		}
	}
	authRetried := false
	useProxy := false
	// Only the Personality API (/persona/...) is served by the local daemon;
	// drive URLs and anything absolute stay on the direct connection.
	if !opts.noAuth && c.proxy != nil && strings.HasPrefix(path, "/persona") {
		if base, _ := c.proxy(); strings.TrimSpace(base) != "" {
			useProxy = true
		}
	}
	for {
		target := c.buildURL(path, query)
		token := ""
		if useProxy {
			base, ptoken := c.proxy()
			base = strings.TrimRight(strings.TrimSpace(base), "/")
			target = base + path
			if len(query) > 0 {
				target += "?" + query.Encode()
			}
			token = ptoken
		} else if !opts.noAuth && c.Auth != nil {
			if tok, terr := c.Auth.AccessToken(ctx); terr == nil {
				token = strings.TrimSpace(tok)
			}
		}
		req, rerr := http.NewRequestWithContext(ctx, method, target, bytes.NewReader(payload))
		if rerr != nil {
			return nil, rerr
		}
		if body != nil {
			if _, ok := body.(url.Values); ok {
				req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
			} else {
				req.Header.Set("Content-Type", "application/json")
			}
		}
		req.Header.Set("Accept", "application/json")
		for k, v := range opts.headers {
			req.Header.Set(k, v)
		}
		if c.UserAgent != "" {
			req.Header.Set("User-Agent", c.UserAgent)
		}
		if token != "" {
			req.Header.Set("Authorization", "Bearer "+token)
		}
		resp, derr := c.httpClient().Do(req)
		if derr != nil {
			if useProxy && ctx.Err() == nil {
				useProxy = false
				continue
			}
			return nil, derr
		}
		if resp.StatusCode == http.StatusBadGateway || resp.StatusCode == http.StatusServiceUnavailable {
			if useProxy {
				_, _ = io.Copy(io.Discard, resp.Body)
				resp.Body.Close()
				useProxy = false
				continue
			}
		}
		if resp.StatusCode == http.StatusUnauthorized && !authRetried && !useProxy && !opts.noAuth && c.Auth != nil {
			_, _ = io.Copy(io.Discard, resp.Body)
			resp.Body.Close()
			authRetried = true
			newTok, rerr := c.Auth.ForceRefresh(ctx)
			if rerr != nil || strings.TrimSpace(newTok) == "" {
				c.Auth.MarkSignedOut()
				return nil, &APIError{Status: 401, Message: "Solar Network session expired. Sign in again."}
			}
			continue
		}
		if resp.StatusCode < 200 || resp.StatusCode >= 300 {
			data, _ := io.ReadAll(resp.Body)
			resp.Body.Close()
			return nil, apiErrorFrom(resp.StatusCode, data)
		}
		return resp, nil
	}
}

func (c *Client) request(ctx context.Context, method, path string, query url.Values, body any) (any, http.Header, error) {
	resp, err := c.rawRequest(ctx, method, path, query, body, requestOptions{})
	if err != nil {
		return nil, nil, err
	}
	defer resp.Body.Close()
	data, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, resp.Header, err
	}
	if len(bytes.TrimSpace(data)) == 0 {
		return nil, resp.Header, nil
	}
	var out any
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	if err := dec.Decode(&out); err != nil {
		return nil, resp.Header, fmt.Errorf("invalid response: %w", err)
	}
	return out, resp.Header, nil
}

func (c *Client) get(ctx context.Context, path string, query url.Values) (any, http.Header, error) {
	return c.request(ctx, http.MethodGet, path, query, nil)
}

func (c *Client) getTo(ctx context.Context, path string, query url.Values, out any) (http.Header, error) {
	v, h, err := c.get(ctx, path, query)
	if err != nil {
		return h, err
	}
	if out != nil && v != nil {
		b, _ := json.Marshal(v)
		if err := json.Unmarshal(b, out); err != nil {
			return h, err
		}
	}
	return h, nil
}

func (c *Client) post(ctx context.Context, path string, body any) (any, error) {
	v, _, err := c.request(ctx, http.MethodPost, path, nil, body)
	return v, err
}

func (c *Client) put(ctx context.Context, path string, body any) (any, error) {
	v, _, err := c.request(ctx, http.MethodPut, path, nil, body)
	return v, err
}

func (c *Client) patch(ctx context.Context, path string, body any) (any, error) {
	v, _, err := c.request(ctx, http.MethodPatch, path, nil, body)
	return v, err
}

func (c *Client) del(ctx context.Context, path string, query url.Values) (any, error) {
	v, _, err := c.request(ctx, http.MethodDelete, path, query, nil)
	return v, err
}

func q(values ...string) url.Values {
	v := url.Values{}
	for i := 0; i+1 < len(values); i += 2 {
		if values[i+1] != "" {
			v.Set(values[i], values[i+1])
		}
	}
	return v
}

func pathEsc(s string) string { return url.PathEscape(s) }

func asList(v any) []any {
	if l, ok := v.([]any); ok {
		return l
	}
	return nil
}

func asMap(v any) map[string]any {
	if m, ok := v.(map[string]any); ok {
		return m
	}
	return nil
}

func parseJSONMap(data []byte) (map[string]any, error) {
	var m map[string]any
	if len(bytes.TrimSpace(data)) == 0 {
		return nil, nil
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	if err := dec.Decode(&m); err != nil {
		return nil, err
	}
	return m, nil
}

func parseJSONList(data []byte) ([]any, error) {
	var l []any
	if len(bytes.TrimSpace(data)) == 0 {
		return nil, nil
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	if err := dec.Decode(&l); err != nil {
		return nil, err
	}
	return l, nil
}

// errorIfCanceled maps context cancellation to context.Canceled.
func errorIfCanceled(ctx context.Context) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	return nil
}

var errNoRunID = errors.New("run submission returned no run id")

func intHeader(h http.Header, key string) (int, bool) {
	raw := strings.TrimSpace(h.Get(key))
	if raw == "" {
		return 0, false
	}
	n, err := strconv.Atoi(raw)
	return n, err == nil
}
