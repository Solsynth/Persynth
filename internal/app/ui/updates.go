package ui

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"runtime"
	"strings"
	"time"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// Where Snya's releases are published, and which product in that
// installation they belong to.
const (
	distributionAPIBase = "https://api.solian.app/dist"
	snyaProductID       = "33146be2-dca9-40d8-85de-d83aa277cc04"
)

type updateInfo struct {
	Version string
	Name    string
	Body    string
	HTMLURL string
	TagName string
}

func updatePlatform() (platform, arch string) {
	switch runtime.GOOS {
	case "darwin":
		return "macos", "arm64"
	case "windows":
		arch = "amd64"
		if runtime.GOARCH == "arm64" {
			arch = "arm64"
		}
		return "windows", arch
	case "linux":
		return "linux", "amd64"
	case "android":
		return "android", runtime.GOARCH
	case "ios":
		return "ios", "arm64"
	}
	return "", ""
}

// checkForUpdates asks the distribution service whether a newer release exists
// and shows the release sheet when one does.
func (a *App) checkForUpdates() {
	platform, arch := updatePlatform()
	if platform == "" {
		return
	}
	version := a.version
	lang := a.prefs.Peek().Language
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
		defer cancel()
		params := url.Values{}
		params.Set("current_version", version)
		params.Set("client_version", version)
		params.Set("channel", "stable")
		params.Set("os", platform)
		params.Set("architecture", arch)
		params.Set("locale", lang)
		endpoint := distributionAPIBase + "/products/" + url.PathEscape(snyaProductID) + "/update?" + params.Encode()
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
		if err != nil {
			return
		}
		req.Header.Set("Accept", "application/json")
		req.Header.Set("User-Agent", "Snya/"+version)
		httpClient := a.client.HTTP
		if httpClient == nil {
			httpClient = http.DefaultClient
		}
		resp, err := httpClient.Do(req)
		if err != nil {
			a.post(func() { a.notify(iui.ToneDanger, loc("updateFailed")) })
			return
		}
		defer resp.Body.Close()
		var payload map[string]any
		if resp.StatusCode < 200 || resp.StatusCode >= 300 || json.NewDecoder(resp.Body).Decode(&payload) != nil {
			return
		}
		if ok, _ := payload["update_available"].(bool); !ok {
			return
		}
		rel, _ := payload["release"].(map[string]any)
		if rel == nil {
			return
		}
		info := &updateInfo{}
		info.Version = firstString(rel, "tag_name", "version", "name")
		info.TagName = firstString(rel, "tag_name", "name")
		info.Name = firstString(rel, "name", "tag_name")
		info.Body = firstString(rel, "body", "description", "changelog")
		info.HTMLURL = firstString(rel, "html_url", "url", "release_url")
		if info.Name == "" {
			info.Name = info.TagName
		}
		a.post(func() {
			a.updateRelease = info
			a.updateOpen.Set(true)
		})
	}()
}

func firstString(m map[string]any, keys ...string) string {
	for _, k := range keys {
		if s, ok := m[k].(string); ok && strings.TrimSpace(s) != "" {
			return strings.TrimSpace(s)
		}
	}
	return ""
}

// updateSheet presents a release and opens its page in the browser.
func (a *App) updateSheet(c *ui.Context, open *ui.Signal[bool]) {
	info := a.updateRelease
	if info == nil {
		return
	}
	iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("updateAvailable"), HeightFactor: 0.72}, func() {
		col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
		col.Children(func() {
			iui.GlyphIcon(icons.MaterialCloudDownload).Element(36).Style(s.TextColor(snyaPrimary))
			ui.Text(info.Name).Style(s.Of(titleStyle(18)))
			ui.Text(locf("installedVersion", map[string]any{"version": a.version})).Style(smallStyle())
			if info.Body != "" {
				ui.Text(info.Body).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant)))
			}
			ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
				iui.ButtonQuiet(loc("close"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
				if info.HTMLURL != "" {
					iui.ButtonPrimary(loc("openReleasePage"), iui.ButtonOptions{OnClick: func() {
						if c != nil {
							c.OpenURL(info.HTMLURL)
						}
						open.Set(false)
					}})
				}
			})
		})
	})
}
