package ui

import (
	"fmt"
	"net/http"
	"strings"

	"snya/assets"
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
	"src.solsynth.dev/islandui/iuf/ui/netimage"
)

var agentAvatarTones = []struct {
	lightFill, lightInk, darkFill, darkInk string
}{
	{"#E7DEFB", "#4C2889", "#362859", "#D9C7FF"},
	{"#D9ECFC", "#174F82", "#1C3852", "#B5DCFF"},
	{"#D7F2E3", "#175C3B", "#1B3F2E", "#AEE8C8"},
	{"#F6E4C8", "#7A4300", "#463314", "#FBD38D"},
	{"#FADFD8", "#832D1B", "#4A251E", "#FFC1B3"},
	{"#D6F0EE", "#155855", "#1B3D3B", "#A9E4DF"},
	{"#E1E5FB", "#2E3B8A", "#252B52", "#C3CBFF"},
	{"#F7DDE9", "#7E244F", "#472134", "#FFBDD9"},
}

func agentTone(agentID string) (fill, ink s.Color) {
	if agentID == "" {
		return snyaSurfaceHigh, snyaOnSurface
	}
	hash := 0
	for _, r := range agentID {
		hash = (hash*31 + int(r)) & 0x7fffffff
	}
	t := agentAvatarTones[hash%len(agentAvatarTones)]
	return s.LightDark(s.Hex(t.lightFill), s.Hex(t.darkFill)), s.LightDark(s.Hex(t.lightInk), s.Hex(t.darkInk))
}

// agentAvatar draws a companion's face in a tinted circular chip, with its
// presence dot or an attention dot when one is waiting.
func agentAvatar(agentID string, size float32, busy, showPresence, attention bool) ui.Element {
	if size <= 0 {
		size = 36
	}
	mood := "idle"
	if busy {
		mood = "thinking"
	}
	fill, ink := agentTone(agentID)
	var bm *ui.Bitmap
	if id := strings.ToLower(trimSpace(agentID)); id != "" && strings.Contains(id, "michan") {
		bm = assets.AgentSprite(agentID, mood)
	}
	root := ui.Box().Style(s.Of(s.Width(size), s.Height(size), s.NoShrink(true)))
	root.Children(func() {
		circle := ui.Box().Style(s.Of(
			s.Width(size), s.Height(size), s.Radius(size/2), s.Background(fill),
			s.Align(s.Center), s.Justify(s.Center), s.Overflow(s.Clip),
		))
		circle.Children(func() {
			if bm != nil {
				ui.Image(bm).Fit(ui.Cover).Style(s.Of(s.Width(size), s.Height(size)))
			} else {
				face := "0.0"
				if busy {
					face = "0.o"
				}
				ui.Text(face).Style(s.Of(
					s.Font(snyaSans), s.FontSize(size*0.34), s.FontWeight(s.Bold),
					s.TextColor(ink), s.NoWrap(true),
				))
			}
		})
		if attention || showPresence {
			dotSize := float32(10)
			if size >= 52 {
				dotSize = 13
			} else if size <= 32 {
				dotSize = 9
			}
			ringSize := dotSize + 4
			ring := ui.Box().Style(s.Of(
				s.Position(s.Absolute), s.Right(-1), s.Bottom(-1),
				s.Width(ringSize), s.Height(ringSize), s.Radius(ringSize/2),
				s.Background(snyaSurface), s.Align(s.Center), s.Justify(s.Center),
			))
			ring.Children(func() {
				dotColor := snyaOnline
				if attention {
					dotColor = snyaPrimary
				} else if busy {
					dotColor = snyaPrimary
				}
				ui.Box().Style(s.Of(
					s.Width(dotSize*0.85), s.Height(dotSize*0.85), s.Radius(dotSize),
					s.Background(dotColor),
				))
			})
		}
	})
	return root
}

func accountAvatar(user *network.User, size float32) ui.Element {
	if size <= 0 {
		size = 36
	}
	if user != nil && user.PictureID != "" {
		url := user.PictureURL
		if url == "" && currentDriveImageURL != nil {
			url = currentDriveImageURL(user.PictureID)
		}
		if url != "" {
			img := netimage.Image(url, netimage.Options{Fit: ui.Cover, MaxSide: int(size * 3)})
			img.Style(s.Of(s.Width(size), s.Height(size), s.Radius(size/2)))
			return img
		}
	}
	name := ""
	if user != nil {
		name = user.Name
	}
	return iui.UserAvatar(name, nil, iui.AvatarOptions{SizePx: size})
}

// currentDriveImageURL is installed by the app so avatars can address drive
// files without threading the client through every widget.
var currentDriveImageURL func(fileID string) string

// authImageTransport attaches the account token when a request fetches a
// drive file, and leaves third-party image hosts bare.
type authImageTransport struct {
	app  *App
	base http.RoundTripper
}

func (t *authImageTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	next := t.base
	if next == nil {
		next = http.DefaultTransport
	}
	u := req.URL.String()
	if t.app != nil && strings.HasPrefix(u, t.app.client.DriveBaseURL()) {
		clone := req.Clone(req.Context())
		ctx := req.Context()
		if tok, err := t.app.auth.AccessToken(ctx); err == nil && strings.TrimSpace(tok) != "" {
			clone.Header.Set("Authorization", "Bearer "+strings.TrimSpace(tok))
		}
		req = clone
	}
	return next.RoundTrip(req)
}

func (a *App) installImageClient() {
	// Drive images need the account token; third-party images stay bare.
	netimage.SetClient(&http.Client{Transport: &authImageTransport{app: a}})
}

func driveImagePlaceholder(size float32) ui.Element {
	box := ui.Box().Style(s.Of(
		s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurfaceHighest),
		s.Radius(12), s.Align(s.Center), s.Justify(s.Center),
	))
	box.Children(func() {
		iui.GlyphIcon(icons.MaterialImage).Element(clampSize(size*0.4, 12, 48)).Style(s.TextColor(snyaOnVariant))
	})
	return box
}

func clampSize(v, lo, hi float32) float32 {
	if v < lo {
		return lo
	}
	if v > hi {
		return hi
	}
	return v
}

func driveImageElement(fileID string, fit ui.Fit, maxSide int) ui.Element {
	if strings.TrimSpace(fileID) == "" || currentDriveImageURL == nil {
		return driveImagePlaceholder(32)
	}
	url := currentDriveImageURL(fileID)
	if url == "" {
		return driveImagePlaceholder(32)
	}
	img := netimage.Image(url, netimage.Options{Fit: fit, MaxSide: maxSide})
	return img
}

func fmtCount(n int) string { return fmt.Sprint(n) }
