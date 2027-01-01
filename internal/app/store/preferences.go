// Package store holds Snya's long-lived non-rendering state: preferences,
// auth session wiring and reasoning/model choices. Views live in internal/app/ui.
package store

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"snya/internal/network"
	"snya/internal/plugins"

	"src.solsynth.dev/islandui/iuf/ui"
)

// ReasoningSetting is how much the companion should reason before answering.
type ReasoningSetting struct {
	Token    string
	Label    string
	Effort   string
	Disabled bool
}

// ReasoningSettings is the store's vocabulary, in picker order.
var ReasoningSettings = []ReasoningSetting{
	{"default", "Model default", "", false},
	{"off", "Off (no thinking)", "", true},
	{"minimal", "Minimal", "minimal", false},
	{"low", "Low", "low", false},
	{"medium", "Medium", "medium", false},
	{"high", "High", "high", false},
	{"xhigh", "Extra high", "xhigh", false},
	{"max", "Max", "max", false},
	{"ultra", "Ultra", "ultra", false},
}

// ReasoningFromToken reads a stored token, treating unknown values as default.
func ReasoningFromToken(token string) ReasoningSetting {
	for _, s := range ReasoningSettings {
		if s.Token == token {
			return s
		}
	}
	return ReasoningSettings[0]
}

// DisableReasoning is the run's tri-state disable_reasoning switch: true turns
// thinking off, false overrides an agent shipped with thinking disabled, nil
// leaves the agent's setting in charge.
func (r ReasoningSetting) DisableReasoning() *bool {
	t, f := true, false
	if r.Disabled {
		return &t
	}
	if r.Effort != "" {
		return &f
	}
	return nil
}

// Preferences is Snya's persisted user settings.
type Preferences struct {
	Version int `json:"version"`
	// Server is the Solar Network / Personality server base URL.
	Server string `json:"server"`
	// Language overrides the machine language ("" follows the system).
	Language string `json:"language"`
	// ReasoningToken is the stored reasoning choice.
	ReasoningToken string `json:"reasoning_setting"`
	// Model is the composer's model override ("" uses the agent default).
	Model string `json:"model_setting"`
	// ShowAdvancedDiagnostics shows per-turn token/context footers.
	ShowAdvancedDiagnostics bool `json:"show_advanced_diagnostics"`
	// UpdateChecks asks the distribution service on launch.
	UpdateChecks bool `json:"update_checks"`
	// AIAuthPromptDismissed remembers "Not now" on the terms prompt.
	AIAuthPromptDismissed bool `json:"ai_auth_prompt_dismissed"`
	// PluginEnabled is each plugin's switch, keyed by store key.
	PluginEnabled map[string]bool `json:"plugin_enabled"`
	// MCPServers is the user's configured MCP server list.
	MCPServers []plugins.MCPServer `json:"mcp_servers"`
}

const PreferencesVersion = 1

// DefaultPreferences builds preferences with Snya's defaults for server.
func DefaultPreferences(server string) Preferences {
	server = strings.TrimRight(strings.TrimSpace(server), "/")
	if server == "" {
		server = network.DefaultServer
	}
	return Preferences{
		Version:        PreferencesVersion,
		Server:         server,
		ReasoningToken: "default",
		UpdateChecks:   true,
		PluginEnabled:  map[string]bool{},
	}
}

// DefaultPreferencesPath is where preferences persist across launches.
func DefaultPreferencesPath() string {
	dir, err := os.UserConfigDir()
	if err != nil || strings.TrimSpace(dir) == "" {
		return ""
	}
	return filepath.Join(dir, "Snya", "preferences.json")
}

// DefaultSessionPath is the session file fallback used when the system
// credential store cannot be written.
func DefaultSessionPath() string {
	dir, err := os.UserConfigDir()
	if err != nil || strings.TrimSpace(dir) == "" {
		return ""
	}
	return filepath.Join(dir, "Snya", "session.json")
}

// PreferencesStore owns the persisted preferences and the signal views read.
type PreferencesStore struct {
	mu      sync.Mutex
	sig     *ui.Signal[Preferences]
	Path    string
	Applier func(string)
}

// NewPreferencesStore creates a store holding defaults for server.
func NewPreferencesStore(server string) *PreferencesStore {
	return &PreferencesStore{sig: ui.NewSignalFunc(DefaultPreferences(server), nil)}
}

func (p *PreferencesStore) Get() Preferences                { return p.sig.Get() }
func (p *PreferencesStore) Peek() Preferences               { return p.sig.Peek() }
func (p *PreferencesStore) Signal() *ui.Signal[Preferences] { return p.sig }

// Set replaces preferences, persists them and applies the locale if changed.
func (p *PreferencesStore) Set(next Preferences) {
	if next.PluginEnabled == nil {
		next.PluginEnabled = map[string]bool{}
	}
	if next.Server == "" {
		next.Server = network.DefaultServer
	}
	p.mu.Lock()
	p.sig.Set(next)
	p.mu.Unlock()
	p.save(next)
}

// Update mutates preferences under lock, persists and updates the signal.
func (p *PreferencesStore) Update(fn func(*Preferences)) {
	p.mu.Lock()
	cur := p.sig.Peek()
	if cur.PluginEnabled == nil {
		cur.PluginEnabled = map[string]bool{}
	}
	fn(&cur)
	if cur.PluginEnabled == nil {
		cur.PluginEnabled = map[string]bool{}
	}
	p.sig.Set(cur)
	p.mu.Unlock()
	p.save(cur)
}

// EnablePersistence loads saved preferences from path and persists changes.
func (p *PreferencesStore) EnablePersistence(path string) {
	p.mu.Lock()
	p.Path = strings.TrimSpace(path)
	loadPath := p.Path
	p.mu.Unlock()
	if loadPath == "" {
		return
	}
	data, err := os.ReadFile(loadPath)
	if err != nil {
		return
	}
	var saved Preferences
	if err := json.Unmarshal(data, &saved); err != nil {
		return
	}
	cur := p.sig.Peek()
	if saved.Server != "" {
		cur.Server = strings.TrimRight(strings.TrimSpace(saved.Server), "/")
	}
	cur.Version = PreferencesVersion
	cur.Language = saved.Language
	if saved.ReasoningToken != "" {
		cur.ReasoningToken = saved.ReasoningToken
	}
	cur.Model = saved.Model
	cur.ShowAdvancedDiagnostics = saved.ShowAdvancedDiagnostics
	cur.UpdateChecks = saved.UpdateChecks
	cur.AIAuthPromptDismissed = saved.AIAuthPromptDismissed
	if saved.PluginEnabled != nil {
		cur.PluginEnabled = saved.PluginEnabled
	}
	if saved.MCPServers != nil {
		cur.MCPServers = saved.MCPServers
	}
	p.sig.Set(cur)
}

func (p *PreferencesStore) save(prefs Preferences) {
	p.mu.Lock()
	path := p.Path
	p.mu.Unlock()
	if path == "" {
		return
	}
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return
	}
	raw, err := json.MarshalIndent(prefs, "", "  ")
	if err != nil {
		return
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0o600); err != nil {
		return
	}
	_ = os.Rename(tmp, path)
}

// NormalizeLanguage maps a saved or system tag to the catalog's language.
func NormalizeLanguage(tag string) string {
	t := strings.ToLower(strings.ReplaceAll(strings.TrimSpace(tag), "_", "-"))
	switch {
	case t == "" || t == "system":
		return ""
	case strings.HasPrefix(t, "zh"):
		return "zh-Hans"
	case strings.HasPrefix(t, "en"):
		return "en"
	}
	return t
}
