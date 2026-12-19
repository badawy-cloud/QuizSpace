import 'package:flutter/painting.dart';

// The app's typefaces, named in exactly one place.
//
// Three faces, three jobs (Phase 3, Slice A):
//
// - [QsFont.family] (`QsAppFont`) is the app UI face: body copy, labels,
//   buttons, card titles. Two weights only — heavy for headings inside a
//   card, semibold for everything read.
// - [QsFont.displayFamily] (Baloo Bhaijaan 2) is the display face for
//   screen heroes and numbers that carry weight, app-wide — it started in
//   the arcade and the owner extended it to every screen hero on
//   2026-12-13. Never body text, never small labels.
// - [QsFont.bodyFamily] (IBM Plex Sans Arabic) is the dense-reading face
//   the games use for sentences and board letters; app screens may reach
//   for it where SemiBold-everything is heavy.
//
// Everything that draws text goes through these names or `QsType`, so a
// different face is a drop-in: replace the asset files, keep the family
// names, and no widget changes. The pubspec declares the same families and
// files; keep those values in step. No letter-spacing on Arabic text ever —
// it breaks the joins.
abstract final class QsFont {
  /// App UI family. Must match `family:` in pubspec.yaml.
  static const String family = 'QsAppFont';

  /// Display family (Baloo Bhaijaan 2): screen heroes and big numbers.
  static const String displayFamily = 'QsGameDisplay';

  /// Dense body family (IBM Plex Sans Arabic).
  static const String bodyFamily = 'QsGameBody';

  /// Headings, titles, metrics and button labels in the app face.
  static const String heavyAsset = 'assets/fonts/QsApp-Heavy.ttf';

  /// Body copy and labels in the app face.
  static const String semiBoldAsset = 'assets/fonts/QsApp-SemiBold.ttf';

  /// The display face's single (variable) file.
  static const String displayAsset = 'assets/fonts/BalooBhaijaan2.ttf';

  /// The two weights the app family actually carries. Anything else is
  /// matched to the nearer face by the engine, so ask for one of these.
  static const FontWeight heavy = FontWeight.w900;
  static const FontWeight semiBold = FontWeight.w600;

  /// The weight display heroes are set at.
  static const FontWeight display = FontWeight.w700;
}
