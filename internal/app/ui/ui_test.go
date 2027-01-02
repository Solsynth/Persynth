package ui

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"snya/assets"
	"snya/internal/app/store"
	"snya/internal/network"
	"snya/internal/plugins"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/ui"
)

func TestMain(m *testing.M) {
	assets.RegisterFonts()
	os.Exit(m.Run())
}

type fakeAuth struct {
	mu          sync.Mutex
	user        network.User
	signedIn    bool
	signInCalls int
	signOuts    int
	signInErr   error
}

func (f *fakeAuth) SignIn(ctx context.Context) (network.User, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.signInCalls++
	if f.signInErr != nil {
		return network.User{}, f.signInErr
	}
	f.signedIn = true
	return f.user, nil
}
func (f *fakeAuth) SignOut() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.signOuts++
	f.signedIn = false
	return nil
}
func (f *fakeAuth) CurrentUser(ctx context.Context) (network.User, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.user, f.signedIn, nil
}
func (f *fakeAuth) AccessToken(ctx context.Context) (string, error)  { return "test-token", nil }
func (f *fakeAuth) ForceRefresh(ctx context.Context) (string, error) { return "test-token", nil }
func (f *fakeAuth) MarkSignedOut() {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.signedIn = false
}

type rtFunc func(*http.Request) (*http.Response, error)

func (f rtFunc) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

type fakeAPI struct {
	mu            sync.Mutex
	requests      []string
	bodies        map[string]string
	agents        []map[string]any
	conversations []map[string]any
	messages      map[string][]map[string]any
	runSSE        string
	updatePayload string
}

func newFakeAPI() *fakeAPI {
	return &fakeAPI{
		bodies: map[string]string{},
		agents: []map[string]any{{"id": "a1", "name": "Snya", "description": "A quiet companion", "enabled": true, "default_model": "model-1"}},
	}
}

func (f *fakeAPI) record(r *http.Request) {
	var data []byte
	if r.Body != nil {
		data, _ = io.ReadAll(r.Body)
	}
	f.mu.Lock()
	f.requests = append(f.requests, r.Method+" "+r.URL.Path)
	if len(data) > 0 {
		f.bodies[r.Method+" "+r.URL.Path] = string(data)
	}
	f.mu.Unlock()
}

func jsonBody(status int, v any) *http.Response {
	var raw []byte
	switch x := v.(type) {
	case string:
		raw = []byte(x)
	default:
		raw, _ = json.Marshal(v)
	}
	return &http.Response{StatusCode: status, Header: http.Header{"Content-Type": []string{"application/json"}}, Body: io.NopCloser(strings.NewReader(string(raw)))}
}

func (f *fakeAPI) RoundTrip(r *http.Request) (*http.Response, error) {
	f.record(r)
	path := r.URL.Path
	method := r.Method
	f.mu.Lock()
	agents := f.agents
	conversations := f.conversations
	messages := f.messages
	sse := f.runSSE
	updatePayload := f.updatePayload
	f.mu.Unlock()
	switch {
	case method == "GET" && strings.HasPrefix(path, "/dist/products/"):
		if updatePayload == "" {
			return jsonBody(404, `{"message":"no update"}`), nil
		}
		return jsonBody(200, updatePayload), nil
	case method == "GET" && path == "/persona/agents":
		return jsonBody(200, agents), nil
	case method == "GET" && path == "/persona/conversations":
		if conversations != nil {
			return jsonBody(200, conversations), nil
		}
		return jsonBody(200, []any{}), nil
	case method == "POST" && path == "/persona/conversations":
		return jsonBody(200, map[string]any{"id": "c-main", "agent_id": "a1", "kind": "main", "title": ""}), nil
	case method == "GET" && strings.HasPrefix(path, "/persona/conversations/") && strings.HasSuffix(path, "/messages"):
		id := strings.TrimSuffix(strings.TrimPrefix(path, "/persona/conversations/"), "/messages")
		if msgs := messages[id]; msgs != nil {
			return jsonBody(200, msgs), nil
		}
		return jsonBody(200, []any{}), nil
	case method == "GET" && strings.HasSuffix(path, "/usage"):
		return jsonBody(200, map[string]any{"total_tokens": 120, "context_window_tokens": 1000, "peak_context_used_tokens": 100, "runs": 1}), nil
	case method == "GET" && strings.HasSuffix(path, "/context"):
		return jsonBody(200, map[string]any{"thread_id": "c-main", "model": "model-1", "context_window_tokens": 1000}), nil
	case method == "GET" && path == "/persona/memories":
		return jsonBody(200, []any{map[string]any{"id": "mem1", "category": "pref", "key": "drink", "content": "Likes jasmine tea", "pinned": true}}), nil
	case method == "GET" && path == "/persona/local-agents/setup":
		return jsonBody(200, map[string]any{
			"base_url": "https://api.example.test/openai", "default_model": "snya",
			"targets": []any{map[string]any{"target": "omp", "display_name": "omp", "supports_plugin": true}},
		}), nil
	case method == "GET" && path == "/persona/conversation-groups":
		return jsonBody(200, []any{}), nil
	case method == "GET" && (path == "/persona/agents/inbox" || strings.HasSuffix(path, "/inbox")):
		return jsonBody(200, map[string]any{"items": []any{}}), nil
	case method == "POST" && strings.HasSuffix(path, "/runs"):
		return jsonBody(200, map[string]any{"run": map[string]any{"id": "r1", "status": "queued"}}), nil
	case method == "GET" && strings.HasSuffix(path, "/runs/r1/events"):
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": []string{"text/event-stream"}}, Body: io.NopCloser(strings.NewReader(sse))}, nil
	case method == "GET" && strings.HasSuffix(path, "/events"):
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": []string{"text/event-stream"}}, Body: io.NopCloser(strings.NewReader(""))}, nil
	case method == "GET" && path == "/persona/billing/me/ledger":
		return jsonBody(200, []any{}), nil
	case method == "GET" && path == "/persona/models":
		resp := jsonBody(200, []any{})
		resp.Header.Set("X-Total", "0")
		return resp, nil
	case method == "GET" && path == "/persona/knowledge-bases":
		return jsonBody(200, []any{map[string]any{
			"id": "kb1", "name": "Docs", "description": "Team documentation", "embedding_model": "embed-1",
			"sync_config":  map[string]any{"kind": "vitepress", "url": "https://docs.example", "interval_seconds": 3600, "enabled": true},
			"next_sync_at": "2027-01-02T13:00:00Z", "last_synced_at": "2027-01-02T11:00:00Z",
		}}), nil
	case method == "GET" && path == "/persona/knowledge-bases/kb1/sources":
		return jsonBody(200, []any{map[string]any{
			"id": "src1", "title": "Guide", "source_type": "markdown", "origin": "drive", "status": "ready",
			"version": 2, "source_url": "https://docs.example/guide",
		}}), nil
	case method == "GET" && path == "/persona/knowledge-bases/kb1/sources/src1":
		return jsonBody(200, map[string]any{
			"id": "src1", "title": "Guide", "source_type": "markdown", "origin": "drive", "status": "ready",
			"version": 2, "current_version_id": "v2",
			"versions": []any{
				map[string]any{"id": "v2", "version": 2, "status": "ready", "file_name": "guide.md", "size": 2048, "content_hash": "abcdef0123456789"},
				map[string]any{"id": "v1", "version": 1, "status": "superseded", "file_name": "guide.md"},
			},
		}), nil
	case method == "POST" && path == "/persona/knowledge-bases/kb1/search":
		return jsonBody(200, map[string]any{
			"knowledge_base_id": "kb1", "query": "solar", "vector_search": true,
			"results": []any{map[string]any{
				"chunk_id": "c1", "source_id": "src1", "source_title": "Guide", "heading_path": "Intro",
				"excerpt": "Solar panels convert sunlight.", "modality": "text",
			}},
		}), nil
	case method == "GET" && path == "/persona/notifications/preference":
		return jsonBody(200, map[string]any{"enabled": true, "min_priority": "attention"}), nil
	case method == "GET" && path == "/persona/profiles/personalization":
		return jsonBody(200, map[string]any{"personalization_enabled": false}), nil
	case method == "GET" && path == "/persona/auth/oauth/status":
		return jsonBody(200, map[string]any{"configured": false}), nil
	case method == "GET" && path == "/persona/connectors":
		return jsonBody(200, []any{}), nil
	case method == "GET" && path == "/persona/tools/approval-preference":
		return jsonBody(200, map[string]any{"mode": "always_ask", "skill_modes": map[string]any{}}), nil
	case method == "GET" && path == "/persona/web/search/engines":
		return jsonBody(200, map[string]any{"currency": "USD", "engines": []any{map[string]any{"id": "tavily", "price": "0.01", "metered": false, "free": false}}}), nil
	case method == "GET" && path == "/persona/web/search/preference":
		return jsonBody(200, map[string]any{"engine": "tavily", "currency": "USD"}), nil
	case method == "GET" && path == "/persona/billing/me":
		return jsonBody(200, map[string]any{"spending_quota": "0", "blacklisted": false}), nil
	case method == "GET" && path == "/persona/billing/me/ledger/summary":
		return jsonBody(200, map[string]any{"entries": 0}), nil
	case method == "GET" && path == "/persona/billing/me/ledger/timeseries":
		return jsonBody(200, map[string]any{"granularity": "day", "buckets": []any{}, "totals": []any{}}), nil
	case method == "GET" && path == "/persona/openai/credentials":
		return jsonBody(200, []any{}), nil
	case method == "GET" && path == "/persona/byok/presets":
		return jsonBody(200, []any{map[string]any{"id": "openai", "label": "OpenAI", "base_url": "https://api.openai.com/v1", "models": []string{"gpt-4o"}}}), nil
	case method == "GET" && path == "/persona/byok":
		return jsonBody(200, []any{}), nil
	case method == "GET" && path == "/persona/providers":
		return jsonBody(200, []any{}), nil
	}
	if method == "GET" {
		return jsonBody(200, []any{}), nil
	}
	return jsonBody(200, map[string]any{}), nil
}

func newTestApp(t *testing.T, auth *fakeAuth, api *fakeAPI) (*App, *ui.Tester) {
	t.Helper()
	t.Setenv("PERSONAD_CONFIG_DIR", t.TempDir())
	// Never launch a personad from the machine running the tests.
	t.Setenv("PERSONAD_BIN", filepath.Join(t.TempDir(), "missing-personad"))
	client := network.NewClient("https://api.example.test")
	client.SetHTTPClient(&http.Client{Transport: api})
	prefs := store.NewPreferencesStore("https://api.example.test")
	app := NewApp(Options{Version: "1.0.0+test", Server: "https://api.example.test", Client: client, Auth: auth, Preferences: prefs})
	app.scriptHost = plugins.NewScriptHost(t.TempDir())
	app.mcp.SetServers(nil)
	tt := ui.NewTesterWith(app.View, 1180, 860, ui.TesterOptions{Now: time.Date(2027, 1, 2, 12, 0, 0, 0, time.UTC)})
	t.Cleanup(tt.Close)
	tt.Frame()
	return app, tt
}

func pumpUntil(t *testing.T, tt *ui.Tester, what string, cond func() bool) {
	t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for {
		tt.Frame()
		if cond() {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("%s never happened; texts = %q", what, tt.Texts())
		}
		time.Sleep(2 * time.Millisecond)
	}
}

func mainUser() network.User { return network.User{Name: "Sheep", Handle: "sheep", PictureID: ""} }

func TestGateSignsInAndOpensConversation(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: false}
	api := newFakeAPI()
	app, tt := newTestApp(t, auth, api)
	_ = app
	pumpUntil(t, tt, "gate sign-in button", func() bool { return tt.HasText("Continue with Solar Network") })
	if !tt.HasText("Snya") {
		t.Fatalf("brand missing; texts=%q", tt.Texts())
	}
	if err := tt.Click("Continue with Solar Network"); err != nil {
		t.Fatalf("click sign in: %v", err)
	}
	pumpUntil(t, tt, "conversation after sign in", func() bool { return tt.HasText("Message the companion…") || tt.HasText("New chat") })
	if auth.signInCalls != 1 {
		t.Fatalf("signInCalls = %d", auth.signInCalls)
	}
	pumpUntil(t, tt, "agent name in sidebar", func() bool { return tt.HasText("Snya") })
}

func TestConversationSendStreamsReply(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	api.runSSE = strings.Join([]string{
		"id: 1", "event: message.delta", `data: {"delta":"Hello "}`, "",
		"id: 2", "event: message.delta", `data: {"delta":"there"}`, "",
		"id: 3", "event: message.completed", `data: {"content":"Hello there","message_id":"m2"}`, "",
		"id: 4", "event: run.completed", `data: {"run_id":"r1","usage":{"input_tokens":10,"output_tokens":5,"total_tokens":15}}`, "",
	}, "\n")
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "composer ready", func() bool {
		return tt.HasText("Send") && app.chat.state.Peek().ConversationID == "c-main"
	})
	app.chat.send("Hi Snya")
	pumpUntil(t, tt, "assistant reply", func() bool { return tt.HasText("Hello there") && tt.HasText("Hi Snya") })
	found := false
	api.mu.Lock()
	for _, req := range api.requests {
		if req == "POST /persona/conversations/c-main/runs" {
			body := api.bodies[req]
			if strings.Contains(body, `"message":"Hi Snya"`) {
				found = true
			}
		}
	}
	api.mu.Unlock()
	if !found {
		t.Fatalf("run request not sent; requests=%v bodies=%v", api.requests, api.bodies)
	}
	// Turn finished: busy cleared and composer remains mounted.
	pumpUntil(t, tt, "turn finished", func() bool { return !app.chat.state.Peek().Busy })
	if !tt.HasText("Send") {
		t.Fatalf("composer send button missing after turn; texts=%q", tt.Texts())
	}
}

func TestOpeningConversationPlaysTransition(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	api.messages = map[string][]map[string]any{
		"c-thread": {{"id": "m1", "role": "assistant", "content": "Older thread"}},
	}
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool {
		return tt.HasText("Send") && app.chat.state.Peek().ConversationID == "c-main"
	})
	tt.Advance(400 * time.Millisecond)
	if tt.Animating() {
		t.Fatal("conversation route entrance did not settle")
	}
	app.chat.openConversation("c-thread", "a1")
	tt.Frame()
	if !tt.Animating() {
		t.Fatal("opening a conversation did not animate")
	}
	tt.Advance(400 * time.Millisecond)
	if tt.Animating() {
		t.Error("conversation transition did not settle")
	}
	pumpUntil(t, tt, "thread messages", func() bool { return tt.HasText("Older thread") })
}

func TestNarrowConversationOpenAndBackAnimate(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	api.conversations = []map[string]any{
		{"id": "c-thread", "agent_id": "a1", "title": "Quiet walk", "kind": "thread"},
	}
	app, tt := newTestApp(t, auth, api)
	tt.Resize(640, 800)
	if tt.HasText("Back") {
		if err := tt.Click("Back"); err != nil {
			t.Fatalf("back to hub: %v", err)
		}
	}
	pumpUntil(t, tt, "hub directory", func() bool { return tt.HasText("Quiet walk") })
	tt.Advance(400 * time.Millisecond)
	if tt.Animating() {
		t.Fatal("route entrance did not settle")
	}
	if err := tt.Click("Quiet walk"); err != nil {
		t.Fatalf("open conversation: %v", err)
	}
	if !tt.Animating() {
		t.Fatal("opening a conversation from the hub did not animate")
	}
	pumpUntil(t, tt, "thread open", func() bool { return app.chat.state.Peek().ConversationID == "c-thread" })
	tt.Advance(400 * time.Millisecond)
	if tt.Animating() {
		t.Fatal("conversation open transition did not settle")
	}
	if err := tt.Click("Back"); err != nil {
		t.Fatalf("back to hub: %v", err)
	}
	if !tt.Animating() {
		t.Fatal("returning to the hub did not animate")
	}
	pumpUntil(t, tt, "hub restored", func() bool { return tt.HasText("Quiet walk") })
}

func TestSettingsTabsRender(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	_, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool { return tt.HasText("Message the companion…") || tt.HasText("New chat") })
	if err := tt.Click("Settings"); err != nil {
		t.Fatalf("open settings: %v", err)
	}
	pumpUntil(t, tt, "settings general", func() bool { return tt.HasText("Account") && tt.HasText("General") })
	for _, tab := range []struct {
		label string
		want  string
	}{
		{"Catalog", "New agent"},
		{"Knowledge", "Knowledge bases"},
		{"Billing", "Spending quota"},
		{"Credentials", "Create credential"},
		{"Providers", "Custom providers"},
	} {
		if err := tt.Click(tab.label); err != nil {
			t.Fatalf("click tab %s: %v (texts=%q)", tab.label, err, tt.Texts())
		}
		pumpUntil(t, tt, "tab "+tab.label, func() bool { return tt.HasText(tab.want) })
		if tt.HasText(tab.want + " ") {
			continue
		}
	}
	// General tab renders its cards and does not write preferences just by
	// opening (ui.Watch's initial call must not count as a user change).
	if err := tt.Click("General"); err != nil {
		t.Fatalf("back to general: %v", err)
	}
	pumpUntil(t, tt, "general cards", func() bool { return tt.HasText("Language") || tt.HasText("Updates") })
	tt.Frame()
	api.mu.Lock()
	for _, req := range api.requests {
		if !strings.HasPrefix(req, "GET ") && strings.Contains(req, "/preference") {
			api.mu.Unlock()
			t.Fatalf("opening settings wrote preference: %s", req)
		}
	}
	api.mu.Unlock()
}

func TestKeyCatalogPresent(t *testing.T) {
	// A cheap guard against localisation gaps in the UI's main tabs.
	keys := []string{"settings", "general", "catalogTab", "knowledge", "billing", "credentials", "providers", "spend", "spendTrend", "recentCharges"}
	for _, key := range keys {
		if got := loc(key); got == "" || got == key {
			t.Errorf("missing locale for %q -> %q", key, got)
		}
	}
	_ = iui.ToneInfo
}

func TestSettingsModalsOpen(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	_, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool { return tt.HasText("Send") })
	if err := tt.Click("Settings"); err != nil {
		t.Fatalf("open settings: %v", err)
	}
	pumpUntil(t, tt, "settings page tabs", func() bool { return tt.HasText("Catalog") })

	openTab := func(tab string, want string) {
		t.Helper()
		if err := tt.Click(tab); err != nil {
			t.Fatalf("tab %s: %v", tab, err)
		}
		pumpUntil(t, tt, "tab "+tab, func() bool { return tt.HasText(want) })
	}

	openTab("Catalog", "New agent")
	if err := tt.Click("New agent"); err != nil {
		t.Fatalf("click New agent: %v", err)
	}
	pumpUntil(t, tt, "agent editor", func() bool { return tt.HasText("Abilities") && tt.HasText("Cancel") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel agent editor: %v", err)
	}

	openTab("Knowledge", "Knowledge bases")
	if err := tt.Click("New knowledge base"); err != nil {
		t.Fatalf("click New knowledge base: %v", err)
	}
	pumpUntil(t, tt, "knowledge editor", func() bool { return tt.HasText("Name") && tt.HasText("Embedding model") && tt.HasText("Cancel") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel knowledge editor: %v", err)
	}

	openTab("Credentials", "Create credential")
	if err := tt.Click("Create credential"); err != nil {
		t.Fatalf("click Create credential: %v", err)
	}
	pumpUntil(t, tt, "credential sheet", func() bool { return tt.HasText("Usage limit") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel credential sheet: %v", err)
	}

	openTab("Providers", "Custom providers")
	if err := tt.Click("Add provider"); err != nil {
		t.Fatalf("click Add provider: %v", err)
	}
	pumpUntil(t, tt, "provider editor", func() bool { return tt.HasText("Provider type") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel provider editor: %v", err)
	}
}

func TestPendingAskUserAnswersFromThread(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool {
		return tt.HasText("Send") && app.chat.state.Peek().ConversationID == "c-main"
	})
	app.chat.handleEvent(network.RunEvent{
		Kind: network.EventAwaitingInput, RunID: "r1", JobID: "j1", KindName: "question",
		Request: map[string]any{"questions": []any{map[string]any{
			"id": "q1", "question": "Which path should I take?", "options": []any{
				map[string]any{"label": "Left"}, map[string]any{"label": "Right"},
			},
		}}},
	}, 1, "c-main", map[string]bool{}, map[string]bool{})
	pumpUntil(t, tt, "ask user card", func() bool { return tt.HasText("Which path should I take?") && tt.HasText("Left") })
	if err := tt.Click("Left"); err != nil {
		t.Fatalf("choose Left: %v", err)
	}
	if err := tt.Click("Send answer"); err != nil {
		t.Fatalf("send answer: %v", err)
	}
	pumpUntil(t, tt, "answer submitted", func() bool {
		api.mu.Lock()
		defer api.mu.Unlock()
		for _, req := range api.requests {
			if req == "POST /persona/conversations/c-main/runs/r1/jobs/j1/answer" {
				return true
			}
		}
		return false
	})
	api.mu.Lock()
	body := api.bodies["POST /persona/conversations/c-main/runs/r1/jobs/j1/answer"]
	api.mu.Unlock()
	if !strings.Contains(body, `"Left"`) {
		t.Fatalf("answer body = %q", body)
	}
}

func TestStreamedToolTraceAppears(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	api.runSSE = strings.Join([]string{
		"id: 1", "event: reasoning.delta", `data: {"delta":"Need to look it up"}`, "",
		"id: 2", "event: tool_call.delta", `data: {"id":"t1","name":"lookup_weather","arguments":{"city":"Shanghai"}}`, "",
		"id: 3", "event: tool_call.completed", `data: {"id":"t1","name":"lookup_weather","result":"sunny"}`, "",
		"id: 4", "event: message.delta", `data: {"delta":"It is sunny."}`, "",
		"id: 5", "event: message.completed", `data: {"content":"It is sunny.","message_id":"m2"}`, "",
		"id: 6", "event: run.completed", `data: {"run_id":"r1","usage":{"input_tokens":5,"output_tokens":3,"total_tokens":8}}`, "",
	}, "\n")
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool {
		return tt.HasText("Send") && app.chat.state.Peek().ConversationID == "c-main"
	})
	app.chat.send("Weather?")
	pumpUntil(t, tt, "reply with trace", func() bool {
		return tt.HasText("It is sunny.") && strings.Contains(strings.Join(tt.Texts(), " "), "lookup_weather")
	})
	if !tt.HasText("lookup_weather") && !strings.Contains(strings.Join(tt.Texts(), " "), "lookup_weather") {
		t.Fatalf("tool trace missing; texts=%q", tt.Texts())
	}
}

func TestSheetsMemoryContextRunSettingsInboxAndLocalAgent(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool {
		return tt.HasText("Send") && app.chat.state.Peek().ConversationID == "c-main"
	})
	// Usage arrives asynchronously; the context pill opens the context sheet.
	pumpUntil(t, tt, "usage readout", func() bool {
		return strings.Contains(strings.Join(tt.Texts(), " "), "120 tokens") || tt.HasText("Context diagnostics")
	})
	if err := tt.Click("Context diagnostics"); err != nil {
		t.Fatalf("click context diagnostics: %v", err)
	}
	pumpUntil(t, tt, "context sheet", func() bool { return tt.HasText("Shake") && tt.HasText("Compact now") })
	if err := tt.Click("Close"); err != nil {
		t.Fatalf("close context sheet: %v", err)
	}
	// Model chip opens run settings.
	if err := tt.Click("Model"); err != nil {
		t.Fatalf("click Model: %v", err)
	}
	pumpUntil(t, tt, "run settings", func() bool { return tt.HasText("Model & reasoning") && tt.HasText("Done") })
	if err := tt.Click("Done"); err != nil {
		t.Fatalf("close run settings: %v", err)
	}
	// Inbox sheet with empty inbox.
	if err := tt.Click("Inbox"); err != nil {
		t.Fatalf("click Inbox: %v", err)
	}
	pumpUntil(t, tt, "inbox sheet", func() bool { return tt.HasText("Nothing is waiting for you.") })
	tt.Key(0, ui.KeyEscape)
	tt.Frame()

	// Settings → Catalog → agent memories.
	if err := tt.Click("Settings"); err != nil {
		t.Fatalf("open settings: %v", err)
	}
	pumpUntil(t, tt, "catalog tab", func() bool { return tt.HasText("Catalog") })
	if err := tt.Click("Catalog"); err != nil {
		t.Fatalf("catalog tab: %v", err)
	}
	pumpUntil(t, tt, "agent card", func() bool { return tt.HasText("Memories") })
	if err := tt.Click("Memories"); err != nil {
		t.Fatalf("open memories: %v", err)
	}
	pumpUntil(t, tt, "memories sheet", func() bool { return tt.HasText("Likes jasmine tea") && tt.HasText("Add memory") })
	if err := tt.Click("Close"); err != nil {
		t.Fatalf("close memories: %v", err)
	}
	// Settings → Credentials → local agent setup.
	if err := tt.Click("Credentials"); err != nil {
		t.Fatalf("credentials tab: %v", err)
	}
	pumpUntil(t, tt, "credentials tab ready", func() bool { return tt.HasText("Connect local agent") })
	if err := tt.Click("Connect local agent"); err != nil {
		t.Fatalf("open local agent setup: %v", err)
	}
	pumpUntil(t, tt, "local agent sheet", func() bool {
		return tt.HasText("Agent target") && tt.HasText("Setup mode")
	})
	if err := tt.Click("Close"); err != nil {
		tt.Key(0, ui.KeyEscape)
		tt.Frame()
	}
}

func TestKnowledgeDetailSearchAndSheets(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	_, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool { return tt.HasText("Send") })
	if err := tt.Click("Settings"); err != nil {
		t.Fatalf("settings: %v", err)
	}
	pumpUntil(t, tt, "tabs", func() bool { return tt.HasText("Knowledge") })
	if err := tt.Click("Knowledge"); err != nil {
		t.Fatalf("knowledge tab: %v", err)
	}
	pumpUntil(t, tt, "knowledge base card", func() bool { return tt.HasText("Docs") })
	if err := tt.Click("Docs"); err != nil {
		t.Fatalf("open base: %v", err)
	}
	pumpUntil(t, tt, "knowledge detail", func() bool {
		return tt.HasText("Search this knowledge base") && tt.HasText("Scheduled sync") && tt.HasText("Guide")
	})

	// Source detail sheet.
	if err := tt.Click("Guide"); err != nil {
		t.Fatalf("open source: %v", err)
	}
	pumpUntil(t, tt, "source detail", func() bool { return tt.HasText("Version history") && tt.HasText("v2") })
	if err := tt.Click("Close"); err != nil {
		tt.Key(0, ui.KeyEscape)
		tt.Frame()
	}

	// VitePress sync sheet.
	if err := tt.Click("Sync VitePress"); err != nil {
		t.Fatalf("open vitepress sync: %v", err)
	}
	pumpUntil(t, tt, "vitepress sheet", func() bool { return tt.HasText("Start sync") && tt.HasText("Cancel") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel vitepress: %v", err)
	}

	// Add source sheet.
	if err := tt.Click("Add source"); err != nil {
		t.Fatalf("open add source: %v", err)
	}
	pumpUntil(t, tt, "add source sheet", func() bool { return tt.HasText("Upload from this device") && tt.HasText("Pick from Solar Drive") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel add source: %v", err)
	}

	// Scheduled sync schedule sheet.
	if err := tt.Click("Edit schedule"); err != nil {
		t.Fatalf("edit schedule: %v", err)
	}
	pumpUntil(t, tt, "schedule sheet", func() bool { return tt.HasText("Save") && tt.HasText("Run in background") })
	if err := tt.Click("Cancel"); err != nil {
		t.Fatalf("cancel schedule: %v", err)
	}

	// Search desk (last: results push the source list down).
	if err := tt.Focus("Search indexed documents"); err != nil {
		t.Fatalf("focus knowledge search: %v", err)
	}
	tt.Type("solar")
	if err := tt.Click("Search"); err != nil {
		t.Fatalf("search action: %v", err)
	}
	pumpUntil(t, tt, "search hit", func() bool { return tt.HasText("Solar panels convert sunlight.") })
}

func TestSignOutReturnsToGate(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	_, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool { return tt.HasText("Send") })
	if err := tt.Click("Settings"); err != nil {
		t.Fatalf("settings: %v", err)
	}
	pumpUntil(t, tt, "account card", func() bool { return tt.HasText("Sign out") })
	if err := tt.Click("Sign out"); err != nil {
		t.Fatalf("sign out: %v", err)
	}
	pumpUntil(t, tt, "gate after sign out", func() bool { return tt.HasText("Continue with Solar Network") })
	if auth.signOuts != 1 {
		t.Fatalf("signOuts = %d", auth.signOuts)
	}
}

func TestUpdateCheckShowsReleaseSheet(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool { return tt.HasText("Send") })
	api.mu.Lock()
	api.updatePayload = `{"update_available":true,"release":{"tag_name":"v9.9.9","name":"Snya 9.9.9","body":"Quieter mornings and faster runs.","html_url":"https://example.test/releases/v9.9.9"}}`
	api.mu.Unlock()
	app.checkForUpdates()
	pumpUntil(t, tt, "update sheet", func() bool {
		return tt.HasText("Update available") && tt.HasText("Snya 9.9.9") && tt.HasText("Quieter mornings and faster runs.")
	})
	if err := tt.Click("Close"); err != nil {
		t.Fatalf("close update sheet: %v", err)
	}
}

func TestSidebarCollapsesAndExpandsSmoothly(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	_, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "composer ready", func() bool {
		return tt.HasText("Send") && tt.HasText("Conversations")
	})
	// Settle the conversation route's own entrance before measuring.
	tt.Advance(400 * time.Millisecond)
	start, ok := tt.Find("Send")
	if !ok {
		t.Fatal("Send button not found before collapse")
	}
	if err := tt.Click("Collapse sidebar"); err != nil {
		t.Fatalf("collapse: %v", err)
	}
	tt.Frame()
	tt.Advance(90 * time.Millisecond)
	mid, ok := tt.Find("Send")
	if !ok {
		t.Fatal("Send button vanished mid-collapse")
	}
	tt.Advance(320 * time.Millisecond)
	end, ok := tt.Find("Send")
	if !ok {
		t.Fatal("Send button vanished after collapse")
	}
	if !(mid.X < start.X && mid.X > end.X) {
		t.Errorf("sidebar did not animate: start x=%.1f mid x=%.1f end x=%.1f", start.X, mid.X, end.X)
	}
	if end.X >= start.X-80 {
		t.Errorf("sidebar did not collapse enough: start x=%.1f end x=%.1f", start.X, end.X)
	}
	if _, ok := tt.Find("Search"); ok {
		t.Error("expanded directory still present in the rail")
	}
	if _, ok := tt.Find("Collapse sidebar"); ok {
		t.Error("collapse button still present in the rail")
	}
	if err := tt.Click("Expand sidebar"); err != nil {
		t.Fatalf("expand: %v", err)
	}
	tt.Frame()
	tt.Advance(90 * time.Millisecond)
	mid, ok = tt.Find("Send")
	if !ok {
		t.Fatal("Send button vanished mid-expand")
	}
	tt.Advance(320 * time.Millisecond)
	again, ok := tt.Find("Send")
	if !ok {
		t.Fatal("Send button vanished after expand")
	}
	if !(mid.X > end.X && mid.X < again.X) {
		t.Errorf("sidebar did not animate open: end x=%.1f mid x=%.1f open x=%.1f", end.X, mid.X, again.X)
	}
	if again.X < start.X-2 || again.X > start.X+2 {
		t.Errorf("sidebar did not return to its width: start x=%.1f open x=%.1f", start.X, again.X)
	}
}

func TestComposerInputIsCompactByDefault(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	_, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "composer ready", func() bool { return tt.HasText("Send") })
	input, ok := tt.Find("Message the companion…")
	if !ok {
		t.Fatal("composer input not found")
	}
	if input.H > 64 {
		t.Errorf("composer input starts too tall: height=%.1f", input.H)
	}
	if input.H < 28 {
		t.Errorf("composer input is too thin: height=%.1f", input.H)
	}
}

func TestTappingCurrentAgentReturnsToMainConversation(t *testing.T) {
	auth := &fakeAuth{user: mainUser(), signedIn: true}
	api := newFakeAPI()
	app, tt := newTestApp(t, auth, api)
	pumpUntil(t, tt, "conversation ready", func() bool {
		return tt.HasText("Send") && app.chat.state.Peek().ConversationID == "c-main"
	})
	app.chat.openConversation("c-thread", "a1")
	pumpUntil(t, tt, "thread open", func() bool { return app.chat.state.Peek().ConversationID == "c-thread" })
	agents, ok := tt.Find("Agents")
	if !ok {
		t.Fatal("Agents header not found in sidebar")
	}
	tt.ClickAt(ui.Point{X: 120, Y: agents.Y + 40})
	pumpUntil(t, tt, "main conversation reopened", func() bool {
		return app.chat.state.Peek().ConversationID == "c-main"
	})
}
