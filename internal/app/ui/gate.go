package ui

import (
	"context"
	"time"

	"snya/internal/network"
	"snya/internal/personad"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// ensurePersonadChecked probes the local daemon once.
func (a *App) ensurePersonadChecked() {
	a.mu.Lock()
	if a.personadStarted {
		a.mu.Unlock()
		return
	}
	a.personadStarted = true
	a.mu.Unlock()
	a.refreshPersonad()
}

// refreshPersonad probes the local daemon, starting the bundled personad on
// desktop when none answers, and updates the app state.
func (a *App) refreshPersonad() {
	a.mu.Lock()
	if a.personadRefreshing {
		a.mu.Unlock()
		return
	}
	a.personadRefreshing = true
	a.mu.Unlock()
	// The caller may be a component body, which only reads: post the signal
	// writes, as the probe reports in through post as well.
	a.post(func() { a.personadLoading.Set(true) })
	go func() {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		probe := personad.EnsureLocal(ctx)
		a.post(func() {
			a.mu.Lock()
			a.personadRefreshing = false
			a.mu.Unlock()
			a.personadLoading.Set(false)
			a.personadSig.Set(probe)
			a.setPersonadProxy(probe)
			if probe != nil && probe.Status.Paired && pathOf(a.router.Path()) == pathGate {
				a.router.Reset(pathConversation)
			}
		})
	}()
}

// gatePage is the app's front door: nothing of the app's own is drawn until
// an account is signed in (or a paired local daemon answers).
func (a *App) gatePage(r *ui.Route) {
	c := ui.Current()
	a.ensureAuthChecked()
	a.ensurePersonadChecked()

	ui.Effect(func() {
		st := a.authSig.Get()
		p := a.personadSig.Get()
		if (st.Status == AuthSignedIn || (p != nil && p.Status.Paired)) && pathOf(a.router.Path()) == pathGate {
			c.Post(func() {
				if pathOf(a.router.Path()) == pathGate {
					a.router.Reset(pathConversation)
				}
			})
		}
	})

	page := ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurface)))
	page.Children(func() {
		scroll := ui.ScrollView()
		scroll.Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
		scroll.Children(func() {
			ui.Box().Style(s.Of(
				s.Width(s.Fill), s.MinHeight(s.Fill), s.Align(s.Center), s.Justify(s.Center),
				s.Padding(20, snyaSpaceWide),
			)).Children(func() {
				ui.Column().Style(s.Of(
					s.Width(s.Fill), s.MaxWidth(520), s.Background(snyaSurfaceLow),
					s.Radius(snyaRadiusCard), s.Padding(snyaSpaceWide), s.Gap(16), s.Align(s.Center),
				)).Children(func() {
					ui.Dynamic(func() {
						state := a.authSig.Get()
						probe := a.personadSig.Get()
						if probe != nil && probe.Status.Paired {
							spinner("Connecting")
							return
						}
						if probe == nil && a.personadLoading.Get() {
							spinner("Connecting")
							return
						}
						switch state.Status {
						case AuthChecking:
							spinner("Checking session")
						case AuthSignedIn:
							spinner("Opening conversation")
						case AuthSigningIn, AuthSignedOut:
							a.signInPanel(c)
						}
					})
				})
			})
		})
	})
}

func (a *App) signInPanel(c *ui.Context) {
	// Icon: the app's own artwork, rounded like the platform icon.
	if bm := appIconBitmap(); bm != nil {
		ui.Image(bm).Fit(ui.Cover).Style(s.Of(s.Width(96), s.Height(96), s.Radius(22), s.Overflow(s.Clip)))
	}
	ui.Text(loc("appNameSnya")).Style(s.Of(titleStyle(28), s.FontWeight(s.Bold), s.LetterSpacing(-0.5), s.TextAlign(s.Center)))
	ui.Text(loc("gateDescription")).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant), s.TextAlign(s.Center), s.LineHeight(1.5)))

	state := a.authSig.Get()
	if state.DeviceCode != nil {
		a.deviceCodeCard(c, state.DeviceCode)
		return
	}
	if errMsg := a.authErr.Get(); errMsg != "" {
		ui.Box().Style(s.Of(
			s.Width(s.Fill), s.Background(snyaErrorCont), s.Radius(16), s.Padding(12, 14),
		)).Children(func() {
			ui.Row().Style(s.Of(s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10))).Children(func() {
				iui.GlyphIcon(icons.MaterialError).Element(20).Style(s.TextColor(snyaOnErrorCont))
				ui.Text(errMsg).Style(s.Of(smallStyle(), s.TextColor(snyaOnErrorCont), s.Grow(1)))
			})
		})
	}
	signing := state.Status == AuthSigningIn
	label := loc("continueWithSolarNetwork")
	if signing {
		label = loc("signingIn")
	}
	btn := iui.PillButton(label, iui.GlyphIcon(icons.MaterialLogin), iui.ButtonOptions{
		Kind: iui.KindPrimary, Disabled: signing, OnClick: func() { a.signIn(c) },
	})
	btn.Style(s.Of(s.Width(s.Fill), s.Height(48)))
}

func (a *App) deviceCodeCard(c *ui.Context, dev *network.DeviceAuthorization) {
	// filled by deviceCodeCardView; kept separate for a smaller gate.
	a.deviceCodeCardView(c, dev)
}

// notFoundPage is the router's fallback.
func (a *App) notFoundPage(r *ui.Route) {
	ui.Box().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurface), s.Align(s.Center), s.Justify(s.Center))).Children(func() {
		ui.Column().Style(s.Of(s.Width(360), s.Gap(12), s.Align(s.Center))).Children(func() {
			iui.GlyphIcon(icons.MaterialSearchOff).Element(40).Style(s.TextColor(snyaOnVariant))
			ui.Text(loc("nothingHere")).Style(s.Of(titleStyle(18), s.TextAlign(s.Center)))
			iui.Button(loc("back"), iui.ButtonOptions{OnClick: func() { a.router.Back() }})
		})
	})
}
