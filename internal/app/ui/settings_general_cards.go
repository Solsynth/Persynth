package ui

import (
	"context"
	"errors"
	"strings"

	"snya/internal/app/store"
	"snya/internal/network"
	"snya/internal/plugins"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

var approvalModes = []string{"always_ask", "auto_review", "always_allow"}

var writeServerSkills = []string{"solar_network", "image", "github", "compute", "auto_chat", "auto_post"}

func approvalModeLabel(mode string) string {
	switch mode {
	case "auto_review":
		return loc("approvalModeAutoReview")
	case "always_allow":
		return loc("approvalModeAlwaysAllow")
	}
	return loc("approvalModeAlwaysAsk")
}

func approvalModeDescription(mode string) string {
	switch mode {
	case "auto_review":
		return loc("approvalModeAutoReviewDesc")
	case "always_allow":
		return loc("approvalModeAlwaysAllowDesc")
	}
	return loc("approvalModeAlwaysAskDesc")
}

func serverSkillLabel(skill string) string {
	switch skill {
	case "solar_network":
		return loc("serverSkillSolarNetwork")
	case "image":
		return loc("serverSkillImage")
	case "github":
		return loc("serverSkillGithub")
	case "compute":
		return loc("serverSkillCompute")
	case "auto_chat":
		return loc("serverSkillAutoChat")
	case "auto_post":
		return loc("serverSkillAutoPost")
	}
	return skill
}

func serverToolsCard(c *ui.Context, a *App) {
	oauthRes := newSharedAsync(c, a, []string{"oauth"}, a.client.SolarOAuthStatus)
	prefRes := newSharedAsync(c, a, []string{"approval"}, a.client.ToolApprovalPreference)
	expanded := ui.NewSignal(false)

	wrap := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(8)))
	wrap.Children(func() {
		snyaCard(func() {
			ui.Dynamic(func() {
				// OAuth row.
				oauth := oauthRes.Val.Get()
				loading := oauthRes.Busy.Get() && !oauthRes.Loaded.Get()
				subtitle := loc("loading")
				needsReauth := oauth.NeedsReauth
				switch {
				case !loading && !oauth.Configured && !oauth.Connected:
					subtitle = loc("serverOAuthNotConfigured")
				case !loading && oauth.NeedsReauth:
					subtitle = loc("serverOAuthNeedsReauth")
				case !loading && oauth.Connected:
					if !oauth.TermsAccepted {
						subtitle = loc("serverOAuthTermsRequired")
					} else if len(oauth.Scopes) > 0 {
						subtitle = locf("serverOAuthConnectedScopes", map[string]any{"scopes": strings.Join(oauth.Scopes, ", ")})
					} else {
						subtitle = loc("serverOAuthConnected")
					}
				case !loading:
					subtitle = loc("serverOAuthDisconnected")
				}
				title := loc("serverOAuthTitle")
				iui.GlyphIcon(icons.MaterialVerifiedUser).Element(20).Style(s.TextColor(snyaPrimary))
				_ = title
				settingRow(loc("serverOAuthTitle"), subtitle, func() {
					iui.IconButton(loc("refresh"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { oauthRes.reload() },
					})
					if oauth.Connected {
						iui.ButtonQuiet(loc("disconnect"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
							a.runAsync(func() error {
								return a.client.DisconnectSolarOAuth(context.Background())
							}, loc("settingsSaved"))
							a.invalidate("oauth")
						}})
					}
					if !oauth.Connected || !oauth.TermsAccepted {
						disabled := (!oauth.Configured && !oauth.NeedsReauth) || (oauthRes.Busy.Get() && !oauthRes.Loaded.Get())
						label := loc("connect")
						if !oauth.Connected && oauth.NeedsReauth {
							label = loc("reconnect")
						} else if oauth.Connected {
							label = loc("serverTermsAccept")
						}
						if oauthRes.Err.Get() != "" {
							label = loc("connect")
						}
						iui.ButtonPrimary(label, iui.ButtonOptions{
							Size: iui.SizeSmall, Disabled: disabled,
							OnClick: func() {
								termsURL := oauth.TermsURL
								if trimSpace(termsURL) == "" {
									termsURL = network.DefaultAITermsURL
								}
								a.promptAIAuthorizationForced(aiAuthRequest{
									TermsURL: termsURL, TermsVersion: oauth.TermsVersion,
								})
							},
						})

					}
				})
				if needsReauth {
					errorNote(loc("serverOAuthNeedsReauth"))
				}
				if msg := oauthRes.Err.Get(); msg != "" {
					errorNote(msg)
				}
			})
		})
		snyaCard(func() {
			ui.Dynamic(func() {
				if msg := prefRes.Err.Get(); msg != "" {
					errorNote(msg)
					iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { prefRes.reload() }})
					return
				}
				if prefRes.Busy.Get() && !prefRes.Loaded.Get() {
					spinner("Loading")
					return
				}
				pref := prefRes.Val.Get()
				mode := pref.Mode
				if !containsString(approvalModes, mode) {
					mode = "always_ask"
				}
				saveApproval := func(nextMode string, skills map[string]string) {
					go func() {
						_, err := a.client.SetToolApprovalPreference(context.Background(), nextMode, skills)
						a.post(func() {
							if err != nil {
								a.notify(iui.ToneDanger, network.ErrorMessage(err))
							}
							a.invalidate("approval")
						})
					}()
				}
				selectedMode := ui.NewSignal(mode)
				watchChange(selectedMode, func(now, prev string) {
					if now != prev {
						saveApproval(now, pref.SkillModes)
					}
				})
				settingRow(loc("toolApprovalPolicy"), approvalModeDescription(mode), func() {
					iui.SelectNamed(selectedMode, approvalModes, approvalModeLabel, iui.SelectOptions{Size: iui.FieldSmall})
				})
				subtitle := loc("toolApprovalPerSkillDefault")
				if len(pref.SkillModes) > 0 {
					subtitle = locf("toolApprovalPerSkillCount", map[string]any{"count": len(pref.SkillModes)})
				}
				row := ui.ButtonBase().Label(loc("toolApprovalPerSkill")).Style(s.Of(
					s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween),
					s.Padding(6, 4), s.Radius(10), s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
				))
				row.OnClick(func() { expanded.Set(!expanded.Peek()) })
				row.Children(func() {
					ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
						ui.Text(loc("toolApprovalPerSkill")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
						ui.Text(subtitle).Style(smallStyle())
					})
					chevronIcon(expanded.Get()).Element(16).Style(s.Of(s.Width(16), s.Height(16), s.NoShrink(true), s.TextColor(snyaOnVariant)))
				})
				if expanded.Get() {
					for _, skill := range writeServerSkills {
						sk := skill
						values := append([]string{""}, approvalModes...)
						sel := ui.NewSignal(pref.SkillModes[sk])
						watchChange(sel, func(now, prev string) {
							if now == prev {
								return
							}
							next := map[string]string{}
							for k, v := range pref.SkillModes {
								next[k] = v
							}
							if now == "" {
								delete(next, sk)
							} else {
								next[sk] = now
							}
							saveApproval(mode, next)
						})
						nameFn := func(v string) string {
							if v == "" {
								return loc("toolApprovalInherit")
							}
							return approvalModeLabel(v)
						}
						settingRow(serverSkillLabel(sk), "", func() {
							iui.SelectNamed(sel, values, nameFn, iui.SelectOptions{Size: iui.FieldSmall})
						})
					}
				}
			})
		})
	})
}

func connectorsCard(c *ui.Context, a *App) {
	res := newSharedAsync(c, a, []string{"connectors"}, a.client.ListConnectorStatuses)
	snyaCard(func() {
		ui.Dynamic(func() {
			if msg := res.Err.Get(); msg != "" && !res.Loaded.Get() {
				errorNote(msg)
				iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { res.reload() }})
				return
			}
			if res.Busy.Get() && !res.Loaded.Get() {
				spinner("Loading")
				return
			}
			items := res.Val.Get()
			if len(items) == 0 {
				ui.Text(loc("connectorsEmpty")).Style(smallStyle())
				return
			}
			for _, connector := range items {
				cn := connector
				subtitle := connectorSubtitle(cn)
				ui.Column().Style(s.Of(
					s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(14), s.Padding(12), s.Gap(8),
				)).Children(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10))).Children(func() {
						glyph := icons.MaterialLinkOff
						if cn.Connected {
							glyph = icons.MaterialLink
						}
						iui.GlyphIcon(glyph).Element(20).Style(s.Dynamic(func() s.Attr {
							if cn.Connected {
								return s.Of(s.TextColor(snyaPrimary))
							}
							if cn.NeedsReauth {
								return s.Of(s.TextColor(snyaError))
							}
							return s.Of(s.TextColor(snyaOnVariant))
						}))
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
							ui.Text(cn.DisplayName()).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
							ui.Text(subtitle).Style(smallStyle())
						})
						iui.IconButton(loc("refresh"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() { res.reload() },
						})
					})
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Wrap(true), s.Gap(6))).Children(func() {
						canOAuth := cn.OAuthAvailable && cn.Configured
						if canOAuth && (!cn.Connected || cn.NeedsReauth) {
							label := loc("connect")
							if cn.NeedsReauth {
								label = loc("reconnect")
							}
							iui.ButtonPrimary(label, iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
								go func() {
									start, err := a.client.StartConnectorOAuth(context.Background(), cn.Provider, "", nil)
									a.post(func() {
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										if trimSpace(start.AuthorizationURL) == "" {
											a.notify(iui.ToneDanger, loc("connectorMissingAuthUrl"))
											return
										}
										c.OpenURL(start.AuthorizationURL)
										a.notify(iui.ToneInfo, loc("serverOAuthBrowserOpened"))
										a.invalidate("connectors")
									})
								}()
							}})
						}
						iui.Button(loc("connectorUseToken"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
							a.askQuestions(locf("connectorTokenSheetTitle", map[string]any{"name": cn.DisplayName()}), []network.AskUserQuestion{{
								ID: "token", Question: loc("connectorTokenLabel"), AllowFreeText: true,
							}}, func(answers []network.AskUserAnswer) error {
								token := ""
								if len(answers) > 0 {
									token = trimSpace(answers[0].Text)
								}
								if token == "" {
									return errors.New(loc("connectorTokenRequired"))
								}
								if _, err := a.client.ConnectConnectorWithToken(context.Background(), cn.Provider, token); err != nil {
									return err
								}
								a.post(func() { a.invalidate("connectors") })
								return nil
							})
						}})
						if cn.Connected {
							iui.ButtonQuiet(loc("disconnect"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
								msgKey := "connectorDisconnectMessage"
								if cn.Broker != "" {
									msgKey = "connectorDisconnectBrokeredMessage"
								}
								a.askConfirm(
									locf("connectorDisconnectTitle", map[string]any{"name": cn.DisplayName()}),
									locf(msgKey, map[string]any{"name": cn.DisplayName()}),
									loc("disconnect"), loc("cancel"), iui.ToneDanger,
									func() {
										go func() {
											_, err := a.client.DisconnectConnector(context.Background(), cn.Provider)
											a.post(func() {
												if err != nil {
													a.notify(iui.ToneDanger, network.ErrorMessage(err))
													return
												}
												a.invalidate("connectors")
												a.notify(iui.ToneSuccess, loc("settingsSaved"))
											})
										}()
									}, nil)
							}})
						}
					})
				})
			}
		})
	})
}

func connectorSubtitle(cn network.ConnectorStatus) string {
	if !cn.Configured && !cn.Connected {
		return loc("connectorNotConfigured")
	}
	if cn.NeedsReauth {
		return loc("connectorNeedsReauth")
	}
	if cn.Connected {
		var parts []string
		if cn.Username != "" {
			parts = append(parts, "@"+cn.Username)
		} else {
			parts = append(parts, loc("connectorConnected"))
		}
		if cn.Broker != "" {
			parts = append(parts, loc("connectorManagedBySolar"))
		}
		if len(cn.Scopes) > 0 {
			parts = append(parts, strings.Join(cn.Scopes, ", "))
		}
		return strings.Join(parts, " · ")
	}
	return loc("connectorDisconnected")
}

func engineCost(engine network.WebSearchEngine, currency string) string {
	if engine.Free {
		return loc("engineCostFree")
	}
	unit := strings.ToLower(localizeCurrency(currency))
	var parts []string
	if engine.Price != "" {
		parts = append(parts, formatAmount(engine.Price)+" "+unit+" "+loc("perSearch"))
	}
	if engine.Metered {
		parts = append(parts, loc("providerTokensBilled"))
	}
	if len(parts) == 0 {
		return loc("engineCostFree")
	}
	return strings.Join(parts, " · ")
}

func searchProviderCard(c *ui.Context, a *App) {
	res := newSharedAsync(c, a, []string{"search"}, a.client.WebSearchChoice)
	snyaCard(func() {
		ui.Dynamic(func() {
			ui.Text(loc("whereSearchesRun")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
			ui.Text(loc("onlyChosenEngineQueried")).Style(smallStyle())
			if msg := res.Err.Get(); msg != "" {
				errorNote(msg)
				iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { res.reload() }})
				return
			}
			if res.Busy.Get() && !res.Loaded.Get() {
				spinner("Loading")
				return
			}
			choice := res.Val.Get()
			ids := []string{""}
			for _, e := range choice.Catalog.Engines {
				ids = append(ids, e.ID)
			}
			selected := choice.Preference.Engine
			if !containsString(ids, selected) {
				selected = ""
			}
			sel := ui.NewSignal(selected)
			watchChange(sel, func(now, prev string) {
				if now == prev {
					return
				}
				go func() {
					err := a.client.SetWebSearchPreference(context.Background(), now)
					a.post(func() {
						if err != nil {
							a.notify(iui.ToneDanger, network.ErrorMessage(err))
							return
						}
						if now == "" {
							a.notify(iui.ToneSuccess, loc("searchesWillUseAny"))
						} else {
							a.notify(iui.ToneSuccess, locf("searchesWillUse", map[string]any{"engine": now}))
						}
						a.invalidate("search")
					})
				}()
			})
			nameFn := func(id string) string {
				if id == "" {
					return loc("serverDefault") + " · " + loc("whicheverEngineFirst")
				}
				for _, e := range choice.Catalog.Engines {
					if e.ID == id {
						cost := engineCost(e, choice.Catalog.Currency)
						if cost == "" {
							return e.ID
						}
						return e.ID + " · " + cost
					}
				}
				return id
			}
			iui.SelectNamed(sel, ids, nameFn, iui.SelectOptions{Label: loc("whereSearchesRun")})
		})
	})
}

func pluginsCard(c *ui.Context, a *App) {
	snyaCard(func() {
		ui.Dynamic(func() {
			all := a.dynPlugins.Get()
			if len(all) == 0 {
				ui.Text(loc("noPlugins")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				ui.Text(loc("noPluginsDescription")).Style(smallStyle())
				return
			}
			_ = a.prefs.Signal().Get()
			for _, plugin := range all {
				p := plugin
				on := ui.NewSignal(a.isPluginEnabled(p))
				watchChange(on, func(now, prev bool) {
					if now != prev {
						a.setPluginEnabled(p, now)
					}
				})
				subtitle := p.Description()
				if p.Overrides() != nil && len(p.Overrides()) > 0 {
					names := make([]string, 0, len(p.Overrides()))
					for k := range p.Overrides() {
						names = append(names, k)
					}
					subtitle += " " + locf("replacesServerTools", map[string]any{"names": strings.Join(names, ", ")})
				}
				toggleRow(p.Label(), subtitle, on, nil)
			}
		})
	})
}

// --- MCP connections ---

func (a *App) updateMCPServers(servers []plugins.MCPServer) {
	a.prefs.Update(func(p *store.Preferences) { p.MCPServers = servers })
	a.mcp.SetServers(servers)
	a.mcp.ProbeAllAsync(context.Background(), func() {
		a.post(func() { a.syncDynamicPlugins() })
	})
	a.syncDynamicPlugins()
}

func (a *App) mcpSection(c *ui.Context) {
	editOpen := ui.NewSignal(false)
	pasteOpen := ui.NewSignal(false)
	var editing *plugins.MCPServer
	nameSig := ui.NewSignal("")
	urlSig := ui.NewSignal("")
	tokenSig := ui.NewSignal("")
	formErr := ui.NewSignal("")
	configText := ui.NewSignal("")
	pasteErr := ui.NewSignal("")
	pasteOutcome := ui.NewSignal("")

	openEditor := func(server *plugins.MCPServer) {
		editing = server
		if server != nil {
			nameSig.Set(server.Name)
			urlSig.Set(server.URL)
		} else {
			nameSig.Set("")
			urlSig.Set("")
		}
		tokenSig.Set("")
		formErr.Set("")
		editOpen.Set(true)
	}

	a.openModal(editOpen, func(open *ui.Signal[bool]) {
		title := loc("connectMcpServer")
		if editing != nil {
			title = loc("editServer")
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: title, HeightFactor: 0.66}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
			col.Children(func() {
				iui.TextField(nameSig, iui.FieldOptions{Label: loc("name"), Placeholder: loc("homeServerHint")})
				iui.TextField(urlSig, iui.FieldOptions{Label: loc("endpoint"), Placeholder: "http://127.0.0.1:4317/mcp"})
				tokenOpts := iui.FieldOptions{Label: loc("accessToken"), Placeholder: loc("optional"), Password: true}
				if editing != nil {
					tokenOpts.Placeholder = loc("leaveBlankToKeepToken")
				}
				iui.TextField(tokenSig, tokenOpts)
				if msg := formErr.Get(); msg != "" {
					errorNote(msg)
				}
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
					label := loc("connect")
					if editing != nil {
						label = loc("save")
					}
					iui.ButtonPrimary(label, iui.ButtonOptions{OnClick: func() {
						endpoint := plugins.MCPEndpoint(urlSig.Peek())
						if endpoint == "" {
							formErr.Set("Enter the server's http:// or https:// endpoint.")
							return
						}
						servers := append([]plugins.MCPServer(nil), a.prefs.Peek().MCPServers...)
						name := trimSpace(nameSig.Peek())
						if name == "" {
							name = trimSpace(urlSig.Peek())
						}
						token := trimSpace(tokenSig.Peek())
						if editing != nil {
							if token != "" {
								if err := a.mcp.Tokens().Write(editing.ID, token); err != nil {
									formErr.Set(locf("couldNotStoreToken", map[string]any{"error": err.Error()}))
									return
								}
							}
							for i := range servers {
								if servers[i].ID == editing.ID {
									servers[i].Name = name
									servers[i].URL = endpoint
								}
							}
						} else {
							taken := map[string]bool{}
							for _, srv := range servers {
								taken[srv.ID] = true
							}
							id := plugins.MCPServerSlug(name, taken)
							if token != "" {
								if err := a.mcp.Tokens().Write(id, token); err != nil {
									formErr.Set(locf("couldNotStoreToken", map[string]any{"error": err.Error()}))
									return
								}
							}
							servers = append(servers, plugins.MCPServer{ID: id, Name: name, URL: endpoint})
						}
						a.updateMCPServers(servers)
						open.Set(false)
					}})
				})
			})
		})
	})

	a.openModal(pasteOpen, func(open *ui.Signal[bool]) {
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("pasteMcpConfig"), HeightFactor: 0.78}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
			col.Children(func() {
				iui.TextArea(configText, iui.FieldOptions{Label: loc("configurationJson"), Placeholder: `{"mcpServers": {"weather": {"url": "https://example.com/mcp"}}}`})
				if msg := pasteErr.Get(); msg != "" {
					errorNote(msg)
				}
				if msg := pasteOutcome.Get(); msg != "" {
					ui.Text(msg).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant)))
				}
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("close"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
					iui.ButtonPrimary(loc("import"), iui.ButtonOptions{OnClick: func() {
						pasteErr.Set("")
						pasteOutcome.Set("")
						imported, err := plugins.ReadMCPConfig(configText.Peek())
						if err != nil {
							pasteErr.Set(err.Error())
							return
						}
						servers := append([]plugins.MCPServer(nil), a.prefs.Peek().MCPServers...)
						taken := map[string]bool{}
						for _, srv := range servers {
							taken[srv.ID] = true
						}
						var lines []string
						for _, srv := range imported.Servers {
							id := plugins.MCPServerSlug(srv.Name, taken)
							taken[id] = true
							if srv.Token != "" {
								if err := a.mcp.Tokens().Write(id, srv.Token); err != nil {
									pasteErr.Set(locf("couldNotStoreToken", map[string]any{"error": err.Error()}))
									return
								}
							}
							servers = append(servers, plugins.MCPServer{ID: id, Name: srv.Name, URL: srv.URL})
							line := srv.Name + " — " + srv.URL
							if srv.Note != "" {
								line += "\n" + srv.Note
							}
							lines = append(lines, line)
						}
						for _, skipped := range imported.Skipped {
							lines = append(lines, "— "+skipped)
						}
						a.updateMCPServers(servers)
						configText.Set("")
						if len(imported.Servers) == 0 {
							pasteOutcome.Set(loc("noServersAdded") + "\n" + strings.Join(lines, "\n"))
						} else {
							pasteOutcome.Set(locf("serversAdded", map[string]any{"count": len(imported.Servers)}) + "\n" + strings.Join(lines, "\n"))
						}
					}})
				})
			})
		})
	})

	snyaCard(func() {
		ui.Dynamic(func() {
			servers := a.mcp.Servers()
			states := a.mcp.States()
			if len(servers) == 0 {
				ui.Text(loc("noMcpServers")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
				ui.Text(loc("connectMcpServerHint")).Style(smallStyle())
			}
			for _, server := range servers {
				srv := server
				state, has := states[srv.ID]
				detail := loc("checkingServer")
				if has {
					switch {
					case !state.Checked:
						detail = loc("checkingServer")
					case state.Error != "":
						detail = locf("notReachable", map[string]any{"error": state.Error})
					case len(state.Tools) == 1:
						detail = locf("toolAvailable", map[string]any{"count": 1})
					default:
						detail = locf("toolsAvailable", map[string]any{"count": len(state.Tools)})
					}
				}
				glyph := icons.MaterialSync
				if has && state.Checked {
					if state.Reachable() {
						glyph = icons.MaterialCloudDone
					} else {
						glyph = icons.MaterialLinkOff
					}
				}
				ui.Column().Style(s.Of(
					s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(14), s.Padding(10, 12), s.Gap(4),
				)).Children(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10))).Children(func() {
						iui.GlyphIcon(glyph).Element(18).Style(s.TextColor(snyaPrimary))
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
							ui.Text(srv.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.NoWrap(true), s.MaxLines(1)))
							ui.Text(srv.URL).Style(s.Of(monoStyle(10.5), s.NoWrap(true), s.MaxLines(1)))
							ui.Text(detail).Style(smallStyle())
						})
						iui.IconButton(loc("checkAgain"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() {
								go func() {
									a.mcp.Probe(context.Background(), srv.ID)
									a.post(func() { a.syncDynamicPlugins() })
								}()
							},
						})
						iui.IconButton(loc("edit"), iui.GlyphIcon(icons.MaterialEdit), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() {
								s := srv
								openEditor(&s)
							},
						})
						iui.IconButton(loc("remove"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeSmall, OnClick: func() {
								a.askConfirm(
									locf("removeServerConfirmation", map[string]any{"name": srv.Name}),
									loc("removeServerDescription"), loc("remove"), loc("cancel"), iui.ToneDanger,
									func() {
										var next []plugins.MCPServer
										for _, s := range a.prefs.Peek().MCPServers {
											if s.ID != srv.ID {
												next = append(next, s)
											}
										}
										_ = a.mcp.Tokens().Clear(srv.ID)
										a.prefs.Update(func(p *store.Preferences) {
											delete(p.PluginEnabled, plugins.StoreKeyFor(plugins.MCPServerPluginID(srv.ID)))
										})
										a.updateMCPServers(next)
									}, nil)
							},
						})
					})
				})
			}
			addRow := func(label, hint string, glyph rune, onClick func()) {
				row := ui.ButtonBase().Label(label).Style(s.Of(
					s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
					s.Padding(8, 10), s.Radius(14), s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
				))
				row.OnClick(onClick)
				row.Children(func() {
					iui.GlyphIcon(glyph).Element(18).Style(s.TextColor(snyaOnVariant))
					ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
						ui.Text(label).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
						if hint != "" {
							ui.Text(hint).Style(smallStyle())
						}
					})
				})
			}
			addRow(loc("addServer"), loc("addServerHint"), icons.MaterialAdd, func() { openEditor(nil) })
			addRow(loc("pasteJsonConfig"), loc("pasteJsonConfigHint"), icons.MaterialContentCopy, func() {
				pasteErr.Set("")
				pasteOutcome.Set("")
				pasteOpen.Set(true)
			})
		})
	})
}
