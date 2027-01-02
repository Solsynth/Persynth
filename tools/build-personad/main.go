// Command build-personad builds the personad daemon that Snya bundles and
// starts on desktop. Binaries go under resources/<goos>-<goarch>/, where
// `iuf dev` and `iuf build` pick them up as platform resources; the source
// defaults to the sibling LightBeam checkout.
//
//	go generate          # from the repository root, builds all desktop targets
//	go run ./tools/build-personad host
//	go run ./tools/build-personad darwin/universal linux/amd64
package main

import (
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
)

const personadPkg = "./internal/personad/cmd/personad"

// Every desktop target iuf build packages. darwin keeps both architectures so
// a universal app can combine them into one helper.
var defaultPlatforms = []string{
	"darwin/arm64", "darwin/amd64",
	"linux/amd64", "linux/arm64",
	"windows/amd64", "windows/arm64",
}

func main() {
	var source string
	flag.StringVar(&source, "source", envOr("PERSONAD_SRC", "../LightBeam"), "path to the LightBeam repository that holds personad")
	flag.Parse()

	platforms, err := parsePlatforms(flag.Args())
	if err != nil {
		fail(err)
	}
	root, err := repoRoot()
	if err != nil {
		fail(err)
	}
	source, err = filepath.Abs(source)
	if err != nil {
		fail(err)
	}
	if _, err := os.Stat(filepath.Join(source, "internal", "personad", "cmd", "personad")); err != nil {
		fail(fmt.Errorf("personad source not found in %s (check out LightBeam beside Snya or set PERSONAD_SRC)", source))
	}
	outputs := make([]string, len(platforms))
	for i, p := range platforms {
		goos, goarch, _ := strings.Cut(p, "/")
		name := "personad"
		if goos == "windows" {
			name += ".exe"
		}
		outputs[i] = filepath.Join(root, "resources", goos+"-"+goarch, name)
	}
	goBin, err := exec.LookPath("go")
	if err != nil {
		goBin = filepath.Join(runtime.GOROOT(), "bin", "go")
	}
	for i, p := range platforms {
		goos, goarch, _ := strings.Cut(p, "/")
		if err := os.MkdirAll(filepath.Dir(outputs[i]), 0o755); err != nil {
			fail(err)
		}
		cmd := exec.Command(goBin, "build", "-trimpath", "-ldflags", "-s -w", "-o", outputs[i], personadPkg)
		cmd.Dir = source
		cmd.Env = withEnv(os.Environ(), map[string]string{
			"GOOS": goos, "GOARCH": goarch, "CGO_ENABLED": "0",
		})
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr
		if err := cmd.Run(); err != nil {
			fail(fmt.Errorf("building personad for %s: %w", p, err))
		}
		rel, err := filepath.Rel(root, outputs[i])
		if err != nil {
			rel = outputs[i]
		}
		fmt.Printf("Built %s\n", filepath.ToSlash(rel))
	}
}

func parsePlatforms(args []string) ([]string, error) {
	raw := args
	if len(raw) == 0 {
		if env := strings.TrimSpace(os.Getenv("SNYA_PERSONAD_PLATFORMS")); env != "" {
			raw = strings.FieldsFunc(env, func(r rune) bool { return r == ',' || r == ' ' || r == '\t' })
		} else {
			raw = defaultPlatforms
		}
	}
	var out []string
	add := func(goos, goarch string) {
		p := goos + "/" + goarch
		for _, seen := range out {
			if seen == p {
				return
			}
		}
		out = append(out, p)
	}
	for _, item := range raw {
		item = strings.TrimSpace(item)
		switch {
		case item == "":
		case item == "host":
			add(runtime.GOOS, runtime.GOARCH)
		case item == "darwin/universal":
			add("darwin", "arm64")
			add("darwin", "amd64")
		default:
			goos, goarch, ok := strings.Cut(item, "/")
			if !ok || goos == "" || goarch == "" {
				return nil, fmt.Errorf("invalid platform %q: use GOOS/GOARCH, host or darwin/universal", item)
			}
			switch goos {
			case "darwin", "linux", "windows":
			default:
				return nil, fmt.Errorf("unsupported platform %q: personad is bundled for darwin, linux and windows only", item)
			}
			add(goos, goarch)
		}
	}
	if len(out) == 0 {
		return nil, fmt.Errorf("no platforms to build")
	}
	return out, nil
}

func repoRoot() (string, error) {
	dir, err := os.Getwd()
	if err != nil {
		return "", err
	}
	for {
		if _, err := os.Stat(filepath.Join(dir, "go.mod")); err == nil {
			if _, err := os.Stat(filepath.Join(dir, "iuf.json")); err == nil {
				return dir, nil
			}
		}
		parent := filepath.Dir(dir)
		if parent == dir {
			return "", fmt.Errorf("run build-personad from inside the Snya repository")
		}
		dir = parent
	}
}

func envOr(key, fallback string) string {
	if v := strings.TrimSpace(os.Getenv(key)); v != "" {
		return v
	}
	return fallback
}

// withEnv copies base without the keys overrides sets, then appends them.
func withEnv(base []string, overrides map[string]string) []string {
	out := make([]string, 0, len(base)+len(overrides))
	for _, kv := range base {
		key, _, _ := strings.Cut(kv, "=")
		if _, ok := overrides[strings.ToUpper(key)]; ok {
			continue
		}
		out = append(out, kv)
	}
	for k, v := range overrides {
		out = append(out, k+"="+v)
	}
	return out
}

func fail(err error) {
	fmt.Fprintln(os.Stderr, "build-personad:", err)
	os.Exit(1)
}
