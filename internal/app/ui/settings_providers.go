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

func normalizeURL(raw string) string {
	return strings.TrimRight(strings.ToLower(trimSpace(raw)), "/")
}

func providerMatchesPreset(p network.AIProvider, preset network.ByokPreset) bool {
	id := strings.ToLower(trimSpace(p.ID))
	if id != "" {
		if id == strings.ToLower(trimSpace(preset.ID)) {
			return true
		}
		for _, alias := range preset.Aliases {
			if id == strings.ToLower(trimSpace(alias)) {
				return true
			}
		}
	}
	pu, bu := normalizeURL(p.BaseURL), normalizeURL(preset.BaseURL)
	return pu != "" && bu != "" && pu == bu
}

func providerPresetLabel(p network.ByokPreset) string {
	if trimSpace(p.Label) != "" {
		return p.Label
	}
	return p.ID
}

func (a *App) providersTab(c *ui.Context) {
	presets := newSharedAsync(c, a, []string{"providers"}, a.client.ByokPresets)
	creds := newSharedAsync(c, a, []string{"providers"}, a.client.ByokCredentials)
	providers := newSharedAsync(c, a, []string{"providers"}, a.client.ListProviders)

	// BYOK key sheet.
	byokOpen := ui.NewSignal(false)
	var byokPreset network.ByokPreset
	var byokExisting *network.ByokCredential
	byokName := ui.NewSignal("")
	byokKey := ui.NewSignal("")
	byokErr := ui.NewSignal("")
	byokBusy := ui.NewSignal(false)
	openByok := func(preset network.ByokPreset, existing *network.ByokCredential) {
		byokPreset = preset
		byokExisting = existing
		name := providerPresetLabel(preset)
		if existing != nil && trimSpace(existing.Name) != "" {
			name = existing.Name
		}
		byokName.Set(name)
		byokKey.Set("")
		byokErr.Set("")
		byokOpen.Set(true)
	}

	a.openModal(byokOpen, func(open *ui.Signal[bool]) {
		preset := byokPreset
		existing := byokExisting
		title := loc("connectKey")
		if existing != nil {
			title = loc("replaceKey")
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: title, HeightFactor: 0.62}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(10)))
				col.Children(func() {
					ui.Text(providerPresetLabel(preset)).Style(titleStyle(16))
					ui.Text(loc("byokKeyNote")).Style(smallStyle())
					iui.TextField(byokName, iui.FieldOptions{Label: loc("name")})
					keyField := iui.TextField(byokKey, iui.FieldOptions{Label: loc("apiKey"), Password: true})
					keyField.Input.OnSubmit(func() {
						if byokBusy.Peek() {
							return
						}
						key := trimSpace(byokKey.Peek())
						if key == "" {
							byokErr.Set(loc("apiKeyRequired"))
							return
						}
						byokBusy.Set(true)
						byokErr.Set("")
						name := trimSpace(byokName.Peek())
						go func() {
							_, err := a.client.SetByokCredential(context.Background(), preset.ID, name, key)
							a.post(func() {
								byokBusy.Set(false)
								if err != nil {
									byokErr.Set(network.ErrorMessage(err))
									return
								}
								open.Set(false)
								a.invalidate("credentials")
								a.invalidate("models")
							})
						}()
					})
					if msg := byokErr.Get(); msg != "" {
						errorNote(msg)
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
						iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: byokBusy.Get(), OnClick: func() { open.Set(false) }})
						iui.ButtonPrimary(loc("save"), iui.ButtonOptions{Disabled: byokBusy.Get(), OnClick: func() {
							if byokBusy.Peek() {
								return
							}
							key := trimSpace(byokKey.Peek())
							if key == "" {
								byokErr.Set(loc("apiKeyRequired"))
								return
							}
							byokBusy.Set(true)
							byokErr.Set("")
							name := trimSpace(byokName.Peek())
							go func() {
								_, err := a.client.SetByokCredential(context.Background(), preset.ID, name, key)
								a.post(func() {
									byokBusy.Set(false)
									if err != nil {
										byokErr.Set(network.ErrorMessage(err))
										return
									}
									open.Set(false)
									a.invalidate("credentials")
									a.invalidate("models")
								})
							}()
						}})
					})
				})
			})
		})
	})

	// Provider editor sheet.
	providerOpen := ui.NewSignal(false)
	var editingProvider *network.AIProvider
	pType := ui.NewSignal("openai-compatible")
	pBase := ui.NewSignal("")
	pKey := ui.NewSignal("")
	pModels := ui.NewSignal("")
	pCtx := ui.NewSignal("")
	pMax := ui.NewSignal("")
	pVision := ui.NewSignal(false)
	pEnabled := ui.NewSignal(true)
	pErr := ui.NewSignal("")
	pBusy := ui.NewSignal(false)
	openProvider := func(existing *network.AIProvider) {
		editingProvider = existing
		if existing != nil {
			typ := existing.Type
			if typ != "openai" {
				typ = "openai-compatible"
			}
			pType.Set(typ)
			pBase.Set(existing.BaseURL)
			pKey.Set("")
			var names []string
			for _, m := range existing.Models {
				names = append(names, m.Name)
			}
			pModels.Set(strings.Join(names, "\n"))
			if existing.ContextWindow > 0 {
				pCtx.Set(itoa(existing.ContextWindow))
			} else {
				pCtx.Set("")
			}
			if existing.MaxCompletionTokens > 0 {
				pMax.Set(itoa(existing.MaxCompletionTokens))
			} else {
				pMax.Set("")
			}
			vision := false
			if existing.SupportsVision != nil {
				vision = *existing.SupportsVision
			}
			pVision.Set(vision)
			pEnabled.Set(existing.Enabled)
		} else {
			pType.Set("openai-compatible")
			pBase.Set("")
			pKey.Set("")
			pModels.Set("")
			pCtx.Set("")
			pMax.Set("")
			pVision.Set(false)
			pEnabled.Set(true)
		}
		pErr.Set("")
		providerOpen.Set(true)
	}

	a.openModal(providerOpen, func(open *ui.Signal[bool]) {
		existing := editingProvider
		title := loc("addProvider")
		if existing != nil {
			title = loc("editProvider")
		}
		footer := func() {
			ui.Dynamic(func() {
				if msg := pErr.Get(); msg != "" {
					errorNote(msg)
				}
			})
			ui.Dynamic(func() {
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: pBusy.Get(), OnClick: func() { open.Set(false) }})
					saveLabel := loc("save")
					if existing == nil {
						saveLabel = loc("addProvider")
					}
					iui.ButtonPrimary(saveLabel, iui.ButtonOptions{Disabled: pBusy.Get(), OnClick: func() {
						if pBusy.Peek() {
							return
						}
						base := trimSpace(pBase.Peek())
						if !validHTTPURL(base) {
							pErr.Set(loc("providerBaseUrlRequired"))
							return
						}
						var names []string
						for _, part := range strings.FieldsFunc(pModels.Peek(), func(r rune) bool { return r == '\n' || r == ',' }) {
							if n := trimSpace(part); n != "" {
								names = append(names, n)
							}
						}
						parseNonNeg := func(raw string) (int, bool, error) {
							raw = trimSpace(raw)
							if raw == "" {
								return 0, false, nil
							}
							for _, ch := range raw {
								if ch < '0' || ch > '9' {
									return 0, false, errInvalidNumber
								}
							}
							v, ok := atoiSafe(raw)
							if !ok {
								return 0, false, errInvalidNumber
							}
							return v, true, nil
						}
						window, hasWindow, err := parseNonNeg(pCtx.Peek())
						if err != nil {
							pErr.Set(loc("invalidNumber"))
							return
						}
						completion, hasCompletion, err := parseNonNeg(pMax.Peek())
						if err != nil {
							pErr.Set(loc("invalidNumber"))
							return
						}
						body := map[string]any{
							"type":            pType.Peek(),
							"base_url":        base,
							"supports_vision": pVision.Peek(),
							"enabled":         pEnabled.Peek(),
						}
						if len(names) > 0 {
							models := make([]map[string]any, 0, len(names))
							for _, n := range names {
								models = append(models, map[string]any{"name": n})
							}
							body["models"] = models
						}
						if hasWindow {
							body["context_window"] = window
						}
						if hasCompletion {
							body["max_completion_tokens"] = completion
						}
						if key := trimSpace(pKey.Peek()); key != "" {
							body["api_key"] = key
						}
						pBusy.Set(true)
						pErr.Set("")
						go func() {
							var err error
							if existing == nil {
								_, err = a.client.CreateProvider(context.Background(), body)
							} else {
								_, err = a.client.UpdateProvider(context.Background(), existing.ID, body)
							}
							a.post(func() {
								pBusy.Set(false)
								if err != nil {
									pErr.Set(network.ErrorMessage(err))
									return
								}
								open.Set(false)
								a.invalidate("providers")
								a.invalidate("models")
							})
						}()
					}})
				})
			})
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: title, HeightFactor: 0.88, Footer: footer}, func() {
			ui.Dynamic(func() {
				col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 10, 18), s.Gap(10)))
				col.Children(func() {
					iui.SelectNamed(pType, []string{"openai-compatible", "openai"}, func(v string) string { return v }, iui.SelectOptions{Label: loc("providerType")})
					iui.TextField(pBase, iui.FieldOptions{Label: loc("providerBaseUrl"), Placeholder: "https://api.example.com/v1"})
					keyPlaceholder := loc("optional")
					if existing != nil {
						keyPlaceholder = loc("leaveBlankToKeepKey")
					}
					iui.TextField(pKey, iui.FieldOptions{Label: loc("apiKey"), Placeholder: keyPlaceholder, Password: true})
					iui.TextArea(pModels, iui.FieldOptions{Label: loc("providerModels")})
					ui.Text(loc("providerModelsHint")).Style(smallStyle())
					iui.TextField(pCtx, iui.FieldOptions{Label: loc("providerContextWindow"), Placeholder: loc("optional")})
					iui.TextField(pMax, iui.FieldOptions{Label: loc("providerMaxTokens"), Placeholder: loc("optional")})
					toggleRow(loc("providerSupportsVision"), "", pVision, nil)
					toggleRow(loc("providerEnabled"), "", pEnabled, nil)
				})
			})
		})
	})

	discoverID := ui.NewSignal("")

	settingsColumn(c, func() {
		// BYOK.
		sectionHeader(loc("byokSection"))
		snyaCard(func() {
			ui.Text(loc("byokTitle")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
			ui.Text(loc("byokDescription")).Style(smallStyle())
			ui.Dynamic(func() {
				if msg := presets.Err.Get(); msg != "" {
					responseError(msg, func() {
						presets.reload()
						creds.reload()
						providers.reload()
					})
					return
				}
				if (presets.Busy.Get() && !presets.Loaded.Get()) || (creds.Busy.Get() && !creds.Loaded.Get()) {
					centeredSpinner("Loading")
					return
				}
				presetList := presets.Val.Get()
				credByProvider := map[string]network.ByokCredential{}
				for _, cr := range creds.Val.Get() {
					credByProvider[cr.Provider] = cr
				}
				var serverProviders []network.AIProvider
				for _, p := range providers.Val.Get() {
					if !p.IsUserOwned() {
						serverProviders = append(serverProviders, p)
					}
				}
				matched := map[string]bool{}
				type entry struct {
					preset network.ByokPreset
					server *network.AIProvider
				}
				var entries []entry
				for _, preset := range presetList {
					var match *network.AIProvider
					for i := range serverProviders {
						if providerMatchesPreset(serverProviders[i], preset) {
							sp := serverProviders[i]
							match = &sp
							matched[sp.ID] = true
							break
						}
					}
					entries = append(entries, entry{preset: preset, server: match})
				}
				active := func(e entry) bool {
					_, hasCred := credByProvider[e.preset.ID]
					return hasCred || e.server != nil
				}
				for i := 0; i < len(entries); i++ {
					for j := i + 1; j < len(entries); j++ {
						if !active(entries[i]) && active(entries[j]) {
							entries[i], entries[j] = entries[j], entries[i]
						}
					}
				}
				var extra []network.AIProvider
				for _, sp := range serverProviders {
					if !matched[sp.ID] {
						extra = append(extra, sp)
					}
				}
				if len(entries) == 0 && len(extra) == 0 {
					emptyNote(loc("nothingHere"))
					return
				}
				for _, e := range entries {
					ent := e
					credit, hasCred := credByProvider[ent.preset.ID]
					var credPtr *network.ByokCredential
					if hasCred {
						cp := credit
						credPtr = &cp
					}
					modelCount := len(ent.preset.Models)
					if ent.server != nil && len(ent.server.Models) > 0 {
						modelCount = len(ent.server.Models)
					}
					detail := ent.preset.ID + " · " + locf("byokModels", map[string]any{"count": modelCount})
					if hasCred {
						detail = credit.Name + " · " + credit.APIKeyPrefix
					}
					ui.Column().Style(s.Of(
						s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(14), s.Padding(10, 12), s.Gap(4),
					)).Children(func() {
						ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
							glyph := icons.MaterialKey
							accent := snyaOnVariant
							if hasCred || (ent.server != nil && ent.server.Enabled) {
								accent = snyaPrimary
							}
							if !hasCred && ent.server != nil {
								glyph = icons.MaterialCloudDone
							}
							iui.GlyphIcon(glyph).Element(18).Style(s.TextColor(accent))
							ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
								wrapRow(func() {
									ui.Text(providerPresetLabel(ent.preset)).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
									if ent.server != nil {
										badge := loc("providerServerOffered")
										if !ent.server.Enabled {
											badge = loc("providerDisabled")
										}
										iui.Chip(badge)
									}
								})
								ui.Text(detail).Style(smallStyle())
							})
							label := loc("connectKey")
							if hasCred {
								label = loc("replaceKey")
							}
							iui.ButtonQuiet(label, iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() { openByok(ent.preset, credPtr) }})
							if hasCred {
								iui.IconButton(loc("disconnect"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
									Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() {
										preset := ent.preset
										a.askConfirm(
											locf("disconnectKeyConfirmation", map[string]any{"provider": providerPresetLabel(preset)}),
											loc("disconnectKeyDescription"), loc("disconnect"), loc("cancel"), iui.ToneDanger,
											func() {
												go func() {
													err := a.client.DeleteByokCredential(context.Background(), preset.ID)
													a.post(func() {
														if err != nil {
															a.notify(iui.ToneDanger, network.ErrorMessage(err))
															return
														}
														a.invalidate("credentials")
														a.invalidate("models")
														a.notify(iui.ToneSuccess, loc("settingsSaved"))
													})
												}()
											}, nil)
									},
								})
							}
						})
					})
				}
				for _, sp := range extra {
					provider := sp
					ui.Row().Style(s.Of(
						s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(14), s.Padding(10, 12), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
					)).Children(func() {
						accent := snyaOnVariant
						if provider.Enabled {
							accent = snyaPrimary
						}
						iui.GlyphIcon(icons.MaterialCloudDone).Element(18).Style(s.TextColor(accent))
						ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(1)).Children(func() {
							wrapRow(func() {
								ui.Text(provider.ID).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
								badge := loc("providerServerOffered")
								if !provider.Enabled {
									badge = loc("providerDisabled")
								}
								iui.Chip(badge)
							})
							var parts []string
							if provider.Type != "" {
								parts = append(parts, provider.Type)
							}
							if len(provider.Models) > 0 {
								parts = append(parts, locf("byokModels", map[string]any{"count": len(provider.Models)}))
							}
							if len(parts) > 0 {
								ui.Text(strings.Join(parts, " · ")).Style(smallStyle())
							}
						})
					})
				}
			})
		})

		// Custom providers.
		ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween))).Children(func() {
			sectionHeader(loc("customProviders"))
			iui.Button(loc("addProvider"), iui.ButtonOptions{Kind: iui.KindPrimary, Size: iui.SizeSmall, OnClick: func() { openProvider(nil) }})
		})
		ui.Text(loc("customProvidersDescription")).Style(smallStyle())
		ui.Dynamic(func() {
			if msg := providers.Err.Get(); msg != "" {
				responseError(msg, func() { providers.reload() })
				return
			}
			if providers.Busy.Get() && !providers.Loaded.Get() {
				centeredSpinner("Loading")
				return
			}
			var custom []network.AIProvider
			for _, p := range providers.Val.Get() {
				if p.IsUserOwned() {
					custom = append(custom, p)
				}
			}
			if len(custom) == 0 {
				emptyNote(loc("noProviders"))
				return
			}
			for _, prov := range custom {
				p := prov
				snyaCard(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						accent := snyaOnVariant
						if p.Enabled {
							accent = snyaPrimary
						}
						iui.GlyphIcon(icons.MaterialHub).Element(20).Style(s.TextColor(accent))
						ui.Text(p.ID).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0), s.NoWrap(true), s.MaxLines(1)))
						iui.Chip(loc("providerYours"))
						discovering := discoverID.Get() == p.ID
						if discovering {
							spinner("Discovering")
						}
						iui.IconButton(loc("discoverProviderModels"), iui.GlyphIcon(icons.MaterialRefresh), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeXSmall, Disabled: discoverID.Get() != "",
							OnClick: func() {
								pid := p.ID
								discoverID.Set(pid)
								go func() {
									updated, err := a.client.DiscoverProviderModels(context.Background(), pid, false)
									a.post(func() {
										discoverID.Set("")
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										a.invalidate("providers")
										a.invalidate("models")
										a.notify(iui.ToneSuccess, locf("providerModelsDiscovered", map[string]any{"count": len(updated.Models)}))
									})
								}()
							},
						})
						iui.IconButton(loc("editProvider"), iui.GlyphIcon(icons.MaterialEdit), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() { openProvider(&p) },
						})
						iui.IconButton(loc("delete"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
							Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() {
								a.askConfirm(
									locf("providerDeleteConfirmation", map[string]any{"id": p.ID}),
									loc("providerDeleteDescription"), loc("delete"), loc("cancel"), iui.ToneDanger,
									func() {
										go func() {
											err := a.client.DeleteProvider(context.Background(), p.ID)
											a.post(func() {
												if err != nil {
													a.notify(iui.ToneDanger, network.ErrorMessage(err))
													return
												}
												a.invalidate("providers")
												a.invalidate("models")
												a.notify(iui.ToneSuccess, loc("settingsSaved"))
											})
										}()
									}, nil)
							},
						})
					})
					wrapRow(func() {
						if p.Type != "" {
							iui.Chip(loc("providerType") + " · " + p.Type)
						}
						if p.BaseURL != "" {
							iui.Chip(loc("providerBaseUrl") + " · " + p.BaseURL)
						}
						if p.HasAPIKey {
							iui.Chip(loc("providerKeyStored") + " · " + p.APIKeyPrefix)
						}
						if p.ContextWindow > 0 {
							iui.Chip(loc("providerContextWindow") + " · " + itoa(p.ContextWindow))
						}
						if p.MaxCompletionTokens > 0 {
							iui.Chip(loc("providerMaxTokens") + " · " + itoa(p.MaxCompletionTokens))
						}
						if !p.Enabled {
							iui.Chip(loc("providerStatus") + " · " + loc("providerDisabled"))
						}
					})
					if len(p.Models) > 0 {
						var names []string
						for _, m := range p.Models {
							names = append(names, m.Name)
						}
						ui.Text(loc("providerModels") + ": " + strings.Join(names, ", ")).Style(smallStyle())
					}
				})
			}
		})
	})
}

var errInvalidNumber = &invalidNumberError{}

type invalidNumberError struct{}

func (*invalidNumberError) Error() string { return "invalid number" }

func validHTTPURL(raw string) bool {
	l := strings.ToLower(raw)
	if !strings.HasPrefix(l, "http://") && !strings.HasPrefix(l, "https://") {
		return false
	}
	rest := raw[strings.Index(raw, "://")+3:]
	if i := strings.IndexAny(rest, "/?#"); i >= 0 {
		rest = rest[:i]
	}
	return rest != ""
}

func atoiSafe(raw string) (int, bool) {
	if raw == "" {
		return 0, false
	}
	n := 0
	for _, ch := range raw {
		if ch < '0' || ch > '9' {
			return 0, false
		}
		n = n*10 + int(ch-'0')
		if n > 1<<30 {
			return 0, false
		}
	}
	return n, true
}
