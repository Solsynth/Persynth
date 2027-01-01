package ui

import (
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

func (a *App) deviceCodeCardView(c *ui.Context, dev *network.DeviceAuthorization) {
	card := ui.Column().Style(s.Of(
		s.Width(s.Fill), s.Background(snyaSurfaceHigh), s.Radius(snyaRadiusCard), s.Padding(16, 18), s.Gap(8),
	))
	card.Children(func() {
		ui.Text(loc("deviceCodeTitle")).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold)))
		ui.Text(dev.UserCode).Style(s.Of(s.Font(snyaMono), s.FontSize(24), s.FontWeight(s.Semibold), s.TextColor(snyaOnSurface), s.LetterSpacing(3)))
		ui.Text(dev.VerificationURI).Style(smallStyle())
		ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
			spinner("Waiting for approval")
			ui.Text(loc("deviceCodeWaiting")).Style(s.Of(smallStyle(), s.Grow(1)))
			iui.ButtonQuiet(loc("openPage"), iui.ButtonOptions{OnClick: func() {
				if c != nil {
					c.OpenURL(dev.VerificationURIComplete)
				}
			}})
		})
		_ = icons.MaterialOpenInNew
	})
}
