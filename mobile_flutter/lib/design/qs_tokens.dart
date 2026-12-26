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
/// Contrast, checked: ink on paper 11.7:1 light / 15.0:1 dark; inkSoft
/// 7.7 / 9.5; inkFaint 4.7 / 7.7; brick and success clear 4.5:1 on paper
/// in both. Brass on light paper is about 3.5:1 — an accent for rims,
/// edges and large marks, never small body text in light mode; readable
/// brass text in light is [brassDeep] (5.2:1), and [accent] carries that
/// role per brightness so callers never branch.
/// The accent family the person picked in settings. Brass is the house
/// sheet; orange and turquoise are the auth waves' two colours, offered
/// as accents so the first screen and the app can match; brick is the
/// stamp red, softened. The choice re-inks the brass roles only — paper
/// and ink never move, so every screen stays the same sheet.
enum QsAccent { brass, orange, turquoise, brick }

extension QsAccentChoice on QsAccent {
  /// Arabic name, as settings and the review sheet print it.
  String get label => switch (this) {
        QsAccent.brass => 'النحاسي',
        QsAccent.orange => 'البرتقالي',
        QsAccent.turquoise => 'الفيروزي',
        QsAccent.brick => 'الطوبي',
      };

  String get storageValue => name;

  /// Tolerant parse: anything unrecognised is the house brass.
  static QsAccent parseStored(String? value) => switch (value) {
        'orange' => QsAccent.orange,
        'turquoise' => QsAccent.turquoise,
        'brick' => QsAccent.brick,
        _ => QsAccent.brass,
      };

  /// The swatch colour for a picker dot or a wave layer, per brightness.
  Color swatch({required bool isDark}) =>
      _QsAccentPalette.of(this, isDark: isDark).base;
}

/// One accent's three brass-role values for one brightness. [deep] is
/// the readable-on-light-paper step; in dark the bright step carries
/// that role, exactly as brass itself does.
@immutable
class _QsAccentPalette {
  const _QsAccentPalette(this.base, this.bright, this.deep);

  final Color base;
  final Color bright;
  final Color deep;

  static _QsAccentPalette of(QsAccent accent, {required bool isDark}) {
    if (isDark) {
      return switch (accent) {
        QsAccent.brass => const _QsAccentPalette(
            Color(0xFFD4AF5A), Color(0xFFE8C97E), Color(0xFFD4AF5A)),
        QsAccent.orange => const _QsAccentPalette(
            Color(0xFFE8833A), Color(0xFFF6A55C), Color(0xFFE8833A)),
        QsAccent.turquoise => const _QsAccentPalette(
            Color(0xFF2AB7B5), Color(0xFF5ED3CF), Color(0xFF2AB7B5)),
        QsAccent.brick => const _QsAccentPalette(
            Color(0xFFE07856), Color(0xFFF09A7E), Color(0xFFE07856)),
      };
    }
    return switch (accent) {
      QsAccent.brass => const _QsAccentPalette(
          Color(0xFFA87F33), Color(0xFFC9A24B), Color(0xFF86621F)),
      QsAccent.orange => const _QsAccentPalette(
          Color(0xFFD96C27), Color(0xFFF08A3C), Color(0xFFA84E12)),
      QsAccent.turquoise => const _QsAccentPalette(
          Color(0xFF0E9594), Color(0xFF2AB7B5), Color(0xFF076B6E)),
      QsAccent.brick => const _QsAccentPalette(
          Color(0xFFB3402A), Color(0xFFD96A4E), Color(0xFF94331F)),
    };
  }
}

@immutable
class QsTokens extends ThemeExtension<QsTokens> {
  const QsTokens({
    required this.isDark,
    this.accentChoice = QsAccent.brass,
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

  /// Which accent family re-inked the brass roles of this sheet.
  final QsAccent accentChoice;

  // --- Semantic roles (new code reads these) ---

  /// The sheet the screen is printed on.
  final Color paper;

  /// Tiles and cards lifted off the sheet.
  final Color paperRaised;

  /// Slots and wells pressed into the sheet.
  final Color paperDeep;

  /// A step above [paperRaised] for quiet fills and skeletons: the deep
  /// tint in light, a lifted charcoal in dark, where [paperDeep] would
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

  /// The soft-login shadow: layered blur instead of the letterpress
  /// offset, for the auth sheet only (soft shadows + micro-interactions
  /// inspo). Same ink, diffused — the rest of the app keeps the stamp.
  /// [lift] 0 rests, 1 is the focused/hovered height.
  List<BoxShadow> softShadow({double lift = 0}) => [
        BoxShadow(
          color: ink.withValues(alpha: isDark ? 0.55 : 0.14 + 0.06 * lift),
          offset: Offset(0, 14 + 8 * lift),
          blurRadius: 34 + 14 * lift,
          spreadRadius: -12,
        ),
        BoxShadow(
          color: ink.withValues(alpha: isDark ? 0.4 : 0.08 + 0.04 * lift),
          offset: Offset(0, 5 + 3 * lift),
          blurRadius: 14 + 6 * lift,
          spreadRadius: -6,
        ),
      ];

  /// The games palette for this brightness. Same sheet, same values — the
  /// arcade and the app are one material now, and the nested token stays
  /// so game widgets keep reading `context.qs.game` unchanged.
  final QsGameTokens game;

  /// Light sheet: warm white paper, deep ink-green. The sheet whitened
  /// (2026-12-22) — the old cream read yellow beside the web's white, and
  /// white is the sheet people asked to start on.
  static const light = QsTokens(
    isDark: false,
    paper: Color(0xFFFBF8F1),
    paperRaised: Color(0xFFFFFFFF),
    paperDeep: Color(0xFFF1EAD9),
    paperLifted: Color(0xFFF1EAD9),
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
    onInk: Color(0xFFFBF8F1),
    onBrass: Color(0xFF123B2F),
    primaryFill: Color(0xFF123B2F),
    onPrimary: Color(0xFFFBF8F1),
    game: QsGameTokens.light,
  );

  /// Dark sheet: desaturated charcoal paper, warm cream ink, brighter
  /// brass. The green came out of the surfaces (2026-12-22) — a saturated
  /// ink-green black under every screen read heavy; brass and the accent
  /// carry the colour now, the paper just stays quiet.
  static const dark = QsTokens(
    isDark: true,
    paper: Color(0xFF121714),
    paperRaised: Color(0xFF1A211D),
    paperDeep: Color(0xFF0C100E),
    paperLifted: Color(0xFF232B26),
    ink: Color(0xFFEFE9DA),
    inkSoft: Color(0xFFC4BBA3),
    inkFaint: Color(0xFFA3AC9E),
    brass: Color(0xFFD4AF5A),
    brassBright: Color(0xFFE8C97E),
    brassDeep: Color(0xFFD4AF5A),
    brick: Color(0xFFE07856),
    success: Color(0xFF4CC38A),
    line: Color(0x29EFE9DA),
    lineStrong: Color(0x5CEFE9DA),
    marker: Color(0x61D4AF5A),
    shadowHard: Color(0x8C000000),
    scrim: Color(0xA6050706),
    onInk: Color(0xFF121714),
    onBrass: Color(0xFF121714),
    primaryFill: Color(0xFFD4AF5A),
    onPrimary: Color(0xFF121714),
    game: QsGameTokens.dark,
  );

  /// This sheet re-inked with [choice]: the brass roles, the marker and
  /// (in dark, where brass fills the hero action) the primary fill move;
  /// paper, ink and every other role stay. The games sheet follows, so
  /// a game room never disagrees with the app around it.
  QsTokens withAccent(QsAccent choice) {
    final palette = _QsAccentPalette.of(choice, isDark: isDark);
    return _copy(
      accentChoice: choice,
      brass: palette.base,
      brassBright: palette.bright,
      brassDeep: palette.deep,
      marker: palette.bright.withValues(alpha: isDark ? 0.38 : 0.45),
      primaryFill: isDark ? palette.base : primaryFill,
      game: game.withAccent(choice),
    );
  }

  QsTokens _copy({
    bool? isDark,
    QsAccent? accentChoice,
    Color? paper,
    Color? paperRaised,
    Color? paperDeep,
    Color? paperLifted,
    Color? ink,
    Color? inkSoft,
    Color? inkFaint,
    Color? brass,
    Color? brassBright,
    Color? brassDeep,
    Color? brick,
    Color? success,
    Color? line,
    Color? lineStrong,
    Color? marker,
    Color? shadowHard,
    Color? scrim,
    Color? onInk,
    Color? onBrass,
    Color? primaryFill,
    Color? onPrimary,
    QsGameTokens? game,
  }) {
    return QsTokens(
      isDark: isDark ?? this.isDark,
      accentChoice: accentChoice ?? this.accentChoice,
      paper: paper ?? this.paper,
      paperRaised: paperRaised ?? this.paperRaised,
      paperDeep: paperDeep ?? this.paperDeep,
      paperLifted: paperLifted ?? this.paperLifted,
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      inkFaint: inkFaint ?? this.inkFaint,
      brass: brass ?? this.brass,
      brassBright: brassBright ?? this.brassBright,
      brassDeep: brassDeep ?? this.brassDeep,
      brick: brick ?? this.brick,
      success: success ?? this.success,
      line: line ?? this.line,
      lineStrong: lineStrong ?? this.lineStrong,
      marker: marker ?? this.marker,
      shadowHard: shadowHard ?? this.shadowHard,
      scrim: scrim ?? this.scrim,
      onInk: onInk ?? this.onInk,
      onBrass: onBrass ?? this.onBrass,
      primaryFill: primaryFill ?? this.primaryFill,
      onPrimary: onPrimary ?? this.onPrimary,
      game: game ?? this.game,
    );
  }

  @override
  QsTokens copyWith({bool? isDark, QsAccent? accentChoice}) {
    var next = this;
    if (isDark != null && isDark != this.isDark) {
      // The other sheet, carrying this sheet's accent across.
      next = (isDark ? QsTokens.dark : QsTokens.light)
          .withAccent(this.accentChoice);
    }
    if (accentChoice != null && accentChoice != next.accentChoice) {
      next = next.withAccent(accentChoice);
    }
    return next;
  }

  /// A real colour lerp, so a theme or accent change cross-fades through
  /// [AnimatedTheme] instead of snapping at the halfway point. Only the
  /// discrete facts ([isDark], [accentChoice]) step at the middle.
  @override
  QsTokens lerp(ThemeExtension<QsTokens>? other, double t) {
    if (other is! QsTokens) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? b;
    return _copy(
      isDark: t < .5 ? isDark : other.isDark,
      accentChoice: t < .5 ? accentChoice : other.accentChoice,
      paper: mix(paper, other.paper),
      paperRaised: mix(paperRaised, other.paperRaised),
      paperDeep: mix(paperDeep, other.paperDeep),
      paperLifted: mix(paperLifted, other.paperLifted),
      ink: mix(ink, other.ink),
      inkSoft: mix(inkSoft, other.inkSoft),
      inkFaint: mix(inkFaint, other.inkFaint),
      brass: mix(brass, other.brass),
      brassBright: mix(brassBright, other.brassBright),
      brassDeep: mix(brassDeep, other.brassDeep),
      brick: mix(brick, other.brick),
      success: mix(success, other.success),
      line: mix(line, other.line),
      lineStrong: mix(lineStrong, other.lineStrong),
      marker: mix(marker, other.marker),
      shadowHard: mix(shadowHard, other.shadowHard),
      scrim: mix(scrim, other.scrim),
      onInk: mix(onInk, other.onInk),
      onBrass: mix(onBrass, other.onBrass),
      primaryFill: mix(primaryFill, other.primaryFill),
      onPrimary: mix(onPrimary, other.onPrimary),
      game: game.lerp(other.game, t),
    );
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
/// Contrast, checked: ink on paper 11.7:1 light / 15.0:1 dark; inkSoft on
/// paper 7.7 / 9.5; brick and success clear 4.5:1 on paper in both. Brass
/// on light paper is about 3.5:1 — an accent for rims, edges and large
/// marks, never small body text in light mode.
@immutable
class QsGameTokens {
  const QsGameTokens({
    this.isDark = false,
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

  final bool isDark;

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

  /// Light sheet: warm white paper, deep ink-green.
  static const light = QsGameTokens(
    paper: Color(0xFFFBF8F1),
    paperRaised: Color(0xFFFFFFFF),
    paperDeep: Color(0xFFF1EAD9),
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
    onInk: Color(0xFFFBF8F1),
    onBrass: Color(0xFF123B2F),
    primaryFill: Color(0xFF123B2F),
    onPrimary: Color(0xFFFBF8F1),
  );

  /// Dark sheet: desaturated charcoal paper, warm cream ink, brighter brass.
  static const dark = QsGameTokens(
    isDark: true,
    paper: Color(0xFF121714),
    paperRaised: Color(0xFF1A211D),
    paperDeep: Color(0xFF0C100E),
    ink: Color(0xFFEFE9DA),
    inkSoft: Color(0xFFC4BBA3),
    inkFaint: Color(0xFFA3AC9E),
    brass: Color(0xFFD4AF5A),
    brassBright: Color(0xFFE8C97E),
    brick: Color(0xFFE07856),
    success: Color(0xFF4CC38A),
    line: Color(0x29EFE9DA),
    lineStrong: Color(0x5CEFE9DA),
    marker: Color(0x61D4AF5A),
    shadowHard: Color(0x8C000000),
    scrim: Color(0xAD050706),
    onInk: Color(0xFF121714),
    onBrass: Color(0xFF121714),
    primaryFill: Color(0xFFD4AF5A),
    onPrimary: Color(0xFF121714),
  );

  /// The letterpress shadow: a hard offset with no blur, like a stamped
  /// block. Tiles sit on `dy: 3`, cards on `dx: 3, dy: 3`, the lobby's
  /// station cards on `4, 4` — the web's three depths.
  List<BoxShadow> hardShadow({double dx = 3, double dy = 3}) => [
        BoxShadow(color: shadowHard, offset: Offset(dx, dy)),
      ];

  /// The games sheet re-inked with the app's accent choice; see
  /// [QsTokens.withAccent].
  QsGameTokens withAccent(QsAccent choice) {
    final palette = _QsAccentPalette.of(choice, isDark: isDark);
    return _copy(
      brass: palette.base,
      brassBright: palette.bright,
      marker: palette.bright.withValues(alpha: isDark ? 0.38 : 0.45),
      primaryFill: isDark ? palette.base : primaryFill,
    );
  }

  QsGameTokens _copy({
    bool? isDark,
    Color? paper,
    Color? paperRaised,
    Color? paperDeep,
    Color? ink,
    Color? inkSoft,
    Color? inkFaint,
    Color? brass,
    Color? brassBright,
    Color? brick,
    Color? success,
    Color? line,
    Color? lineStrong,
    Color? marker,
    Color? shadowHard,
    Color? scrim,
    Color? onInk,
    Color? onBrass,
    Color? primaryFill,
    Color? onPrimary,
  }) {
    return QsGameTokens(
      isDark: isDark ?? this.isDark,
      paper: paper ?? this.paper,
      paperRaised: paperRaised ?? this.paperRaised,
      paperDeep: paperDeep ?? this.paperDeep,
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      inkFaint: inkFaint ?? this.inkFaint,
      brass: brass ?? this.brass,
      brassBright: brassBright ?? this.brassBright,
      brick: brick ?? this.brick,
      success: success ?? this.success,
      line: line ?? this.line,
      lineStrong: lineStrong ?? this.lineStrong,
      marker: marker ?? this.marker,
      shadowHard: shadowHard ?? this.shadowHard,
      scrim: scrim ?? this.scrim,
      onInk: onInk ?? this.onInk,
      onBrass: onBrass ?? this.onBrass,
      primaryFill: primaryFill ?? this.primaryFill,
      onPrimary: onPrimary ?? this.onPrimary,
    );
  }

  QsGameTokens lerp(QsGameTokens other, double t) {
    Color mix(Color a, Color b) => Color.lerp(a, b, t) ?? b;
    return _copy(
      isDark: t < .5 ? isDark : other.isDark,
      paper: mix(paper, other.paper),
      paperRaised: mix(paperRaised, other.paperRaised),
      paperDeep: mix(paperDeep, other.paperDeep),
      ink: mix(ink, other.ink),
      inkSoft: mix(inkSoft, other.inkSoft),
      inkFaint: mix(inkFaint, other.inkFaint),
      brass: mix(brass, other.brass),
      brassBright: mix(brassBright, other.brassBright),
      brick: mix(brick, other.brick),
      success: mix(success, other.success),
      line: mix(line, other.line),
      lineStrong: mix(lineStrong, other.lineStrong),
      marker: mix(marker, other.marker),
      shadowHard: mix(shadowHard, other.shadowHard),
      scrim: mix(scrim, other.scrim),
      onInk: mix(onInk, other.onInk),
      onBrass: mix(onBrass, other.onBrass),
      primaryFill: mix(primaryFill, other.primaryFill),
      onPrimary: mix(onPrimary, other.onPrimary),
    );
  }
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
  /// Room under a page's last row for the floating bar: the bar's own height
  /// (raised centre included) plus a gap, so the last row comes to rest above
  /// the glass instead of under it. It went from 118 to 140 when the bar
  /// became a glass pill with discs and the gap had to read as a gap
  /// (Youssef, 2026-12-26: "a bar that covers text is worse than a bar that
  /// leaves a gap").
  static const bottomBarClearance = 140.0;

  /// The same clearance for the device in hand. The floating bar stands
  /// on the gesture/navigation inset as well, so a phone whose inset is
  /// taller than the 24dp the constant above was measured against needs
  /// that much more room under its last card. Without it the card comes
  /// to rest with its foot still under the pill.
  static double bottomBarClearanceFor(BuildContext context) =>
      bottomBarClearance + MediaQuery.paddingOf(context).bottom;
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
        fontSize: 23,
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
        fontSize: 18,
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
        fontSize: 21,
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
  static ThemeData light({QsAccent accent = QsAccent.brass}) =>
      _build(QsTokens.light.withAccent(accent));

  static ThemeData dark({QsAccent accent = QsAccent.brass}) =>
      _build(QsTokens.dark.withAccent(accent));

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
        hintStyle: QsType.small(t).copyWith(fontSize: 12.5),
        // A field is a field, not a slab (Youssef, 2026-12-27: "الحاجات
        // حاجات كبيرة قوي"). Denser padding and a smaller radius, one rule
        // for every form in the app.
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        isDense: true,
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: t.line)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: t.line)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: t.accent, width: 1.4)),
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
              states.contains(WidgetState.selected) ? t.onBrass : t.inkSoft,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? t.brass : t.paperDeep,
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
