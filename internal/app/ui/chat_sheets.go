package ui

import (
	"context"
	"fmt"
	"strings"

	"snya/internal/app/store"
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// runSettingsSheet chooses the model and reasoning effort for the next run.
func (a *App) runSettingsSheet(c *ui.Context, open *ui.Signal[bool]) {
	prefs := a.prefs.Peek()
	selectedModel := ui.NewSignal(prefs.Model)
	selectedReasoning := ui.NewSignal(prefs.ReasoningToken)
	watchChange(selectedModel, func(now, prev string) {
		if now != prev {
			a.prefs.Update(func(p *store.Preferences) { p.Model = trimSpace(now) })
		}
	})
	watchChange(selectedReasoning, func(now, prev string) {
		if now != prev {
			a.prefs.Update(func(p *store.Preferences) { p.ReasoningToken = now })
		}
	})
	models := newAsync(nil, func(ctx context.Context) ([]network.ModelInfo, error) {
		return a.client.ListAllModels(ctx)
	})
	iui.SheetScaffold(open, iui.SheetScaffoldOptions{
		Title: loc("modelAndReasoning"), HeightFactor: 0.82,
		Footer: func() {
			ui.Dynamic(func() {
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonPrimary(loc("done"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
				})
			})
		},
	}, func() {
		ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(14))).Children(func() {
			ui.Text(loc("modelLabel")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
			ui.Text(loc("agentDefaultModelDescription")).Style(smallStyle())
			ui.Dynamic(func() {
				ids := []string{""}
				if msg := models.Err.Get(); msg != "" {
					errorNote(msg)
				} else if models.Busy.Get() && len(models.Val.Get()) == 0 {
					centeredSpinner("Loading models")
				} else {
					for _, m := range models.Val.Get() {
						if !containsString(ids, m.ID) {
							ids = append(ids, m.ID)
						}
					}
				}
				if !containsString(ids, selectedModel.Get()) {
					ids = append(ids, selectedModel.Get())
				}
				iui.SelectNamed(selectedModel, ids, func(id string) string {
					if id == "" {
						return loc("agentDefaultModel")
					}
					return id
				}, iui.SelectOptions{Label: loc("chooseModel")})
			})
			ui.Text(loc("reasoningLevel")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
			ui.Dynamic(func() {
				active := selectedReasoning.Get()
				for _, setting := range store.ReasoningSettings {
					set := setting
					row := ui.ButtonBase().Label(set.Label).Style(s.Of(
						s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
						s.Padding(8, 10), s.Radius(12),
					))
					if active == set.Token {
						row.Style(s.Background(snyaPrimaryCont))
					} else {
						row.Style(s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)))
					}
					row.OnClick(func() { selectedReasoning.Set(set.Token) })
					row.Children(func() {
						glyph := icons.MaterialRadioButtonUnchecked
						ink := snyaOnVariant
						if active == set.Token {
							glyph = icons.MaterialRadioButtonChecked
							ink = snyaPrimary
						}
						iui.GlyphIcon(glyph).Element(18).Style(s.TextColor(ink))
						ui.Text(set.Label).Style(s.Of(bodyStyle(), s.Dynamic(func() s.Attr {
							if active == set.Token {
								return s.Of(s.TextColor(snyaOnPrimaryCont))
							}
							return s.Of(s.TextColor(snyaOnSurface))
						})))
					})
				}
			})
		})
	})
}

// contextSheet shows the conversation's context budget, breakdown and the
// shake/compact actions.
func (a *App) contextSheet(c *ui.Context, open *ui.Signal[bool]) {
	convID := a.chat.state.Peek().ConversationID
	load := newAsync(nil, func(ctx context.Context) (network.ConversationContext, error) {
		if convID == "" {
			return network.ConversationContext{}, nil
		}
		return a.client.ConversationContext(ctx, convID)
	})
	instructions := ui.NewSignal("")
	busy := ui.NewSignal(false)
	iui.SheetScaffold(open, iui.SheetScaffoldOptions{
		Title: loc("contextDiagnostics"), HeightFactor: 0.88,
		Footer: func() {
			ui.Dynamic(func() {
				busyNow := busy.Get()
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Wrap(true), s.Gap(8))).Children(func() {
					iui.Button(loc("shakeNow"), iui.ButtonOptions{
						Disabled: busyNow,
						OnClick: func() {
							if busy.Peek() {
								return
							}
							busy.Set(true)
							a.chat.shakeConversation(func(res network.ShakeConversationResult) {
								busy.Set(false)
								load.reload()
								a.notify(iui.ToneSuccess, formatShakeSummary(res))
							}, func(err error) {
								busy.Set(false)
								a.notify(iui.ToneDanger, network.ErrorMessage(err))
							})
						},
					})
					iui.ButtonPrimary(loc("compactNow"), iui.ButtonOptions{
						Disabled: busyNow,
						OnClick: func() {
							if busy.Peek() {
								return
							}
							busy.Set(true)
							a.chat.compactConversation(instructions.Peek(), func(res network.CompactConversationResult) {
								busy.Set(false)
								load.reload()
								a.notify(iui.ToneSuccess, formatCompactSummary(res))
							}, func(err error) {
								busy.Set(false)
								a.notify(iui.ToneDanger, network.ErrorMessage(err))
							})
						},
					})
					iui.ButtonQuiet(loc("close"), iui.ButtonOptions{OnClick: func() { open.Set(false) }})
				})
			})
		},
	}, func() {
		ui.Dynamic(func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 18, 20, 18), s.Gap(12)))
			col.Children(func() {
				if msg := load.Err.Get(); msg != "" {
					errorNote(msg)
					iui.ButtonQuiet(loc("retry"), iui.ButtonOptions{OnClick: func() { load.reload() }})
					return
				}
				if load.Busy.Get() && !load.Loaded.Get() {
					centeredSpinner("Loading context")
					return
				}
				ctxData := load.Val.Get()
				if ctxData.ThreadID == "" {
					emptyNote(loc("slashNoActiveConversation"))
					return
				}
				ui.Text(loc("contextDiagnostics")).Style(s.Of(titleStyle(16)))
				kv(loc("modelLabel"), ctxData.Model)
				if ctxData.ContextWindowTokens > 0 {
					kv(loc("contextWindowLabel"), formatTokens(ctxData.ContextWindowTokens))
				}
				if ctxData.LastRunPromptTokens > 0 {
					kv(loc("contextLastRunLabel"), formatTokens(ctxData.LastRunPromptTokens))
				}
				if ctxData.EstimatedUsageRatio != nil {
					kv(loc("estimatedTokensLabel"), fmt.Sprintf("%.1f%%", *ctxData.EstimatedUsageRatio*100))
				}
				if ctxData.HistoryTokenBudget > 0 {
					kv(loc("contextAvailableLabel"), formatTokens(ctxData.HistoryTokenBudget))
				}
				b := ctxData.Breakdown
				ui.Text(loc("contextSliceSystem")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
				kv(loc("contextSliceSystem"), formatTokens(b.SystemPrompt))
				if b.Overlays > 0 {
					kv(loc("contextSliceTools"), formatTokens(b.Overlays))
				}
				kv(loc("contextSliceTools"), formatTokens(b.Tools))
				kv(loc("contextSliceSummary"), formatTokens(b.Summary))
				kv(loc("contextSliceHistory"), formatTokens(b.Messages))
				kv(loc("contextRoleUser"), formatTokens(b.UserMessages))
				kv(loc("contextRoleAssistant"), formatTokens(b.AssistantMessages))
				kv(loc("contextRoleToolCalls"), formatTokens(b.ToolCalls))
				kv(loc("contextRoleToolResults"), formatTokens(b.ToolResults))
				kv(loc("contextRoleReasoning"), formatTokens(b.Reasoning))
				kv(loc("contextRoleSystem"), formatTokens(b.SystemMessages))
				kv(loc("contextReserveShort"), formatTokens(b.Reserve))
				kv(loc("estimatedTokensLabel"), formatTokens(b.TotalEstimated))
				if len(b.Skills) > 0 {
					ui.Text(loc("contextSliceTools")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
					for _, sk := range b.Skills {
						label := sk.Name
						if sk.Source != "" {
							label += " · " + sk.Source
						}
						kv(label, formatTokens(sk.Tokens)+" · "+locf("toolAvailable", map[string]any{"count": sk.ToolCount}))
					}
				}
				if len(b.History.ToolResultsByName) > 0 {
					ui.Text(loc("contextTopToolResults")).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold), s.MarginTop(4)))
					for _, t := range b.History.ToolResultsByName {
						kv(t.ToolName, formatClickable(t.Tokens))
					}
				}
				if ctxData.Summary != "" {
					ui.Text(locf("summaryCheckpoint", map[string]any{"seq": ctxData.SummarySeq})).Style(s.Of(smallStyle(), s.FontWeight(s.Semibold)))
					ui.Text(ctxData.Summary).Style(s.Of(bodyStyle(), s.TextColor(snyaOnVariant), s.Background(snyaSurfaceLow), s.Radius(12), s.Padding(10)))
				}
				ui.Box().Style(s.Of(s.Height(1), s.Width(s.Fill), s.Background(snyaOutlineVariant.Alpha(0.5)), s.Margin(4, 0)))
				iui.TextField(instructions, iui.FieldOptions{Label: loc("slashCompactDesc"), Size: iui.FieldSmall})
			})
		})
	})
}

func kv(label, value string) {
	if strings.TrimSpace(value) == "" {
		return
	}
	ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8))).Children(func() {
		ui.Text(label).Style(s.Of(smallStyle(), s.Width(160), s.NoWrap(true)))
		ui.Text(value).Style(s.Of(bodyStyle(), s.Grow(1), s.MinWidth(0), s.NoWrap(true)))
	})
}

func formatClickable(tokens int) string {
	return formatTokens(tokens) + " tok"
}
