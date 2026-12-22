// حالات كوزمو الماسكوت: كل حالة بتترسم، الاحتفال بيرجع idle لوحده،
// وتقليل الحركة بيوقف الأنيميشن. الشيت الذهبي بيجمع الحالات كلها
// فاتح وداكن عشان أي تغيير في الشكل يبان في المراجعة.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/widgets/mascot/cosmo_mascot.dart';

Widget _host(Widget child, {bool reduceMotion = false, bool dark = false}) {
  return MaterialApp(
    theme: dark ? ThemeData.dark() : ThemeData.light(),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: reduceMotion),
      child: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  setUpAll(() async {
    // خط العرض الحقيقي عشان علامات «؟» وأسماء الحالات تترسم في الشيت
    // الذهبي زي ما بتترسم على الجهاز، مش بلوكات خط التيست.
    final loader = FontLoader('QsGameDisplay')
      ..addFont(rootBundle.load('assets/fonts/BalooBhaijaan2.ttf'));
    await loader.load();
  });
  testWidgets('كل حالة بتترسم من غير أخطاء وليها وصف صوتي', (tester) async {
    for (final state in MascotState.values) {
      await tester.pumpWidget(_host(CosmoMascot(state: state, size: 120)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CosmoMascot), findsOneWidget, reason: '$state');
      expect(find.bySemanticsLabel(state.semanticsLabel), findsOneWidget,
          reason: '$state');
      expect(tester.takeException(), isNull, reason: '$state');
    }
  });

  testWidgets('الشكل الافتراضي دايرة أفاتار: الارتفاع قد القطر', (tester) async {
    await tester.pumpWidget(
        _host(const CosmoMascot(state: MascotState.idle, size: 120)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(find.byType(CosmoMascot)), const Size(120, 120));
    expect(find.byType(ClipOval), findsWidgets);
    // والشكل الكامل لسه متاح لو سطح طلبه صراحة.
    await tester.pumpWidget(_host(const CosmoMascot(
        state: MascotState.idle, size: 120, circular: false)));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getSize(find.byType(CosmoMascot)), const Size(120, 150));
  });

  testWidgets('الاحتفال بيسقّف وبعدين يرجع هادي لوحده', (tester) async {
    var returned = false;
    await tester.pumpWidget(_host(CosmoMascot(
      state: MascotState.celebrate,
      size: 120,
      onReturnedToIdle: () => returned = true,
    )));
    expect(find.bySemanticsLabel(MascotState.celebrate.semanticsLabel),
        findsOneWidget);
    // الرجوع مع نهاية الفيديو، وشبكة الأمان 7 ثواني لو ما اشتغلش.
    await tester.pump(const Duration(seconds: 8));
    expect(returned, isTrue);
    expect(find.bySemanticsLabel(MascotState.idle.semanticsLabel),
        findsOneWidget);
  });

  testWidgets('الغلط بيرجع هادي، والفوز بيضل ثابت', (tester) async {
    await tester
        .pumpWidget(_host(const CosmoMascot(state: MascotState.wrong)));
    await tester.pump(const Duration(milliseconds: 2700));
    expect(find.bySemanticsLabel(MascotState.idle.semanticsLabel),
        findsOneWidget);

    await tester.pumpWidget(_host(const CosmoMascot(state: MascotState.win)));
    await tester.pump(const Duration(seconds: 5));
    expect(find.bySemanticsLabel(MascotState.win.semanticsLabel),
        findsOneWidget);
  });

  testWidgets('تقليل الحركة: وضعية ثابتة ومفيش أنيميشن شغال',
      (tester) async {
    await tester.pumpWidget(_host(
      const CosmoMascot(state: MascotState.celebrate, size: 120),
      reduceMotion: true,
    ));
    // لو فيه أنيميشن بيتكرر، pumpAndSettle هيعلّق؛ هنا لازم يخلص.
    await tester.pumpAndSettle(const Duration(milliseconds: 100),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
    expect(find.byType(CosmoMascot), findsOneWidget);
  });

  testWidgets('تغيير الحالة من بره بيبدّل الوضعية', (tester) async {
    await tester
        .pumpWidget(_host(const CosmoMascot(state: MascotState.thinking)));
    expect(find.bySemanticsLabel(MascotState.thinking.semanticsLabel),
        findsOneWidget);
    await tester
        .pumpWidget(_host(const CosmoMascot(state: MascotState.success)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.bySemanticsLabel(MascotState.success.semanticsLabel),
        findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('شيت الحالات ${dark ? 'الداكن' : 'الفاتح'}', (tester) async {
      tester.view.physicalSize = const Size(1400, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? ThemeData.dark() : ThemeData.light(),
        home: Scaffold(
          backgroundColor:
              dark ? const Color(0xFF0B1E17) : const Color(0xFFF7F0DF),
          body: GridView.count(
            crossAxisCount: 5,
            childAspectRatio: 0.95,
            padding: const EdgeInsets.all(16),
            children: [
              for (final state in MascotState.values)
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CosmoMascot(state: state, size: 150, autoReturn: false),
                    const SizedBox(height: 6),
                    Text(state.name,
                        style: TextStyle(
                            fontSize: 17,
                            fontFamily: 'QsGameDisplay',
                            fontWeight: FontWeight.w700,
                            color: dark
                                ? const Color(0xFFF1E8D2)
                                : const Color(0xFF123B2F))),
                  ],
                ),
            ],
          ),
        ),
      ));
      // الصور الحقيقية محتاجة وقت فك ترميز بره الـ fake async.
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 800)));
      await tester.pump(const Duration(milliseconds: 260));
      await expectLater(
        find.byType(GridView),
        matchesGoldenFile(
            'goldens/mascot_states_${dark ? 'dark' : 'light'}.png'),
      );
    });
  }
}
