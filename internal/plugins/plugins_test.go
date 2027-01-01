package plugins

import (
	"context"
	"strings"
	"testing"
)

func TestReadMCPConfig(t *testing.T) {
	raw := `{
	  "mcpServers": {
	    "weather": {
	      "url": "https://mcp.example.test/weather",
	      "headers": {"Authorization": "Bearer secret-token", "X-API-Key": "dropped"}
	    },
	    "local": {"command": "node", "args": ["server.js"]},
	    "legacy": {"url": "https://mcp.example.test/legacy", "type": "sse"},
	    "broken": {"url": "ftp://example.test"}
	  }
	}`
	imp, err := ReadMCPConfig(raw)
	if err != nil {
		t.Fatalf("ReadMCPConfig: %v", err)
	}
	if len(imp.Servers) != 2 {
		t.Fatalf("servers = %+v", imp.Servers)
	}
	byName := map[string]MCPConfigServer{}
	for _, s := range imp.Servers {
		byName[s.Name] = s
	}
	weather, ok := byName["weather"]
	if !ok || weather.URL != "https://mcp.example.test/weather" || weather.Token != "secret-token" {
		t.Fatalf("weather = %+v", byName)
	}
	if !strings.Contains(weather.Note, "X-API-Key") {
		t.Fatalf("weather note = %q", weather.Note)
	}
	legacy, ok := byName["legacy"]
	if !ok || !strings.Contains(legacy.Note, "SSE") {
		t.Fatalf("legacy = %+v", legacy)
	}
	if len(imp.Skipped) != 2 {
		t.Fatalf("skipped = %v", imp.Skipped)
	}
	if _, err := ReadMCPConfig("not json"); err == nil {
		t.Fatal("invalid JSON accepted")
	}
	if _, err := ReadMCPConfig(`{"mcpServers":{}}`); err == nil {
		t.Fatal("empty config accepted")
	}
}

type fakeGateway struct {
	tools []MCPTool
	calls []string
	err   error
}

func (g *fakeGateway) ListTools(ctx context.Context) ([]MCPTool, error) { return g.tools, g.err }
func (g *fakeGateway) CallTool(ctx context.Context, name string, args map[string]any) (MCPToolAnswer, error) {
	g.calls = append(g.calls, name)
	if g.err != nil {
		return MCPToolAnswer{}, g.err
	}
	return MCPToolAnswer{Text: "result:" + name}, nil
}
func (g *fakeGateway) Close() {}

func TestMCPManagerProbesAndBuildsOnDemandPlugin(t *testing.T) {
	gw := &fakeGateway{tools: []MCPTool{{Name: "forecast", Description: "Weather", InputSchema: map[string]any{"type": "object"}}}}
	mgr := NewMCPManager(NewMemoryMCPTokens())
	mgr.Factory = func(endpoint, token string) MCPGateway { return gw }
	mgr.SetServers([]MCPServer{{ID: "weather", Name: "Weather", URL: "https://mcp.example.test/mcp"}})
	if err := mgr.Tokens().Write("weather", "tok"); err != nil {
		t.Fatalf("token write: %v", err)
	}
	mgr.Probe(context.Background(), "weather")
	state := mgr.State("weather")
	if !state.Reachable() || len(state.Tools) != 1 {
		t.Fatalf("state = %+v", state)
	}
	plugins := mgr.Plugins()
	if len(plugins) != 1 {
		t.Fatalf("plugins = %d", len(plugins))
	}
	p := plugins[0]
	if p.ID() != MCPServerPluginID("weather") || !p.OnDemand() || p.SkillName() != "weather" {
		t.Fatalf("plugin id=%q skill=%q onDemand=%v", p.ID(), p.SkillName(), p.OnDemand())
	}
	activated := ""
	ctx := Context{Activate: func(id string) { activated = id }}
	plan := Resolve(plugins, map[string]bool{p.ID(): true}, map[string]bool{}, ctx)
	if len(plan.Tools) != 1 || plan.Tools[0].Name != LoadSkillToolName {
		t.Fatalf("inactive plan tools = %+v", plan.Tools)
	}
	if len(plan.Skills) != 1 || plan.Skills[0].Name != "weather" {
		t.Fatalf("skills = %+v", plan.Skills)
	}
	res, err := plan.Tools[0].Execute(context.Background(), map[string]any{"skill": "weather"})
	if err != nil || !strings.Contains(res, `"ok":true`) {
		t.Fatalf("load_skill = %q, %v", res, err)
	}
	if activated != p.ID() {
		t.Fatalf("activated = %q", activated)
	}
	plan2 := Resolve(plugins, map[string]bool{p.ID(): true}, map[string]bool{p.ID(): true}, Context{})
	if len(plan2.Skills) != 0 || len(plan2.Tools) != 1 {
		t.Fatalf("active plan = %+v", plan2)
	}
	tool := plan2.Tools[0]
	if tool.Name != MCPToolName("weather", "forecast") {
		t.Fatalf("tool name = %q", tool.Name)
	}
	out, err := tool.Execute(context.Background(), map[string]any{"city": "Shanghai"})
	if err != nil || out != "result:forecast" {
		t.Fatalf("tool call = %q, %v", out, err)
	}
	if len(mgr.Servers()) != 1 || len(mgr.States()) != 1 {
		t.Fatalf("manager state lost")
	}
}

func TestScriptPluginRegistersAndInvokesTool(t *testing.T) {
	host := NewScriptHost(t.TempDir())
	src := `
agent_tools.register_tool(
  "greet",
  "Greet someone",
  { type: "object", properties: { name: { type: "string" } }, required: ["name"] },
  "greet"
);
function greet(args) {
  if (!args || !args.name) return null;
  return { message: "hello " + args.name };
}
`
	rt, err := host.AddInline("greeter", "Greeter", src)
	if err != nil {
		t.Fatalf("AddInline: %v", err)
	}
	if out := rt.Invoke("greet", map[string]any{"name": "Snya"}); out != `{"message":"hello Snya"}` {
		t.Fatalf("invoke = %q", out)
	}
	if out := rt.Invoke("greet", map[string]any{}); !strings.HasPrefix(out, "Error: greet returned nothing") {
		t.Fatalf("null handler result = %q", out)
	}
	if out := rt.Invoke("missing", nil); !strings.HasPrefix(out, "Error: no such tool") {
		t.Fatalf("missing tool = %q", out)
	}
	ps := host.Plugins()
	if len(ps) != 1 {
		t.Fatalf("plugins = %d", len(ps))
	}
	p := ps[0]
	if p.ID() != "greeter" || p.Label() != "Greeter" || !p.OnDemand() {
		t.Fatalf("plugin = %q %q", p.ID(), p.Label())
	}
	tools := p.BuildTools(Context{})
	if len(tools) != 1 || tools[0].Name != "greet" {
		t.Fatalf("tools = %+v", tools)
	}
	out, err := tools[0].Execute(context.Background(), map[string]any{"name": "Island"})
	if err != nil || !strings.Contains(out, "island") && !strings.Contains(out, "Island") {
		t.Fatalf("tool execute = %q, %v", out, err)
	}
}

func TestScriptHostQuarantinesBadScript(t *testing.T) {
	host := NewScriptHost(t.TempDir())
	if _, err := host.AddInline("broken", "Broken", `agent_tools.register_tool(`); err == nil {
		t.Fatal("broken script compiled")
	}
	if _, err := host.AddInline("badname", "Bad", `agent_tools.register_tool("Bad Name", "desc", null, "fn");`); err != nil {
		t.Fatalf("script compile: %v", err)
	}
	ps := host.Plugins()
	if len(ps) != 1 || len(ps[0].BuildTools(Context{})) != 0 {
		t.Fatalf("invalid tool registered: %+v", ps)
	}
}
