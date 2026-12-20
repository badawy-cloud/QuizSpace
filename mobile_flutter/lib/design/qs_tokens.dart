import 'package:flutter/material.dart';

import 'qs_fonts.dart';

/// Design tokens: paper, ink and brass, for the whole app.
///
/// Phase 3 (Slice A) promoted the games family's letterpress material to
/// the app family — Flutter is the original, not a port of the web's
/// petrol surfaces. Petrol/teal/coral retire as surface colours (petrol
/// survives only inside the logo art). The semantic roles are the new
/// names ([paper], [ink], [brass], [primaryFill]…); the legacy field names
/// ([canvas], [surface], [primary], [coral]…) stay, remapped onto the same
/// sheet, so a screen that has not been swept yet still reads correctly
/// and migration is per-screen visual review, not a flag day. New code
/// reads the semantic roles.
///
/// Contrast, checked: ink on paper 10.9:1 light / cream on ink-black
/// 14.2:1 dark; inkSoft 7.2 / 9.2; brick and success clear 4.5:1 on paper
/// in both. Brass on light paper is 3.2:1 — an accent for rims, edges and
/// large marks, never small body text in light mode; readable brass text
/// in light is [brassDeep] (4.9:1), and [accent] carries that role per
/// brightness so callers never branch.
@immutable
class QsTokens extends ThemeExtension<QsTokens> {
  const QsTokens({
    required this.isDark,
    required this.paper,
    required this.paperRaised,
    required this.paperDeep,
    required this.paperLifted,
    required this.ink,
    required this.inkSoft,
    required this.inkFaint,
    required this.brass,
    required this.brassBright,
    required this.brassDeep,
    required this.brick,
    required this.success,
    required this.line,
    required this.lineStrong,
    required this.marker,
    required this.shadowHard,
    required this.scrim,
    required this.onInk,
    required this.onBrass,
    required this.primaryFill,
    required this.onPrimary,
    required this.game,
  });

  final bool isDark;

  // --- Semantic roles (new code reads these) ---

  /// The sheet the screen is printed on.
  final Color paper;

  /// Tiles and cards lifted off the sheet.
  final Color paperRaised;

  /// Slots and wells pressed into the sheet.
  final Color paperDeep;

  /// A step above [paperRaised] for quiet fills and skeletons: the deep
  /// tint in light, a lifted ink-green in dark, where [paperDeep] would
  /// vanish into the canvas.
  final Color paperLifted;

  /// Primary text and headers.
  final Color ink;

  /// Secondary text that is still read.
  final Color inkSoft;

  /// Labels and captions.
  final Color inkFaint;

  /// Rims, edges and logo strokes. Accent only in light — never small text.
  final Color brass;

  /// The brass that catches light: focus rings, locked marks, confetti.
  final Color brassBright;

  /// Brass dark enough to read as text on light paper; in dark it is the
  /// plain brass, which already reads there.
  final Color brassDeep;

  /// Danger, wrong answers, hearts — muted, never neon.
  final Color brick;

  final Color success;

  /// Hairlines on paper.
  final Color line;

  /// Edges that must hold a tile's shape.
  final Color lineStrong;

  /// The marker stroke behind a highlighted word.
  final Color marker;

  /// The letterpress offset shadow's colour.
  final Color shadowHard;

  /// Behind sheets and dialogs: 32% ink in light, 65% near-black in dark,
  /// where a light scrim would barely change the page.
  final Color scrim;

  /// Text sitting on an [ink] fill.
  final Color onInk;

  /// Text sitting on a [brass] fill.
  final Color onBrass;

  /// The hero action's fill: ink in light, brass in dark. The tokens carry
  /// the role so the widget never branches on brightness.
  final Color primaryFill;

  /// Text on [primaryFill].
  final Color onPrimary;

  /// Readable accent text/icon colour per brightness ([brassDeep] in
  /// light, [brassBright] in dark).
  Color get accent => isDark ? brassBright : brassDeep;

  /// The letterpress shadow: a hard offset with no blur, like a stamped
  /// block. Tiles sit on `dy: 3`, cards on `dx: 3, dy: 3`.
  List<BoxShadow> hardShadow({double dx = 3, double dy = 3}) => [
        BoxShadow(color: shadowHard, offset: Offset(dx, dy)),
      ];

  /// The games palette for this brightness. Same sheet, same values — the
  /// arcade and the app are one material now, and the nested token stays
  /// so game widgets keep reading `context.qs.game` unchanged.
  final QsGameTokens game;

  /// Light sheet: cream paper, deep ink-green.
  static const light = QsTokens(
    isDark: false,
    paper: Color(0xFFF7F0DF),
    paperRaised: Color(0xFFFCF7EA),
    paperDeep: Color(0xFFEFE3C8),
    paperLifted: Color(0xFFEFE3C8),
    ink: Color(0xFF123B2F),
    inkSoft: Color(0xFF2E5748),
    inkFaint: Color(0xFF5C7568),
    brass: Color(0xFFA87F33),
    brassBright: Color(0xFFC9A24B),
    brassDeep: Color(0xFF86621F),
    brick: Color(0xFFB3402A),
    success: Color(0xFF1E7A4F),
    line: Color(0x29123B2F),
    lineStrong: Color(0x57123B2F),
    marker: Color(0x73C9A24B),
    shadowHard: Color(0x47123B2F),
    scrim: Color(0x52123B2F),
    onInk: Color(0xFFF7F0DF),
    onBrass: Color(0xFF123B2F),
    primaryFill: Color(0xFF123B2F),
    onPrimary: Color(0xFFF7F0DF),
    game: QsGameTokens.light,
  );

  /// Dark sheet: ink-green black paper, cream ink, brighter brass.
  static const dark = QsTokens(
    isDark: true,
    paper: Color(0xFF0B1E17),
    paperRaised: Color(0xFF12291F),
    paperDeep: Color(0xFF08150F),
    paperLifted: Color(0xFF1A3527),
    ink: Color(0xFFF1E8D2),
    inkSoft: Color(0xFFC9BC9C),
    inkFaint: Color(0xFF9AA88F),
    brass: Color(0xFFD4AF5A),
    brassBright: Color(0xFFE8C97E),
    brassDeep: Color(0xFFD4AF5A),
    brick: Color(0xFFE07856),
    success: Color(0xFF4CC38A),
    line: Color(0x29F1E8D2),
    lineStrong: Color(0x5CF1E8D2),
    marker: Color(0x61D4AF5A),
    shadowHard: Color(0x8C000000),
    scrim: Color(0xA6020A07),
    onInk: Color(0xFF0B1E17),
    onBrass: Color(0xFF0B1E17),
    primaryFill: Color(0xFFD4AF5A),
    onPrimary: Color(0xFF0B1E17),
    game: QsGameTokens.dark,
  );

  @override
  QsTokens copyWith({bool? isDark}) {
    if (isDark == null || isDark == this.isDark) return this;
    return isDark ? QsTokens.dark : QsTokens.light;
  }

  @override
  QsTokens lerp(ThemeExtension<QsTokens>? other, double t) {
    if (other is! QsTokens) return this;
    return t < .5 ? this : other;
  }
}

/// The games family's palette: paper, ink and brass letterpress.
///
/// The native twin of the web's `--qs-*` tokens in
/// `src/components/games/games.css`, value for value, so a Flutter game room
/// and its web twin are the same sheet. One token set, two themes: light is
/// cream paper under deep ink-green; dark is the same sheet after hours —
/// ink-green black paper, cream ink, brighter brass. A game widget paints
/// with these names only and never branches on brightness; where the two
/// themes genuinely differ in *role* (the hero button is ink-filled in
/// light, brass-filled in dark) the token carries the role ([primaryFill])
/// instead of the widget carrying the branch.
///
/// Contrast, checked: ink on paper 10.9:1 light / 14.2:1 dark; inkSoft on
/// paper 7.2 / 9.2; brick and success clear 4.5:1 on paper in both. Brass
/// on light paper is 3.2:1 — an accent for rims, edges and large marks,
/// never small body text in light mode.
@immutable
class QsGameTokens {
  const QsGameTokens({
    required this.paper,
    required this.paperRaised,
    required this.paperDeep,
    required this.ink,
    required this.inkSoft,
    required this.inkFaint,
    required this.brass,
    required this.brassBright,
    required this.brick,
    required this.success,
    required this.line,
    required this.lineStrong,
    required this.marker,
    required this.shadowHard,
    required this.scrim,
    required this.onInk,
    required this.onBrass,
    required this.primaryFill,
    required this.onPrimary,
  });

  /// The sheet a game room is printed on (`--qs-paper`).
  final Color paper;

  /// Tiles and cards lifted off the sheet (`--qs-paper-raised`).
  final Color paperRaised;

  /// Slots and wells pressed into the sheet (`--qs-paper-deep`).
  final Color paperDeep;

  /// Primary text and headers (`--qs-ink`).
  final Color ink;

  /// Secondary text that is still read (`--qs-ink-soft`).
  final Color inkSoft;

  /// Labels and captions (`--qs-ink-faint`).
  final Color inkFaint;

  /// Rims, edges and logo strokes (`--qs-brass`).
  final Color brass;

  /// The brass that catches light: focus rings, locked letters, confetti.
  final Color brassBright;

  /// Hearts, wrong answers, the stamp — muted, never neon (`--qs-brick`).
  final Color brick;

  /// Correct answers and matched pairs (`--qs-success`).
  final Color success;

  /// Hairlines on paper (`--qs-line`).
  final Color line;

  /// Edges that must hold a tile's shape (`--qs-line-strong`).
  final Color lineStrong;

  /// The marker stroke behind a highlighted word (`--qs-marker`).
  final Color marker;

  /// The letterpress offset shadow's colour (`--qs-shadow-hard`).
  final Color shadowHard;

  /// Behind end-of-game panels (`--qs-scrim`): 32% in light, deeper in
  /// dark, where a light scrim would barely change the page.
  final Color scrim;

  /// Text sitting on an [ink] fill (`--qs-on-ink`).
  final Color onInk;

  /// Text sitting on a [brass] fill (`--qs-on-brass`).
  final Color onBrass;

  /// The hero button's fill: ink in light, brass in dark, as on the web.
  final Color primaryFill;

  /// Text on [primaryFill].
  final Color onPrimary;

  /// Light sheet: cream paper, deep ink-green.
  static const light = QsGameTokens(
    paper: Color(0xFFF7F0DF),
    paperRaised: Color(0xFFFCF7EA),
    paperDeep: Color(0xFFEFE3C8),
    ink: Color(0xFF123B2F),
    inkSoft: Color(0xFF2E5748),
    inkFaint: Color(0xFF5C7568),
    brass: Color(0xFFA87F33),
    brassBright: Color(0xFFC9A24B),
    brick: Color(0xFFB3402A),
    success: Color(0xFF1E7A4F),
    line: Color(0x29123B2F),
    lineStrong: Color(0x57123B2F),
    marker: Color(0x73C9A24B),
    shadowHard: Color(0x47123B2F),
    scrim: Color(0x52123B2F),
    onInk: Color(0xFFF7F0DF),
    onBrass: Color(0xFF123B2F),
    primaryFill: Color(0xFF123B2F),
    onPrimary: Color(0xFFF7F0DF),
  );

  /// Dark sheet: ink-green black paper, cream ink, brighter brass.
  static const dark = QsGameTokens(
    paper: Color(0xFF0B1E17),
    paperRaised: Color(0xFF12291F),
    paperDeep: Color(0xFF08150F),
    ink: Color(0xFFF1E8D2),
    inkSoft: Color(0xFFC9BC9C),
    inkFaint: Color(0xFF9AA88F),
    brass: Color(0xFFD4AF5A),
    brassBright: Color(0xFFE8C97E),
    brick: Color(0xFFE07856),
    success: Color(0xFF4CC38A),
    line: Color(0x29F1E8D2),
    lineStrong: Color(0x5CF1E8D2),
    marker: Color(0x61D4AF5A),
    shadowHard: Color(0x8C000000),
    scrim: Color(0xAD020A07),
    onInk: Color(0xFF0B1E17),
    onBrass: Color(0xFF0B1E17),
    primaryFill: Color(0xFFD4AF5A),
    onPrimary: Color(0xFF0B1E17),
  );

  /// The letterpress shadow: a hard offset with no blur, like a stamped
  /// block. Tiles sit on `dy: 3`, cards on `dx: 3, dy: 3`, the lobby's
  /// station cards on `4, 4` — the web's three depths.
  List<BoxShadow> hardShadow({double dx = 3, double dy = 3}) => [
        BoxShadow(color: shadowHard, offset: Offset(dx, dy)),
      ];
}

/// Paper grain density: one deterministic dot grid, re-inked from the line
/// token so dark mode needs no second asset. `QsPaper` paints it.
abstract final class QsGrain {
  /// Dot spacing on a page sheet.
  static const double step = 9;

  /// Denser grain for covers and small stamped panels.
  static const double stepDense = 6;

  static const double dotRadius = 0.7;

  /// The line token's alpha is scaled by this, so the grain whispers.
  static const double alphaFactor = 0.35;
}

/// Radii: stamped, not bubbly. Card came down 26 → 20 in Phase 3.
abstract final class QsRadius {
  static const card = 20.0;
  static const cardLarge = 24.0;
  static const panel = 20.0;
  static const chip = 999.0;
  static const field = 999.0;
  static const tile = 16.0;
  static const nav = 23.0;
}

/// Shared spacing scale.
abstract final class QsSpace {
  static const xs = 6.0;
  static const sm = 10.0;
  static const md = 14.0;
  static const lg = 18.0;
  static const xl = 24.0;
  static const page = 16.0;

  /// Bottom scroll clearance on the main destinations, where the
  /// floating bottom bar overlays the page: the last card must be able
  /// to scroll fully clear of the bar (its height plus breathing room).
  static const bottomBarClearance = 118.0;
}

/// Letterpress elevation: a hard offset with no blur. The soft web shadow
/// is gone; a card is a stamped block on the sheet.
abstract final class QsShadow {
  static List<BoxShadow> card(bool isDark) => [
        BoxShadow(
          color: isDark ? const Color(0x8C000000) : const Color(0x47123B2F),
          offset: const Offset(3, 3),
        ),
      ];

  static List<BoxShadow> nav(bool isDark) => [
        BoxShadow(
          color: isDark ? const Color(0x8C000000) : const Color(0x47123B2F),
          offset: const Offset(0, 4),
        ),
      ];
}

/// Reads the palette from the active theme.
extension QsTokenAccess on BuildContext {
  QsTokens get qs => Theme.of(this).extension<QsTokens>() ?? QsTokens.light;

  /// The games palette for the active brightness: `context.qsGame.paper`.
  QsGameTokens get qsGame => qs.game;
}

/// Type ramp. Screen heroes and big numbers are set in the display face
/// (Baloo Bhaijaan 2, app-wide since Phase 3); everything read stays in
/// the app face. No letter-spacing anywhere — it breaks Arabic joins.
abstract final class QsType {
  static const String family = QsFont.family;
  static const String displayFamily = QsFont.displayFamily;

  /// A screen hero: the greeting, the page's one big line.
  static TextStyle hero(QsTokens t) => TextStyle(
        fontFamily: displayFamily,
        fontSize: 27,
        height: 1.3,
        fontWeight: QsFont.display,
        color: t.ink,
        decoration: TextDecoration.none,
      );

  /// A screen title.
  static TextStyle title(QsTokens t) => TextStyle(
        fontFamily: displayFamily,
        fontSize: 22,
        height: 1.3,
        fontWeight: QsFont.display,
        color: t.ink,
        decoration: TextDecoration.none,
      );

  static TextStyle cardTitle(QsTokens t) => TextStyle(
      fontFamily: family,
      fontSize: 17,
      height: 1.35,
      fontWeight: QsFont.heavy,
      color: t.ink,
      decoration: TextDecoration.none);
  static TextStyle section(QsTokens t) => TextStyle(
        fontFamily: displayFamily,
        fontSize: 20,
        height: 1.3,
        fontWeight: QsFont.display,
        color: t.ink,
        decoration: TextDecoration.none,
      );
  static TextStyle body(QsTokens t) => TextStyle(
      fontFamily: family,
      fontSize: 14,
      height: 1.6,
      fontWeight: QsFont.semiBold,
      color: t.ink,
      decoration: TextDecoration.none);
  static TextStyle small(QsTokens t) => TextStyle(
      fontFamily: family,
      fontSize: 12.5,
      height: 1.5,
      fontWeight: QsFont.semiBold,
      color: t.inkSoft,
      decoration: TextDecoration.none);
  static TextStyle micro(QsTokens t) => TextStyle(
      fontFamily: family,
      fontSize: 11.5,
      height: 1.4,
      fontWeight: QsFont.semiBold,
      color: t.inkSoft,
      decoration: TextDecoration.none);

  /// A number that carries weight: XP, coins, a score.
  static TextStyle metric(QsTokens t) => TextStyle(
        fontFamily: displayFamily,
        fontSize: 25,
        height: 1.15,
        fontWeight: QsFont.display,
        color: t.ink,
        decoration: TextDecoration.none,
      );
  static TextStyle button(QsTokens t, {Color? color}) => TextStyle(
      fontFamily: family,
      fontSize: 14.5,
      fontWeight: QsFont.heavy,
      color: color ?? t.ink,
      decoration: TextDecoration.none);
}

/// Builds the app themes from the paper/ink/brass sheet.
abstract final class QsTheme {
  static ThemeData light() => _build(QsTokens.light);

  static ThemeData dark() => _build(QsTokens.dark);

  static ThemeData _build(QsTokens t) {
    final scheme = ColorScheme.fromSeed(
      seedColor: t.brass,
      brightness: t.isDark ? Brightness.dark : Brightness.light,
    ).copyWith(
      primary: t.primaryFill,
      onPrimary: t.onPrimary,
      secondary: t.brass,
      onSecondary: t.onBrass,
      surface: t.paperRaised,
      onSurface: t.ink,
      outline: t.lineStrong,
      error: t.brick,
      onError: t.isDark ? t.paper : t.paperRaised,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: t.isDark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: t.paper,
      canvasColor: t.paper,
      fontFamily: QsType.family,
      splashFactory: InkSparkle.splashFactory,
      extensions: [t],
      textTheme: TextTheme(
        headlineMedium: QsType.hero(t),
        titleLarge: QsType.title(t),
        titleMedium: QsType.cardTitle(t),
        bodyMedium: QsType.body(t),
        bodySmall: QsType.small(t),
        labelLarge: QsType.button(t),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: t.paperRaised,
        foregroundColor: t.ink,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: QsType.cardTitle(t),
      ),
      dividerTheme: DividerThemeData(color: t.line, thickness: 1, space: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: t.paperRaised,
        hintStyle: QsType.small(t),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.lineStrong)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.lineStrong)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(QsRadius.field),
            borderSide: BorderSide(color: t.accent, width: 1.6)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: t.ink,
        contentTextStyle: QsType.body(t)
            .copyWith(color: t.paper, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(QsRadius.tile)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: t.paperRaised,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(QsRadius.card),
          side: BorderSide(color: t.lineStrong),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: t.paperRaised,
        surfaceTintColor: Colors.transparent,
        modalBarrierColor: t.scrim,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: t.accent),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? t.onPrimary : t.inkSoft,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? t.primaryFill
              : t.paperDeep,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? t.primaryFill
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(t.onPrimary),
        side: BorderSide(color: t.lineStrong, width: 1.4),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
