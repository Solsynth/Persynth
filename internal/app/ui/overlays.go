package ui

import (
	"context"
	"strings"

	"snya/internal/app/store"
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// openModal mounts build while outer is true, giving it a local open signal
// that closes both the layer and outer when set to false.
func openModal(outer *ui.Signal[bool], build func(open *ui.Signal[bool])) {
	ui.Show(outer.Get, func() {
		local := ui.NewSignal(true)
		watchChange(local, func(now, prev bool) {
			if prev && !now {
				outer.Set(false)
			}
		})
		build(local)
	})
}

func (a *App) overlays(c *ui.Context) {
	openModal(a.aiAuthOpen, func(open *ui.Signal[bool]) {
		a.aiAuthorizationSheet(c, open)
	})

	openModal(a.inboxOpen, func(open *ui.Signal[bool]) {
		a.inboxSheet(c, open)
	})

	openModal(a.runSetOpen, func(open *ui.Signal[bool]) {
		a.runSettingsSheet(c, open)
	})

	openModal(a.ctxOpen, func(open *ui.Signal[bool]) {
		a.contextSheet(c, open)
	})

	openModal(a.updateOpen, func(open *ui.Signal[bool]) {
		a.updateSheet(c, open)
	})

	openModal(a.confirmOpen, func(open *ui.Signal[bool]) {
		req := a.confirmReq
		if req == nil {
			return
		}
		iui.Dialog(open, iui.DialogOptions{Title: req.Title}, func() {
			ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(18, 20, 20, 20), s.Gap(16))).Children(func() {
				ui.Text(req.Body).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant), s.LineHeight(1.5)))
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					cancel := req.CancelLabel
					if cancel == "" {
						cancel = loc("cancel")
					}
					iui.ButtonQuiet(cancel, iui.ButtonOptions{OnClick: func() {
						open.Set(false)
						if req.OnCancel != nil {
							req.OnCancel()
						}
					}})
					if req.Tone == iui.ToneDanger {
						iui.ButtonDanger(req.Action, iui.ButtonOptions{OnClick: func() {
							open.Set(false)
							if req.OnConfirm != nil {
								req.OnConfirm()
							}
						}})
					} else {
						iui.ButtonPrimary(req.Action, iui.ButtonOptions{OnClick: func() {
							open.Set(false)
							if req.OnConfirm != nil {
								req.OnConfirm()
							}
						}})
					}
				})
			})
		})
	})

	openModal(a.askOpen, func(open *ui.Signal[bool]) {
		req := a.askReq
		if req == nil {
			return
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: req.Title, HeightFactor: 0.75}, func() {
			askUserForm(c, req.Questions, func(answers []network.AskUserAnswer) error {
				err := req.OnSubmit(answers)
				if err == nil {
					open.Set(false)
				}
				return err
			})
		})
	})

	iui.StatusNotice(a.notices, a.dismissNotice)

	iui.Lightbox(a.lightbox, iui.LightboxOptions{
		TopInset: 32,
		Labels: iui.LightboxLabels{
			Close: loc("close"), Previous: loc("back"), Next: loc("next"),
			ZoomIn: loc("zoomIn"), ZoomOut: loc("zoomOut"), RotateLeft: loc("rotateLeft"),
			RotateRight: loc("rotateRight"), Reset: loc("resetView"),
			Image: loc("image"), Video: loc("video"), Play: loc("play"), Pause: loc("pause"),
			Mute: loc("mute"), Unmute: loc("unmute"), Seek: loc("seek"), VideoFailed: loc("videoFailed"),
		},
	})
}

func (a *App) aiAuthorizationSheet(c *ui.Context, open *ui.Signal[bool]) {
	req := a.aiAuthReq
	if req == nil {
		req = &aiAuthRequest{}
	}
	termsURL := trimSpace(req.TermsURL)
	if termsURL == "" {
		termsURL = network.DefaultAITermsURL
	}
	accepted := ui.NewSignal(false)
	iui.SheetScaffold(open, iui.SheetScaffoldOptions{
		Title: loc("serverTermsTitle"), HeightFactor: 0.72,
	}, func() {
		ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(20, 20, 20, 20), s.Gap(14))).Children(func() {
			if msg := req.Message; msg != "" {
				ui.Text(msg).Style(s.Of(bodyStyle(), s.TextColor(snyaError)))
			}
			if req.Reason != "" {
				ui.Text(req.Reason).Style(smallStyle())
			}
			ui.Text(loc("serverTermsDescription")).Style(s.Of(bodyStyle(), s.LineHeight(1.45)))
			iui.ButtonQuiet(loc("serverTermsOpen"), iui.ButtonOptions{OnClick: func() {
				c.OpenURL(termsURL)
			}})
			ui.Row().Style(s.Of(s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10))).Children(func() {
				iui.Switch(accepted, iui.SwitchOptions{Label: loc("serverTermsAgree")})
				ui.Text(loc("serverTermsAgree")).Style(bodyStyle())
			})
			ui.Dynamic(func() {
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("serverTermsNotNow"), iui.ButtonOptions{OnClick: func() {
						a.prefs.Update(func(p *store.Preferences) { p.AIAuthPromptDismissed = true })
						open.Set(false)
					}})
					iui.ButtonPrimary(loc("serverTermsAuthorize"), iui.ButtonOptions{
						Disabled: !accepted.Get(),
						OnClick: func() {
							open.Set(false)
							a.prefs.Update(func(p *store.Preferences) { p.AIAuthPromptDismissed = false })
							go func() {
								if _, err := a.client.AcceptSolarOAuthTerms(context.Background()); err != nil {
									a.post(func() { a.notify(iui.ToneDanger, network.ErrorMessage(err)) })
									return
								}
								start, err := a.client.StartSolarOAuth(context.Background(), "", nil)
								if err != nil {
									a.post(func() { a.notify(iui.ToneDanger, network.ErrorMessage(err)) })
									return
								}
								if strings.TrimSpace(start.AuthorizationURL) == "" {
									a.post(func() { a.notify(iui.ToneDanger, loc("serverTermsMissingUrl")) })
									return
								}
								a.post(func() {
									if c != nil {
										c.OpenURL(start.AuthorizationURL)
									}
									a.notify(iui.ToneInfo, loc("serverOAuthBrowserOpened"))
									a.invalidate("oauth")
								})
							}()
						},
					})
				})
			})
		})
	})
}

func (a *App) openLightbox(items []iui.LightboxItem, index int) {
	if len(items) == 0 {
		return
	}
	a.lightbox.Set(&iui.LightboxState{Items: items, Index: index})
}
