package ui

import (
	"encoding/json"
	"fmt"
	"image"
	_ "image/gif"
	_ "image/jpeg"
	_ "image/png"
	"os"
	"strings"
	"time"

	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

func (u *conversationUI) bubbleRow(b *chatBubble) {
	switch b.Kind {
	case bubbleUser:
		u.userBubble(b)
	case bubbleAssistant:
		u.assistantBubble(b)
	case bubbleThinking:
		u.traceBubble(b, true)
	case bubbleTool:
		u.traceBubble(b, false)
	}
}

func (u *conversationUI) userBubble(b *chatBubble) {
	row := ui.Row().Style(s.Of(s.Width(s.Fill), s.Direction(s.Horizontal), s.Justify(s.End)))
	row.Children(func() {
		col := ui.Column().Style(s.Of(s.MaxWidth(580), s.Align(s.End), s.Gap(6)))
		col.Children(func() {
			if len(b.Attachments) > 0 {
				u.bubbleAttachments(b)
			}
			if trimSpace(b.Text) != "" {
				bubble := ui.Column().Style(s.Of(
					s.MaxWidth(580), s.Background(snyaPrimaryCont), s.Radius(20, 20, 6, 20),
					s.Padding(10, 14),
				))
				bubble.Children(func() {
					ui.Text(b.Text).Style(s.Of(
						s.Font(snyaSans), s.FontSize(14), s.LineHeight(1.45),
						s.TextColor(snyaOnPrimaryCont),
					))
				})
			}
		})
	})
}

func (u *conversationUI) bubbleAttachments(b *chatBubble) {
	wrap := ui.Row().Style(s.Of(
		s.Direction(s.Horizontal), s.Wrap(true), s.Gap(6), s.Justify(s.End), s.MaxWidth(580),
	))
	wrap.Children(func() {
		var images []*chatAttachment
		for _, a := range b.Attachments {
			if !a.IsText && (a.FileID != "" || a.LocalPath != "") {
				images = append(images, a)
			}
		}
		imgIndex := 0
		for _, a := range b.Attachments {
			att := a
			if att.IsText {
				card := ui.ButtonBase().Label(att.Name).Style(s.Of(
					s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6),
					s.Background(snyaSurfaceHigh), s.Radius(12), s.Padding(6, 10),
				))
				card.OnClick(func() { u.openTextReader(att.Name, att.Text) })
				card.Children(func() {
					iui.GlyphIcon(icons.MaterialDescription).Element(16).Style(s.TextColor(snyaOnVariant))
					ui.Text(att.Name).Style(s.Of(smallStyle(), s.TextColor(snyaOnSurface)))
				})
				continue
			}
			index := imgIndex
			imgIndex++
			tile := ui.Box().Style(s.Of(s.Width(140), s.Height(140), s.Radius(14), s.Overflow(s.Clip)))
			tile.Children(func() {
				if att.LocalPath != "" {
					if bm := u.localBitmap(att.LocalPath); bm != nil {
						ui.Image(bm).Fit(ui.Cover).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
					} else if att.FileID != "" {
						driveImageElement(att.FileID, ui.Cover, 420).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
					} else {
						driveImagePlaceholder(140)
					}
				} else if att.FileID != "" {
					driveImageElement(att.FileID, ui.Cover, 420).Style(s.Of(s.Width(s.Fill), s.Height(s.Fill)))
				}
			})
			tile.OnClick(func() {
				var items []iui.LightboxItem
				openIndex := 0
				for _, im := range images {
					if im.FileID == "" {
						continue
					}
					if im == att {
						openIndex = len(items)
					}
					title := im.Name
					if title == "" {
						title = loc("image")
					}
					items = append(items, iui.LightboxItem{URL: u.driveURL(im.FileID), Title: title})
				}
				if len(items) > 0 {
					u.app.openLightbox(items, openIndex)
				}
				_ = index
			})
		}
	})
}

func (u *conversationUI) driveURL(fileID string) string {
	if currentDriveImageURL != nil {
		return currentDriveImageURL(fileID)
	}
	return u.app.client.DriveFileURL(fileID)
}

func (u *conversationUI) localBitmap(path string) *ui.Bitmap {
	if bm, ok := u.imageCache[path]; ok {
		return bm
	}
	data, err := os.ReadFile(path)
	if err != nil {
		u.imageCache[path] = nil
		return nil
	}
	img, _, err := image.Decode(strings.NewReader(string(data)))
	if err != nil {
		u.imageCache[path] = nil
		return nil
	}
	bm := ui.NewBitmap(img)
	u.imageCache[path] = bm
	return bm
}

func (u *conversationUI) openTextReader(title, body string) {
	u.readTextTitle.Set(title)
	u.readTextBody.Set(body)
	u.readTextOpen.Set(true)
}

func (u *conversationUI) assistantBubble(b *chatBubble) {
	col := ui.Column().Style(s.Of(s.Width(s.Fill), s.Gap(4), s.Align(s.Start)))
	col.Children(func() {
		md := ui.Box().Style(s.Of(s.Width(s.Fill), s.MaxWidth(680)))
		md.Children(func() {
			iui.MarkdownContent(b.Text)
		})
		// Footer actions and diagnostics.
		hasFooter := b.MessageID != "" || (u.app.prefs.Signal().Get().ShowAdvancedDiagnostics && b.Usage != nil)
		if hasFooter {
			row := ui.Row().Style(s.Of(s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(8), s.Padding(2, 0)))
			row.Children(func() {
				if u.app.prefs.Signal().Get().ShowAdvancedDiagnostics && b.Usage != nil {
					usageFooter(*b.Usage, func() { u.app.ctxOpen.Set(true) })
				}
				if b.MessageID != "" {
					iui.IconButton(loc("forkFromHere"), iui.GlyphIcon(icons.MaterialForkRight), iui.ButtonOptions{
						Kind: iui.KindQuiet, Size: iui.SizeXSmall, OnClick: func() {
							u.chat.forkConversation(b.MessageID, "", func(res network.ForkConversationResult) {
								u.app.notify(iui.ToneSuccess, locf("conversationForked", map[string]any{"count": res.CopiedMessages}))
							}, func(err error) {
								u.app.notify(iui.ToneDanger, network.ErrorMessage(err))
							})
						},
					})
				}
			})
		}
	})
}

func usageFooter(usage network.RunUsage, onTap func()) {
	var parts []string
	if usage.ContextUsedTokens != nil && usage.ContextWindowTokens != nil && *usage.ContextWindowTokens > 0 {
		parts = append(parts, fmt.Sprintf("%s / %s", formatTokens(*usage.ContextUsedTokens), formatTokens(*usage.ContextWindowTokens)))
	} else if usage.ContextUsedTokens != nil {
		parts = append(parts, locf("context", map[string]any{"count": formatTokens(*usage.ContextUsedTokens)}))
	}
	if usage.TotalTokens > 0 {
		parts = append(parts, locf("totalTokens", map[string]any{"count": formatTokens(usage.TotalTokens)}))
	}
	if pct := usage.EffectiveCacheHitPercent(); pct != nil && *pct > 0 {
		parts = append(parts, locf("turnCacheHit", map[string]any{"percent": itoa(int(*pct+0.5)) + "%"}))
	}
	if usage.TTFTMs != nil {
		parts = append(parts, locf("turnTtft", map[string]any{"duration": formatDurationMs(*usage.TTFTMs)}))
	}
	if usage.HasCost() {
		parts = append(parts, formatTurnCost(usage.CostAmount, usage.CostCurrency))
	}
	if len(parts) == 0 {
		return
	}
	label := strings.Join(parts, " · ")
	btn := ui.ButtonBase().Label(label).Style(s.Of(
		s.Padding(2, 4), s.Radius(8), s.Background(s.Transparent),
		s.Hover(s.Background(snyaSurfaceHigh)),
	))
	btn.OnClick(onTap)
	btn.Children(func() {
		ui.Text(label).Style(s.Of(s.Font(snyaMono), s.FontSize(10.5), s.TextColor(snyaOnVariant), s.NoWrap(true), s.MaxLines(1)))
	})
}

func formatTokens(n int) string {
	if n < 1000 {
		return itoa(n)
	}
	if n < 1000000 {
		v := float64(n) / 1000
		if v >= 100 {
			return itoa(int(v+0.5)) + "K"
		}
		return trimFloat1(v) + "K"
	}
	v := float64(n) / 1000000
	return trimFloat1(v) + "M"
}

func trimFloat1(v float64) string {
	s := fmt.Sprintf("%.1f", v)
	return strings.TrimSuffix(s, ".0")
}

func formatDurationMs(ms int) string {
	if ms < 1000 {
		return itoa(ms) + "ms"
	}
	sec := float64(ms) / 1000
	if sec < 10 {
		return fmt.Sprintf("%.2fs", sec)
	}
	if sec < 60 {
		return fmt.Sprintf("%.1fs", sec)
	}
	mins := ms / 60000
	rem := (ms % 60000) / 1000
	return itoa(mins) + "m " + itoa(rem) + "s"
}

func formatTurnCost(rawAmount, currency string) string {
	trimmed := trimSpace(rawAmount)
	var formatted string
	if f, ok := parseFloat(trimmed); ok {
		switch {
		case f >= 1:
			formatted = trimZeros(fmt.Sprintf("%.2f", f))
		case f >= 0.01:
			formatted = trimZeros(fmt.Sprintf("%.3f", f))
		default:
			formatted = trimZeros(fmt.Sprintf("%.4f", f))
		}
	} else {
		formatted = trimmed
	}
	unit := localizeTurnCurrency(currency)
	if unit == "" {
		return formatted
	}
	return formatted + " " + unit
}

func trimZeros(v string) string {
	if !strings.Contains(v, ".") {
		return v
	}
	v = strings.TrimRight(v, "0")
	return strings.TrimRight(v, ".")
}

func localizeTurnCurrency(currency string) string {
	switch strings.ToLower(trimSpace(currency)) {
	case "golds", "":
		return loc("currencyGolds")
	case "points":
		return loc("currencyPoints")
	default:
		return trimSpace(currency)
	}
}

func (u *conversationUI) traceBubble(b *chatBubble, thinking bool) {
	row := ui.Column().Style(s.Of(s.Width(s.Fill), s.Align(s.Start), s.Gap(4)))
	row.Children(func() {
		btn := ui.ButtonBase().Label(traceLabel(b, thinking)).Style(s.Of(
			s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6), s.Width(s.Fit),
			s.Padding(4, 8), s.Radius(10), s.Background(s.Transparent),
			s.Hover(s.Background(snyaSurfaceHigh)),
		))
		btn.OnClick(func() { u.chat.toggleTrace(b) })
		btn.Children(func() {
			iui.GlyphIcon(traceIcon(b)).Element(16).Style(s.TextColor(snyaOnVariant))
			ui.Text(traceLabel(b, thinking)).Style(s.Of(smallStyle(), s.FontWeight(s.Medium)))
			if b.ToolRunning && !thinking {
				spinner("running")
			}
			chevronIcon(!b.Collapsed).Element(14).Style(s.Of(s.Width(14), s.Height(14), s.NoShrink(true), s.TextColor(snyaOnVariant)))
		})
		if !b.Collapsed {
			detail := ui.Column().Style(s.Of(
				s.Width(s.Fill), s.MaxWidth(680), s.Background(snyaSurfaceMid), s.Radius(12),
				s.Padding(10, 12), s.Gap(6), s.MarginStart(24),
			))
			detail.Children(func() {
				if thinking {
					ui.Text(b.Text).Style(s.Of(monoStyle(11.5), s.TextColor(snyaOnVariant)))
					return
				}
				if len(b.ToolArgs) > 0 {
					if raw, err := json.Marshal(b.ToolArgs); err == nil {
						ui.Text(string(raw)).Style(s.Of(monoStyle(11), s.TextColor(snyaOnVariant)))
					}
				}
				if b.ToolResult != "" {
					ui.Text(displayToolResult(b.ToolResult)).Style(s.Of(monoStyle(11.5), s.TextColor(snyaOnSurface)))
				}
			})
		}
	})
}

func displayToolResult(result string) string {
	switch result {
	case toolResultInterrupted:
		return loc("interrupted")
	case toolResultEarlierTurn:
		return loc("earlierTurn")
	case toolResultUnknownTool:
		return loc("unknownTool")
	}
	return result
}

func traceLabel(b *chatBubble, thinking bool) string {
	if thinking {
		if b.Streaming {
			return loc("thinkingStatus")
		}
		return loc("thinking")
	}
	name := b.Text
	if name == "" {
		name = loc("activityCategoryTool")
	}
	label := name
	if b.ToolRunning {
		label = name + " · " + loc("activityToolRunning")
	} else if b.ToolResult == toolResultInterrupted {
		label = name + " · " + loc("activityToolFailed")
	} else if b.ToolResult != "" {
		label = name + " · " + loc("activityToolDone")
	}
	return label
}

func traceIcon(b *chatBubble) rune {
	if b.Kind == bubbleThinking {
		return icons.MaterialPsychology
	}
	name := strings.ToLower(b.Text)
	switch {
	case strings.Contains(name, "search"), strings.Contains(name, "grep"), strings.Contains(name, "find"), strings.Contains(name, "lookup"), strings.Contains(name, "web"), strings.Contains(name, "fetch"):
		return icons.MaterialSearch
	case strings.Contains(name, "read"), strings.Contains(name, "get"), strings.Contains(name, "list"), strings.Contains(name, "view"), strings.Contains(name, "inspect"):
		return icons.MaterialDescription
	case strings.Contains(name, "edit"), strings.Contains(name, "write"), strings.Contains(name, "update"), strings.Contains(name, "create"), strings.Contains(name, "delete"), strings.Contains(name, "patch"):
		return icons.MaterialEdit
	case strings.Contains(name, "exec"), strings.Contains(name, "shell"), strings.Contains(name, "bash"), strings.Contains(name, "run"), strings.Contains(name, "command"), strings.Contains(name, "terminal"):
		return icons.MaterialDragHandle
	default:
		return icons.MaterialBuild
	}
}

// localImageBitmap loads a chosen image file as a bitmap (for pending tiles).
func localImageBitmap(path string) *ui.Bitmap {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil
	}
	img, _, err := image.Decode(strings.NewReader(string(data)))
	if err != nil {
		return nil
	}
	return ui.NewBitmap(img)
}

var _ = time.Second
