import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';

void main() {
  testWidgets('login tree probe', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(),
      home: AuthScreen(repository: QuizSpaceRepository(supabaseUrl: 'https://example.supabase.co', supabaseAnonKey: 'k')),
    ));
    await tester.pump(const Duration(milliseconds: 400));
    final fields = find.byType(TextFormField).evaluate().length;
    final buttons = find.byType(FilledButton).evaluate().length;
    final texts = find.byType(Text).evaluate().length;
    debugPrint('PROBE fields=$fields filledButtons=$buttons texts=$texts');
    if (fields > 0) {
      debugPrint('PROBE fieldSize=${tester.getSize(find.byType(TextFormField).first)}');
      debugPrint('PROBE fieldTopLeft=${tester.getTopLeft(find.byType(TextFormField).first)}');
    }
    final col = find.byType(Column).evaluate().length;
    debugPrint('PROBE columns=$col');
  });
}
