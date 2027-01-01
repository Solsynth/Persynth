// Package plugins holds the companion's capability packs: script plugins and
// the user's MCP servers, plus the run plan they contribute.
package plugins

import (
	"context"
	"encoding/json"
	"sort"
	"strings"

	"snya/internal/network"
)

// Context is what a plugin is handed when asked for its tools and prompt.
type Context struct {
	Client   *network.Client
	Activate func(pluginID string)
}

// Tool is one local tool the model may call; its body runs in this process.
type Tool struct {
	Name        string
	Description string
	Parameters  map[string]any
	Execute     func(ctx context.Context, arguments map[string]any) (string, error)
}

// OpenAITool is the tools[] entry the run endpoint accepts.
func (t Tool) OpenAITool() map[string]any {
	params := t.Parameters
	if params == nil {
		params = map[string]any{"type": "object", "properties": map[string]any{}}
	}
	return map[string]any{
		"type": "function",
		"function": map[string]any{
			"name": t.Name, "description": t.Description, "parameters": params,
		},
	}
}

// Plugin is one capability pack. Instances are stateless; all state is the
// user's enablement switch and which on-demand plugins the conversation loaded.
type Plugin interface {
	ID() string
	Label() string
	Description() string
	Summary() string
	EnabledByDefault() bool
	OnDemand() bool
	StoreKey() string
	SkillName() string
	Overrides() map[string]string
	BuildTools(ctx Context) []Tool
	SystemPrompt(ctx Context) []string
}

// StoreKeyFor is the preference key a plugin's switch is stored under.
func StoreKeyFor(pluginID string) string { return "snya_plugin_" + pluginID }

// CloudToolNamespace is the prefix the server puts on its own tools.
const CloudToolNamespace = "cloud_"

// LoadSkillToolName is the client tool that loads an on-demand plugin.
const LoadSkillToolName = "load_skill"

// Plan is what one run offers the server and the model.
type Plan struct {
	Tools     []Tool
	Skills    []network.ClientSkill
	Overrides []string
	Context   []string
}

// Resolve builds the run plan from the registry, the enabled set and the
// plugins already loaded in this conversation.
func Resolve(plugins []Plugin, enabled, active map[string]bool, ctx Context) Plan {
	var plan Plan
	var loadable []Plugin
	for _, p := range plugins {
		if !enabled[p.ID()] {
			continue
		}
		if p.OnDemand() && !active[p.ID()] {
			loadable = append(loadable, p)
			plan.Skills = append(plan.Skills, network.ClientSkill{Name: p.SkillName(), Description: p.Summary()})
			continue
		}
		plan.Tools = append(plan.Tools, p.BuildTools(ctx)...)
		for serverName := range p.Overrides() {
			plan.Overrides = append(plan.Overrides, serverName)
		}
		for _, line := range p.SystemPrompt(ctx) {
			if strings.TrimSpace(line) != "" {
				plan.Context = append(plan.Context, line)
			}
		}
	}
	sort.Strings(plan.Overrides)
	if len(loadable) > 0 {
		plan.Tools = append(plan.Tools, loadSkillTool(loadable, ctx))
	}
	return plan
}

func loadSkillTool(loadable []Plugin, ctx Context) Tool {
	return Tool{
		Name:        LoadSkillToolName,
		Description: "Load a skill's tools for the rest of this conversation. Call with the skill's name.",
		Parameters: map[string]any{
			"type": "object",
			"properties": map[string]any{
				"skill": map[string]any{"type": "string", "description": "The name of the skill to load."},
			},
			"required": []string{"skill"},
		},
		Execute: func(_ context.Context, args map[string]any) (string, error) {
			want := strings.TrimSpace(stringOf(args["skill"]))
			available := make([]string, 0, len(loadable))
			for _, p := range loadable {
				available = append(available, p.SkillName())
				if p.SkillName() == want || p.ID() == want {
					if ctx.Activate != nil {
						ctx.Activate(p.ID())
					}
					b, _ := json.Marshal(map[string]any{"ok": true, "skill": p.SkillName()})
					return string(b), nil
				}
			}
			sort.Strings(available)
			b, _ := json.Marshal(map[string]any{"ok": false, "error": "unknown skill", "available": available})
			return string(b), nil
		},
	}
}

func stringOf(v any) string {
	if s, ok := v.(string); ok {
		return s
	}
	return ""
}
