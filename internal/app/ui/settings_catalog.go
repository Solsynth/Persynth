package ui

import (
	"context"
	"fmt"
	"strings"
	"sync"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

var userAbilities = []string{"memory", "mood", "relationship", "humanizer", "web_search", "tasks", "compute", "notify", "knowledge"}
var adminManagedAbilities = map[string]bool{"solar_network": true, "auto_chat": true, "auto_post": true}
var configurableSkills = []string{"memory", "tasks", "web_search", "knowledge", "compute", "web_fetch", "solar_network", "image", "github", "auto_chat", "auto_post"}

func canonicalSkill(raw string) string {
	v := strings.ToLower(trimSpace(raw))
	switch v {
	case "social", "pulsar", "drive", "relationships", "workspaces", "user_chat", "notifications", "agenda", "ritual", "profile", "wallet", "mail", "boards":
		return "solar_network"
	}
	return v
}

func (a *App) catalogTab(c *ui.Context) {
	agents := newSharedAsync(c, a, []string{"agents"}, a.client.ListAgents)
	allModels := newSharedAsync(c, a, []string{"models"}, a.client.ListAllModels)
	kbs := newSharedAsync(c, a, []string{"knowledge_bases"}, a.client.ListKnowledgeBases)

	// Model catalog filters and pagination.
	modelSearch := ui.NewSignal("")
	modelType := ui.NewSignal("")
	items := ui.NewSignalFunc([]network.ModelInfo(nil), nil)
	total := ui.NewSignal(0)
	loading := ui.NewSignal(true)
	loadMoreBusy := ui.NewSignal(false)
	modelErr := ui.NewSignal("")
	reqSeq := 0
	loadPage := func(reset bool) {
		if !reset && loadMoreBusy.Peek() {
			return
		}
		reqSeq++
		seq := reqSeq
		if reset {
			loading.Set(true)
			modelErr.Set("")
		} else {
			loadMoreBusy.Set(true)
		}
		query := trimSpace(modelSearch.Peek())
		typ := modelType.Peek()
		offset := 0
		if !reset {
			offset = len(items.Peek())
		}
		go func() {
			page, err := a.client.ListModelsPage(context.Background(), query, "", typ, 50, offset)
			a.post(func() {
				if seq != reqSeq {
					return
				}
				loading.Set(false)
				loadMoreBusy.Set(false)
				if err != nil {
					modelErr.Set(network.ErrorMessage(err))
					return
				}
				modelErr.Set("")
				if reset {
					items.Set(page.Items)
				} else {
					items.Set(append(append([]network.ModelInfo(nil), items.Peek()...), page.Items...))
				}
				total.Set(page.Total)
			})
		}()
	}
	// The first load writes its loading state, so post it off the body.
	c.Post(func() { loadPage(true) })
	watchChange(modelSearch, func(now, prev string) {
		if now != prev {
			loadPage(true)
		}
	})
	watchChange(modelType, func(now, prev string) {
		if now != prev {
			loadPage(true)
		}
	})

	// Agent editor signals.
	editorOpen := ui.NewSignal(false)
	var editing *network.Agent
	edName := ui.NewSignal("")
	edDesc := ui.NewSignal("")
	edPrompt := ui.NewSignal("")
	edModel := ui.NewSignal("")
	edEnabled := ui.NewSignal(true)
	edAbilities := ui.NewSignalFunc([]string(nil), sameStrings)
	edDefaultSkills := ui.NewSignalFunc([]string(nil), sameStrings)
	edAlwaysSkills := ui.NewSignalFunc([]string(nil), sameStrings)
	edDefaultKBs := ui.NewSignalFunc([]string(nil), sameStrings)
	edAlwaysKBs := ui.NewSignalFunc([]string(nil), sameStrings)
	edError := ui.NewSignal("")
	edBusy := ui.NewSignal(false)

	openEditor := func(agent *network.Agent) {
		editing = agent
		edName.Set("")
		edDesc.Set("")
		edPrompt.Set("")
		edModel.Set("")
		edEnabled.Set(true)
		edAbilities.Set(nil)
		edDefaultSkills.Set(nil)
		edAlwaysSkills.Set(nil)
		edDefaultKBs.Set(nil)
		edAlwaysKBs.Set(nil)
		edError.Set("")
		if agent != nil {
			edName.Set(agent.Name)
			edDesc.Set(agent.Description)
			edPrompt.Set(agent.SystemPrompt)
			edModel.Set(agent.ResolvedDefaultModel())
			edEnabled.Set(agent.Enabled)
			var abil []string
			for _, ab := range agent.Abilities {
				if containsString(userAbilities, ab) {
					abil = append(abil, ab)
				}
			}
			edAbilities.Set(abil)
			var defS, alwS []string
			for _, sk := range agent.DefaultSkills {
				if c := canonicalSkill(sk); c != "" && !containsString(defS, c) {
					defS = append(defS, c)
				}
			}
			for _, sk := range agent.AlwaysSkills {
				if c := canonicalSkill(sk); c != "" && !containsString(alwS, c) {
					alwS = append(alwS, c)
				}
			}
			edDefaultSkills.Set(defS)
			edAlwaysSkills.Set(alwS)
			edDefaultKBs.Set(append([]string(nil), agent.DefaultKnowledgeBases...))
			edAlwaysKBs.Set(append([]string(nil), agent.AlwaysKnowledgeBases...))
		}
		editorOpen.Set(true)
	}

	// Memories sheet.
	memoriesOpen := ui.NewSignal(false)
	var memoriesAgentID, memoriesAgentName string
	openMemories := func(agent network.Agent) {
		memoriesAgentID = agent.ID
		memoriesAgentName = agent.Name
		memoriesOpen.Set(true)
	}

	a.openModal(editorOpen, func(open *ui.Signal[bool]) {
		title := loc("newAgent")
		if editing != nil {
			title = loc("editAgent")
		}
		footer := func() {
			ui.Dynamic(func() {
				if msg := edError.Get(); msg != "" {
					errorNote(msg)
				}
			})
			ui.Dynamic(func() {
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("cancel"), iui.ButtonOptions{Disabled: edBusy.Get(), OnClick: func() { open.Set(false) }})
					iui.ButtonPrimary(loc("save"), iui.ButtonOptions{Disabled: edBusy.Get(), OnClick: func() {
						if edBusy.Peek() {
							return
						}
						name := trimSpace(edName.Peek())
						if name == "" {
							edError.Set(loc("agentNameRequired"))
							return
						}
						edBusy.Set(true)
						edError.Set("")
						existing := editing
						desc := trimSpace(edDesc.Peek())
						prompt := trimSpace(edPrompt.Peek())
						model := trimSpace(edModel.Peek())
						enabled := edEnabled.Peek()
						var abilities []string
						if existing != nil {
							for _, ab := range existing.Abilities {
								if !containsString(userAbilities, ab) && !adminManagedAbilities[ab] {
									abilities = append(abilities, ab)
								}
							}
						}
						for _, ab := range userAbilities {
							if containsString(edAbilities.Peek(), ab) {
								abilities = append(abilities, ab)
							}
						}
						defSkills := orderedSkills(edDefaultSkills.Peek(), existing)
						alwaysSkills := orderedSkillsAlways(edAlwaysSkills.Peek(), existing)
						kbNames := map[string]string{}
						for _, kb := range kbs.Val.Peek() {
							kbNames[kb.ID] = kb.Name
						}
						for _, id := range append(append([]string{}, edDefaultKBs.Peek()...), edAlwaysKBs.Peek()...) {
							if _, ok := kbNames[id]; !ok {
								kbNames[id] = id
							}
						}
						defKBs := orderedKBs(edDefaultKBs.Peek(), kbNames)
						alwaysKBs := orderedKBs(edAlwaysKBs.Peek(), kbNames)
						go func() {
							var err error
							if existing == nil {
								var dm *string
								if model != "" {
									dm = &model
								}
								_, err = a.client.CreateAgent(context.Background(), network.AgentInput{
									Name: name, Description: desc, SystemPrompt: prompt, DefaultModel: dm,
									Abilities: abilities, DefaultSkills: defSkills, AlwaysSkills: alwaysSkills,
									DefaultKnowledgeBases: defKBs, AlwaysKnowledgeBases: alwaysKBs, Enabled: enabled,
								})
							} else {
								_, err = a.client.UpdateAgent(context.Background(), existing.ID, map[string]any{
									"name": name, "description": desc, "system_prompt": prompt,
									"default_model": nullableString(model), "abilities": abilities,
									"default_skills": defSkills, "always_skills": alwaysSkills,
									"default_knowledge_bases": defKBs, "always_knowledge_bases": alwaysKBs,
									"enabled": enabled,
								})
							}
							a.post(func() {
								edBusy.Set(false)
								if err != nil {
									edError.Set(network.ErrorMessage(err))
									return
								}
								open.Set(false)
								a.invalidate("agents")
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
					iui.TextField(edName, iui.FieldOptions{Label: loc("name")})
					iui.TextArea(edDesc, iui.FieldOptions{Label: loc("description")})
					iui.TextArea(edPrompt, iui.FieldOptions{Label: loc("systemPrompt")})
					modelIDs := []string{""}
					for _, m := range allModels.Val.Get() {
						if !containsString(modelIDs, m.ID) {
							modelIDs = append(modelIDs, m.ID)
						}
					}
					if cur := edModel.Peek(); cur != "" && !containsString(modelIDs, cur) {
						modelIDs = append(modelIDs, cur)
					}
					iui.SelectNamed(edModel, modelIDs, func(id string) string {
						if id == "" {
							return loc("agentDefaultModel")
						}
						return id
					}, iui.SelectOptions{Label: loc("defaultModel")})
					toggleRow(loc("enabled"), "", edEnabled, nil)
					ui.Text(loc("abilities")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
					wrapRow(func() {
						for _, ab := range userAbilities {
							ability := ab
							sel := edAbilities
							filterChip(ability, func() bool { return containsString(sel.Get(), ability) }, func() {
								toggleSliceSignal(sel, ability)
							})
						}
					})
					ui.Text(loc("agentActivationHint")).Style(smallStyle())
					a.activationSection(loc("defaultSkills"), configurableSkills, edDefaultSkills, edAlwaysSkills)
					a.activationSection(loc("alwaysSkills"), configurableSkills, edAlwaysSkills, edDefaultSkills)
					var kbLabels []string
					kbNames := map[string]string{}
					for _, kb := range kbs.Val.Get() {
						name := trimSpace(kb.Name)
						if name == "" {
							name = kb.ID
						}
						kbLabels = append(kbLabels, kb.ID)
						kbNames[kb.ID] = name
					}
					for _, id := range append(append([]string{}, edDefaultKBs.Peek()...), edAlwaysKBs.Peek()...) {
						if !containsString(kbLabels, id) {
							kbLabels = append(kbLabels, id)
							kbNames[id] = id
						}
					}
					if len(kbLabels) == 0 {
						ui.Text(loc("agentNoKnowledgeBases")).Style(smallStyle())
					} else {
						a.activationSectionNamed(loc("defaultKnowledgeBases"), kbLabels, kbNames, edDefaultKBs, edAlwaysKBs)
						a.activationSectionNamed(loc("alwaysKnowledgeBases"), kbLabels, kbNames, edAlwaysKBs, edDefaultKBs)
					}
				})
			})
		})
	})

	a.openModal(memoriesOpen, func(open *ui.Signal[bool]) {
		agentID := memoriesAgentID
		agentName := memoriesAgentName
		memQuery := ui.NewSignal("")
		var memMu sync.Mutex
		memText := ""
		memories := newSharedAsync(nil, a, []string{"memories"}, func(ctx context.Context) ([]network.AgentMemory, error) {
			memMu.Lock()
			q := memText
			memMu.Unlock()
			return a.client.ListAgentMemories(ctx, agentID, q, 50)
		})
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{
			Title: locf("memoriesOf", map[string]any{"name": agentName}), HeightFactor: 0.75,
		}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Padding(12, 18, 16, 18), s.Gap(10)))
			col.Children(func() {
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
					ui.Box().Style(s.Of(s.Grow(1), s.MinWidth(0))).Children(func() {
						search := iui.SearchField(memQuery, iui.SearchOptions{Placeholder: loc("memorySearch"), Label: loc("memorySearch")})
						_ = search
					})
					iui.ButtonPrimary(loc("memoryAdd"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
						a.askQuestions(loc("memoryAdd"), []network.AskUserQuestion{
							{ID: "category", Question: loc("memoryCategory"), AllowFreeText: true},
							{ID: "key", Question: loc("memoryKey"), AllowFreeText: true},
							{ID: "content", Question: loc("memoryContent"), AllowFreeText: true},
						}, func(answers []network.AskUserAnswer) error {
							if len(answers) < 3 {
								return fmt.Errorf("memory values required")
							}
							category, key, content := trimSpace(answers[0].Text), trimSpace(answers[1].Text), trimSpace(answers[2].Text)
							if category == "" || key == "" || content == "" {
								return fmt.Errorf("memory values required")
							}
							if _, err := a.client.SaveAgentMemory(context.Background(), agentID, category, key, content); err != nil {
								return err
							}
							a.post(func() { a.invalidate("memories") })
							return nil
						})
					}})
				})
				watchChange(memQuery, func(now, prev string) {
					memMu.Lock()
					memText = now
					memMu.Unlock()
					memories.reload()
				})
				ui.Text(loc("memoriesDescription")).Style(smallStyle())
				ui.Dynamic(func() {
					if msg := memories.Err.Get(); msg != "" {
						errorNote(msg)
						iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { memories.reload() }})
						return
					}
					if memories.Busy.Get() && !memories.Loaded.Get() {
						centeredSpinner("Loading")
						return
					}
					list := memories.Val.Get()
					if len(list) == 0 {
						emptyNote(loc("memoryNone"))
						return
					}
					scroll := ui.ScrollView()
					scroll.Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0)))
					scroll.Children(func() {
						lcol := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(6)))
						lcol.Children(func() {
							for _, mem := range list {
								m := mem
								ui.Column().Style(s.Of(
									s.Width(s.Fill), s.Background(snyaSurfaceLow), s.Radius(14), s.Padding(10, 12), s.Gap(4),
								)).Children(func() {
									ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6))).Children(func() {
										ui.Text(m.Content).Style(s.Of(bodyStyle(), s.Grow(1), s.MinWidth(0)))
										iui.IconButton(loc("delete"), iui.GlyphIcon(icons.MaterialDeleteOutline), iui.ButtonOptions{
											Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() {
												a.askConfirm(loc("memoryDeleteConfirmation"), loc("memoryDeleteDescription"), loc("delete"), loc("cancel"), iui.ToneDanger, func() {
													go func() {
														err := a.client.DeleteAgentMemory(context.Background(), agentID, m.ID)
														a.post(func() {
															if err != nil {
																a.notify(iui.ToneDanger, network.ErrorMessage(err))
																return
															}
															a.invalidate("memories")
														})
													}()
												}, nil)
											},
										})
									})
									wrapRow(func() {
										if m.Category != "" {
											iui.Chip(m.Category)
										}
										if m.Key != "" {
											iui.Chip(m.Key)
										}
										if m.Pinned {
											iui.Chip(loc("memoryPinned"))
										}
									})
								})
							}
						})
					})
				})
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.SpaceBetween), s.Align(s.Center))).Children(func() {
					iui.ButtonQuiet(loc("memoryResetAll"), iui.ButtonOptions{OnClick: func() {
						a.askConfirm(
							locf("memoryResetConfirmation", map[string]any{"name": agentName}),
							loc("memoryResetDescription"), loc("memoryResetAll"), loc("cancel"), iui.ToneDanger,
							func() {
								go func() {
									err := a.client.ResetAgentMemories(context.Background(), agentID)
									a.post(func() {
										if err != nil {
											a.notify(iui.ToneDanger, network.ErrorMessage(err))
											return
										}
										a.invalidate("memories")
										a.notify(iui.ToneSuccess, loc("settingsSaved"))
									})
								}()
							}, nil)
					}})
					iui.ButtonQuiet(loc("close"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
				})
			})
		})
	})

	settingsColumn(c, func() {
		// Agents.
		ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Justify(s.SpaceBetween))).Children(func() {
			sectionHeader(loc("agents"))
			iui.Button(loc("newAgent"), iui.ButtonOptions{Kind: iui.KindPrimary, Size: iui.SizeSmall, OnClick: func() { openEditor(nil) }})
		})
		ui.Dynamic(func() {
			if msg := agents.Err.Get(); msg != "" {
				responseError(msg, func() { agents.reload() })
				return
			}
			if agents.Busy.Get() && !agents.Loaded.Get() {
				centeredSpinner("Loading agents")
				return
			}
			list := agents.Val.Get()
			if len(list) == 0 {
				emptyNote(loc("nothingHere"))
				return
			}
			for _, agent := range list {
				ag := agent
				snyaCard(func() {
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
						glyph := icons.MaterialCancel
						if ag.Enabled {
							glyph = icons.MaterialCheckCircle
						}
						iui.GlyphIcon(glyph).Element(18).Style(s.Of(s.Dynamic(func() s.Attr {
							if ag.Enabled {
								return s.Of(s.TextColor(snyaPrimary))
							}
							return s.Of(s.TextColor(snyaOnVariant))
						})))
						ui.Text(ag.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.Grow(1), s.MinWidth(0), s.NoWrap(true), s.MaxLines(1)))
						label := loc("disabled")
						if ag.Enabled {
							label = loc("enabled")
						}
						iui.Chip(label)
					})
					var subtitleParts []string
					if m := ag.ResolvedDefaultModel(); m != "" {
						subtitleParts = append(subtitleParts, m)
					}
					if trimSpace(ag.Description) != "" {
						subtitleParts = append(subtitleParts, trimSpace(ag.Description))
					}
					if len(subtitleParts) > 0 {
						ui.Text(strings.Join(subtitleParts, " · ")).Style(smallStyle())
					}
					if len(ag.Abilities) > 0 {
						wrapRow(func() {
							for _, ab := range ag.Abilities {
								iui.Chip(ab)
							}
						})
					}
					ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Wrap(true), s.Gap(6))).Children(func() {
						iui.ButtonQuiet(loc("memories"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() { openMemories(ag) }})
						if ag.IsUserOwned() {
							iui.ButtonQuiet(loc("editAgent"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() { openEditor(&ag) }})
							iui.ButtonQuiet(loc("delete"), iui.ButtonOptions{Size: iui.SizeSmall, OnClick: func() {
								a.askConfirm(
									locf("deleteAgentConfirmation", map[string]any{"name": ag.Name}),
									loc("deleteAgentDescription"), loc("delete"), loc("cancel"), iui.ToneDanger,
									func() {
										go func() {
											err := a.client.DeleteAgent(context.Background(), ag.ID)
											a.post(func() {
												if err != nil {
													a.notify(iui.ToneDanger, network.ErrorMessage(err))
													return
												}
												a.invalidate("agents")
											})
										}()
									}, nil)
							}})
						}
					})
				})
			}
		})

		// Models.
		sectionHeader(loc("models"))
		iui.TextField(modelSearch, iui.FieldOptions{Placeholder: loc("searchModelsHint"), Label: loc("searchModelsHint"), Size: iui.FieldSmall})
		wrapRow(func() {
			for _, opt := range []struct{ key, label string }{
				{"", "modelFilterAll"}, {"chat", "modelFilterChat"}, {"embedding", "modelFilterEmbedding"}, {"image", "modelFilterImage"},
			} {
				o := opt
				filterChip(loc(o.label), func() bool { return modelType.Get() == o.key }, func() { modelType.Set(o.key) })
			}
			ui.Dynamic(func() {
				if loading.Get() || modelErr.Get() != "" {
					return
				}
				ui.Text(locf("modelsCount", map[string]any{"shown": len(items.Get()), "total": total.Get()})).Style(smallStyle())
			})
		})
		ui.Dynamic(func() {
			if loading.Get() {
				centeredSpinner("Loading models")
				return
			}
			if msg := modelErr.Get(); msg != "" && len(items.Get()) == 0 {
				responseError(msg, func() { loadPage(true) })
				return
			}
			list := items.Get()
			if len(list) == 0 {
				emptyNote(loc("nothingHere"))
				return
			}
			for _, m := range list {
				model := m
				snyaCard(func() {
					ui.Text(model.Name).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
					parts := []string{model.Provider}
					if model.Type != "" {
						parts = append(parts, model.Type)
					}
					if model.ContextWindow != nil {
						parts = append(parts, formatContextWindow(*model.ContextWindow))
					}
					ui.Text(strings.Join(parts, " · ")).Style(smallStyle())
					wrapRow(func() {
						if len(model.Modalities) > 0 {
							iui.Chip(strings.Join(model.Modalities, ", "))
						}
						if model.MaxCompletionTokens != nil {
							iui.Chip("Max " + itoa(*model.MaxCompletionTokens))
						}
						if model.Pricing != nil {
							iui.Chip(fmt.Sprintf("%s / %s (%s)", orQuestion(model.Pricing.Input), orQuestion(model.Pricing.Output), localizeCurrency(model.Pricing.Currency)))
						}
					})
				})
			}
			if len(list) < total.Get() {
				ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center))).Children(func() {
					iui.Button(loc("loadMore"), iui.ButtonOptions{
						Kind: iui.KindNeutral, Disabled: loadMoreBusy.Get(), OnClick: func() { loadPage(false) },
					})
				})
			}
		})
	})
}

func orQuestion(s string) string {
	if s == "" {
		return "?"
	}
	return s
}

func formatContextWindow(tokens int) string {
	if tokens >= 1000000 {
		v := float64(tokens) / 1000000
		if v == float64(int(v)) {
			return itoa(int(v)) + "M ctx"
		}
		return trimFloat1(v) + "M ctx"
	}
	if tokens >= 1000 {
		v := float64(tokens) / 1000
		if v == float64(int(v)) {
			return itoa(int(v)) + "K ctx"
		}
		return fmt.Sprintf("%.0fK ctx", v)
	}
	return itoa(tokens) + " ctx"
}

func toggleSliceSignal(sig *ui.Signal[[]string], value string) {
	cur := sig.Peek()
	if containsString(cur, value) {
		sig.Set(removeString(cur, value))
		return
	}
	sig.Set(append(append([]string{}, cur...), value))
}

func nullableString(s string) any {
	if s == "" {
		return nil
	}
	return s
}

func orderedSkills(selected []string, existing *network.Agent) []string {
	var out []string
	if existing != nil {
		for _, raw := range existing.DefaultSkills {
			canon := canonicalSkill(raw)
			if containsString(selected, canon) && !containsString(out, canon) {
				out = append(out, canon)
			}
		}
	}
	for _, raw := range configurableSkills {
		if containsString(selected, raw) && !containsString(out, raw) {
			out = append(out, raw)
		}
	}
	return out
}

func orderedSkillsAlways(selected []string, existing *network.Agent) []string {
	var out []string
	if existing != nil {
		for _, raw := range existing.AlwaysSkills {
			canon := canonicalSkill(raw)
			if containsString(selected, canon) && !containsString(out, canon) {
				out = append(out, canon)
			}
		}
	}
	for _, raw := range configurableSkills {
		if containsString(selected, raw) && !containsString(out, raw) {
			out = append(out, raw)
		}
	}
	return out
}

func orderedKBs(selected []string, labels map[string]string) []string {
	var out []string
	for id := range labels {
		if containsString(selected, id) {
			out = append(out, id)
		}
	}
	// Keep stable ordering by sorting.
	for i := 0; i < len(out); i++ {
		for j := i + 1; j < len(out); j++ {
			if out[j] < out[i] {
				out[i], out[j] = out[j], out[i]
			}
		}
	}
	return out
}

func (a *App) activationSection(title string, options []string, selected, other *ui.Signal[[]string]) {
	names := map[string]string{}
	for _, o := range options {
		names[o] = o
	}
	a.activationSectionNamed(title, options, names, selected, other)
}

func (a *App) activationSectionNamed(title string, options []string, names map[string]string, selected, other *ui.Signal[[]string]) {
	ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
	wrapRow(func() {
		for _, id := range options {
			opt := id
			label := names[opt]
			if label == "" {
				label = opt
			}
			filterChip(label, func() bool { return containsString(selected.Get(), opt) }, func() {
				cur := selected.Peek()
				if containsString(cur, opt) {
					selected.Set(removeString(cur, opt))
					return
				}
				selected.Set(append(append([]string{}, cur...), opt))
				if other != nil && containsString(other.Peek(), opt) {
					other.Set(removeString(other.Peek(), opt))
				}
			})
		}
	})
}
