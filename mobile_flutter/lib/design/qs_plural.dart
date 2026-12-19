// Arabic counted nouns: the form of the noun follows the number in front of it.
//
// «3 نجمة» is wrong and reads as broken Arabic to anyone who speaks it. The
// noun has four shapes and the number picks one:
//
//   1        singular        نجمة
//   2        dual            نجمتان
//   3 to 10  plural          نجوم
//   11 +     singular again  نجمة   (and 0 takes this form too)
//
// Every counted noun in the app goes through [arabicCount] with its own four
// forms, so a sentence reads correctly at any count instead of being written
// for the number the author happened to have in mind.

/// The form of a counted noun for [count].
///
/// [one], [two], [few] and [many] are the singular, dual, plural and the form
/// used from eleven up. A negative count is treated as its size.
String arabicCount(
  int count, {
  required String one,
  required String two,
  required String few,
  required String many,
}) {
  final n = count.abs();
  if (n == 1) return one;
  if (n == 2) return two;
  if (n >= 3 && n <= 10) return few;
  return many;
}

/// نجمة، نجمتان، نجوم، نجمة.
String arabicStars(int count) =>
    arabicCount(count, one: 'نجمة', two: 'نجمتان', few: 'نجوم', many: 'نجمة');

/// عملة، عملتان، عملات، عملة.
String arabicCoins(int count) =>
    arabicCount(count, one: 'عملة', two: 'عملتان', few: 'عملات', many: 'عملة');

/// خبرة، خبرتان، خبرات، خبرة.
String arabicXp(int count) =>
    arabicCount(count, one: 'خبرة', two: 'خبرتان', few: 'خبرات', many: 'خبرة');

/// حرف، حرفان، حروف، حرف.
String arabicLetters(int count) =>
    arabicCount(count, one: 'حرف', two: 'حرفان', few: 'حروف', many: 'حرف');

/// نقطة، نقطتان، نقاط، نقطة.
String arabicPoints(int count) =>
    arabicCount(count, one: 'نقطة', two: 'نقطتان', few: 'نقاط', many: 'نقطة');

/// ثانية، ثانيتان، ثوان، ثانية.
String arabicSeconds(int count) => arabicCount(count,
    one: 'ثانية', two: 'ثانيتان', few: 'ثوان', many: 'ثانية');
