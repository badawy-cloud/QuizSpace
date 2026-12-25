// Every destination in the app, opened the way a member opens it, with the
// server's own answers as the evidence.
//
// Why this drive exists. The button walk before it drove the app through
// uiautomator and stalled on «الأمان والحساب», because Flutter publishes that
// page as one merged accessibility node - a single android.view.View carrying
// every control as text - so no tap could ever reach «تفعيل التحقق بخطوتين» or
// «احفظ نسخة الآن» on its own. A widget finder reads the tree the app built
// rather than the tree Android published, so each control is its own widget and
// the tap lands where a finger would.
//
// What this proves, and what it does not. Every request that leaves the app
// through its pinned package:http transport - the Supabase client, which is
// where nearly every screen's data comes from - is recorded through
// pinnedRequestObserver, so a destination that answers with real rows shows the
// REST or RPC call behind them. A destination that draws content and makes no
// request is showing something the server did not send, and that is the finding
// this drive exists to produce. Requests that go out through dart:io (Cosmo's
// chat, extraction, the account-security Edge Function) are not recorded here;
// the drives that own those paths assert on their results instead.
//
// Nothing here is reachable from a release build: integration_test is a dev
// dependency, no lib/ file imports it, and `flutter build apk --release` never
// compiles this directory.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:quizspace_mobile/data/quizspace_repository.dart';
import 'package:quizspace_mobile/main.dart' as app;
import 'package:quizspace_mobile/security/pinned_http.dart';
import 'package:quizspace_mobile/screens/auth_screen.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'uat_frames.dart';

const String _email = String.fromEnvironment('UAT_EMAIL');
const String _password = String.fromEnvironment('UAT_PASSWORD');

/// The drawer's rows in the order the shell lists them: id, then the label a
/// member reads. Hard-coded on purpose - this is the screen's contract, and a
/// row that disappears or gets renamed is a finding, not a test that silently
/// adapts.
const List<List<String>> _destinations = <List<String>>[
  <String>['landing', 'الرئيسية'],
  <String>['explore', 'استكشاف'],
  <String>['categories', 'التصنيفات'],
  <String>['create', 'إنشاء اختبار'],
  <String>['my-quizzes', 'اختباراتي'],
  <String>['bookmarks', 'المحفوظة'],
  <String>['classrooms', 'الفصول'],
  <String>['community', 'المجتمع'],
  <String>['messages', 'الرسائل'],
  <String>['analytics', 'لوحة التحليلات'],
  <String>['mock-exam', 'امتحان تجريبي'],
  <String>['knowledge-duel', 'تحدي المعرفة'],
  <String>['error-bank', 'بنك الأخطاء'],
  <String>['admin', 'لوحة الإدارة'],
  <String>['leaderboard', 'لوحة المتصدرين'],
  <String>['achievements', 'سجل الإنجازات'],
  <String>['rewards', 'المكافآت والألعاب'],
  <String>['daily-tasks', 'مهامي اليومية'],
  <String>['store', 'المتجر'],
  <String>['offers', 'العروض'],
  <String>['billing', 'الاشتراكات'],
  <String>['aichat', 'المساعد كوزمو'],
  <String>['whiteboard', 'السبورة الذكية'],
  <String>['notifications', 'الإشعارات'],
  <String>['settings', 'الإعدادات'],
  <String>['support', 'الدعم الفني'],
  <String>['customization', 'تخصيص الملف'],
  <String>['profile', 'الملف'],
];

/// Destinations long enough that the bottom of the page is a screen of its
/// own, and where the last row is what a member has to be able to reach.
const Set<String> _scrollToEndIds = <String>{'store', 'offers', 'billing'};

/// Which drawer group holds each destination. The drawer is an accordion of
/// five groups («تعلّم», «تواصل», «تقدّمي», «أدوات», «حساب»), so a row that is not
/// in the open group is not missing, it is folded away. Hard-coded for the same
/// reason the destination list is: this is the screen's contract.
const Map<String, String> _groupOf = <String, String>{
  'landing': 'تعلّم',
  'explore': 'تعلّم',
  'categories': 'تعلّم',
  'create': 'تعلّم',
  'my-quizzes': 'تعلّم',
  'bookmarks': 'تعلّم',
  'classrooms': 'تعلّم',
  'community': 'تواصل',
  'messages': 'تواصل',
  'knowledge-duel': 'تواصل',
  'analytics': 'تقدّمي',
  'mock-exam': 'تقدّمي',
  'error-bank': 'تقدّمي',
  'leaderboard': 'تقدّمي',
  'achievements': 'تقدّمي',
  'rewards': 'تقدّمي',
  'daily-tasks': 'تقدّمي',
  'store': 'تقدّمي',
  'offers': 'تقدّمي',
  'billing': 'تقدّمي',
  'aichat': 'أدوات',
  'whiteboard': 'أدوات',
  'notifications': 'حساب',
  'profile': 'حساب',
  'customization': 'حساب',
  'settings': 'حساب',
  'support': 'حساب',
  'admin': 'حساب',
};

/// Opens the group that holds [id], so the row can be reached.
Future<bool> _openGroupFor(WidgetTester tester, String id) async {
  final label = _groupOf[id];
  if (label == null) return false;
  final drawer = find.byType(Drawer);
  final header = find.descendant(of: drawer, matching: find.text(label));
  final list = find.descendant(of: drawer, matching: find.byType(ListView));
  // The drawer is a lazy list: a group below the fold is not built at all, so
  // find.text cannot see it and ensureVisible has nothing to bring into view.
  // Scroll the drawer down the way a person does, one page at a time, until the
  // group's header is built, then open it.
  for (var attempt = 0; attempt < 12; attempt++) {
    if (header.evaluate().isNotEmpty) {
      await tester.ensureVisible(header.first);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(header.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 600));
      return true;
    }
    if (list.evaluate().isEmpty) return false;
    await tester.drag(list.first, const Offset(0, -220));
    await tester.pump(const Duration(milliseconds: 300));
  }
  return false;
}

/// Every request the pinned transport sent, in order, as "METHOD host/path".
final List<String> _requests = <String>[];

void _record(String method, Uri url) {
  final path = url.path.length > 70 ? '${url.path.substring(0, 70)}...' : url.path;
  final query = url.query.isEmpty ? '' : '?${url.query.length > 40 ? '${url.query.substring(0, 40)}...' : url.query}';
  _requests.add('$method ${url.host}$path$query');
}

/// Pumps until [finder] matches, or the deadline passes. The app animates
/// continuously, so pumpAndSettle would never return.
Future<bool> _pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 90),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 200));
    if (finder.evaluate().isNotEmpty) return true;
  }
  return false;
}

/// Lets a screen's first load reach the server and answer.
Future<void> _wait(WidgetTester tester, {int seconds = 6}) async {
  final deadline = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 400));
  }
}

Finder _inDrawer(String label) => find.descendant(
      of: find.byType(Drawer),
      matching: find.text(label),
    );

/// Opens the drawer from the shell's own menu button.
Future<bool> _openDrawer(WidgetTester tester) async {
  if (find.byType(Drawer).evaluate().isNotEmpty) return true;
  final menu = find.byIcon(Icons.menu_rounded);
  if (menu.evaluate().isEmpty) return false;
  await tester.tap(menu.first, warnIfMissed: false);
  await tester.pump(const Duration(milliseconds: 600));
  return find.byType(Drawer).evaluate().isNotEmpty;
}

/// Scrolls the drawer until [label]'s row is on screen.
Future<bool> _scrollDrawerTo(WidgetTester tester, String label) async {
  final row = _inDrawer(label);
  if (row.evaluate().isNotEmpty) return true;
  // The drawer's search field carries a Scrollable of its own, so the first
  // Scrollable inside the Drawer is the text field and dragging it does
  // nothing. The list is the one to move.
  final scrollables = find.descendant(
    of: find.descendant(of: find.byType(Drawer), matching: find.byType(ListView)),
    matching: find.byType(Scrollable),
  );
  if (scrollables.evaluate().isEmpty) return false;
  try {
    await tester.scrollUntilVisible(
      row,
      220,
      scrollable: scrollables.first,
      maxScrolls: 60,
    );
  } catch (_) {
    // Ran out of list: the caller records it.
  }
  await tester.pump(const Duration(milliseconds: 300));
  return row.evaluate().isNotEmpty;
}

/// The first-run tour covers the shell once; a walk that leaves it up measures
/// the tour, not the app.
Future<void> _dismissTour(WidgetTester tester) async {
  for (final label in <String>['تخطي الجولة', 'تخطي', 'لاحقاً']) {
    final door = find.text(label);
    if (door.evaluate().isNotEmpty) {
      await tester.tap(door.first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 500));
      return;
    }
  }
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  uatIgnoreKnownFrameworkAssertions();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('every destination reaches the server', (tester) async {
    uatIgnoreKnownFrameworkAssertions();
    final report = <String>[];
    final dead = <String>[];

    // Printed the moment it is known, not at the end: a framework assertion
    // raised late in the walk used to take the whole report with it.
    void note(String line) {
      report.add(line);
      debugPrint('button walk: $line');
    }

    expect(
      _email.isNotEmpty && _password.isNotEmpty,
      isTrue,
      reason: 'no credential reached the run: set UAT_EMAIL and UAT_PASSWORD',
    );

    // The recorder has to be in place before the app opens its client, which
    // main() does at start-up.
    pinnedRequestObserver = _record;

    app.main();
    final authShown = await uatOpenSignIn(tester, _pumpUntil);
    expect(authShown, isTrue,
        reason: 'the app never reached the sign-in screen: it crashed or stayed on a loading screen');

    final repository = QuizSpaceRepository(
      supabaseUrl: const String.fromEnvironment('SUPABASE_URL'),
      supabaseAnonKey: const String.fromEnvironment('SUPABASE_ANON_KEY'),
    );
    await repository.signIn(email: _email, password: _password);
    debugPrint('button walk: signed in as $_email');

    final shellShown = await _pumpUntil(tester, find.byType(NativeAppShell));
    expect(shellShown, isTrue,
        reason: 'the signed-in app never reached the shell: the security gate, the update gate or a crash held it');

    await uatConvertSurface(binding);
    await tester.pump(const Duration(milliseconds: 600));
    await _dismissTour(tester);
    // The shell's own first load - profile, inbox, the plan - is what the
    // header draws from. It is not attributed to a destination.
    await _wait(tester, seconds: 5);
    note('shell: opened; start-up requests = ${_requests.length}');
    // Every screen this walk opens is held for the host sampler, which names the
    // frame after the label. The in-app capture below can fail on the emulator;
    // the photograph of the display cannot.
    await uatHoldFrame('shell-opened');
    await uatShot(binding, '50-shell-opened');

    var index = 0;
    for (final destination in _destinations) {
      index += 1;
      final id = destination[0];
      final label = destination[1];
      final opened = await _openDrawer(tester);
      if (!opened) {
        note('$id: DRAWER DID NOT OPEN - the menu button is gone or the drawer never mounted');
        dead.add('$id (drawer)');
        await uatHoldFrame('$id-no-drawer');
        await uatShot(binding, '5${index.toString().padLeft(2, '0')}-$id-no-drawer');
        continue;
      }
      var found = await _scrollDrawerTo(tester, label);
      if (!found) {
        // Folded away, not missing: open the group this row lives in and look
        // again before calling it absent.
        if (await _openGroupFor(tester, id)) {
          found = await _scrollDrawerTo(tester, label);
        }
      }
      if (!found) {
        note('$id: ROW NOT IN THE DRAWER («$label» not found)');
        dead.add('$id (missing row)');
        await uatHoldFrame('$id-no-row');
        await uatShot(binding, '5${index.toString().padLeft(2, '0')}-$id-no-row');
        // Close the drawer the way the scrim does, so the next visit starts clean.
        await tester.tapAt(const Offset(10, 400));
        await tester.pump(const Duration(milliseconds: 400));
        continue;
      }
      final before = _requests.length;
      await tester.tap(_inDrawer(label).first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 700));
      await _wait(tester, seconds: 5);
      await _dismissTour(tester);
      final made = _requests.sublist(before);
      final unique = <String>{};
      for (final entry in made) {
        if (unique.length >= 4) break;
        unique.add(entry);
      }
      await uatHoldFrame(id);
      await uatShot(binding, '5${index.toString().padLeft(2, '0')}-$id');
      // The store's complaint was the last row, and a frame of the top of the
      // list cannot show it: the row that was cut sits below the fold either
      // way. Scroll the page to its end the way a person does and photograph
      // what is left on screen, so the gesture strip and the last row are in
      // the same frame.
      if (_scrollToEndIds.contains(id)) {
        // Drag the page's own vertical scrollable, not a point on the screen:
        // the walk runs on a converted surface, and a fixed point in logical
        // pixels missed the list entirely - the "bottom" frames came back
        // byte-identical to the tops.
        final vertical = find.byWidgetPredicate((w) =>
            w is Scrollable && w.axisDirection == AxisDirection.down);
        if (vertical.evaluate().isNotEmpty) {
          // Jump to the end, and again: a lazy list only builds its last rows
          // once it is near them, and every row it builds moves the end
          // further down. One jump left the store two screens short.
          final state = tester.state<ScrollableState>(vertical.first);
          for (var jump = 0; jump < 8; jump++) {
            state.position.jumpTo(state.position.maxScrollExtent);
            await tester.pump(const Duration(milliseconds: 350));
          }
          debugPrint('UAT walk: $id bottom at '
              '${state.position.pixels.toStringAsFixed(0)} of '
              '${state.position.maxScrollExtent.toStringAsFixed(0)}');
        }
        await _wait(tester, seconds: 2);
        await uatHoldFrame('$id-bottom');
        await uatShot(binding, '5${index.toString().padLeft(2, '0')}-$id-bottom');
      }
      if (made.isEmpty) {
        note('$id: 0 requests | NOTHING REACHED THE SERVER on open');
        dead.add(id);
      } else {
        note('$id: ${made.length} request(s) | ${unique.join(' ; ')}');
      }
    }

    note('dead on open (no request at all): ${dead.isEmpty ? 'none' : dead.join(', ')}');
    debugPrint('button walk report:\n${report.join('\n')}');
  });
}
