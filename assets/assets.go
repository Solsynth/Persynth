// Package assets embeds Snya's fonts, app icon and agent artwork.
package assets

import (
	"bytes"
	"embed"
	"fmt"
	"image"
	"sync"

	_ "golang.org/x/image/webp" // agent sprites are WebP

	"src.solsynth.dev/islandui/iuf/ui"
)

//go:embed fonts/Nunito-Regular.ttf fonts/Nunito-Bold.ttf fonts/Nunito-Italic.ttf fonts/IBMPlexMono-Regular.ttf fonts/IBMPlexMono-SemiBold.ttf icons/icon.png agents/michan/*.webp
var files embed.FS

func read(name string) []byte {
	b, err := files.ReadFile(name)
	if err != nil {
		panic(fmt.Sprintf("snya: embedded %s: %v", name, err))
	}
	return b
}

var fontsOnce sync.Once

// RegisterFonts registers the two faces Snya writes in: Nunito for prose and
// IBM Plex Mono for the companion's machine voice.
func RegisterFonts() {
	fontsOnce.Do(func() {
		for _, f := range []struct {
			name, path string
		}{
			{"Nunito", "fonts/Nunito-Regular.ttf"},
			{"Nunito", "fonts/Nunito-Bold.ttf"},
			{"Nunito", "fonts/Nunito-Italic.ttf"},
			{"IBM Plex Mono", "fonts/IBMPlexMono-Regular.ttf"},
			{"IBM Plex Mono", "fonts/IBMPlexMono-SemiBold.ttf"},
		} {
			if err := ui.RegisterFont(read(f.path), f.name); err != nil {
				panic(fmt.Sprintf("snya: registering %s: %v", f.path, err))
			}
		}
	})
}

var (
	bitmapMu    sync.Mutex
	bitmapCache = map[string]*ui.Bitmap{}
)

func loadBitmap(name string) *ui.Bitmap {
	bitmapMu.Lock()
	defer bitmapMu.Unlock()
	if bm, ok := bitmapCache[name]; ok {
		return bm
	}
	img, _, err := image.Decode(bytes.NewReader(read(name)))
	if err != nil {
		return nil
	}
	bm := ui.NewBitmap(img)
	bitmapCache[name] = bm
	return bm
}

// AppIcon is the app's own artwork, drawn on the gate and the account card.
func AppIcon() *ui.Bitmap { return loadBitmap("icons/icon.png") }

// AgentSprite returns the bundled character artwork for an agent and mood, or
// nil when the agent has no bundled art.
func AgentSprite(agentID, mood string) *ui.Bitmap {
	lower := asciiLower(agentID)
	if len(lower) == 0 || !contains(lower, "michan") {
		return nil
	}
	switch mood {
	case "thinking", "done", "happy", "angry":
		return loadBitmap("agents/michan/" + mood + ".webp")
	default:
		return loadBitmap("agents/michan/idle.webp")
	}
}

func asciiLower(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'A' && c <= 'Z' {
			b[i] = c + 32
		}
	}
	return string(b)
}

func contains(s, sub string) bool {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return true
		}
	}
	return false
}
