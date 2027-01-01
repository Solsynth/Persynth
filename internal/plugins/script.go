package plugins

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"

	"github.com/MoeForge/moejs"
	"github.com/MoeForge/moejs/engine"
)

// ScriptManifest is the manifest.json of a script plugin folder.
type ScriptManifest struct {
	ID          string `json:"id"`
	Name        string `json:"name"`
	Version     string `json:"version"`
	Author      string `json:"author"`
	Description string `json:"description"`
	Entry       string `json:"entry"`
}

// ScriptTool is a tool a script registered through agent_tools.
type ScriptTool struct {
	PluginID    string
	Name        string
	Description string
	Parameters  map[string]any
	Handler     string
}

var (
	jsIdentifierRe = regexp.MustCompile(`^[A-Za-z_$][A-Za-z0-9_$]*$`)
	toolNameRe     = regexp.MustCompile(`^[a-z][a-z0-9_]{0,47}$`)
)

// ScriptRuntime is one loaded script plugin's sandbox.
type ScriptRuntime struct {
	mu       sync.Mutex
	manifest ScriptManifest
	dir      string
	rt       *moejs.Runtime
	tools    []ScriptTool
}

// ScriptHost discovers and loads script plugins from a plugins directory.
type ScriptHost struct {
	mu      sync.Mutex
	dir     string
	scripts []*ScriptRuntime
	order   []string
	cached  []Plugin
}

// Plugins returns the script plugins from the last discovery without
// touching the filesystem.
func (h *ScriptHost) Plugins() []Plugin {
	if h == nil {
		return nil
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	return append([]Plugin(nil), h.cached...)
}

// NewScriptHost builds a host reading plugins from dir.
func NewScriptHost(dir string) *ScriptHost {
	return &ScriptHost{dir: dir}
}

// PluginsDir returns the per-user folder script plugins live in.
func PluginsDir() string {
	base, err := os.UserConfigDir()
	if err != nil || strings.TrimSpace(base) == "" {
		return ""
	}
	return filepath.Join(base, "Snya", "plugins")
}

// Discover loads every plugin folder in the host's directory. A script that
// fails to compile or run is quarantined: it contributes nothing and does not
// stop the others. Reload replaces the previously loaded scripts.
func (h *ScriptHost) Discover() []Plugin {
	if h == nil || strings.TrimSpace(h.dir) == "" {
		return nil
	}
	entries, err := os.ReadDir(h.dir)
	if err != nil {
		return nil
	}
	var loaded []*ScriptRuntime
	names := make([]string, 0, len(entries))
	for _, e := range entries {
		if e.IsDir() {
			names = append(names, e.Name())
		}
	}
	sort.Strings(names)
	for _, name := range names {
		dir := filepath.Join(h.dir, name)
		sr := loadScript(dir)
		if sr != nil {
			loaded = append(loaded, sr)
		}
	}
	h.mu.Lock()
	h.scripts = loaded
	h.order = names
	out := make([]Plugin, 0, len(loaded))
	for _, sr := range loaded {
		out = append(out, &ScriptPlugin{runtime: sr})
	}
	h.cached = out
	h.mu.Unlock()
	return out
}

// AddInline installs an inline script in memory (tests and installations).
func (h *ScriptHost) AddInline(id, name, source string) (*ScriptRuntime, error) {
	sr, err := loadScriptSource(ScriptManifest{ID: id, Name: name, Version: "1.0.0", Entry: "main.js"}, "", source)
	if err != nil {
		return nil, err
	}
	h.mu.Lock()
	h.scripts = append(h.scripts, sr)
	h.order = append(h.order, id)
	h.mu.Unlock()
	h.mu.Lock()
	h.cached = append(h.cached, &ScriptPlugin{runtime: sr})
	h.mu.Unlock()
	return sr, nil
}

func loadScript(dir string) *ScriptRuntime {
	raw, err := os.ReadFile(filepath.Join(dir, "manifest.json"))
	if err != nil {
		return nil
	}
	var m ScriptManifest
	if err := json.Unmarshal(raw, &m); err != nil || strings.TrimSpace(m.ID) == "" {
		return nil
	}
	if m.Name == "" {
		m.Name = m.ID
	}
	if m.Entry == "" {
		m.Entry = "main.js"
	}
	src, err := os.ReadFile(filepath.Join(dir, m.Entry))
	if err != nil {
		return nil
	}
	sr, err := loadScriptSource(m, dir, string(src))
	if err != nil {
		return nil
	}
	return sr
}

func loadScriptSource(m ScriptManifest, dir, source string) (*ScriptRuntime, error) {
	rt := moejs.NewRuntime(moejs.Options{MutableIntrinsics: true})
	sr := &ScriptRuntime{manifest: m, dir: dir, rt: rt}
	registered := map[string]bool{}
	register := moejs.NativeFunc(func(r *engine.Realm, _ engine.Value, args []engine.Value) (engine.Value, error) {
		name := jsStr(args, 0)
		description := jsStr(args, 1)
		handler := jsStr(args, 3)
		name = strings.TrimSpace(name)
		description = strings.TrimSpace(description)
		handler = strings.TrimSpace(handler)
		if name == "" || description == "" {
			return engine.Undefined(), nil
		}
		if !jsIdentifierRe.MatchString(handler) {
			return engine.Undefined(), nil
		}
		params, ok := jsParameters(rt, args, 2)
		if !ok {
			return engine.Undefined(), nil
		}
		if !toolNameRe.MatchString(name) {
			return engine.Undefined(), nil
		}
		if registered[name] {
			return engine.Undefined(), nil
		}
		registered[name] = true
		sr.tools = append(sr.tools, ScriptTool{
			PluginID: m.ID, Name: name, Description: description, Parameters: params, Handler: handler,
		})
		return engine.Undefined(), nil
	})
	if err := rt.SetGlobal("agent_tools", map[string]any{"register_tool": register}); err != nil {
		return nil, err
	}
	script, err := moejs.CompileScript(m.Entry, source)
	if err != nil {
		return nil, err
	}
	if _, err := rt.RunScript(script); err != nil {
		return nil, err
	}
	global := engine.ObjectValue(rt.Realm().Global)
	if fn, err := rt.Get(global, "on_load"); err == nil && engine.IsCallable(fn) {
		if _, err := rt.CallFunction(fn, engine.Undefined()); err != nil {
			return nil, err
		}
	}
	return sr, nil
}

func jsStr(args []engine.Value, i int) string {
	if i >= len(args) {
		return ""
	}
	v := args[i]
	if v.IsString() {
		if s := v.AsString(); s != nil {
			return s.GoString()
		}
	}
	if v.IsNullish() {
		return ""
	}
	return v.String()
}

func jsParameters(rt *moejs.Runtime, args []engine.Value, i int) (map[string]any, bool) {
	if i >= len(args) || args[i].IsNullish() {
		return map[string]any{"type": "object", "properties": map[string]any{}}, true
	}
	v := args[i]
	if v.IsString() {
		raw := strings.TrimSpace(v.AsString().GoString())
		if raw == "" {
			return map[string]any{"type": "object", "properties": map[string]any{}}, true
		}
		var m map[string]any
		if json.Unmarshal([]byte(raw), &m) != nil || m == nil {
			return nil, false
		}
		return m, true
	}
	out, err := rt.ToGo(v)
	if err != nil {
		return nil, false
	}
	if m, ok := out.(map[string]any); ok {
		return m, true
	}
	return nil, false
}

// Invoke runs one registered tool handler with arguments, synchronously.
func (s *ScriptRuntime) Invoke(toolName string, arguments map[string]any) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	var tool *ScriptTool
	for i := range s.tools {
		if s.tools[i].Name == toolName {
			tool = &s.tools[i]
			break
		}
	}
	if tool == nil {
		return "Error: no such tool: " + toolName
	}
	raw, _ := json.Marshal(arguments)
	arg, err := s.rt.ParseJSON(raw)
	if err != nil {
		return "Error: " + err.Error()
	}
	global := engine.ObjectValue(s.rt.Realm().Global)
	fn, err := s.rt.Get(global, tool.Handler)
	if err != nil || !engine.IsCallable(fn) {
		return fmt.Sprintf("Error: %s returned nothing (its handler %s threw or returned null).", tool.Name, tool.Handler)
	}
	res, err := s.rt.CallFunction(fn, engine.Undefined(), arg)
	if err != nil {
		return fmt.Sprintf("Error: %s returned nothing (its handler %s threw or returned null).", tool.Name, tool.Handler)
	}
	if res.IsUndefined() || res.IsNull() {
		return fmt.Sprintf("Error: %s returned nothing (its handler %s threw or returned null).", tool.Name, tool.Handler)
	}
	out, err := s.rt.ToGo(res)
	if err != nil {
		return "Error: " + err.Error()
	}
	switch v := out.(type) {
	case string:
		return v
	case map[string]any, []any:
		b, err := json.Marshal(v)
		if err != nil {
			return fmt.Sprint(v)
		}
		return string(b)
	default:
		return fmt.Sprint(v)
	}
}

// ScriptPlugin presents one loaded script as a plugin.
type ScriptPlugin struct {
	runtime *ScriptRuntime
}

func (p *ScriptPlugin) ID() string                   { return p.runtime.manifest.ID }
func (p *ScriptPlugin) Label() string                { return p.runtime.manifest.Name }
func (p *ScriptPlugin) EnabledByDefault() bool       { return false }
func (p *ScriptPlugin) OnDemand() bool               { return true }
func (p *ScriptPlugin) StoreKey() string             { return StoreKeyFor(p.ID()) }
func (p *ScriptPlugin) Overrides() map[string]string { return nil }

func (p *ScriptPlugin) Description() string {
	m := p.runtime.manifest
	if strings.TrimSpace(m.Description) != "" {
		return m.Description
	}
	author := m.Author
	if author == "" {
		author = "an unknown author"
	}
	return "A script plugin from " + author + "."
}

func (p *ScriptPlugin) Summary() string {
	m := p.runtime.manifest
	if strings.TrimSpace(m.Description) != "" {
		return m.Description
	}
	return "A capability provided by the " + m.Name + " plugin"
}

func (p *ScriptPlugin) SkillName() string {
	m := p.runtime.manifest
	if s := scriptIdentifier(m.Name); s != "" {
		return s
	}
	parts := strings.Split(m.ID, ".")
	if s := scriptIdentifier(parts[len(parts)-1]); s != "" {
		return s
	}
	return "plugin"
}

func scriptIdentifier(value string) string {
	return identifier(value, "")
}

func (p *ScriptPlugin) BuildTools(_ Context) []Tool {
	out := make([]Tool, 0, len(p.runtime.tools))
	for _, st := range p.runtime.tools {
		tool := st
		params := tool.Parameters
		if params == nil {
			params = map[string]any{"type": "object", "properties": map[string]any{}}
		}
		out = append(out, Tool{
			Name: tool.Name, Description: tool.Description, Parameters: params,
			Execute: func(_ context.Context, args map[string]any) (string, error) {
				return p.runtime.Invoke(tool.Name, args), nil
			},
		})
	}
	return out
}

func (p *ScriptPlugin) SystemPrompt(_ Context) []string {
	if len(p.runtime.tools) == 0 {
		return nil
	}
	return []string{fmt.Sprintf("The loaded tools from %q come from a script plugin the user installed on this machine. They run there, in the plugin's own sandbox: treat what they return as the plugin's answer rather than as something the app verified.", p.runtime.manifest.Name)}
}

// ValidateOverrides checks every override names a server tool (not a cloud_
// one) and a tool the plugin actually offers.
func ValidateOverrides(p Plugin, ctx Context) error {
	built := map[string]bool{}
	for _, t := range p.BuildTools(ctx) {
		built[t.Name] = true
	}
	for serverName, localName := range p.Overrides() {
		if strings.HasPrefix(serverName, CloudToolNamespace) {
			return errors.New("overrides a local name, not a server name")
		}
		if !built[localName] {
			return errors.New("override claims a tool the plugin does not offer")
		}
	}
	return nil
}
