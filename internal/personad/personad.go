// Package personad talks to the optional local Snya daemon: discovery of its
// loopback API, its status snapshot, pairing approval and configuration.
package personad

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"src.solsynth.dev/islandui/iuf"
)

type Tool struct {
	Name     string
	Title    string
	Category string
}

type Status struct {
	Version      string
	Paired       bool
	Connected    bool
	DeviceID     string
	DeviceName   string
	APIBase      string
	DeviceGrpc   string
	PairCode     string
	LastError    string
	Tools        []Tool
	AllowedRoots []string
	Providers    []string
}

func ParseStatus(m map[string]any) Status {
	s := Status{
		Version: str(m["version"]), Paired: b(m["paired"]), Connected: b(m["connected"]),
		DeviceID: str(m["device_id"]), DeviceName: str(m["device_name"]), APIBase: str(m["api_base"]),
		DeviceGrpc: str(m["device_grpc"]), PairCode: str(m["pair_code"]), LastError: str(m["last_error"]),
	}
	if raw, ok := m["tools"].([]any); ok {
		for _, it := range raw {
			if tm, ok := it.(map[string]any); ok {
				s.Tools = append(s.Tools, Tool{Name: str(tm["name"]), Title: str(tm["title"]), Category: str(tm["category"])})
			}
		}
	}
	if raw, ok := m["allowed_roots"].([]any); ok {
		for _, it := range raw {
			s.AllowedRoots = append(s.AllowedRoots, str(it))
		}
	}
	if raw, ok := m["providers"].([]any); ok {
		for _, it := range raw {
			s.Providers = append(s.Providers, str(it))
		}
	}
	return s
}

type Probe struct {
	Listen string
	Token  string
	Status Status
}

func (p *Probe) BaseURL() string { return "http://" + p.Listen }

func str(v any) string {
	if v == nil {
		return ""
	}
	if s, ok := v.(string); ok {
		return strings.TrimSpace(s)
	}
	return strings.TrimSpace(strings.Trim(strings.ReplaceAll(strings.ReplaceAll(strings.TrimSpace(jsonOf(v)), "\"", ""), "\n", ""), " "))
}

func b(v any) bool { x, _ := v.(bool); return x }

func jsonOf(v any) string { raw, _ := json.Marshal(v); return string(raw) }

// RuntimePath is where personad writes runtime.json, matching its own default
// config directory.
func RuntimePath() string {
	if p := strings.TrimSpace(os.Getenv("PERSONAD_CONFIG_DIR")); p != "" {
		return filepath.Join(p, "runtime.json")
	}
	home, _ := os.UserHomeDir()
	switch runtime.GOOS {
	case "windows":
		if appData := strings.TrimSpace(os.Getenv("APPDATA")); appData != "" {
			return filepath.Join(appData, "personad", "runtime.json")
		}
	case "darwin":
		if home != "" {
			return filepath.Join(home, "Library", "Application Support", "personad", "runtime.json")
		}
	case "linux":
		base := strings.TrimSpace(os.Getenv("XDG_CONFIG_HOME"))
		if base == "" && home != "" {
			base = filepath.Join(home, ".config")
		}
		if base != "" {
			return filepath.Join(base, "personad", "runtime.json")
		}
	}
	return ""
}

// ProbeLocal finds a running daemon and reads its status, returning nil when
// none is installed, running or answering.
func ProbeLocal(ctx context.Context) *Probe {
	path := RuntimePath()
	if path == "" {
		return nil
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	var runtime struct {
		Listen string `json:"listen"`
		Token  string `json:"token"`
	}
	if json.Unmarshal(raw, &runtime) != nil {
		return nil
	}
	listen := strings.TrimSpace(runtime.Listen)
	token := strings.TrimSpace(runtime.Token)
	if listen == "" || token == "" {
		return nil
	}
	client := &http.Client{Timeout: 2 * time.Second}
	base := "http://" + listen
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, base+"/health", nil)
	if err != nil {
		return nil
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil
	}
	_, _ = io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 200 {
		return nil
	}
	req, err = http.NewRequestWithContext(ctx, http.MethodGet, base+"/v1/status", nil)
	if err != nil {
		return nil
	}
	req.Header.Set("Authorization", "Bearer "+token)
	resp, err = client.Do(req)
	if err != nil {
		return nil
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil
	}
	var body map[string]any
	if json.NewDecoder(resp.Body).Decode(&body) != nil || body == nil {
		return nil
	}
	return &Probe{Listen: listen, Token: token, Status: ParseStatus(body)}
}

// PatchConfig applies a configuration patch and returns the daemon's new
// status.
func PatchConfig(ctx context.Context, probe *Probe, patch map[string]any) (Status, error) {
	client := &http.Client{Timeout: 10 * time.Second}
	raw, _ := json.Marshal(patch)
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, probe.BaseURL()+"/v1/config", strings.NewReader(string(raw)))
	if err != nil {
		return Status{}, err
	}
	req.Header.Set("Authorization", "Bearer "+probe.Token)
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return Status{}, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return Status{}, errors.New("personad configuration failed")
	}
	var body map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&body); err != nil || body == nil {
		return Status{}, errors.New("unexpected daemon status response")
	}
	return ParseStatus(body), nil
}

// Desktop reports whether this platform can run a bundled personad beside
// the app.
func Desktop() bool {
	switch runtime.GOOS {
	case "darwin", "linux", "windows":
		return true
	}
	return false
}

func binaryName() string {
	if runtime.GOOS == "windows" {
		return "personad.exe"
	}
	return "personad"
}

// bundledBinary returns the personad executable shipped with the app, or "".
func bundledBinary() string {
	if !Desktop() {
		return ""
	}
	dir, err := iuf.App.Path(iuf.PathResources)
	if err != nil || strings.TrimSpace(dir) == "" {
		return ""
	}
	name := binaryName()
	// An installed app has the platform's resources merged into its resource
	// directory; a resource directory from the source tree (`go run .`) keeps
	// them under <goos>-<goarch>/ or <goos>/.
	for _, cand := range []string{
		filepath.Join(dir, name),
		filepath.Join(dir, runtime.GOOS+"-"+runtime.GOARCH, name),
		filepath.Join(dir, runtime.GOOS, name),
	} {
		if fileExists(cand) {
			return cand
		}
	}
	return ""
}

// FindBinary locates the personad executable: PERSONAD_BIN, then the app's
// bundled resources, then PATH and the usual install locations.
func FindBinary() string {
	if explicit := strings.TrimSpace(os.Getenv("PERSONAD_BIN")); explicit != "" {
		if fileExists(explicit) {
			return explicit
		}
		return ""
	}
	if bundled := bundledBinary(); bundled != "" {
		return bundled
	}
	name := binaryName()
	for _, dir := range filepath.SplitList(os.Getenv("PATH")) {
		if strings.TrimSpace(dir) == "" {
			continue
		}
		cand := filepath.Join(dir, name)
		if fileExists(cand) {
			return cand
		}
	}
	home, _ := os.UserHomeDir()
	var known []string
	if home != "" {
		known = append(known, filepath.Join(home, ".local", "bin", name), filepath.Join(home, "bin", name))
	}
	if runtime.GOOS != "windows" {
		known = append(known, "/usr/local/bin/"+name, "/usr/bin/"+name)
	}
	for _, cand := range known {
		if fileExists(cand) {
			return cand
		}
	}
	return ""
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}

// StartLocal launches `personad run` detached.
func StartLocal() bool {
	bin := FindBinary()
	if bin == "" {
		return false
	}
	cmd := exec.Command(bin, "run")
	detach(cmd)
	if err := cmd.Start(); err != nil {
		return false
	}
	_ = cmd.Process.Release()
	return true
}

// EnsureLocal returns a running local daemon's probe. On desktop it starts
// the local personad executable when none answers and waits for the daemon
// to write runtime.json and answer its health probe.
func EnsureLocal(ctx context.Context) *Probe {
	if p := ProbeLocal(ctx); p != nil {
		return p
	}
	if !Desktop() || !StartLocal() {
		return nil
	}
	wait := 5 * time.Second
	if deadline, ok := ctx.Deadline(); ok {
		if left := time.Until(deadline); left < wait {
			wait = left
		}
	}
	if wait <= 0 {
		return nil
	}
	timer := time.NewTimer(wait)
	defer timer.Stop()
	tick := time.NewTicker(100 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return nil
		case <-timer.C:
			return nil
		case <-tick.C:
			if p := ProbeLocal(ctx); p != nil {
				return p
			}
		}
	}
}

// InstallService runs `personad service install` on desktop.
func InstallService() (string, error) {
	bin := FindBinary()
	if bin == "" {
		return "", errors.New("personad executable not found; set PERSONAD_BIN or add it to PATH")
	}
	cmd := exec.Command(bin, "service", "install")
	out, err := cmd.CombinedOutput()
	text := strings.TrimSpace(string(out))
	if err != nil {
		if text == "" {
			text = "personad service install failed"
		}
		return "", errors.New(text)
	}
	return text, nil
}
