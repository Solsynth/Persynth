package personad

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"

	"src.solsynth.dev/islandui/iuf"
)

func withResources(t *testing.T, dir string) {
	t.Helper()
	iuf.App.SetPath(iuf.PathResources, dir)
	t.Cleanup(func() { iuf.App.SetPath(iuf.PathResources, "") })
}

func writeExecutable(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o755); err != nil {
		t.Fatal(err)
	}
}

func TestFindBinaryPrefersBundled(t *testing.T) {
	if !Desktop() {
		t.Skip("bundled personad ships on desktop only")
	}
	t.Setenv("PERSONAD_BIN", "")
	t.Setenv("PATH", "")
	dir := t.TempDir()
	withResources(t, dir)
	want := filepath.Join(dir, binaryName())
	writeExecutable(t, want, "#!/bin/sh\n")
	if got := FindBinary(); got != want {
		t.Fatalf("FindBinary() = %q, want bundled %q", got, want)
	}
}

func TestFindBinaryFindsPlatformResourceDir(t *testing.T) {
	if !Desktop() {
		t.Skip("bundled personad ships on desktop only")
	}
	t.Setenv("PERSONAD_BIN", "")
	t.Setenv("PATH", "")
	dir := t.TempDir()
	withResources(t, dir)
	want := filepath.Join(dir, runtime.GOOS+"-"+runtime.GOARCH, binaryName())
	writeExecutable(t, want, "#!/bin/sh\n")
	if got := FindBinary(); got != want {
		t.Fatalf("FindBinary() = %q, want %q", got, want)
	}
}

func TestFindBinaryHonorsExplicitPath(t *testing.T) {
	res := t.TempDir()
	withResources(t, res)
	writeExecutable(t, filepath.Join(res, binaryName()), "#!/bin/sh\n")
	explicit := filepath.Join(t.TempDir(), "custom-personad")
	writeExecutable(t, explicit, "#!/bin/sh\n")
	t.Setenv("PERSONAD_BIN", explicit)
	if got := FindBinary(); got != explicit {
		t.Fatalf("FindBinary() = %q, want explicit %q", got, explicit)
	}
}

func fakeDaemon(t *testing.T, version string) (*httptest.Server, string, string) {
	t.Helper()
	const token = "test-token"
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/health":
			w.WriteHeader(http.StatusOK)
		case "/v1/status":
			if r.Header.Get("Authorization") != "Bearer "+token {
				http.Error(w, "unauthorized", http.StatusUnauthorized)
				return
			}
			_, _ = w.Write([]byte(`{"version":"` + version + `","paired":true,"connected":true,"device_name":"box"}`))
		default:
			http.NotFound(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	listen := strings.TrimPrefix(srv.URL, "http://")
	raw := `{"listen":"` + listen + `","token":"` + token + `"}`
	return srv, listen, raw
}

func writeRuntime(t *testing.T, raw string) {
	t.Helper()
	if err := os.WriteFile(RuntimePath(), []byte(raw), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestEnsureLocalUsesRunningDaemon(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("PERSONAD_CONFIG_DIR", dir)
	t.Setenv("PERSONAD_BIN", filepath.Join(t.TempDir(), "missing"))
	_, _, raw := fakeDaemon(t, "1.2.3")
	writeRuntime(t, raw)
	probe := EnsureLocal(context.Background())
	if probe == nil {
		t.Fatal("EnsureLocal() returned nil for a running daemon")
	}
	if probe.Status.Version != "1.2.3" || !probe.Status.Paired {
		t.Fatalf("probe = %+v", probe)
	}
}

func TestEnsureLocalStartsLocalBinary(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("uses a shell script as the daemon")
	}
	if !Desktop() {
		t.Skip("personad auto-start is desktop only")
	}
	dir := t.TempDir()
	t.Setenv("PERSONAD_CONFIG_DIR", dir)
	_, listen, raw := fakeDaemon(t, "9.9.9")
	script := filepath.Join(t.TempDir(), "personad")
	writeExecutable(t, script, "#!/bin/sh\nprintf '%s' '"+raw+"' > \"$PERSONAD_CONFIG_DIR/runtime.json\"\n")
	t.Setenv("PERSONAD_BIN", script)
	probe := EnsureLocal(context.Background())
	if probe == nil {
		t.Fatal("EnsureLocal() did not start the local binary")
	}
	if probe.Status.Version != "9.9.9" || probe.Listen != listen {
		t.Fatalf("probe = %+v", probe)
	}
}
