// The Cosmo file card, pressed on a real device: does «تحميل» open the system
// save dialog, and does the file really land where a person can find it?
//
// The bug was that «اتحفظ» was true and useless: the PDF went into the app's
// private documents folder, which no file manager can show and nothing in the
// app can reopen. The fix routes the save through the system picker. A green
// analyze proves nothing here - only the dialog appearing on the device and the
// bytes arriving in Downloads does.
//
// This drive taps the button and holds. The proof of the dialog is the device
// frame taken while it is up (the system dialog is not in the Flutter tree, so
// the drive cannot see it), and the proof of the file is the host's own
// `adb shell ls /sdcard/Download`, which run_drive.sh writes to
// logs/cosmo-save-proof.txt while this drive holds.
//
// Nothing here is reachable from a release build.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';
import 'package:quizspace_mobile/widgets/cosmo_depth_widgets.dart';
import 'uat_frames.dart';

/// The PDF the card offers: real content, so the styled document has something
/// to draw and the file has a size worth checking.
const String _lesson = '''
# دورة الماء في الطبيعة

## ١) التبخر
الشمس بتسخّن ماء البحر، والماء يتحول بخار ويرتفع.

## ٢) التكاثف
البخار يبرد في السماء ويتحول لسحاب.

## ٣) التساقط
المطر ينزل ويرجع للبحر تاني، والدورة تبدأ من جديد.

- الماء مبيخلصش، بيلف في نفس الدورة.
- الدورة بتحصل كل يوم، من غير ما حد يشغّلها.
''';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the file card saves through the system dialog', (tester) async {
    uatIgnoreKnownFrameworkAssertions();

    await uatConvertSurface(binding);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: QsTheme.light(),
      home: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CosmoFileCard(
              file: const CosmoFileAction(
                format: 'pdf',
                title: 'دورة الماء في الطبيعة',
                content: _lesson,
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.pump(const Duration(seconds: 2));
    await uatShot(binding, '01-file-card');

    final button = find.textContaining('تحميل');
    expect(button.evaluate().isNotEmpty, isTrue,
        reason: 'the file card has no download button on screen');

    await tester.tap(button.first);
    await tester.pump(const Duration(milliseconds: 800));
    // The picker is a system window, so the drive cannot assert on it: hold
    // long enough for the host's sampler to photograph it and for the host to
    // answer it, then read what the card says afterwards.
    await uatHoldFrame('cosmo-save-dialog', hold: const Duration(seconds: 35));

    final deadline = DateTime.now().add(const Duration(seconds: 90));
    var note = '';
    while (DateTime.now().isBefore(deadline)) {
      await tester.pump(const Duration(milliseconds: 500));
      for (final element in find.byType(Text).evaluate()) {
        final text = (element.widget as Text).data ?? '';
        if (text.contains('اتحفظ') || text.contains('مفيش ملف')) {
          note = text;
          break;
        }
      }
      if (note.isNotEmpty) break;
    }
    await uatShot(binding, '02-file-card-after-save');
    debugPrint('cosmo-save UAT: the card says: '
        '${note.isEmpty ? "(nothing yet - the dialog was not answered)" : note}');

    expect(note.isNotEmpty, isTrue,
        reason: 'the card never reported an outcome: the save dialog did not '
            'appear, or it was left unanswered');
  });
}
