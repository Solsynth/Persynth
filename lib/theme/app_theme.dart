import 'package:material_ui/material_ui.dart';

/// The app's two faces, the pair the rest of the fleet ships: [sans] is the
/// voice of the interface, [mono] the terminal one. Mono is not decoration —
/// it is what the pet is made of. The ASCII face, reasoning traces, code and
/// metadata are set in it so their columns line up; everything a reader reads
/// as prose is Nunito.
abstract final class PersynthFonts {
  static const sans = 'Nunito';
  static const mono = 'IBM Plex Mono';
}

// ---------------------------------------------------------------------------
// Design tokens — adapted from Solian's Island UI system.
//
// One small scale for the whole app. Values are deliberately coarse: if a
// spacing or radius is not on this list it is probably a one-off rather than a
// system decision. Geometry is generous and rounded, and regions are separated
// by tone and space — never by rules or outlines.
// ---------------------------------------------------------------------------

/// Spacing scale, in logical pixels.
abstract final class SolSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double xxxl = 32;
  static const double huge = 40;

  /// Horizontal gutter for phone layouts.
  static const double page = xl;

  /// Horizontal gutter for tablet / desktop layouts.
  static const double pageWide = xxxl;

  /// Gap between major sections of a page.
  static const double section = xxl;

  /// Inset inside cards and other primary content surfaces.
  static const double card = xl;

  /// Minimum height of a comfortable primary control.
  static const double control = 48;
}

/// Corner-radius scale, in logical pixels.
///
/// Buttons, cards, inputs and menus all share [lg] (20) so the primary
/// interactive language reads as one family. Sheets and dialogs step up to
/// [xxl] (28); chips stay at [sm] (12) so dense filter rows do not turn into a
/// wall of pills.
abstract final class SolRadius {
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 28;
  static const double pill = 999;

  static const double control = xl;
  static const double card = lg;
  static const double input = lg;
  static const double chip = sm;
  static const double menu = lg;
  static const double sheet = xxl;
  static const double dialog = xxl;

  static const BorderRadius controlRadius = BorderRadius.all(
    Radius.circular(control),
  );
  static const BorderRadius cardRadius = BorderRadius.all(
    Radius.circular(card),
  );
  static const BorderRadius inputRadius = BorderRadius.all(
    Radius.circular(input),
  );
  static const BorderRadius menuRadius = BorderRadius.all(
    Radius.circular(menu),
  );
  static const BorderRadius sheetRadius = BorderRadius.vertical(
    top: Radius.circular(sheet),
  );
  static const BorderRadius dialogRadius = BorderRadius.all(
    Radius.circular(dialog),
  );

  /// Fully rounded capsule: any height collapses to a pill, never a squircle.
  static const BorderRadius pillRadius = BorderRadius.all(
    Radius.circular(pill),
  );
}

/// Reusable insets built from [SolSpace].
abstract final class SolInsets {
  static const page = EdgeInsets.symmetric(horizontal: SolSpace.page);
  static const pageVertical = EdgeInsets.symmetric(vertical: SolSpace.page);
  static const card = EdgeInsets.all(SolSpace.card);
  static const cardCompact = EdgeInsets.all(SolSpace.lg);
  static const control = EdgeInsets.symmetric(
    horizontal: SolSpace.xxl,
    vertical: SolSpace.md,
  );
  static const input = EdgeInsets.symmetric(
    horizontal: SolSpace.lg,
    vertical: SolSpace.lg,
  );
}

/// Dawn-on-the-island palette, in a light and a dusk variant.
///
/// The surface ladder does all the separating — no rules, no outlines between
/// regions. `surface` is the page; `surfaceContainerLow` holds cards;
/// `surfaceContainer` carries sheets, dialogs and primary callouts;
/// `surfaceContainerHigh` holds fields, bubbles and the composer; and
/// `surfaceContainerHighest` is the recessed well for chips, tracks and code.
/// The single accent is reserved for things that are alive or actionable: the
/// presence signals, the pet's aura, and primary actions.
class PersynthPalette {
  const PersynthPalette({
    required this.surface,
    required this.surfaceDim,
    required this.surfaceBright,
    required this.surfaceContainerLowest,
    required this.surfaceContainerLow,
    required this.surfaceContainer,
    required this.surfaceContainerHigh,
    required this.surfaceContainerHighest,
    required this.onSurface,
    required this.onSurfaceVariant,
    required this.outline,
    required this.outlineVariant,
    required this.primary,
    required this.onPrimary,
    required this.primaryContainer,
    required this.onPrimaryContainer,
    required this.secondaryContainer,
    required this.onSecondaryContainer,
    required this.error,
    required this.onError,
    required this.errorContainer,
    required this.onErrorContainer,
    required this.inverseSurface,
    required this.onInverseSurface,
    required this.inversePrimary,
    required this.shadow,
    required this.scrim,
  });

  /// Page paper: the lowest tonal step in light, the deepest in dark.
  final Color surface;

  /// A recessed step below the page, for window chrome and wells.
  final Color surfaceDim;

  /// A lifted step above the page, for hover surfaces and highlights.
  final Color surfaceBright;

  /// The lightest small surface: chips and control wells on a card.
  final Color surfaceContainerLowest;

  /// Cards and list sections, one soft step off the page.
  final Color surfaceContainerLow;

  /// Sheets, dialogs and grouped regions; also the window frame's shell.
  final Color surfaceContainer;

  /// Fields, bubbles, the composer and other interactive surfaces.
  final Color surfaceContainerHigh;

  /// The strongest tonal step: chips, progress tracks and code wells.
  final Color surfaceContainerHighest;

  /// Primary text and structure.
  final Color onSurface;

  /// Secondary text: onSurface at reduced strength.
  final Color onSurfaceVariant;

  /// Control glyphs and focus affordances — never a region separator.
  final Color outline;

  /// Quiet control edge, only for tracks and disabled shapes.
  final Color outlineVariant;

  /// Sunrise amber. The one accent.
  final Color primary;
  final Color onPrimary;
  final Color primaryContainer;
  final Color onPrimaryContainer;
  final Color secondaryContainer;
  final Color onSecondaryContainer;
  final Color error;
  final Color onError;
  final Color errorContainer;
  final Color onErrorContainer;
  final Color inverseSurface;
  final Color onInverseSurface;
  final Color inversePrimary;

  /// Kept for elevation systems that still ask; the app itself is flat.
  final Color shadow;
  final Color scrim;

  /// The default daylight look: cool dawn paper, five tonal steps.
  static const light = PersynthPalette(
    surface: Color(0xFFF4F6F9),
    surfaceDim: Color(0xFFDDE3EA),
    surfaceBright: Color(0xFFFCFDFE),
    surfaceContainerLowest: Color(0xFFFFFFFF),
    surfaceContainerLow: Color(0xFFECF0F5),
    surfaceContainer: Color(0xFFE4E9EF),
    surfaceContainerHigh: Color(0xFFDCE2E9),
    surfaceContainerHighest: Color(0xFFD2DAE2),
    onSurface: Color(0xFF1E232A),
    onSurfaceVariant: Color(0xFF68707A),
    outline: Color(0xFF88909A),
    outlineVariant: Color(0xFFCCD3DB),
    primary: Color(0xFFD97706),
    onPrimary: Color(0xFF221805),
    primaryContainer: Color(0xFFF3DFC0),
    onPrimaryContainer: Color(0xFF7A4300),
    secondaryContainer: Color(0xFFE8DCC8),
    onSecondaryContainer: Color(0xFF5B3C12),
    error: Color(0xFFB3402A),
    onError: Color(0xFFFFFFFF),
    errorContainer: Color(0xFFF3DAD4),
    onErrorContainer: Color(0xFF7A2414),
    inverseSurface: Color(0xFF2A3038),
    onInverseSurface: Color(0xFFF4F6F9),
    inversePrimary: Color(0xFFFBD38D),
    shadow: Color(0xFF1E232A),
    scrim: Color(0xFF000000),
  );

  /// Dusk look — same ladder, tones reversed, accent lifted for contrast.
  static const dark = PersynthPalette(
    surface: Color(0xFF12151A),
    surfaceDim: Color(0xFF0C0F13),
    surfaceBright: Color(0xFF2D343E),
    surfaceContainerLowest: Color(0xFF0D1014),
    surfaceContainerLow: Color(0xFF181C22),
    surfaceContainer: Color(0xFF1E232A),
    surfaceContainerHigh: Color(0xFF252B33),
    surfaceContainerHighest: Color(0xFF2E3540),
    onSurface: Color(0xFFE8ECF1),
    onSurfaceVariant: Color(0xFF98A0AB),
    outline: Color(0xFF707985),
    outlineVariant: Color(0xFF343C47),
    primary: Color(0xFFF59E0B),
    onPrimary: Color(0xFF1C1304),
    primaryContainer: Color(0xFF463314),
    onPrimaryContainer: Color(0xFFFBD38D),
    secondaryContainer: Color(0xFF3A3022),
    onSecondaryContainer: Color(0xFFEED8B6),
    error: Color(0xFFE06A50),
    onError: Color(0xFF290B05),
    errorContainer: Color(0xFF4A2119),
    onErrorContainer: Color(0xFFFFB4A2),
    inverseSurface: Color(0xFFE8ECF1),
    onInverseSurface: Color(0xFF1A1F25),
    inversePrimary: Color(0xFFD97706),
    shadow: Color(0xFF000000),
    scrim: Color(0xFF000000),
  );
}

/// Builds the single app theme for [brightness]. Every screen reads from
/// this one source; nothing in the app hardcodes a color.
ThemeData buildPersynthTheme(Brightness brightness) {
  final p = brightness == Brightness.dark
      ? PersynthPalette.dark
      : PersynthPalette.light;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: p.primary,
    onPrimary: p.onPrimary,
    primaryContainer: p.primaryContainer,
    onPrimaryContainer: p.onPrimaryContainer,
    secondary: p.onSurfaceVariant,
    onSecondary: p.surface,
    secondaryContainer: p.secondaryContainer,
    onSecondaryContainer: p.onSecondaryContainer,
    tertiary: p.onSurfaceVariant,
    onTertiary: p.surface,
    tertiaryContainer: p.surfaceContainerHigh,
    onTertiaryContainer: p.onSurface,
    error: p.error,
    onError: p.onError,
    errorContainer: p.errorContainer,
    onErrorContainer: p.onErrorContainer,
    surface: p.surface,
    onSurface: p.onSurface,
    surfaceDim: p.surfaceDim,
    surfaceBright: p.surfaceBright,
    surfaceContainerLowest: p.surfaceContainerLowest,
    surfaceContainerLow: p.surfaceContainerLow,
    surfaceContainer: p.surfaceContainer,
    surfaceContainerHigh: p.surfaceContainerHigh,
    surfaceContainerHighest: p.surfaceContainerHighest,
    outline: p.outline,
    outlineVariant: p.outlineVariant,
    inverseSurface: p.inverseSurface,
    onInverseSurface: p.onInverseSurface,
    inversePrimary: p.inversePrimary,
    surfaceTint: Colors.transparent,
    shadow: p.shadow,
    scrim: p.scrim,
    onSurfaceVariant: p.onSurfaceVariant,
  );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    fontFamily: PersynthFonts.sans,
    scaffoldBackgroundColor: p.surface,
    canvasColor: p.surface,
    shadowColor: Colors.transparent,
    iconTheme: IconThemeData(color: p.onSurfaceVariant),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: p.primary,
      selectionColor: p.primary.withValues(alpha: 0.24),
      selectionHandleColor: p.primary,
    ),
  );

  final textTheme = base.textTheme
      .apply(fontFamily: PersynthFonts.sans)
      .copyWith(
        displaySmall: base.textTheme.displaySmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
        ),
        headlineMedium: base.textTheme.headlineMedium?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        headlineSmall: base.textTheme.headlineSmall?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
          height: 1.25,
        ),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
          height: 1.3,
        ),
        titleSmall: base.textTheme.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          height: 1.3,
        ),
        bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.45),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(
          height: 1.45,
          fontSize: 13.5,
        ),
        bodySmall: base.textTheme.bodySmall?.copyWith(
          fontSize: 12,
          height: 1.4,
          color: p.onSurfaceVariant,
        ),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
        labelMedium: base.textTheme.labelMedium?.copyWith(
          fontSize: 11.5,
          letterSpacing: 0.2,
          color: p.onSurfaceVariant,
        ),
        labelSmall: base.textTheme.labelSmall?.copyWith(
          fontFamily: PersynthFonts.sans,
          fontSize: 11,
          letterSpacing: 0.2,
          fontWeight: FontWeight.w500,
          color: p.onSurfaceVariant,
        ),
      );

  // Resting inputs are tonal first: the fill carries the shape, never an
  // outline. Only `border`/`focusedBorder` are set globally (not
  // `enabledBorder`) so a field that opts out with `InputBorder.none` — the
  // composer and the pet's message well — keeps its own borderless shape.
  const inputBorder = OutlineInputBorder(
    borderRadius: SolRadius.inputRadius,
    borderSide: BorderSide.none,
  );
  final errorInputBorder = OutlineInputBorder(
    borderRadius: SolRadius.inputRadius,
    borderSide: BorderSide(color: p.error, width: 1.2),
  );

  final controlShape = RoundedRectangleBorder(
    borderRadius: SolRadius.controlRadius,
  );
  final menuShape = RoundedRectangleBorder(borderRadius: SolRadius.menuRadius);
  final cardShape = RoundedRectangleBorder(borderRadius: SolRadius.cardRadius);

  return base.copyWith(
    textTheme: textTheme,
    appBarTheme: AppBarThemeData(
      // Bars float on the page's own paper; separation comes from the tonal
      // regions below, never from an elevation or a rule.
      backgroundColor: Colors.transparent,
      foregroundColor: p.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
      centerTitle: false,
      toolbarHeight: 60,
      titleSpacing: SolSpace.lg,
      actionsPadding: const EdgeInsets.only(right: SolSpace.sm),
      iconTheme: IconThemeData(color: p.onSurfaceVariant),
      actionsIconTheme: IconThemeData(color: p.onSurfaceVariant),
      titleTextStyle: textTheme.titleLarge?.copyWith(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: p.onSurface,
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: p.primary,
      unselectedLabelColor: p.onSurfaceVariant,
      indicatorColor: p.primary,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
      splashBorderRadius: BorderRadius.circular(SolRadius.sm),
      labelStyle: textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
      unselectedLabelStyle: textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: Colors.transparent,
      labelType: NavigationRailLabelType.none,
      indicatorColor: p.secondaryContainer,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      selectedIconTheme: IconThemeData(color: p.onSurface),
      unselectedIconTheme: IconThemeData(color: p.onSurfaceVariant),
      selectedLabelTextStyle: textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w700,
        color: p.onSurface,
      ),
      unselectedLabelTextStyle: textTheme.labelMedium?.copyWith(
        fontWeight: FontWeight.w500,
        color: p.onSurfaceVariant,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: Colors.transparent,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysHide,
      indicatorColor: p.secondaryContainer,
      indicatorShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? p.onSurface
              : p.onSurfaceVariant,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      // Cards are one soft tonal step off the page. Separation comes from
      // tone and the gutter, not from a shadow or an outline.
      color: p.surfaceContainerLow,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: cardShape,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.primary,
        foregroundColor: p.onPrimary,
        disabledBackgroundColor: p.surfaceContainerHighest,
        disabledForegroundColor: p.onSurfaceVariant,
        minimumSize: const Size(64, SolSpace.control),
        padding: SolInsets.control,
        shape: controlShape,
        textStyle: const TextStyle(
          fontFamily: PersynthFonts.sans,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        animationDuration: const Duration(milliseconds: 180),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 0,
        backgroundColor: p.surfaceContainerHigh,
        foregroundColor: p.onSurface,
        disabledBackgroundColor: p.surfaceContainerHighest,
        disabledForegroundColor: p.onSurfaceVariant,
        minimumSize: const Size(64, SolSpace.control),
        padding: SolInsets.control,
        shape: controlShape,
        textStyle: const TextStyle(
          fontFamily: PersynthFonts.sans,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        animationDuration: const Duration(milliseconds: 180),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      // A bordered button would be the one outline left in a borderless UI:
      // the secondary action is tonal instead, same shape as the primary.
      style: OutlinedButton.styleFrom(
        backgroundColor: p.surfaceContainerHigh,
        foregroundColor: p.onSurface,
        disabledBackgroundColor: p.surfaceContainerHighest,
        disabledForegroundColor: p.onSurfaceVariant,
        side: BorderSide.none,
        minimumSize: const Size(64, SolSpace.control),
        padding: SolInsets.control,
        shape: controlShape,
        textStyle: const TextStyle(
          fontFamily: PersynthFonts.sans,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        animationDuration: const Duration(milliseconds: 180),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.primary,
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(
          horizontal: SolSpace.lg,
          vertical: SolSpace.md,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SolRadius.md),
        ),
        textStyle: const TextStyle(
          fontFamily: PersynthFonts.sans,
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
        ),
        animationDuration: const Duration(milliseconds: 180),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surfaceContainerHigh,
      hintStyle: textTheme.bodyMedium?.copyWith(
        color: p.onSurfaceVariant.withValues(alpha: 0.78),
      ),
      contentPadding: SolInsets.input,
      border: inputBorder,
      focusedBorder: inputBorder,
      errorBorder: errorInputBorder,
      focusedErrorBorder: errorInputBorder,
      labelStyle: textTheme.bodyMedium?.copyWith(color: p.onSurfaceVariant),
      floatingLabelStyle: textTheme.bodyMedium?.copyWith(
        color: p.primary,
        fontWeight: FontWeight.w600,
      ),
      helperStyle: textTheme.bodySmall?.copyWith(color: p.onSurfaceVariant),
      errorStyle: textTheme.bodySmall?.copyWith(color: p.error),
      iconColor: p.onSurfaceVariant,
      prefixIconColor: p.onSurfaceVariant,
      suffixIconColor: p.onSurfaceVariant,
      prefixStyle: textTheme.bodyMedium?.copyWith(color: p.onSurface),
      suffixStyle: textTheme.bodyMedium?.copyWith(color: p.onSurfaceVariant),
    ),
    listTileTheme: ListTileThemeData(
      minLeadingWidth: 40,
      contentPadding: const EdgeInsets.symmetric(horizontal: SolSpace.xl),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.sm),
      ),
      selectedTileColor: p.secondaryContainer.withValues(alpha: 0.55),
      iconColor: p.onSurfaceVariant,
      textColor: p.onSurface,
      titleTextStyle: textTheme.bodyLarge?.copyWith(
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: p.onSurface,
      ),
      subtitleTextStyle: textTheme.bodySmall?.copyWith(
        color: p.onSurfaceVariant,
        height: 1.4,
      ),
      leadingAndTrailingTextStyle: textTheme.labelMedium?.copyWith(
        color: p.onSurfaceVariant,
      ),
    ),
    expansionTileTheme: ExpansionTileThemeData(
      tilePadding: const EdgeInsets.symmetric(
        horizontal: SolSpace.xl,
        vertical: SolSpace.xs,
      ),
      childrenPadding: const EdgeInsets.only(bottom: SolSpace.sm),
      // A rounded shape has no side, so an open ExpansionTile paints no rules
      // under its header.
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.sm),
      ),
      collapsedShape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.sm),
      ),
      iconColor: p.onSurfaceVariant,
      collapsedIconColor: p.onSurfaceVariant,
      textColor: p.onSurface,
      collapsedTextColor: p.onSurface,
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.surfaceContainerHigh,
      selectedColor: p.primaryContainer,
      secondarySelectedColor: p.primaryContainer,
      // Tonal chips: the fill carries the shape, no outline.
      side: BorderSide.none,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.chip),
      ),
      labelPadding: const EdgeInsets.symmetric(horizontal: SolSpace.sm),
      labelStyle: textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
        color: p.onSurface,
      ),
      secondaryLabelStyle: textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w500,
        color: p.onPrimaryContainer,
      ),
      iconTheme: IconThemeData(size: 18, color: p.onSurfaceVariant),
      checkmarkColor: p.onPrimaryContainer,
    ),
    dialogTheme: DialogThemeData(
      // Dialogs carry the mid tier so cards on them stay visible.
      backgroundColor: p.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: SolRadius.dialogRadius),
      insetPadding: const EdgeInsets.symmetric(
        horizontal: SolSpace.xxl,
        vertical: SolSpace.xxl,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        SolSpace.xl,
        0,
        SolSpace.xl,
        SolSpace.lg,
      ),
      titleTextStyle: textTheme.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: p.onSurface,
      ),
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: p.onSurfaceVariant,
        height: 1.5,
      ),
      iconColor: p.primary,
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.surfaceContainer,
      modalBackgroundColor: p.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      modalElevation: 0,
      shape: const RoundedRectangleBorder(borderRadius: SolRadius.sheetRadius),
      dragHandleColor: p.onSurfaceVariant.withValues(alpha: 0.4),
      clipBehavior: Clip.antiAlias,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.inverseSurface,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: p.onInverseSurface,
      ),
      actionTextColor: p.inversePrimary,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(SolRadius.md),
      ),
      insetPadding: const EdgeInsets.fromLTRB(
        SolSpace.xl,
        0,
        SolSpace.xl,
        SolSpace.lg,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      shape: menuShape,
      menuPadding: const EdgeInsets.symmetric(vertical: SolSpace.sm),
      textStyle: textTheme.bodyMedium?.copyWith(color: p.onSurface),
    ),
    menuTheme: MenuThemeData(
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(p.surfaceContainerLow),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        elevation: const WidgetStatePropertyAll(0),
        shape: WidgetStatePropertyAll<OutlinedBorder>(menuShape),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(vertical: SolSpace.sm),
        ),
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: p.inverseSurface,
        borderRadius: BorderRadius.circular(SolRadius.sm),
      ),
      padding: const EdgeInsets.symmetric(
        horizontal: SolSpace.sm,
        vertical: SolSpace.xs,
      ),
      textStyle: textTheme.labelSmall?.copyWith(color: p.onInverseSurface),
      waitDuration: const Duration(milliseconds: 400),
      exitDuration: const Duration(milliseconds: 100),
    ),
    dividerTheme: const DividerThemeData(
      // The design has no rules: a stray divider must never paint a line.
      color: Colors.transparent,
      thickness: 0,
      space: 0,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thickness: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.hovered) ? 8 : 4,
      ),
      radius: const Radius.circular(SolRadius.pill),
      thumbColor: WidgetStatePropertyAll(
        p.onSurfaceVariant.withValues(alpha: 0.35),
      ),
      trackColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: p.primary,
      linearTrackColor: p.surfaceContainerHighest,
      circularTrackColor: p.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(SolRadius.pill),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: p.primary,
      inactiveTrackColor: p.surfaceContainerHighest,
      thumbColor: p.primary,
      overlayColor: p.primary.withValues(alpha: 0.12),
    ),
    checkboxTheme: CheckboxThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      side: BorderSide.none,
      fillColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return p.primary;
        return p.surfaceContainerHighest;
      }),
      checkColor: WidgetStatePropertyAll(p.onPrimary),
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return p.primary;
        return p.surfaceContainerHighest;
      }),
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return p.onPrimary;
        return p.onSurfaceVariant;
      }),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: SolSpace.lg, vertical: SolSpace.md),
        ),
        minimumSize: const WidgetStatePropertyAll(Size(64, 44)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(SolRadius.md),
          ),
        ),
        side: const WidgetStatePropertyAll(BorderSide.none),
        textStyle: WidgetStatePropertyAll(
          textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    ),
  );
}
