package ui

import (
	"snya/internal/network"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	"src.solsynth.dev/islandui/iuf/icons"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
)

// typography helpers on top of the Snya palette.
func bodyStyle() s.Attr {
	return s.Of(s.Font(snyaSans), s.FontSize(13.5), s.LineHeight(1.45), s.TextColor(snyaOnSurface))
}

func smallStyle() s.Attr {
	return s.Of(s.Font(snyaSans), s.FontSize(12), s.LineHeight(1.4), s.TextColor(snyaOnVariant))
}

func titleStyle(size float32) s.Attr {
	return s.Of(s.Font(snyaSans), s.FontSize(size), s.FontWeight(s.Bold), s.TextColor(snyaOnSurface), s.LineHeight(1.25))
}

func monoStyle(size float32) s.Attr {
	return s.Of(s.Font(snyaMono), s.FontSize(size), s.LineHeight(1.4), s.TextColor(snyaOnSurface))
}

func sectionHeader(title string) ui.Element {
	return ui.Text(title).Style(s.Of(
		s.Font(snyaSans), s.FontSize(12.5), s.FontWeight(s.Bold),
		s.TextColor(snyaPrimary), s.LetterSpacing(0.2), s.Padding(2, 2, 4, 2),
	))
}

func muted(text string) ui.Element {
	return ui.Text(text).Style(smallStyle())
}

// snyaCard is a tonal surface card with Snya's radius and padding.
func snyaCard(children func()) ui.Element {
	el := ui.Column().Style(s.Of(
		s.Width(s.Fill), s.Background(snyaSurfaceLow), s.Radius(snyaRadiusCard),
		s.Padding(snyaSpaceCard), s.Gap(12),
	))
	if children != nil {
		el.Children(children)
	}
	return el
}

// inputWell is a tonal rounded box around an input or inline content.
func inputWell(children func()) ui.Element {
	el := ui.Column().Style(s.Of(
		s.Width(s.Fill), s.MinWidth(0), s.Background(snyaSurfaceHigh), s.Radius(snyaRadiusInput),
		s.Padding(12, 16), s.Gap(8),
	))
	if children != nil {
		el.Children(children)
	}
	return el
}

func spinner(label string) ui.Element {
	return iui.OutlineSpinner(iui.OutlineSpinnerOptions{Label: label, Color: snyaPrimary})
}

func centeredSpinner(label string) ui.Element {
	return ui.Box().Style(s.Of(s.Width(s.Fill), s.Padding(24), s.Align(s.Center), s.Justify(s.Center))).Children(func() {
		spinner(label)
	})
}

func responseError(message string, retry func()) ui.Element {
	return ui.Column().Style(s.Of(s.Width(s.Fill), s.Padding(24), s.Align(s.Center), s.Gap(8))).Children(func() {
		ui.Text(functionOrEmpty(message)).Style(s.Of(smallStyle(), s.TextColor(snyaError), s.TextAlign(s.Center)))
		if retry != nil {
			iui.ButtonQuiet(funcLoc("retry"), iui.ButtonOptions{OnClick: retry})
		}
	})
}

func functionOrEmpty(s string) string { return s }

func emptyNote(message string) ui.Element {
	return ui.Box().Style(s.Of(s.Width(s.Fill), s.Padding(24), s.Align(s.Center))).Children(func() {
		ui.Text(message).Style(s.Of(smallStyle(), s.TextAlign(s.Center)))
	})
}

// settingRow lays out a title and optional subtitle with a trailing control.
func settingRow(title, subtitle string, trailing func()) ui.Element {
	row := ui.Row().Style(s.Of(
		s.Width(s.Fill), s.Direction(s.Horizontal), s.Align(s.Center),
		s.Justify(s.SpaceBetween), s.Gap(12), s.Padding(0, 2),
	))
	row.Children(func() {
		col := ui.Column().Style(s.Grow(1), s.MinWidth(0), s.Gap(2))
		col.Children(func() {
			ui.Text(title).Style(s.Of(bodyStyle(), s.FontWeight(s.Semibold)))
			if subtitle != "" {
				ui.Text(subtitle).Style(smallStyle())
			}
		})
		if trailing != nil {
			wrap := ui.Row().Style(s.Of(s.NoShrink(true), s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6)))
			wrap.Children(trailing)
		}
	})
	return row
}

// watchChange runs fn when sig changes after its first value. ui.Watch calls
// its apply once with the initial value; UI side effects (saves, reloads)
// want only real changes.
func watchChange[T comparable](sig *ui.Signal[T], fn func(now, prev T)) {
	started := false
	ui.Watch(sig.Get, func(now, prev T) {
		if !started {
			started = true
			return
		}
		if now == prev {
			return
		}
		fn(now, prev)
	})
}

// toggleRow is a setting row with an iui switch bound to on.
func toggleRow(title, subtitle string, on *ui.Signal[bool], onChange func(bool)) ui.Element {
	return settingRow(title, subtitle, func() {
		if onChange != nil {
			watchChange(on, func(now, prev bool) {
				if now != prev {
					onChange(now)
				}
			})
		}
		iui.Switch(on, iui.SwitchOptions{Label: title})
	})
}

// filterChip is a selectable tonal chip.
func filterChip(label string, selected func() bool, onTap func()) ui.Element {
	btn := ui.ButtonBase().Label(label).Style(s.Of(
		s.Direction(s.Horizontal), s.Align(s.Center), s.Gap(6), s.Width(s.Fit),
		s.Padding(6, 12), s.Radius(snyaRadiusChip), s.Font(snyaSans),
		s.FontSize(12), s.FontWeight(s.Medium), s.NoShrink(true),
		s.Dynamic(func() s.Attr {
			if selected() {
				return s.Of(s.Background(snyaPrimaryCont), s.TextColor(snyaOnPrimaryCont))
			}
			return s.Of(s.Background(snyaSurfaceHigh), s.TextColor(snyaOnVariant), s.Hover(s.Background(snyaSurfaceHighest)))
		}),
	))
	if onTap != nil {
		btn.OnClick(onTap)
	}
	btn.Children(func() { ui.Text(label) })
	return btn
}

func wrapRow(children func()) ui.Element {
	el := ui.Row().Style(s.Of(
		s.Direction(s.Horizontal), s.Wrap(true), s.Gap(8), s.Align(s.Center), s.Width(s.Fill),
	))
	if children != nil {
		el.Children(children)
	}
	return el
}

// pageColumn is the centered settings column: max 760, page gutters.
func settingsColumn(c *ui.Context, children func()) ui.Element {
	scroll := iui.ScrollView(iui.ScrollOptions{Extent: 18, Color: snyaSurface}, func() {
		ui.Box().Style(s.Of(s.Width(s.Fill), s.Align(s.Center))).Children(func() {
			col := ui.Column().Style(s.Of(
				s.Width(s.Fill), s.MaxWidth(760), s.Padding(snyaSpacePage, snyaSpacePage, snyaSpaceWide, snyaSpacePage), s.Gap(16),
			))
			col.Children(children)
		})
	})
	scroll.Style(s.Of(s.Grow(1), s.Width(s.Fill), s.MinHeight(0), s.Background(snyaSurface)))
	return scroll
}

// topBar is the page's app bar: a back button and a title.
func topBar(title string, onBack func(), trailing func()) ui.Element {
	bar := ui.Row().Style(s.Of(
		s.Width(s.Fill), s.Height(56), s.NoShrink(true), s.Direction(s.Horizontal),
		s.Align(s.Center), s.Gap(4), s.Padding(0, 12), s.Background(snyaSurface),
	))
	bar.Children(func() {
		if onBack != nil {
			iui.IconButton(funcLoc("back"), iui.GlyphIcon(icons.MaterialArrowBack), iui.ButtonOptions{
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

func iconAction(label string, glyph rune, onClick func()) ui.Element {
	return iui.IconButton(label, iui.GlyphIcon(glyph), iui.ButtonOptions{Kind: iui.KindQuiet, OnClick: onClick})
}

func fillBtn(label string, primary bool, onClick func()) ui.Element {
	if primary {
		return iui.ButtonPrimary(label, iui.ButtonOptions{OnClick: onClick})
	}
	return iui.Button(label, iui.ButtonOptions{OnClick: onClick})
}

// errorNote is an inline error line.
func errorNote(message string) ui.Element {
	return ui.Text(message).Style(s.Of(smallStyle(), s.TextColor(snyaError)))
}

// formatAmount renders a ledger amount with two decimals, keeping sub-cent
// charges visible.
func formatAmount(raw string) string {
	f, ok := parseFloat(raw)
	if !ok || f == 0 {
		return "0"
	}
	neg := f < 0
	if neg {
		f = -f
	}
	if f < 0.01 {
		return "<0.01"
	}
	s := formatFixed2(f)
	if neg {
		return "-" + s
	}
	return s
}

func parseFloat(raw string) (float64, bool) {
	var f float64
	var frac float64
	var div float64 = 1
	seenDot := false
	seenDigit := false
	neg := false
	for i, r := range raw {
		if i == 0 && r == '-' {
			neg = true
			continue
		}
		if r == '+' || r == ' ' {
			continue
		}
		if r == '.' && !seenDot {
			seenDot = true
			continue
		}
		if r < '0' || r > '9' {
			return 0, false
		}
		seenDigit = true
		d := float64(r - '0')
		if seenDot {
			div *= 10
			frac += d / div
		} else {
			f = f*10 + d
		}
	}
	if !seenDigit {
		return 0, false
	}
	out := f + frac
	if neg {
		out = -out
	}
	return out, true
}

func formatFixed2(f float64) string {
	whole := int64(f)
	frac := int64((f - float64(whole)) * 1000)
	// round the thousandths to hundredths
	cents := (frac + 5) / 10
	if cents >= 100 {
		whole++
		cents -= 100
	}
	digits := func(v int64) string {
		if v < 10 {
			return "0" + itoa(int(v))
		}
		return itoa(int(v))
	}
	return itoa(int(whole)) + "." + digits(cents)
}

// localizeCurrency maps the server's wallet currency codes to their names.
func localizeCurrency(code string) string {
	switch lower(code) {
	case "points":
		return funcLoc("currencyPoints")
	case "golds":
		return funcLoc("currencyGolds")
	}
	if code == "" {
		return ""
	}
	return code
}

func lower(s string) string {
	b := []byte(s)
	for i, c := range b {
		if c >= 'A' && c <= 'Z' {
			b[i] = c + 32
		}
	}
	return string(b)
}

func mustAgentName(a network.Agent) string {
	if trimSpace(a.Name) == "" {
		return funcLoc("unnamedAgent")
	}
	return trimSpace(a.Name)
}

func trimSpace(s string) string {
	start, end := 0, len(s)
	for start < end && (s[start] == ' ' || s[start] == '\t' || s[start] == '\n' || s[start] == '\r') {
		start++
	}
	for end > start && (s[end-1] == ' ' || s[end-1] == '\t' || s[end-1] == '\n' || s[end-1] == '\r') {
		end--
	}
	return s[start:end]
}
