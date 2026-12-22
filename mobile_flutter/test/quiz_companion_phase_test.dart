// ماكينة مراحل كوزمو في لاعب الاختبار: المرحلة بتتطلع من الوقت اللي عدّ
// فعلاً من لحظة الاختيار، مش من عدد الفريمات. الفحوصات دي بتتحقق من القواعد
// نفسها من غير واجهة، عشان لو حاجة اتغيّرت في اللاعب تبان هنا الأول.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/widgets/mascot/quiz_companion_phase.dart';

void main() {
  const none = QuizCompanionOutcome.none;
  const ms = Duration(milliseconds: 1);
  Duration at(int milliseconds) => ms * milliseconds;

  QuizCompanionPhase phaseAt(int milliseconds, QuizCompanionOutcome outcome) =>
      QuizCompanionTiming.phaseFor(
        sincePick: at(milliseconds),
        outcome: outcome,
      );

  group('QuizCompanionTiming', () {
    test('بيبدأ شغال طول ما مفيش اختيار', () {
      expect(
        QuizCompanionTiming.phaseFor(sincePick: null, outcome: none),
        QuizCompanionPhase.working,
      );
    });

    test('أول ما يختار بيقف في نفس اللحظة، وبعد الوقفة يحلّل', () {
      expect(phaseAt(0, none), QuizCompanionPhase.stopped);
      expect(
        phaseAt(QuizCompanionTiming.stop.inMilliseconds - 10, none),
        QuizCompanionPhase.stopped,
      );
      expect(
        phaseAt(QuizCompanionTiming.stop.inMilliseconds, none),
        QuizCompanionPhase.analysing,
      );
    });

    test('الحكم اللي بييجي بسرعة بيستنى أقل مدة تحليل', () {
      final ready =
          (QuizCompanionTiming.stop + QuizCompanionTiming.analyseFloor)
              .inMilliseconds;
      expect(
        phaseAt(400, QuizCompanionOutcome.correct),
        QuizCompanionPhase.analysing,
      );
      expect(
        phaseAt(ready - 1, QuizCompanionOutcome.correct),
        QuizCompanionPhase.analysing,
      );
      expect(
        phaseAt(ready, QuizCompanionOutcome.correct),
        QuizCompanionPhase.right,
      );
    });

    test('الحكم اللي بيتأخر بيتعرض على طول من غير انتظار', () {
      expect(
        phaseAt(6000, QuizCompanionOutcome.wrong),
        QuizCompanionPhase.wrong,
      );
      expect(
        phaseAt(6000, QuizCompanionOutcome.failed),
        QuizCompanionPhase.failed,
      );
    });

    test('السيرفر لسه بيحقق: يفضل بيحلّل مهما طال', () {
      expect(
        phaseAt(240, QuizCompanionOutcome.pending),
        QuizCompanionPhase.analysing,
      );
      expect(
        phaseAt(20000, QuizCompanionOutcome.pending),
        QuizCompanionPhase.analysing,
      );
    });

    test('اللي بيتسجّل من غير تصحيح: يقف وبعدين يرتاح، مش يحلّل', () {
      expect(
        phaseAt(0, QuizCompanionOutcome.recorded),
        QuizCompanionPhase.stopped,
      );
      expect(
        phaseAt(300, QuizCompanionOutcome.recorded),
        QuizCompanionPhase.resting,
      );
    });

    test('سؤال محفوظ بحكمه بيعرض الحكم على طول', () {
      expect(
        QuizCompanionTiming.phaseFor(
          sincePick: null,
          outcome: QuizCompanionOutcome.correct,
        ),
        QuizCompanionPhase.right,
      );
      expect(
        QuizCompanionTiming.phaseFor(
          sincePick: null,
          outcome: QuizCompanionOutcome.wrong,
        ),
        QuizCompanionPhase.wrong,
      );
    });
  });
}
