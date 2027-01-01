package ui

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode/utf8"

	"snya/internal/app/store"
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf"
	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

const pasteTextAttachmentChars = 1000

var reasoningPillLevels = []string{"low", "medium", "high"}

var slashCommands = []struct {
	name    string
	descKey string
}{
	{"/context", "slashContextDesc"},
	{"/compact", "slashCompactDesc"},
	{"/shake", "slashShakeDesc"},
	{"/fork", "slashForkDesc"},
}

func (u *conversationUI) composerView() {
	root := ui.Column().Style(s.Of(s.Width(s.Fill), s.NoShrink(true), s.Align(s.Center)))
	root.Children(func() {
		col := ui.Column().Style(s.Of(s.Width(s.Fill), s.MaxWidth(760), s.Padding(6, 16, 14, 16), s.Gap(6)))
		col.Children(func() {
			// Pending attachments and slash hints are rebuilt together; the
			// input well stays put so typing never loses its caret.
			ui.Dynamic(func() {
				state := u.chat.state.Get()
				text := u.composer.Get()
				if len(state.Pending) > 0 {
					u.pendingStrip(state.Pending)
				}
				if len(state.Pending) == 0 && strings.HasPrefix(trimSpace(text), "/") {
					u.slashSuggestions(trimSpace(text))
				}
			})
			ui.Dynamic(func() {
				state := u.chat.state.Get()
				u.instrumentStrip(state)
			})
			u.inputWell()
		})
	})
}

func (u *conversationUI) pendingStrip(pending []*chatAttachment) {
	wrap := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Wrap(true), s.Gap(8), s.Padding(2, 0)))
	wrap.Children(func() {
		for i, att := range pending {
			index := i
			a := att
			if a.IsText {
				chip := ui.ButtonBase().Label(a.Name).Style(s.Of(
					s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6),
					s.Background(snyaSurfaceHigh), s.Radius(12), s.Padding(6, 10),
					s.Hover(s.Background(snyaSurfaceHighest)),
				))
				chip.OnClick(func() {
					u.textEditIdx.Set(index)
					u.textEditBody.Set(a.Text)
					u.textEdit.Set(true)
				})
				chip.Children(func() {
					iui.GlyphIcon(icons.MaterialDescription).Element(16).Style(s.TextColor(snyaOnVariant))
					ui.Column().Style(s.Of(s.Gap(1))).Children(func() {
						ui.Text(a.Name).Style(s.Of(smallStyle(), s.TextColor(snyaOnSurface), s.FontWeight(s.Medium), s.MaxLines(1), s.NoWrap(true)))
						ui.Text(locf("charactersCount", map[string]any{"count": a.CharacterCount()})).Style(s.Of(smallStyle(), s.FontSize(10)))
					})
				})
				removeBtn := iui.IconButton(loc("remove"), iui.GlyphIcon(icons.MaterialClose), iui.ButtonOptions{
					Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() { u.chat.removePendingAttachment(index) },
				})
				_ = removeBtn
				continue
			}
			// Image attachment tile.
			tile := ui.Box().Style(s.Of(s.Width(64), s.Height(64), s.Radius(14), s.Overflow(s.Clip), s.Background(snyaSurfaceHighest)))
			tile.Children(func() {
				if a.LocalPath != "" {
					if bm := u.localBitmap(a.LocalPath); bm != nil {
						ui.Image(bm).Fit(ui.Cover).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
					} else if a.FileID != "" {
						driveImageElement(a.FileID, ui.Cover, 256).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
					}
				} else if a.FileID != "" {
					driveImageElement(a.FileID, ui.Cover, 256).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
				}
				if a.IsUploading() {
					label := loc("uploadingAttachment") + "…"
					if a.HasProgress {
						label = itoa(int(a.Progress*100)) + "%"
					}
					ui.Text(label).Style(s.Of(
						s.Position(s.Absolute), s.Left(0), s.Right(0), s.Bottom(0),
						s.Background(s.RGBA(0, 0, 0, 0.55)), s.TextColor(s.Hex("#FFFFFF")),
						s.Font(snyaMono), s.FontSize(10), s.TextAlign(s.Center), s.Padding(2, 0),
					))
				}
				if a.HasFailed() {
					ui.Box().Style(s.Of(
						s.Position(s.Absolute), s.Left(0), s.Right(0), s.Bottom(0),
						s.Background(snyaErrorCont.Alpha(0.92)), s.Padding(2),
					)).Children(func() {
						ui.Text(loc("retry")).Style(s.Of(s.Font(snyaSans), s.FontSize(10), s.TextColor(snyaOnErrorCont), s.TextAlign(s.Center)))
					})
				}
			})
			tile.OnClick(func() {
				if a.HasFailed() {
					u.chat.retryAttachment(index)
				}
			})
			remove := iui.IconButton(loc("remove"), iui.GlyphIcon(icons.MaterialClose), iui.ButtonOptions{
				Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() { u.chat.removePendingAttachment(index) },
			})
			_ = remove
		}
	})
}

func (u *conversationUI) slashSuggestions(text string) {
	query := strings.ToLower(text)
	wrap := ui.Column().Style(s.Of(
		s.Width(s.Fill), s.Background(snyaSurfaceMid), s.Radius(16), s.Padding(6), s.Gap(2),
	))
	wrap.Children(func() {
		for _, cmd := range slashCommands {
			c := cmd
			if !strings.HasPrefix(c.name, query) && !strings.HasPrefix(query, c.name) {
				continue
			}
			row := ui.ButtonBase().Label(c.name).Style(s.Of(
				s.Width(s.Fill), s.Padding(6, 10), s.Radius(12),
				s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
				s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
			))
			row.OnClick(func() {
				u.composer.Set(c.name + " ")
				if c.name == "/context" {
					u.composer.Set("")
					u.runSlash("/context")
				}
			})
			row.Children(func() {
				ui.Text(c.name).Style(s.Of(monoStyle(12), s.TextColor(snyaOnSurface), s.FontWeight(s.Semibold)))
				ui.Text(loc(c.descKey)).Style(s.Of(smallStyle(), s.Grow(1), s.MinWidth(0), s.MaxLines(1), s.NoWrap(true)))
			})
		}
	})
}

func (u *conversationUI) instrumentStrip(state *chatState) {
	prefs := u.app.prefs.Signal().Get()
	strip := ui.Row().Style(s.Of(
		s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Wrap(true), s.Gap(6),
		s.Padding(4, 2, 4, 2),
	))
	strip.Children(func() {
		// Reasoning effort pills: low, medium, high; tapping the lit level
		// returns to the model default.
		reasoning := store.ReasoningFromToken(prefs.ReasoningToken)
		for _, lvl := range reasoningPillLevels {
			level := lvl
			label := store.ReasoningFromToken(level).Label
			filterChip(label, func() bool { return reasoning.Token == level }, func() {
				next := level
				if reasoning.Token == level {
					next = "default"
				}
				u.app.prefs.Update(func(p *store.Preferences) { p.ReasoningToken = next })
			})
		}
		// Model pill.
		modelLabel := trimSpace(prefs.Model)
		if modelLabel == "" {
			modelLabel = loc("modelLabel")
		}
		modelChip := filterChip(modelLabel, func() bool { return trimSpace(prefs.Model) != "" }, func() {
			u.app.runSetOpen.Set(true)
		})
		_ = modelChip
		// Context readout.
		if state.Usage != nil && state.Usage.TotalTokens > 0 {
			u.contextStatus(*state.Usage)
		}
		// Waiting / failed uploads copy.
		if state.AttachmentsUploading() {
			ui.Text(locf("waitingForAttachments", map[string]any{"count": state.UploadingCount()})).Style(smallStyle())
		} else if state.AttachmentsFailed() {
			ui.Text(loc("attachmentFailedToUpload")).Style(s.Of(smallStyle(), s.TextColor(snyaError)))
		}
	})
}

func (u *conversationUI) contextStatus(usage network.ConversationUsage) {
	row := ui.ButtonBase().Label(loc("contextDiagnostics")).Style(s.Of(
		s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6), s.Width(s.Fit),
		s.Padding(4, 8), s.Radius(12), s.Background(s.Transparent),
		s.Hover(s.Background(snyaSurfaceHigh)),
	))
	row.OnClick(func() { u.app.ctxOpen.Set(true) })
	row.Children(func() {
		if usage.ContextWindowTokens != nil && *usage.ContextWindowTokens > 0 && usage.PeakContextUsedTokens != nil {
			ratio := float64(*usage.PeakContextUsedTokens) / float64(*usage.ContextWindowTokens)
			if ratio > 1 {
				ratio = 1
			}
			r := ratio
			iui.ProgressRing(iui.ProgressRingOptions{
				Size: 16, Stroke: 2, Color: snyaPrimary, Track: snyaSurfaceHigh,
				Value: func() float32 { return float32(r) },
				Label: loc("contextWindowLabel"),
			})
		}
		label := locf("tokensSpentTotal", map[string]any{"count": formatTokens(usage.TotalTokens)})
		ui.Text(label).Style(s.Of(monoStyle(10.5), s.TextColor(snyaOnVariant), s.NoWrap(true)))
	})
}

func (u *conversationUI) inputWell() {
	pill := iui.PillSurface(iui.PillSurfaceOptions{
		Radius:   28,
		PaddingY: 6,
		PaddingX: 8,
	}, func() {
		card := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(6)))
		card.Children(func() {
			row := ui.Row().Style(s.Of(
				s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(4),
			))
			row.Children(func() {
				attach := ui.ButtonBase().Label(loc("attach")).Tooltip(loc("attach")).Style(s.Of(
					s.Width(38), s.Height(38), s.Radius(iui.RadiusCapsule), s.NoShrink(true),
					s.Align(s.Center), s.Justify(s.Center),
					s.Background(s.Transparent), s.TextColor(iui.Dim),
					s.Hover(s.Background(iui.PillBg), s.TextColor(iui.BaseContent)),
					iui.ButtonMotion,
				))
				attach.OnClick(func() { u.attachSheet.Set(true) })
				attach.Children(func() {
					iui.GlyphIcon(icons.MaterialAttachFile).Element(20).Style(s.Of(s.Width(20), s.Height(20)))
				})

				area := ui.TextAreaBase(u.composer)
				area.CaretGlide(iui.CaretGlideDuration)
				area.Label(loc("messageCompanion"))
				area.Placeholder(loc("messageCompanion"))
				area.Lines(1, 8)
				area.FocusRing(false)
				area.Style(s.Of(
					s.Grow(1), s.MinWidth(0), s.MinHeight(38),
					s.Padding(8, 6),
					s.Background(s.Transparent), s.BorderWidth(0),
					s.Font(iui.FontSans), s.FontSize(14), s.LineHeight(1.45),
					s.TextColor(iui.BaseContent), s.CaretColor(iui.Primary), s.CaretWidth(iui.CaretWidth),
					s.SelectionColor(iui.Primary.Alpha(0.24)),
					s.PlaceholderColor(iui.Dim.Alpha(0.8)),
				))
				area.OnPaste(func(text string) bool {
					if utf8.RuneCountInString(text) >= pasteTextAttachmentChars {
						u.chat.attachText(text, "")
						return true
					}
					return false
				})
				area.OnTextKey(func(k ui.TextKey) bool {
					if k.Key == ui.KeyEnter && k.Mods&ui.Shift == 0 {
						u.handleSend()
						return true
					}
					return false
				})
				ui.Dynamic(func() {
					state := u.chat.state.Get()
					text := u.composer.Get()
					if state.Busy {
						stop := ui.ButtonBase().Label(loc("stop")).Tooltip(loc("stop")).Style(s.Of(
							s.Width(38), s.Height(38), s.Radius(iui.RadiusCapsule), s.NoShrink(true),
							s.Align(s.Center), s.Justify(s.Center),
							s.Background(snyaError), s.TextColor(snyaOnError),
							s.Hover(s.Background(snyaError.Alpha(0.86)), s.TextColor(snyaOnError)),
							iui.ButtonMotion,
						))
						stop.OnClick(u.chat.stop)
						stop.Children(func() {
							iui.GlyphIcon(icons.MaterialStop).Element(19).Style(s.Of(s.Width(19), s.Height(19)))
						})
						return
					}
					canSend := trimSpace(text) != "" || len(state.Pending) > 0
					if state.AttachmentsUploading() || state.AttachmentsFailed() {
						canSend = false
					}
					send := ui.ButtonBase().Label(loc("send")).Tooltip(loc("send")).Style(s.Of(
						s.Width(38), s.Height(38), s.Radius(iui.RadiusCapsule), s.NoShrink(true),
						s.Align(s.Center), s.Justify(s.Center),
						s.Background(s.Transparent), s.TextColor(iui.Dim),
						s.When(canSend, s.Background(iui.Primary), s.TextColor(iui.PrimaryContent)),
						s.Hover(s.Background(iui.PillBg)),
						iui.ButtonMotion,
					))
					send.OnClick(u.handleSend)
					send.Children(func() {
						iui.GlyphIcon(icons.MaterialSend).Element(19).Style(s.Of(s.Width(19), s.Height(19)))
					})
				})
			})
		})
	})
	pill.Style(s.Of(s.Width(s.Fill)))
}

func (u *conversationUI) handleSend() {
	state := u.chat.state.Peek()
	if state.Busy {
		return
	}
	if state.AttachmentsUploading() || state.AttachmentsFailed() {
		return
	}
	raw := u.composer.Peek()
	text := trimSpace(raw)
	if len(state.Pending) == 0 && strings.HasPrefix(text, "/") {
		if u.runSlash(text) {
			u.composer.Set("")
			return
		}
	}
	if text == "" && len(state.Pending) == 0 {
		return
	}
	u.composer.Set("")
	u.chat.send(raw)
}

func (u *conversationUI) runSlash(trimmed string) bool {
	lower := strings.ToLower(trimmed)
	switch {
	case lower == "/shake":
		if err := u.requireConversation(); err != nil {
			u.app.notify(iui.ToneInfo, loc("slashNoActiveConversation"))
			return true
		}
		u.chat.shakeConversation(func(res network.ShakeConversationResult) {
			u.app.notify(iui.ToneSuccess, formatShakeSummary(res))
		}, func(err error) {
			u.app.notify(iui.ToneDanger, network.ErrorMessage(err))
		})
		return true
	case lower == "/fork" || strings.HasPrefix(lower, "/fork "):
		if err := u.requireConversation(); err != nil {
			u.app.notify(iui.ToneInfo, loc("slashNoActiveConversation"))
			return true
		}
		title := ""
		if len(trimmed) > len("/fork") {
			title = trimSpace(trimmed[len("/fork"):])
		}
		u.chat.forkConversation("", title, func(res network.ForkConversationResult) {
			u.app.notify(iui.ToneSuccess, locf("conversationForked", map[string]any{"count": res.CopiedMessages}))
		}, func(err error) {
			u.app.notify(iui.ToneDanger, network.ErrorMessage(err))
		})
		return true
	case lower == "/compact" || strings.HasPrefix(lower, "/compact "):
		if err := u.requireConversation(); err != nil {
			u.app.notify(iui.ToneInfo, loc("slashNoActiveConversation"))
			return true
		}
		instructions := ""
		if len(trimmed) > len("/compact") {
			instructions = trimSpace(trimmed[len("/compact"):])
		}
		u.chat.compactConversation(instructions, func(res network.CompactConversationResult) {
			u.app.notify(iui.ToneSuccess, formatCompactSummary(res))
		}, func(err error) {
			u.app.notify(iui.ToneDanger, network.ErrorMessage(err))
		})
		return true
	case lower == "/context":
		if err := u.requireConversation(); err != nil {
			u.app.notify(iui.ToneInfo, loc("slashNoActiveConversation"))
			return true
		}
		u.app.ctxOpen.Set(true)
		return true
	}
	return false
}

func (u *conversationUI) requireConversation() error {
	if u.chat.state.Peek().ConversationID == "" {
		return errNoConversation
	}
	return nil
}

var errNoConversation = &simpleError{"no active conversation"}

type simpleError struct{ message string }

func (e *simpleError) Error() string { return e.message }

func formatShakeSummary(res network.ShakeConversationResult) string {
	if res.ShakenMessages <= 0 {
		return loc("contextShakeEmpty")
	}
	if res.EstimatedTokensSaved > 0 {
		return locf("contextShakenWithSavings", map[string]any{
			"count": res.ShakenMessages, "saved": formatTokens(res.EstimatedTokensSaved),
			"before": formatTokens(res.TokensBefore), "after": formatTokens(res.TokensAfter),
		})
	}
	return locf("contextShakenCount", map[string]any{"count": res.ShakenMessages})
}

func formatCompactSummary(res network.CompactConversationResult) string {
	if res.CompactedMessages <= 0 {
		return loc("contextCompactEmpty")
	}
	if res.EstimatedTokensSaved > 0 {
		return locf("contextCompactedWithSavings", map[string]any{
			"count": res.CompactedMessages, "saved": formatTokens(res.EstimatedTokensSaved),
			"before": formatTokens(res.TokensBefore), "after": formatTokens(res.TokensAfter),
		})
	}
	return locf("contextCompactedCount", map[string]any{"count": res.CompactedMessages})
}

// --- Composer modals ---

func (u *conversationUI) attachmentModals() {
	u.openModal(u.attachSheet, func(open *ui.Signal[bool]) {
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("attach"), HeightFactor: 0.45}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 16, 24, 16), s.Gap(6)))
			col.Children(func() {
				u.sheetActionRow(loc("fromDevice"), icons.MaterialComputer, func() {
					open.Set(false)
					go func() {
						paths, err := iuf.Dialog.Open(iuf.OpenDialogOptions{
							Title: loc("attach"), Multiple: true,
							Filters: []iuf.FileFilter{{Name: "Images and text", MIMETypes: []string{"image/*"}, Extensions: []string{"txt", "md", "json", "csv", "log"}}},
						})
						if err != nil || len(paths) == 0 {
							return
						}
						u.c.Post(func() { u.attachLocalFiles(paths) })
					}()
				})
				u.sheetActionRow(loc("fromDrive"), icons.MaterialCloudDone, func() {
					open.Set(false)
					u.driveQuery.Set("")
					u.driveFiles.reload()
					u.drivePicker.Set(true)
				})
			})
		})
	})

	u.openModal(u.drivePicker, func(open *ui.Signal[bool]) {
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: loc("fromDrive"), HeightFactor: 0.82}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Padding(12, 16, 20, 16), s.Gap(10)))
			col.Children(func() {
				iui.SearchField(u.driveQuery, iui.SearchOptions{Placeholder: loc("actionSearch"), Label: loc("actionSearch")})
				ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(6), s.Padding(2, 2))).Children(func() {
					iui.TextField(u.linkID, iui.FieldOptions{Label: loc("linkFileById"), Placeholder: loc("pasteFileIdFirst"), Size: iui.FieldSmall})
					iui.Button(loc("linkFileById"), iui.ButtonOptions{Kind: iui.KindNeutral, Size: iui.SizeSmall, OnClick: func() {
						id := trimSpace(u.linkID.Peek())
						if id == "" {
							u.app.notify(iui.ToneWarning, loc("pasteFileIdFirst"))
							return
						}
						go func() {
							file, err := u.app.client.DriveFileInfo(context.Background(), id)
							u.app.post(func() {
								if err != nil {
									u.app.notify(iui.ToneDanger, network.ErrorMessage(err))
									return
								}
								u.chat.linkCloudFile(file.ID, file.Name)
								u.linkID.Set("")
								open.Set(false)
							})
						}()
					}})
				})
				ui.Text(loc("linkedFilesSentById")).Style(smallStyle())
				ui.Dynamic(func() {
					files := u.driveFiles.Val.Get()
					if msg := u.driveFiles.Err.Get(); msg != "" {
						responseError(msg, func() { u.driveFiles.reload() })
						return
					}
					if u.driveFiles.Busy.Get() && len(files) == 0 {
						centeredSpinner("Loading drive")
						return
					}
					if len(files) == 0 {
						emptyNote(loc("nothingHere"))
						return
					}
					scroll := ui.ScrollView()
					scroll.Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0)))
					scroll.Children(func() {
						grid := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(4)))
						grid.Children(func() {
							for _, f := range files {
								file := f
								row := ui.ButtonBase().Label(file.DisplayName()).Style(s.Of(
									s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
									s.Padding(6, 10), s.Radius(14), s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
								))
								row.OnClick(func() {
									u.chat.linkCloudFile(file.ID, file.Name)
									open.Set(false)
								})
								row.Children(func() {
									thumb := ui.Box().Style(s.Of(s.Width(44), s.Height(44), s.Radius(10), s.Overflow(s.Clip)))
									thumb.Children(func() {
										driveImageElement(file.ID, ui.Cover, 160).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
									})
									ui.Text(file.DisplayName()).Style(s.Of(bodyStyle(), s.Grow(1), s.MinWidth(0), s.NoWrap(true), s.MaxLines(1)))
								})
							}
						})
					})
				})
			})
		})
	})

	u.openModal(u.textEdit, func(open *ui.Signal[bool]) {
		idx := u.textEditIdx.Peek()
		name := ""
		if idx >= 0 && idx < len(u.chat.snap().Pending) {
			name = u.chat.snap().Pending[idx].Name
		}
		title := locf("editAttachment", map[string]any{"name": name})
		if name == "" {
			title = loc("textAttachment")
		}
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: title, HeightFactor: 0.72}, func() {
			col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Height(s.Fill), s.Padding(12, 16, 16, 16), s.Gap(10)))
			col.Children(func() {
				box := ui.Box().Style(s.Of(s.Width(s.Fill), s.Grow(1), s.MinHeight(0)))
				box.Children(func() {
					area := iui.TextArea(u.textEditBody, iui.FieldOptions{Placeholder: loc("textAttachment")})
					area.Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
				})
				ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End), s.Gap(8))).Children(func() {
					iui.ButtonQuiet(loc("delete"), iui.ButtonOptions{OnClick: func() {
						u.chat.removePendingAttachment(idx)
						open.Set(false)
					}})
					iui.ButtonPrimary(loc("save"), iui.ButtonOptions{OnClick: func() {
						u.chat.updatePendingText(idx, u.textEditBody.Peek())
						open.Set(false)
					}})
				})
			})
		})
	})

	u.openModal(u.readTextOpen, func(open *ui.Signal[bool]) {
		iui.SheetScaffold(open, iui.SheetScaffoldOptions{Title: u.readTextTitle.Peek(), HeightFactor: 0.75}, func() {
			ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(12, 16, 20, 16))).Children(func() {
				ui.Text(u.readTextBody.Peek()).Style(s.Of(bodyStyle()))
			})
		})
	})
}

func (u *conversationUI) sheetActionRow(label string, glyph rune, onClick func()) ui.Element {
	row := ui.ButtonBase().Label(label).Style(s.Of(
		s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(10),
		s.Padding(10, 12), s.Radius(14), s.Background(s.Transparent), s.Hover(s.Background(snyaSurfaceHigh)),
	))
	row.OnClick(onClick)
	row.Children(func() {
		iui.GlyphIcon(glyph).Element(18).Style(s.TextColor(snyaOnVariant))
		ui.Text(label).Style(s.Of(bodyStyle(), s.FontWeight(s.Medium)))
	})
	return row
}

// --- Local files ---

func (u *conversationUI) attachLocalFiles(paths []string) {
	var images []pickedImage
	for _, raw := range paths {
		path := trimSpace(raw)
		if path == "" {
			continue
		}
		info, err := os.Stat(path)
		if err != nil || info.IsDir() {
			continue
		}
		name := filepath.Base(path)
		ext := strings.ToLower(strings.TrimPrefix(filepath.Ext(name), "."))
		if mime := imageMimeForExt(ext); mime != "" {
			images = append(images, pickedImage{Name: name, Path: path, ByteSize: info.Size(), ContentType: mime})
			continue
		}
		if info.Size() <= 512*1024 {
			data, err := os.ReadFile(path)
			if err != nil || strings.ContainsRune(string(data), 0) || !utf8.Valid(data) {
				continue
			}
			text := string(data)
			if trimSpace(text) != "" {
				u.chat.attachText(text, name)
			}
		}
	}
	if len(images) > 0 {
		u.chat.queueImages(images)
	}
}

func imageMimeForExt(ext string) string {
	switch ext {
	case "png":
		return "image/png"
	case "jpg", "jpeg":
		return "image/jpeg"
	case "webp":
		return "image/webp"
	case "gif":
		return "image/gif"
	case "heic":
		return "image/heic"
	}
	return ""
}

var _ = time.Second
