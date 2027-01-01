package ui

import (
	"snya/assets"

	"src.solsynth.dev/islandui/iuf/blueprints/iui"
	s "src.solsynth.dev/islandui/iuf/style"
	"src.solsynth.dev/islandui/iuf/ui"
	"src.solsynth.dev/islandui/iuf/ui/markdown"
)

// Snya's dawn-on-the-island palette: paper surfaces in five tonal steps, the
// single blossom-pink accent, and the machine face in IBM Plex Mono.
var (
	snyaSurface        = s.LightDark(s.Hex("#F4F6F9"), s.Hex("#12151A"))
	snyaSurfaceLow     = s.LightDark(s.Hex("#ECF0F5"), s.Hex("#181C22"))
	snyaSurfaceMid     = s.LightDark(s.Hex("#E4E9EF"), s.Hex("#1E232A"))
	snyaSurfaceHigh    = s.LightDark(s.Hex("#DCE2E9"), s.Hex("#252B33"))
	snyaSurfaceHighest = s.LightDark(s.Hex("#D2DAE2"), s.Hex("#2E3540"))
	snyaOnSurface      = s.LightDark(s.Hex("#1E232A"), s.Hex("#E8ECF1"))
	snyaOnVariant      = s.LightDark(s.Hex("#68707A"), s.Hex("#98A0AB"))
	snyaOutline        = s.LightDark(s.Hex("#88909A"), s.Hex("#707985"))
	snyaOutlineVariant = s.LightDark(s.Hex("#CCD3DB"), s.Hex("#343C47"))
	snyaPrimary        = s.LightDark(s.Hex("#D6427A"), s.Hex("#FF86AE"))
	snyaOnPrimary      = s.LightDark(s.Hex("#1F020B"), s.Hex("#3A061B"))
	snyaPrimaryCont    = s.LightDark(s.Hex("#FAD9E2"), s.Hex("#6B2145"))
	snyaOnPrimaryCont  = s.LightDark(s.Hex("#7A1E42"), s.Hex("#FFD0DE"))
	snyaSecondaryCont  = s.LightDark(s.Hex("#F5DCE4"), s.Hex("#4A2A38"))
	snyaOnSecondCont   = s.LightDark(s.Hex("#5C2637"), s.Hex("#F3D5DF"))
	snyaError          = s.LightDark(s.Hex("#B3402A"), s.Hex("#E06A50"))
	snyaOnError        = s.LightDark(s.Hex("#FFFFFF"), s.Hex("#290B05"))
	snyaErrorCont      = s.LightDark(s.Hex("#F3DAD4"), s.Hex("#4A2119"))
	snyaOnErrorCont    = s.LightDark(s.Hex("#7A2414"), s.Hex("#FFB4A2"))
	snyaOnline         = s.LightDark(s.Hex("#2E9A55"), s.Hex("#5ECF7E"))
	snyaMono           = "IBM Plex Mono, monospace"
	snyaSans           = "Nunito, Noto Sans SC, sans-serif"
)

const (
	snyaRadiusCard    float32 = 20
	snyaRadiusSheet   float32 = 28
	snyaRadiusInput   float32 = 20
	snyaRadiusChip    float32 = 12
	snyaRadiusDialog  float32 = 28
	snyaSpacePage     float32 = 20
	snyaSpaceWide     float32 = 32
	snyaSpaceCard     float32 = 20
	snyaSpaceSection  float32 = 24
	snyaControlHeight float32 = 48
)

func snyaMarkdownTheme() *markdown.Theme {
	return &markdown.Theme{
		FontSize:       15,
		Font:           snyaSans,
		CodeFont:       snyaMono,
		LineHeight:     1.6,
		CodeLineHeight: 1.55,
		Text:           snyaOnSurface,
		Muted:          snyaOnVariant,
		Link:           snyaOnPrimaryCont,
		Strong:         snyaOnSurface,
		StrongWeight:   s.Semibold,

		Code:              snyaOnSurface,
		CodeBackground:    snyaSurfaceHigh.Alpha(0.72),
		CodeSize:          0.88,
		InlineCodeSize:    0.88,
		InlineCodePadding: 0.32,
		InlineCodeMargin:  0.10,

		BlockSpacing: 0.7,
		ItemSpacing:  0.3,
		ListIndent:   1.4,

		QuoteBar:      snyaPrimary,
		QuoteText:     snyaOnVariant,
		QuoteBarWidth: 3,
		Rule:          snyaOutlineVariant.Alpha(0.5),

		CodeBlockBackground: snyaSurfaceHigh.Alpha(0.85),
		CodeBlockBorder:     s.Transparent,
		CodeBlockRadius:     16,
		CodeBlockPadding:    0.85,

		TableBorder:      snyaOutlineVariant.Alpha(0.5),
		TableCellPadding: [2]float32{0.67, 0.40},
		TableMaxColumn:   24,

		Mark:     snyaPrimary.Alpha(0.22),
		Checkbox: snyaPrimary,
		Headings: [6]markdown.HeadingStyle{
			{Size: 1.35, Weight: s.Bold, Top: 1.2, Bottom: 0.5},
			{Size: 1.20, Weight: s.Bold, Top: 1.2, Bottom: 0.5},
			{Size: 1.05, Weight: s.Bold, Top: 1.1, Bottom: 0.4},
			{Size: 1.00, Weight: s.Bold, Top: 1.1, Bottom: 0.4},
			{Size: 1.00, Weight: s.Bold, Top: 1.0, Bottom: 0.4},
			{Size: 1.00, Weight: s.Bold, Top: 1.0, Bottom: 0.4},
		},
	}
}

// snyaTheme maps the Flutter palette onto the IslandUI blueprint's theme, so
// iui components draw in Snya's dawn/dusk tones.
func snyaTheme() *iui.Theme {
	light := iui.Scheme{
		Primary: s.Hex("#D6427A"), OnPrimary: s.Hex("#1F020B"),
		PrimaryContainer: s.Hex("#FAD9E2"), OnPrimaryContainer: s.Hex("#7A1E42"),
		Secondary: s.Hex("#68707A"), OnSecondary: s.Hex("#F4F6F9"),
		SecondaryContainer: s.Hex("#F5DCE4"), OnSecondaryContainer: s.Hex("#5C2637"),
		Tertiary: s.Hex("#68707A"), OnTertiary: s.Hex("#F4F6F9"),
		TertiaryContainer: s.Hex("#DCE2E9"), OnTertiaryContainer: s.Hex("#1E232A"),
		Error: s.Hex("#B3402A"), OnError: s.Hex("#FFFFFF"),
		ErrorContainer: s.Hex("#F3DAD4"), OnErrorContainer: s.Hex("#7A2414"),
		Background: s.Hex("#F4F6F9"), OnBackground: s.Hex("#1E232A"),
		Surface: s.Hex("#F4F6F9"), OnSurface: s.Hex("#1E232A"),
		SurfaceVariant: s.Hex("#DCE2E9"), OnSurfaceVariant: s.Hex("#68707A"),
		SurfaceContainerLowest: s.Hex("#FFFFFF"), SurfaceContainerLow: s.Hex("#ECF0F5"),
		SurfaceContainer: s.Hex("#E4E9EF"), SurfaceContainerHigh: s.Hex("#DCE2E9"),
		SurfaceContainerHighest: s.Hex("#D2DAE2"),
		InverseSurface:          s.Hex("#2A3038"), InverseOnSurface: s.Hex("#F4F6F9"),
		InversePrimary: s.Hex("#FFB1C9"),
		Outline:        s.Hex("#88909A"), OutlineVariant: s.Hex("#CCD3DB"),
		Scrim: s.Hex("#000000"),
	}
	dark := iui.Scheme{
		Primary: s.Hex("#FF86AE"), OnPrimary: s.Hex("#3A061B"),
		PrimaryContainer: s.Hex("#6B2145"), OnPrimaryContainer: s.Hex("#FFD0DE"),
		Secondary: s.Hex("#98A0AB"), OnSecondary: s.Hex("#12151A"),
		SecondaryContainer: s.Hex("#4A2A38"), OnSecondaryContainer: s.Hex("#F3D5DF"),
		Tertiary: s.Hex("#98A0AB"), OnTertiary: s.Hex("#12151A"),
		TertiaryContainer: s.Hex("#252B33"), OnTertiaryContainer: s.Hex("#E8ECF1"),
		Error: s.Hex("#E06A50"), OnError: s.Hex("#290B05"),
		ErrorContainer: s.Hex("#4A2119"), OnErrorContainer: s.Hex("#FFB4A2"),
		Background: s.Hex("#12151A"), OnBackground: s.Hex("#E8ECF1"),
		Surface: s.Hex("#12151A"), OnSurface: s.Hex("#E8ECF1"),
		SurfaceVariant: s.Hex("#252B33"), OnSurfaceVariant: s.Hex("#98A0AB"),
		SurfaceContainerLowest: s.Hex("#0D1014"), SurfaceContainerLow: s.Hex("#181C22"),
		SurfaceContainer: s.Hex("#1E232A"), SurfaceContainerHigh: s.Hex("#252B33"),
		SurfaceContainerHighest: s.Hex("#2E3540"),
		InverseSurface:          s.Hex("#E8ECF1"), InverseOnSurface: s.Hex("#1A1F25"),
		InversePrimary: s.Hex("#D6427A"),
		Outline:        s.Hex("#707985"), OutlineVariant: s.Hex("#343C47"),
		Scrim: s.Hex("#000000"),
	}
	ref := iui.RefFromSeed(s.Hex("#D6427A"))
	return &iui.Theme{Ref: ref, Light: light, Dark: dark}
}

// applySnyaTheme installs the palette on the blueprint and the window.
func applySnyaTheme(c *ui.Context) {
	theme := snyaTheme()
	iui.ApplyTheme(theme)
	// The blueprint derives a few tokens from a tonal palette; pin the ones
	// Snya's own design tokens name exactly.
	iui.Base100, iui.Base200, iui.Base300 = snyaSurface, snyaSurfaceLow, snyaSurfaceHigh
	iui.BaseContent, iui.Dim, iui.Faint = snyaOnSurface, snyaOnVariant, snyaOnVariant
	iui.Line, iui.LineSoft = snyaOutlineVariant, snyaSurfaceHigh
	iui.Primary, iui.PrimaryContent = snyaPrimary, snyaOnPrimary
	iui.PrimaryContainer, iui.PrimaryContainerContent = snyaPrimaryCont, snyaOnPrimaryCont
	iui.SecondaryContainer, iui.SecondaryContainerContent = snyaSecondaryCont, snyaOnSecondCont
	iui.Error, iui.ErrorContent = snyaError, snyaOnError
	iui.FieldFill = snyaSurfaceHigh
	iui.FieldFillHover = snyaSurfaceMid
	iui.FieldFillFocus = snyaSurfaceHighest
	iui.FieldLine = snyaOutlineVariant
	iui.Raised, iui.RaisedHover = snyaSurfaceLow, snyaSurfaceHigh
	iui.Tint = snyaPrimaryCont
	iui.FrameBg = snyaSurface
	iui.CardBg, iui.CardBgHover = snyaSurfaceLow, snyaSurfaceHigh
	iui.PillBg = snyaSurfaceHigh
	iui.RailActiveBg = snyaPrimaryCont
	iui.RailActiveInk = snyaPrimary
	iui.ChatBubbleBg = snyaSurfaceHigh
	iui.ChatBubbleOwnBg = snyaPrimaryCont
	iui.ChatBubbleOwnInk = snyaOnPrimaryCont
	iui.Online = snyaOnline
	iui.Info = snyaOnPrimaryCont
	iui.FontSans = snyaSans
	iui.FontMono = snyaMono
	iui.MarkdownTheme = snyaMarkdownTheme()
	iui.Rebuild()

	lightUI, darkUI := theme.UIThemes()
	lightUI.Font = snyaSans
	darkUI.Font = snyaSans
	lightUI.Background, lightUI.Surface = s.Hex("#F4F6F9"), s.Hex("#ECF0F5")
	lightUI.Text, lightUI.TextMuted = s.Hex("#1E232A"), s.Hex("#68707A")
	lightUI.Accent, lightUI.AccentHover, lightUI.AccentPressed = s.Hex("#D6427A"), s.Hex("#E05287"), s.Hex("#C2336A")
	lightUI.AccentText = s.Hex("#1F020B")
	lightUI.Selection = s.Hex("#D6427A").Alpha(0.24)
	lightUI.Focus = s.Hex("#D6427A")
	lightUI.Scrollbar = s.Hex("#68707A").Alpha(0.35)
	darkUI.Background, darkUI.Surface = s.Hex("#12151A"), s.Hex("#1E232A")
	darkUI.Text, darkUI.TextMuted = s.Hex("#E8ECF1"), s.Hex("#98A0AB")
	darkUI.Accent, darkUI.AccentHover, darkUI.AccentPressed = s.Hex("#FF86AE"), s.Hex("#FF9BBD"), s.Hex("#E9769D")
	darkUI.AccentText = s.Hex("#3A061B")
	darkUI.Selection = s.Hex("#FF86AE").Alpha(0.24)
	darkUI.Focus = s.Hex("#FF86AE")
	darkUI.Scrollbar = s.Hex("#98A0AB").Alpha(0.35)
	c.SetThemes(lightUI, darkUI)
}

// snyaFonts registers the app's two faces; called before the window opens.
func registerFonts() { assets.RegisterFonts() }

// appIconBitmap returns the app's own artwork as a bitmap.
func appIconBitmap() *ui.Bitmap { return assets.AppIcon() }
