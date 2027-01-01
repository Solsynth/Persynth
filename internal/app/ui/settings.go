package ui

import (
	"time"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// settingsPage hosts the six settings tabs: General, Catalog, Knowledge,
// Billing, Credentials and Providers.
func (a *App) settingsPage(r *ui.Route) {
	c := ui.Current()
	tab := ui.NewSignal("general")
	page := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Background(snyaSurface)))
	page.Children(func() {
		a.topBar(loc("settings"), func() {
			if a.router.CanGoBack() {
				a.router.Back()
			} else {
				a.router.Reset(pathConversation)
			}
		}, nil)
		ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center), s.Padding(0, snyaSpacePage, 8, snyaSpacePage))).Children(func() {
			ui.Box().Style(s.Of(s.Width(s.Fill), s.MaxWidth(760))).Children(func() {
				iui.TabBox(tab, []iui.Tab{
					{Key: "general", Label: loc("general")},
					{Key: "catalog", Label: loc("catalogTab")},
					{Key: "knowledge", Label: loc("knowledge")},
					{Key: "billing", Label: loc("billing")},
					{Key: "credentials", Label: loc("credentials")},
					{Key: "providers", Label: loc("providers")},
				}, iui.TabBoxOptions{Label: loc("settings"), Flush: true})
			})
		})
		host := ui.Box().Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0), s.Align(s.Center)))
		host.Children(func() {
			inner := ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(760), s.Height(s.Fill), s.MinHeight(0)))
			inner.Children(func() {
				ui.DynamicOn(tab.Get, func(key string) {
					switch key {
					case "catalog":
						a.catalogTab(c)
					case "knowledge":
						a.knowledgeTab(c)
					case "billing":
						a.billingTab(c)
					case "credentials":
						a.credentialsTab(c)
					case "providers":
						a.providersTab(c)
					default:
						a.generalTab(c)
					}
				})
			})
		})
	})
}

// topBar draws the shared page app bar.
func (a *App) topBar(title string, onBack func(), trailing func()) ui.Element {
	bar := ui.Row().Style(s.Of(
		s.Width(s.Fill), s.Height(56), s.NoShrink(true), s.Direction(s.Horizontal),
		s.Align(s.Center), s.Gap(4), s.Padding(0, 12), s.Background(snyaSurface),
	))
	bar.Children(func() {
		if onBack != nil {
			iui.IconButton(loc("back"), iui.GlyphIcon(icons.MaterialArrowBack), iui.ButtonOptions{
				Kind: iui.KindQuiet, OnClick: onBack,
			})
		}
		ui.Text(title).Style(s.Of(titleStyle(16), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0)))
		if trailing != nil {
			trailing()
		}
	})
	return bar
}

// settingsSection groups a header with its cards.
func settingsSection(title string, body func()) ui.Element {
	el := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(8)))
	el.Children(func() {
		sectionHeader(title)
		body()
	})
	return el
}

var _ = time.Second
