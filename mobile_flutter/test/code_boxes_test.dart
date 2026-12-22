// The six-box code entry: one digit per box, the caret moves on, a pasted code
// lands whole, and the last digit submits exactly once. Youssef called the old
// single field amateur (22 Dec 12:30); this is the shape that replaced it.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/widgets/code_boxes.dart';

Widget _app(Widget child) => MaterialApp(
      theme: QsTheme.light(),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('six boxes, and the code completes once', (tester) async {
    final completed = <String>[];
    await tester.pumpWidget(_app(QsCodeBoxes(onCompleted: completed.add)));
    await tester.pump();

    for (var i = 0; i < 6; i++) {
      await tester.enterText(find.byKey(ValueKey('code-box-$i')), '${i + 1}');
      await tester.pump();
    }

    expect(completed, ['123456']);
  });

  testWidgets('a pasted code fills every box', (tester) async {
    final completed = <String>[];
    await tester.pumpWidget(_app(QsCodeBoxes(onCompleted: completed.add)));
    await tester.pump();

    await tester.enterText(find.byKey(const ValueKey('code-box-0')), '654321');
    await tester.pump();

    expect(completed, ['654321']);
    for (var i = 0; i < 6; i++) {
      final field =
          tester.widget<TextField>(find.byKey(ValueKey('code-box-$i')));
      expect(field.controller!.text, '654321'[i]);
    }
  });

  testWidgets('letters are dropped, so a code is only ever digits',
      (tester) async {
    final completed = <String>[];
    await tester.pumpWidget(_app(QsCodeBoxes(onCompleted: completed.add)));
    await tester.pump();

    await tester.enterText(find.byKey(const ValueKey('code-box-0')), 'a');
    await tester.pump();

    expect(completed, isEmpty);
    final first = tester.widget<TextField>(find.byKey(const ValueKey('code-box-0')));
    expect(first.controller!.text, '');
  });
}
