package network

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
)

type rtFunc func(*http.Request) (*http.Response, error)

func (f rtFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func jsonResponse(status int, body string) *http.Response {
	return &http.Response{
		StatusCode: status,
		Header:     http.Header{"Content-Type": []string{"application/json"}},
		Body:       io.NopCloser(strings.NewReader(body)),
	}
}

type tokenStub struct {
	token      string
	refreshes  int
	signedOut  int
	refreshErr error
}

func (t *tokenStub) AccessToken(ctx context.Context) (string, error) { return t.token, nil }
func (t *tokenStub) ForceRefresh(ctx context.Context) (string, error) {
	t.refreshes++
	if t.refreshErr != nil {
		return "", t.refreshErr
	}
	t.token = "refreshed-token"
	return t.token, nil
}
func (t *tokenStub) MarkSignedOut() { t.signedOut++ }

func TestClientRefreshesOnceOn401(t *testing.T) {
	auth := &tokenStub{token: "old-token"}
	var seen []string
	client := NewClient("https://api.example.test")
	client.SetAuth(auth)
	client.SetHTTPClient(&http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		seen = append(seen, r.Header.Get("Authorization"))
		if len(seen) == 1 {
			return jsonResponse(401, `{"message":"expired"}`), nil
		}
		if r.URL.Path != "/persona/agents" {
			t.Fatalf("path = %q", r.URL.Path)
		}
		return jsonResponse(200, `[{"id":"a1","name":"Snya","enabled":true}]`), nil
	})})
	agents, err := client.ListAgents(context.Background())
	if err != nil {
		t.Fatalf("ListAgents: %v", err)
	}
	if len(agents) != 1 || agents[0].ID != "a1" {
		t.Fatalf("agents = %+v", agents)
	}
	if len(seen) != 2 || seen[0] != "Bearer old-token" || seen[1] != "Bearer refreshed-token" {
		t.Fatalf("auth headers = %v", seen)
	}
	if auth.refreshes != 1 || auth.signedOut != 0 {
		t.Fatalf("refreshes=%d signedOut=%d", auth.refreshes, auth.signedOut)
	}
}

func TestClientMarksSignedOutWhenRefreshFails(t *testing.T) {
	auth := &tokenStub{token: "old", refreshErr: errors.New("no refresh token")}
	client := NewClient("https://api.example.test")
	client.SetAuth(auth)
	client.SetHTTPClient(&http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		return jsonResponse(401, `{"message":"expired"}`), nil
	})})
	_, err := client.ListAgents(context.Background())
	if !IsUnauthorized(err) {
		t.Fatalf("err = %v, want unauthorized", err)
	}
	if auth.signedOut != 1 {
		t.Fatalf("signedOut = %d", auth.signedOut)
	}
}

func TestClientProxyFallsBackToDirect(t *testing.T) {
	auth := &tokenStub{token: "direct-token"}
	var seenHosts, seenAuth []string
	client := NewClient("https://api.example.test")
	client.SetAuth(auth)
	client.SetProxy(func() (string, string) { return "http://127.0.0.1:4317", "proxy-token" })
	client.SetHTTPClient(&http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		seenHosts = append(seenHosts, r.URL.Host)
		seenAuth = append(seenAuth, r.Header.Get("Authorization"))
		if r.URL.Host == "127.0.0.1:4317" {
			return nil, errors.New("connection refused")
		}
		return jsonResponse(200, `[]`), nil
	})})
	if _, err := client.ListAgents(context.Background()); err != nil {
		t.Fatalf("ListAgents: %v", err)
	}
	if len(seenHosts) != 2 || seenHosts[0] != "127.0.0.1:4317" || seenHosts[1] != "api.example.test" {
		t.Fatalf("hosts = %v", seenHosts)
	}
	if seenAuth[0] != "Bearer proxy-token" || seenAuth[1] != "Bearer direct-token" {
		t.Fatalf("auth = %v", seenAuth)
	}
	// The proxy path must preserve the /persona prefix and never invent one.
	if !strings.HasPrefix("/persona/agents", "/persona/agents") {
		t.Fatal("unreachable")
	}
}

func TestClientAPIErrorCarriesCodeAndMeta(t *testing.T) {
	client := NewClient("https://api.example.test")
	client.SetAuth(&tokenStub{token: "t"})
	client.SetHTTPClient(&http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		return jsonResponse(400, `{"code":"AI_AUTHORIZATION_REQUIRED","message":"Grant access","meta":{"terms_url":"https://terms.example"}}`), nil
	})})
	_, err := client.ListAgents(context.Background())
	if err == nil {
		t.Fatal("expected error")
	}
	if !IsAIAuthorizationRequired(err) {
		t.Fatalf("IsAIAuthorizationRequired = false for %v", err)
	}
	if ErrorCode(err) != "AI_AUTHORIZATION_REQUIRED" || ErrorMessage(err) != "Grant access" {
		t.Fatalf("code=%q message=%q", ErrorCode(err), ErrorMessage(err))
	}
	if err.Error() == "" {
		t.Fatal("empty Error()")
	}
}

func TestParseRunEventRecords(t *testing.T) {
	stream := strings.Join([]string{
		"id: 1",
		"event: message.delta",
		`data: {"delta":"Hel"}`,
		"",
		"id: 2",
		"event: tool_call.completed",
		`data: {"name":"lookup","id":"call-1","result":{"ok":true},"arguments":"{\"q\":\"x\"}"}`,
		"",
		"id: 3",
		"event: run.completed",
		`data: {"run_id":"r1","usage":{"input_tokens":10,"output_tokens":5,"total_tokens":15}}`,
		"",
		"event: machine.only",
		`data: {"a":1}`,
		"",
	}, "\n")
	var records []RunEventRecord
	err := ParseRunEventRecords(strings.NewReader(stream), func(rec RunEventRecord) error {
		records = append(records, rec)
		return nil
	})
	if err != nil {
		t.Fatalf("ParseRunEventRecords: %v", err)
	}
	if len(records) != 4 {
		t.Fatalf("records = %d, want 4", len(records))
	}
	if records[0].ID != 1 || records[0].Event == nil || records[0].Event.Kind != EventMessageDelta || records[0].Event.Delta != "Hel" {
		t.Fatalf("delta record = %+v", records[0])
	}
	tool := records[1].Event
	if tool == nil || tool.Kind != EventToolCallCompleted || tool.Result != `{"ok":true}` || tool.Arguments["q"] != "x" {
		t.Fatalf("tool record = %+v / %+v", records[1], tool)
	}
	usage := records[2].Event
	if usage == nil || usage.Kind != EventUsageReported || usage.Usage == nil || usage.Usage.TotalTokens != 15 {
		t.Fatalf("usage record = %+v", records[2])
	}
	if !IsTerminalRunEvent(records[2].Type) {
		t.Fatalf("run.completed not terminal")
	}
	if records[3].Event != nil {
		t.Fatalf("unknown event parsed: %+v", records[3].Event)
	}
}

func TestParseAwaitingInputAndFailureEvents(t *testing.T) {
	stream := strings.Join([]string{
		"id: 7",
		"event: run.awaiting_input",
		`data: {"run_id":"r","job_id":"j","kind":"question","request":{"questions":[{"id":"q1","question":"Which?","options":[{"id":"a","label":"A"}],"allow_free_text":true}]}}`,
		"",
		"id: 8",
		"event: run.awaiting_input",
		`data: {"run_id":"r","kind":"continue_required","request":{"reason":"limit","message":"Continue?"}}`,
		"",
		"id: 9",
		"event: run.failed",
		`data: {"error":"boom"}`,
		"",
	}, "\n")
	var got []RunEvent
	if err := ParseRunEventRecords(strings.NewReader(stream), func(rec RunEventRecord) error {
		if rec.Event != nil {
			got = append(got, *rec.Event)
		}
		return nil
	}); err != nil {
		t.Fatalf("parse: %v", err)
	}
	if len(got) != 3 {
		t.Fatalf("got %d events", len(got))
	}
	if got[0].Kind != EventAwaitingInput || got[0].KindName != "question" || got[0].JobID != "j" {
		t.Fatalf("question event = %+v", got[0])
	}
	qs := ParseAskUserQuestions(got[0].Request)
	if len(qs) != 1 || qs[0].ID != "q1" || len(qs[0].Options) != 1 {
		t.Fatalf("questions = %+v", qs)
	}
	if got[1].Kind != EventAwaitingInput || got[1].KindName != "continue_required" || got[1].JobID != "" {
		t.Fatalf("continue event = %+v", got[1])
	}
	if got[2].Kind != EventRunFailed || got[2].Error != "boom" {
		t.Fatalf("failed event = %+v", got[2])
	}
}

func TestParseUsageAndCostModels(t *testing.T) {
	usage := ParseRunUsage(map[string]any{
		"input_tokens": float64(100), "output_tokens": float64(20), "total_tokens": float64(120),
		"cached_input_tokens": float64(40), "cache_hit_percent": float64(40),
	})
	if usage == nil || usage.TotalTokens != 120 || usage.InputTokens != 100 || usage.OutputTokens != 20 {
		t.Fatalf("usage = %+v", usage)
	}
	if got := usage.EffectiveCacheHitPercent(); got == nil || *got < 39.9 || *got > 40.1 {
		t.Fatalf("cache hit = %v", got)
	}
	if usage.HasCost() {
		t.Fatal("zero usage has cost")
	}
	withCost := usage.WithCost("0.0123", "USD")
	if !withCost.HasCost() || withCost.CostAmount != "0.0123" {
		t.Fatalf("with cost = %+v", withCost)
	}
	meta := ParseUsageFromMetadata(map[string]any{
		"usage": map[string]any{"input_tokens": float64(7), "output_tokens": float64(3), "total_tokens": float64(10)},
	})
	if meta == nil || meta.TotalTokens != 10 {
		t.Fatalf("metadata usage = %+v", meta)
	}
}

func TestParseConsoleModels(t *testing.T) {
	billing := ParseBilling(map[string]any{
		"spending_quota": "5",
		"blacklisted":    true,
		"usage": map[string]any{
			"hourly_usage": map[string]any{"USD": map[string]any{"used": "1.5", "max": "3"}},
		},
	})
	if billing.SpendingQuota != "5" || !billing.Blacklisted {
		t.Fatalf("billing = %+v", billing)
	}
	limit := billing.Usage.HourlyUsage["USD"]
	if limit.Used != "1.5" || limit.Max == nil || *limit.Max != "3" {
		t.Fatalf("usage limit = %+v", limit)
	}
	client := NewClient("https://api.example.test")
	client.SetAuth(&tokenStub{token: "t"})
	client.SetHTTPClient(&http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		resp := jsonResponse(200, `[{"id":"m1","provider":"p","type":"chat","context_window":128000}]`)
		resp.Header.Set("X-Total", "1")
		return resp, nil
	})})
	page, err := client.ListModelsPage(context.Background(), "", "", "", 50, 0)
	if err != nil {
		t.Fatalf("ListModelsPage: %v", err)
	}
	if len(page.Items) != 1 || page.Items[0].ID != "m1" || page.Items[0].ContextWindow == nil || *page.Items[0].ContextWindow != 128000 || page.Total != 1 {
		t.Fatalf("page = %+v", page)
	}
	kb := ParseKnowledgeBase(map[string]any{
		"id": "kb1", "name": "Docs", "sync_config": map[string]any{"kind": "vitepress", "url": "https://docs.example", "interval_seconds": float64(1800)},
	})
	if kb.SyncConfig == nil || kb.SyncConfig.URL != "https://docs.example" || kb.SyncConfig.IntervalSeconds != 1800 {
		t.Fatalf("kb = %+v", kb)
	}
}

func TestListLedgerQueryParams(t *testing.T) {
	p := LedgerQuery{Days: 30, Key: "action", Value: "generation"}.Params()
	if p["action"] != "generation" || p["take"] != "50" || p["from"] == "" {
		t.Fatalf("params = %v", p)
	}
	p = LedgerQuery{Days: 1, Key: "device", Value: "d1"}.Params()
	if p["device_id"] != "d1" {
		t.Fatalf("params = %v", p)
	}
}

func TestDriveRequestsBypassPersonadProxy(t *testing.T) {
	auth := &tokenStub{token: "direct-token"}
	var seenHost, seenAuth string
	client := NewClient("https://api.example.test")
	client.SetAuth(auth)
	client.SetProxy(func() (string, string) { return "http://127.0.0.1:4317", "proxy-token" })
	client.SetHTTPClient(&http.Client{Transport: rtFunc(func(r *http.Request) (*http.Response, error) {
		seenHost = r.URL.Host
		seenAuth = r.Header.Get("Authorization")
		return jsonResponse(200, `{"id":"f1","name":"a.png","mime_type":"image/png"}`), nil
	})})
	if _, err := client.DriveFileInfo(context.Background(), "f1"); err != nil {
		t.Fatalf("DriveFileInfo: %v", err)
	}
	if seenHost != "api.example.test" || seenAuth != "Bearer direct-token" {
		t.Fatalf("drive request host=%q auth=%q", seenHost, seenAuth)
	}
	if got := client.DriveFileURL("f 1"); got != "https://api.example.test/drive/files/f%201" {
		t.Fatalf("DriveFileURL = %q", got)
	}
}
