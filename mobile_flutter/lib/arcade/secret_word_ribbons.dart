// The six ribbon colours, from the owner's design file.
//
// A found word takes the next colour in the order it was found, cycling every
// six. Each colour is a set: the stroke that runs between the word's two end
// cells, the chip that carries it in the word bank, the chip's border and the
// text on the chip. The light board is paper and the dark board is the arcade's
// deep petrol, so each colour has a dark variant that reads on that surface.

import 'package:flutter/material.dart';

/// One ribbon colour, light and dark.
class RibbonColour {
  const RibbonColour({
    required this.stroke,
    required this.chip,
    required this.border,
    required this.text,
    required this.darkStroke,
    required this.darkChip,
    required this.darkBorder,
    required this.darkText,
  });

  /// The highlighter stroke over the letters, on the light board.
  final Color stroke;

  /// The chip behind a found word in the word bank.
  final Color chip;
  final Color border;
  final Color text;

  /// The same three, for the dark board.
  final Color darkStroke;
  final Color darkChip;
  final Color darkBorder;
  final Color darkText;

  Color strokeFor(bool dark) => dark ? darkStroke : stroke;
  Color chipFor(bool dark) => dark ? darkChip : chip;
  Color borderFor(bool dark) => dark ? darkBorder : border;
  Color textFor(bool dark) => dark ? darkText : text;
}

/// A colour at full strength, so the dark variants can be built from its hue.
Color _hue(int red, int green, int blue) => Color.fromARGB(255, red, green, blue);

const List<RibbonColour> ribbonColours = [
  // 1 teal
  RibbonColour(
    stroke: Color(0x802DD4BF),
    chip: Color(0xFFCCFBF1),
    border: Color(0xFF99F6E4),
    text: Color(0xFF0F766E),
    darkStroke: Color(0x4D2DD4BF),
    darkChip: Color(0x242DD4BF),
    darkBorder: Color(0x732DD4BF),
    darkText: Color(0xFF8FE9DC),
  ),
  // 2 magenta
  RibbonColour(
    stroke: Color(0x6BE879F9),
    chip: Color(0xFFFAE8FF),
    border: Color(0xFFF5D0FE),
    text: Color(0xFF86198F),
    darkStroke: Color(0x4DE879F9),
    darkChip: Color(0x24E879F9),
    darkBorder: Color(0x73E879F9),
    darkText: Color(0xFFF0B6FA),
  ),
  // 3 sky
  RibbonColour(
    stroke: Color(0x7538BDF8),
    chip: Color(0xFFE0F2FE),
    border: Color(0xFFBAE6FD),
    text: Color(0xFF0369A1),
    darkStroke: Color(0x4D38BDF8),
    darkChip: Color(0x2438BDF8),
    darkBorder: Color(0x7338BDF8),
    darkText: Color(0xFF9AD8FA),
  ),
  // 4 amber
  RibbonColour(
    stroke: Color(0x7AFBBF24),
    chip: Color(0xFFFEF3C7),
    border: Color(0xFFFDE68A),
    text: Color(0xFF92400E),
    darkStroke: Color(0x4DFBBF24),
    darkChip: Color(0x24FBBF24),
    darkBorder: Color(0x73FBBF24),
    darkText: Color(0xFFFBD98A),
  ),
  // 5 lime
  RibbonColour(
    stroke: Color(0x7AA3E635),
    chip: Color(0xFFECFCCB),
    border: Color(0xFFD9F99D),
    text: Color(0xFF3F6212),
    darkStroke: Color(0x4DA3E635),
    darkChip: Color(0x24A3E635),
    darkBorder: Color(0x73A3E635),
    darkText: Color(0xFFCDEE8A),
  ),
  // 6 rose
  RibbonColour(
    stroke: Color(0x70FB7185),
    chip: Color(0xFFFFE4E6),
    border: Color(0xFFFECDD3),
    text: Color(0xFFBE123C),
    darkStroke: Color(0x4DFB7185),
    darkChip: Color(0x24FB7185),
    darkBorder: Color(0x73FB7185),
    darkText: Color(0xFFFBB0BA),
  ),
];

/// The colour of the word found [foundIndex]th (0 based), cycling every six.
RibbonColour ribbonFor(int foundIndex) =>
    ribbonColours[foundIndex % ribbonColours.length];

/// The hue behind a ribbon, at full strength: used where a solid tint is needed.
Color ribbonHue(RibbonColour colour) => _hue(
      (colour.stroke.r * 255).round(),
      (colour.stroke.g * 255).round(),
      (colour.stroke.b * 255).round(),
    );

/// The ribbon line's width for a cell: 0.68 of the cell, never thinner than 18.
double ribbonWidth(double cell) => cell * 0.68 < 18 ? 18 : cell * 0.68;

/// The drag line's width: 0.72 of the cell.
double dragLineWidth(double cell) => cell * 0.72;
