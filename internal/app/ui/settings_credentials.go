package ui

import (
	"context"
	"strings"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

func (a *App) copyToClipboard(c *ui.Context, value string) {
	if c != nil {
		c.WriteClipboard(value)
	}
	a.notify(iui.ToneSuccess, loc("copiedToClipboard"))
}

func copyBlock(c *ui.Context, a *App, label, hint, value string, monospace bool) {
	if value == "" {
		return
	}
	head := label
	if hint != "" {
		head += " · " + hint
	}
	ui.Column().Style(s.Of(
		s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(12), s.Padding(10, 12), s.Gap(4),
	)).Children(func() {
		ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6))).Children(func() {
			ui.Text(head).Style(s.Of(smallStyle(), s.Grow(1), s.MinWidth(0)))
			iui.ButtonQuiet(loc("copy"), iui.ButtonOptions{Size: iui.SizeXSmall, OnClick: func() {
				a.copyToClipboard(c, value)
			}})
		})
		if monospace {
			ui.Text(value).Style(s.Of(monoStyle(10.5), s.TextColor(snyaOnSurface))).Selectable()
		} else {
			ui.Text(value).Style(s.Of(bodyStyle(), s.TextColor(snyaOnSurface))).Selectable()
		}
	})
}

func (a *App) credentialsTab(c *ui.Context) {
	creds := newSharedAsync(c, a, []string{"credentials"}, a.client.ListCredentials)

	createOpen := ui.NewSignal(false)
	cName := ui.NewSignal("")
	cLimit := ui.NewSignal("0")
	cCurrency := ui.NewSignal("USD")
	cError := ui.NewSignal("")
	cBusy := ui.NewSignal(false)
	createdToken := ui.NewSignal("")

	openCreate := func() {
		cName.Set("")
		cLimit.Set("0")
		cCurrency.Set("USD")
		cError.Set("")
		createdToken.Set("")
		createOpen.Set(true)
	}

	setupOpen := ui.NewSignal(false)

	a.openModal(createOpen, func(open *ui.Signal[bool]) {
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("createCredential"), HeightFactor: 0.66}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
				col.Children(func() {
					if token := createdToken.Get(); token != "" {
						iui.GlyphIcon(icons.MaterialKey).Element(36).Style(s.Of(s.Align(s.Center), s.TextColor(snyaPrimary)))
						ui.Text(loc("credentialCreated")).Style(s.Of(titleStyle(16), s.TextAlign(s.Center)))
						ui.Text(loc("copyTokenDescription")).Style(s.Of(smallStyle(), s.TextAlign(s.Center)))
						copyBlock(c, a, loc("tokenLabel"), "", token, true)
						ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Gap(8))).Children(func() {
							ui.Box().Style(s.Grow(1)).Children(func() {
								iui.Button(loc("copyToken"), iui.ButtonOptions{Kind: iui.KindNeutral, OnClick: func() {
									a.copyToClipboard(c, token)
								}})
							})
							ui.Box().Style(s.Grow(1)).Children(func() {
								iui.ButtonPrimary(loc("done"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
							})
						})
						return
					}
					iui.TextField(cName, iui.FieldOptions{Label: loc("name")})
					iui.TextField(cLimit, iui.FieldOptions{Label: loc("usageLimit"), Placeholder: "0"})
					iui.TextField(cCurrency, iui.FieldOptions{Label: loc("currency"), Placeholder: "USD"})
					ui.Text(loc("usageLimitUnlimited")).Style(smallStyle())
					if msg := cError.Get(); msg != "" {
						errorNote(msg)
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
						iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: cBusy.Get(), OnClick: func() { open.Set(false) }})
						iui.ButtonPrimary(loc("createCredential"), iui.ButtonOptions{Disabled: cBusy.Get(), OnClick: func() {
							if cBusy.Peek() {
								return
							}
							name := trimSpace(cName.Peek())
							if name == "" {
								cError.Set(loc("name"))
								return
							}
							limit := trimSpace(cLimit.Peek())
							if limit == "" {
								limit = "0"
							}
							currency := strings.ToUpper(trimSpace(cCurrency.Peek()))
							if currency == "" {
								currency = "USD"
							}
							cBusy.Set(true)
							cError.Set("")
							go func() {
								created, err := a.client.CreateCredential(context.Background(), name, limit, currency)
								a.post(func() {
									cBusy.Set(false)
									if err != nil {
										cError.Set(network.ErrorMessage(err))
										return
									}
									a.invalidate("credentials")
									createdToken.Set(created.Token)
								})
							}()
						}})
					})
				})
			})
		})
	})

	a.openModal(setupOpen, func(open *ui.Signal[bool]) {
		a.localAgentSetupSheet(c, open)
	})

	settingsColumn(c, func() {
		wrapRow(func() {
			iui.Button(loc("createCredential"), iui.ButtonOptions{Kind: iui.KindPrimary, OnClick: openCreate})
			iui.Button(loc("localAgentSetup"), iui.ButtonOptions{Kind: iui.KindNeutral, OnClick: func() { setupOpen.Set(true) }})
		})
		ui.Dynamic(func() {
			if msg := creds.Err.Get(); msg != "" {
				responseError(msg, func() { creds.reload() })
				return
			}
			if creds.Busy.Get() && !creds.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			list := creds.Val.Get()
			if len(list) == 0 {
				emptyNote(loc("nothingHere"))
				return
			}
			for _, cred := range list {
				cr := cred
				snyaCard(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(12))).Children(func() {
						ui.Box().Style(s.Of(
							s.Width(36), s.Height(36), s.Radius(18), s.Background(snyaPrimaryCont),
							s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.Center), s.NoShrink(true),
						)).Children(func() {
							iui.GlyphIcon(icons.MaterialKey).Element(18).Style(s.TextColor(snyaOnPrimaryCont))
						})
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(2)).Children(func() {
							ui.Text(cr.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
							ui.Text(loc("tokenLabel") + ": " + cr.TokenPrefix).Style(smallStyle())
							ui.Text(loc("usageLabel") + ": " + cr.UsageUsed + " / " + cr.UsageLimit + " " + localizeCurrency(cr.UsageCurrency)).Style(smallStyle())
							if cr.CreatedAt != nil {
								ui.Text(loc("createdLabel") + ": " + relativeTime(*cr.CreatedAt)).Style(smallStyle())
							}
						})
						iui.IconButton(loc("revoke"), iui.GlyphIcon(icons.MaterialDeleteForever), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() {
								a.askConfirm(loc("revoke"), loc("revokeCredentialMessage"), loc("revoke"), loc("cancel"), iui.ToneDanger, func() {
									go func() {
										err := a.client.RevokeCredential(context.Background(), cr.ID)
										a.post(func() {
											if err != nil {
												a.notify(iui.ToneDanger, network.ErrorMessage(err))
												return
											}
											a.invalidate("credentials")
											a.notify(iui.ToneSuccess, loc("settingsSaved"))
										})
									}()
								}, nil)
							},
						})
					})
				})
			}
		})
	})
}

func (a *App) localAgentSetupSheet(c *ui.Context, open *ui.Signal[bool]) {
	guide := newSharedAsync(nil, a, []string{"local_agent_guide"}, func(ctx context.Context) (network.LocalAgentSetupGuide, error) {
		return a.client.LocalAgentSetupGuide(ctx, "")
	})
	targetSig := ui.NewSignal("")
	modeSig := ui.NewSignal("config")
	nameSig := ui.NewSignal("")
	limitSig := ui.NewSignal("0")
	busy := ui.NewSignal(false)
	errSig := ui.NewSignal("")
	result := ui.NewSignalFunc((*network.LocalAgentSetupResult)(nil), nil)
	ui.Effect(func() {
		if !guide.Loaded.Get() {
			return
		}
		var ids []string
		for _, t := range guide.Val.Get().Targets {
			ids = append(ids, t.Target)
		}
		if len(ids) > 0 && !containsString(ids, targetSig.Peek()) {
			targetSig.Set(ids[0])
		}
	})

	iui.SheetScaffold(open, iui.SheetScaffoldOptions{HeightFactor: 0.86}, func() {
		ui.Dynamic(func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
			col.Children(func() {
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
					ui.Text(loc("localAgentSetup")).Style(s.Of(titleStyle(18), s.Grow(1)))
					iui.IconButton(loc("close"), iui.GlyphIcon(icons.MaterialClose), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { open.Set(false) },
					})
				})
				if res := result.Get(); res != nil {
					col.Children(func() {
						ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center))).Children(func() {
							iui.GlyphIcon(icons.MaterialComputer).Element(36).Style(s.TextColor(snyaPrimary))
						})
						ui.Text(loc("localAgentCreated")).Style(s.Of(titleStyle(16), s.TextAlign(s.Center)))
						ui.Text(loc("copyTokenDescription")).Style(s.Of(smallStyle(), s.TextAlign(s.Center)))
						copyBlock(c, a, loc("tokenLabel"), "", res.Token, true)
						copyBlock(c, a, loc("providerBaseUrl"), "", res.BaseURL, false)
						copyBlock(c, a, loc("chatCompletionsUrl"), "", res.ChatCompletionsURL, false)
						if res.DefaultModel != "" {
							ui.Text(loc("defaultModel") + ": " + res.DefaultModel).Style(bodyStyle())
						}
						if setup := res.Setup; setup != nil {
							copyBlock(c, a, loc("localAgentConfig"), setup.ConfigPathHint, setup.ConfigContent, true)
							copyBlock(c, a, loc("localAgentPlugin"), setup.PluginPathHint, setup.PluginContent, true)
							if len(setup.Env) > 0 {
								var envLines []string
								for k, v := range setup.Env {
									envLines = append(envLines, k+"="+v)
								}
								copyBlock(c, a, loc("localAgentEnv"), "", strings.Join(envLines, "\n"), true)
							}
							copyBlock(c, a, loc("localAgentVerify"), "", setup.VerifyCommand, true)
							if len(setup.SetupSteps) > 0 {
								ui.Text(loc("localAgentSteps")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
								for i, step := range setup.SetupSteps {
									ui.Text(itoa(i+1) + ". " + step).Style(smallStyle())
								}
							}
						}
						iui.ButtonPrimary(loc("done"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
					})
					return
				}
				ui.Text(loc("localAgentSetupDescription")).Style(smallStyle())
				if msg := guide.Err.Get(); msg != "" {
					errorNote(msg)
					iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { guide.reload() }})
					return
				}
				if guide.Busy.Get() && !guide.Loaded.Get() {
					centeredSpinner("Loading")
					return
				}
				g := guide.Val.Get()
				if len(g.Targets) == 0 {
					emptyNote(loc("nothingHere"))
					return
				}
				var ids []string
				for _, t := range g.Targets {
					ids = append(ids, t.Target)
				}
				selectedID := targetSig.Get()
				if !containsString(ids, selectedID) {
					selectedID = ids[0]
				}
				selected := g.Targets[0]
				for _, t := range g.Targets {
					if t.Target == selectedID {
						selected = t
						break
					}
				}
				targetNames := map[string]string{}
				for _, t := range g.Targets {
					name := t.DisplayName
					if name == "" {
						name = t.Target
					}
					targetNames[t.Target] = name
				}
				iui.SelectNamed(targetSig, ids, func(id string) string {
					if n := targetNames[id]; n != "" {
						return n
					}
					return id
				}, iui.SelectOptions{Label: loc("localAgentTarget")})
				modes := []string{"config"}
				if selected.SupportsPlugin {
					modes = []string{"config", "plugin", "both"}
				}
				curMode := modeSig.Get()
				if !containsString(modes, curMode) {
					curMode = "config"
				}
				ui.Text(loc("localAgentMode")).Style(s.Of(smallStyle(), s.FontWeight(s.Bold), s.MarginTop(4)))
				wrapRow(func() {
					labels := map[string]string{"config": "setupModeConfig", "plugin": "setupModePlugin", "both": "setupModeBoth"}
					for _, m := range modes {
						mode := m
						filterChip(loc(labels[mode]), func() bool { return curMode == mode }, func() { modeSig.Set(mode) })
					}
				})
				iui.TextField(nameSig, iui.FieldOptions{Label: loc("nameOptional"), Placeholder: loc("localAgentNameHint")})
				iui.TextField(limitSig, iui.FieldOptions{Label: loc("usageLimit"), Placeholder: "0"})
				ui.Text(loc("usageLimitUnlimited")).Style(smallStyle())
				if msg := errSig.Get(); msg != "" {
					errorNote(msg)
				}
				iui.ButtonPrimary(loc("localAgentSetup"), iui.ButtonOptions{Disabled: busy.Get(), OnClick: func() {
					if busy.Peek() {
						return
					}
					busy.Set(true)
					errSig.Set("")
					target := selected.Target
					mode := modeSig.Peek()
					if !selected.SupportsPlugin || !containsString(modes, mode) {
						mode = "config"
					}
					name := trimSpace(nameSig.Peek())
					limit := trimSpace(limitSig.Peek())
					if limit == "" {
						limit = "0"
					}
					go func() {
						created, err := a.client.SetupLocalAgent(context.Background(), network.LocalAgentSetupInput{
							Target: target, Mode: mode, Name: name, UsageLimit: limit,
						})
						a.post(func() {
							busy.Set(false)
							if err != nil {
								errSig.Set(network.ErrorMessage(err))
								return
							}
							a.invalidate("credentials")
							res := created
							result.Set(&res)
						})
					}()
				}})
			})
		})
	})
}
