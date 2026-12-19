// Captures of the nine later workspace tabs at phone width, light
// and dark, teacher view (plus the student's assignments and grades,
// whose shape differs). Review artifacts written to
// ../../shots/phase3/parity-classrooms2/ (outside the repo), not
// committed goldens.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/classroom_workspace_screen.dart';

import 'classrooms_tabs_test.dart';

const _shot = Key('shot');
const _outDir = '../../shots/phase3/parity-classrooms2';

Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      loader.addFont(rootBundle.load(file));
    }
    await loader.load();
  }

  await load('QsGameBody', [
    'assets/fonts/IBMPlexSansArabic-Regular.ttf',
    'assets/fonts/IBMPlexSansArabic-Medium.ttf',
    'assets/fonts/IBMPlexSansArabic-SemiBold.ttf',
    'assets/fonts/IBMPlexSansArabic-Bold.ttf',
  ]);
  await load('QsGameDisplay', ['assets/fonts/BalooBhaijaan2.ttf']);
  await load('QsAppFont', [
    'assets/fonts/QsApp-SemiBold.ttf',
    'assets/fonts/QsApp-Heavy.ttf',
  ]);
  final icons =
      '${Platform.environment['HOME']}/workspace/quiz-space-work/tools/'
      'flutter-3.35.3/bin/cache/artifacts/material_fonts/'
      'MaterialIcons-Regular.otf';
  if (File(icons).existsSync()) {
    final loader = FontLoader('MaterialIcons')
      ..addFont(
          Future.value(ByteData.sublistView(File(icons).readAsBytesSync())));
    await loader.load();
  }
}

Future<void> _shoot(WidgetTester tester, String name) async {
  await tester.runAsync(() async {
    final boundary =
        tester.renderObject<RenderRepaintBoundary>(find.byKey(_shot));
    final image = await boundary.toImage(pixelRatio: 1.5);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name').writeAsBytesSync(data!.buffer.asUint8List());
    image.dispose();
    debugPrint('capture: $_outDir/$name');
  });
}

Future<void> _render(
  WidgetTester tester, {
  required bool teacher,
  required ClassroomTab tab,
  required String name,
  required ThemeData theme,
}) async {
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(RepaintBoundary(
    key: _shot,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme,
      locale: const Locale('ar'),
      builder: (context, child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child!,
      ),
      home: ClassroomWorkspaceScreen(
        repository: TabsStub(teacher: teacher),
        classroom: teacher ? teacherClassFixture : studentClassFixture,
        initialTab: tab,
      ),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 300));
  }
  await _shoot(tester, name);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 100));
}

void main() {
  setUpAll(_loadFonts);

  for (final (label, theme) in [
    ('light', QsTheme.light()),
    ('dark', QsTheme.dark()),
  ]) {
    for (final (tab, name) in [
      (ClassroomTab.quizzes, 'quizzes'),
      (ClassroomTab.assignments, 'assignments'),
      (ClassroomTab.challenges, 'challenges'),
      (ClassroomTab.files, 'files'),
      (ClassroomTab.attendance, 'attendance'),
      (ClassroomTab.grades, 'grades'),
      (ClassroomTab.calendar, 'calendar'),
      (ClassroomTab.analytics, 'analytics'),
      (ClassroomTab.lessons, 'lessons'),
    ]) {
      testWidgets('teacher $name $label', (tester) async {
        await _render(
          tester,
          teacher: true,
          tab: tab,
          name: 'teacher-$name-$label.png',
          theme: theme,
        );
      });
    }
    for (final (tab, name) in [
      (ClassroomTab.assignments, 'assignments'),
      (ClassroomTab.grades, 'grades'),
      (ClassroomTab.challenges, 'challenges'),
    ]) {
      testWidgets('student $name $label', (tester) async {
        await _render(
          tester,
          teacher: false,
          tab: tab,
          name: 'student-$name-$label.png',
          theme: theme,
        );
      });
    }
  }
}
