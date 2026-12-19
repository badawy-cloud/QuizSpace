// The arcade's two faces, from the owner's design file.
//
// IBM Plex Sans Arabic carries everything that is read: labels, sentences, the
// letters on the board. Baloo Bhaijaan 2 is the display face and takes only what
// carries weight: headings, the big numbers on the stat cards, the password
// slots. Keeping the two apart is the point of naming them separately here: a
// style that is meant to be read is never built from the display family.

import 'package:flutter/material.dart';

import 'qs_tokens.dart';

/// The body face: everything that is read.
const String gameBodyFamily = 'QsGameBody';

/// The display face: headings and numbers only.
const String gameDisplayFamily = 'QsGameDisplay';

/// The arcade's type scale. Every style here names its family, so a caller never
/// picks the face by accident.
class GameType {
  const GameType._();

  /// A screen or card heading. The owner's file sets the game title at 800 and
  /// the modal titles a step lighter, so the weight is the caller's to name.
  static TextStyle heading(QsTokens t,
          {double size = 22,
          Color? color,
          FontWeight weight = FontWeight.w700}) =>
      TextStyle(
        fontFamily: gameDisplayFamily,
        fontSize: size,
        height: 1.25,
        fontWeight: weight,
        color: color ?? t.ink,
      );

  /// The big number on a stat card.
  static TextStyle number(QsTokens t, {double size = 26, Color? color}) => TextStyle(
        fontFamily: gameDisplayFamily,
        fontSize: size,
        height: 1.1,
        fontWeight: FontWeight.w700,
        color: color ?? t.ink,
      );

  /// A pill, a button label, a chip.
  static TextStyle label(QsTokens t, {double size = 13, Color? color}) => TextStyle(
        fontFamily: gameBodyFamily,
        fontSize: size,
        height: 1.35,
        fontWeight: FontWeight.w600,
        color: color ?? t.ink,
      );

  /// A sentence: the hint line, the riddle, a note.
  static TextStyle body(QsTokens t, {double size = 14, Color? color}) => TextStyle(
        fontFamily: gameBodyFamily,
        fontSize: size,
        height: 1.6,
        fontWeight: FontWeight.w400,
        color: color ?? t.ink,
      );

  /// A letter on the board, in the body face: letters are read, not displayed.
  static TextStyle letter(QsTokens t, {required double size, Color? color, FontWeight weight = FontWeight.w600}) =>
      TextStyle(
        fontFamily: gameBodyFamily,
        fontSize: size,
        height: 1,
        fontWeight: weight,
        color: color ?? t.ink,
      );
}
