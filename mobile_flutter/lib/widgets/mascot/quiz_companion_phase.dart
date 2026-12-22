/// مراحل كوزمو في لاعب الاختبار — دارت خالص من غير Flutter، عشان القواعد
/// تتاخد من الوقت الحقيقي وتتختبر لوحدها من غير واجهة.
///
/// اللي بيحصل بالترتيب: المستخدم بيفكر (working) وكوزمو بيشتغل معاه، أول ما
/// يختار الحركة بتقف (stopped)، بعدين بيراجع اختياره (analysing)، وبعدين
/// يفرح أو يزعل أو ينبّه (right/wrong/failed). اللي بيتسجّل من غير تصحيح
/// (اختبار اليوم) بيقف وبس وبيرجع هادي (resting).
///
/// كل حاجة بتتحسب من [Duration] اللي عدّ فعلاً من لحظة الاختيار، مش من عدد
/// الفريمات، فلو الجهاز اتلخم أو التطبيق راح في الخلفية ورجع، المرحلة
/// بتتطلع صح مش بتعيد الحركة.
library;

enum QuizCompanionPhase {
  /// المستخدم بيفكر وكوزمو بيشتغل.
  working,

  /// اختار: الحركة وقفت في نفس اللحظة.
  stopped,

  /// بيراجع اختياره.
  analysing,

  /// اتسجّل من غير حكم — كوزمو هادي.
  resting,

  right,
  wrong,
  failed,
}

/// نتيجة السؤال زي ما الشاشة بتحسبها من السيرفر.
enum QuizCompanionOutcome {
  none,
  pending,
  correct,
  wrong,
  failed,

  /// اتسجّل بس ومفيش تصحيح (اختبار اليوم).
  recorded,
}

abstract final class QuizCompanionTiming {
  /// وقفة قصيرة بعد الاختيار: الحركة بتقف الأول، وبعدين التحليل يبدأ.
  static const stop = Duration(milliseconds: 240);

  /// أقل مدة حقيقية بيبان فيها التحليل، حتى لو الحكم رجع أسرع من كده.
  static const analyseFloor = Duration(milliseconds: 900);

  static QuizCompanionPhase? settled(QuizCompanionOutcome outcome) =>
      switch (outcome) {
        QuizCompanionOutcome.correct => QuizCompanionPhase.right,
        QuizCompanionOutcome.wrong => QuizCompanionPhase.wrong,
        QuizCompanionOutcome.failed => QuizCompanionPhase.failed,
        _ => null,
      };

  /// المرحلة الحالية من الوقت اللي عدّ من الاختيار.
  ///
  /// [sincePick] مساوي null يعني مفيش اختيار في الجلسة دي (سؤال محفوظ من
  /// قبل)، فبنعرض الحكم على طول من غير ما نعيد المراحل.
  static QuizCompanionPhase phaseFor({
    required Duration? sincePick,
    required QuizCompanionOutcome outcome,
  }) {
    final verdict = settled(outcome);
    if (sincePick == null) return verdict ?? QuizCompanionPhase.working;

    if (outcome == QuizCompanionOutcome.recorded) {
      return sincePick < stop
          ? QuizCompanionPhase.stopped
          : QuizCompanionPhase.resting;
    }
    if (sincePick < stop) return QuizCompanionPhase.stopped;
    if (verdict == null) return QuizCompanionPhase.analysing;

    // الحكم اللي بييجي بدري بيستنى باقي الـ900ms، واللي بيتأخر بيتعرض على
    // طول أول ما يوصل.
    final readyAt = stop + analyseFloor;
    return sincePick < readyAt ? QuizCompanionPhase.analysing : verdict;
  }
}
