// The Arabic counted noun, at every count that changes its shape.

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_plural.dart';

void main() {
  test('the four forms follow the number', () {
    expect(arabicStars(0), 'نجمة');
    expect(arabicStars(1), 'نجمة');
    expect(arabicStars(2), 'نجمتان');
    expect(arabicStars(3), 'نجوم');
    expect(arabicStars(5), 'نجوم');
    expect(arabicStars(10), 'نجوم');
    expect(arabicStars(11), 'نجمة');
    expect(arabicStars(25), 'نجمة');
    expect(arabicStars(100), 'نجمة');
  });

  test('every noun carries its own four forms', () {
    expect(arabicCoins(3), 'عملات');
    expect(arabicCoins(2), 'عملتان');
    expect(arabicCoins(120), 'عملة');
    expect(arabicXp(4), 'خبرات');
    expect(arabicXp(30), 'خبرة');
    expect(arabicLetters(3), 'حروف');
    expect(arabicLetters(6), 'حروف');
    expect(arabicLetters(12), 'حرف');
    expect(arabicPoints(7), 'نقاط');
    expect(arabicPoints(184), 'نقطة');
    expect(arabicSeconds(2), 'ثانيتان');
    expect(arabicSeconds(45), 'ثانية');
  });

  test('a negative count is read as its size', () {
    expect(arabicStars(-3), 'نجوم');
    expect(arabicCoins(-1), 'عملة');
  });

  test('the sentences the games write read correctly at three', () {
    // What the award note says when a round pays three stars: the shape of the
    // sentence, not just the helper, is what the player reads.
    final awarded = 3;
    final total = 12;
    final note =
        '+25 ${arabicCoins(25)} و+30 ${arabicXp(30)}، و$awarded ${arabicStars(awarded)}. رصيدك $total ${arabicStars(total)}.';
    expect(note, contains('و3 نجوم.'));
    expect(note, contains('رصيدك 12 نجمة.'));
    expect(note, contains('+25 عملة'));
  });
}
