// Settings rotation 16:55, part C, second pass
// (update gate / theme / app icon).
//
// Defects covered: a new optional update inheriting the previous one's
// expanded full-screen state, a manual download-status refresh failing
// silently (and its error never clearing), the release-page button
// launching the browser twice on a double-tap, a stored accent losing
// to case/padding, a failed cover leaving a stuck queued theme target,
// ThemeFlipLayer clearing another layer's cover, and a refused icon
// re-point being recorded as done so the queued automatic switch still
// landed over a manual choice.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';
import 'package:quizspace_mobile/design/theme_flip.dart';
import 'package:quizspace_mobile/design/theme_pref.dart';
import 'package:quizspace_mobile/services/app_icon_service.dart';
import 'package:quizspace_mobile/services/app_update_service.dart';
import 'package:quizspace_mobile/services/background_download_service.dart';
import 'package:quizspace_mobile/widgets/update_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

AppUpdateInfo _update({required int build, bool mandatory = false}) =>
    AppUpdateInfo(
      version: '$build',
      tagName: 'native-uat-$build',
      apkUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-$build/a.apk',
      checksumUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/download/native-uat-$build/a.apk.sha256',
      releaseUrl:
          'https://github.com/badawy-cloud/QuizSpace/releases/tag/native-uat-$build',
      notes: '',
      buildNumber: build,
      mandatory: mandatory,
    );

class _FakeUpdateService extends AppUpdateService {
  _FakeUpdateService(this.info);

  AppUpdateInfo? info;
  CachedUpdateDownload? cached;
  Object? refreshError;
  CachedUpdateDownload? refreshed;

  @override
  Future<CachedUpdateDownload> startBackgroundDownload(
          AppUpdateInfo update) async =>
      throw StateError('no network');

  @override
  Future<UpdateCheckResult> checkForUpdateDetailed() async => info == null
      ? const UpdateCheckResult.upToDate()
      : UpdateCheckResult.update(info!);

  @override
  Future<CachedUpdateDownload?> cachedDownload(AppUpdateInfo update) async =>
      cached;

  @override
  Future<CachedUpdateDownload?> refreshBackgroundDownload(
      AppUpdateInfo update) async {
    final error = refreshError;
    if (error != null) throw error;
    return refreshed;
  }
}

Widget _host(_FakeUpdateService service) => MaterialApp(
      home: UpdateGate(
        service: service,
        child: const Scaffold(body: Text('APP-CONTENT')),
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('update gate', () {
    testWidgets(
        'a new optional build starts from its banner, not the previous '
        'build\'s expanded card', (tester) async {
      final service = _FakeUpdateService(_update(build: 200));
      await tester.pumpWidget(_host(service));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('optional-update-now')));
      await tester.pumpAndSettle();
      expect(find.text('APP-CONTENT'), findsNothing);

      // A failed download start surfaces the retry door; a newer
      // optional build arriving on that re-check must not inherit the
      // expanded state of the build the member opened.
      await tester.tap(find.text('تحميل التحديث في الخلفية'));
      await tester.pumpAndSettle();
      service.info = _update(build: 201);
      await tester.tap(find.byKey(const ValueKey('update-retry')));
      await tester.pumpAndSettle();

      expect(find.text('APP-CONTENT'), findsOneWidget);
      expect(find.byKey(const ValueKey('optional-update-banner')),
          findsOneWidget);
      expect(find.textContaining('201'), findsWidgets);
    });

    testWidgets(
        'a manual status refresh that fails says so, and the next good '
        'read clears that error', (tester) async {
      final service = _FakeUpdateService(_update(build: 200, mandatory: true))
        ..cached = const CachedUpdateDownload(
          version: '200',
          status: CachedUpdateDownloadStatus.running,
          received: 10,
          total: 100,
        )
        ..refreshError = StateError('channel down');
      await tester.pumpWidget(_host(service));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('update-refresh-status')));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذر قراءة حالة التنزيل'), findsOneWidget);

      service
        ..refreshError = null
        ..refreshed = const CachedUpdateDownload(
          version: '200',
          status: CachedUpdateDownloadStatus.complete,
          received: 100,
          total: 100,
          filePath: '/tmp/a.apk',
        );
      // The refresh button lives in the active branch; after the error
      // it is still there because the download state did not change.
      await tester.tap(find.byKey(const ValueKey('update-refresh-status')));
      await tester.pumpAndSettle();
      expect(find.textContaining('تعذر قراءة حالة التنزيل'), findsNothing);
      expect(find.text('تثبيت التحديث'), findsOneWidget);
    });

    testWidgets('double-tapping the release page opens the browser once',
        (tester) async {
      var launches = 0;
      final gate = Completer<bool>();
      const channel = MethodChannel('plugins.flutter.io/url_launcher');
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) {
        if (call.method == 'launch') {
          launches++;
          return gate.future;
        }
        return Future<bool>.value(true);
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null));

      final service = _FakeUpdateService(_update(build: 200, mandatory: true));
      await tester.pumpWidget(_host(service));
      await tester.pumpAndSettle();

      final button = find.byKey(const ValueKey('update-open-release'));
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      expect(launches, 1);

      gate.complete(true);
      await tester.pumpAndSettle();
      expect(launches, 1);
    });
  });

  group('theme preference', () {
    test('a stored accent survives case and padding', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'theme_mode': 'dark',
        'theme_accent': ' Orange ',
      });
      final pref = await ThemePref.load();
      expect(pref.mode, ThemeMode.dark);
      expect(pref.accent, QsAccent.orange);
    });

    test('a cover that fails before applying leaves no stuck queue',
        () async {
      final pref = ThemePref.memory(ThemeMode.light);
      pref.cover = (apply) async => throw StateError('cover gone');
      await expectLater(pref.set(ThemeMode.dark), throwsStateError);
      expect(pref.mode, ThemeMode.light);

      // The next tap flips from the sheet actually showing (light), so
      // it lands on dark — not back on light from the stuck queue.
      pref.cover = null;
      await pref.toggle();
      expect(pref.mode, ThemeMode.dark);
    });

    test('rapid commits persist the last choice', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final pref = await ThemePref.load();
      final first = pref.set(ThemeMode.dark);
      final second = pref.set(ThemeMode.light);
      await Future.wait([first, second]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('theme_mode'), 'light');
      expect(pref.mode, ThemeMode.light);
    });
  });

  group('theme flip layer', () {
    testWidgets('swapping the preference does not clear another cover',
        (tester) async {
      final prefA = ThemePref.memory();
      final prefB = ThemePref.memory();
      Future<void> otherCover(Future<void> Function() apply) => apply();

      await tester.pumpWidget(MaterialApp(
        home: ThemeFlipLayer(pref: prefA, child: const SizedBox()),
      ));
      // Another layer mounts over prefA and takes its cover.
      prefA.cover = otherCover;

      await tester.pumpWidget(MaterialApp(
        home: ThemeFlipLayer(pref: prefB, child: const SizedBox()),
      ));
      expect(prefA.cover, same(otherCover));
      expect(prefB.cover, isNotNull);
    });
  });

  group('app icon', () {
    const channel = MethodChannel(AppIconService.channelName);
    late List<(String, String?)> calls;
    late bool refuseAuto;
    late String nativeVariant;

    setUp(() {
      calls = <(String, String?)>[];
      refuseAuto = false;
      nativeVariant = 'default';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        final variant = (call.arguments as Map?)?['variant'] as String?;
        calls.add((call.method, variant));
        switch (call.method) {
          case 'getCurrentIcon':
            return nativeVariant;
          case 'setIcon':
            nativeVariant = variant!;
            return true;
          case 'setAutoIcon':
            return !refuseAuto;
        }
        return null;
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('stored ids and auto flags parse past case, padding and type',
        () async {
      expect(AppIconVariant.fromId(' Winter '), AppIconVariant.winter);
      expect(AppIconVariant.fromId('nonsense'), AppIconVariant.defaultIcon);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': ' FALSE ',
      });
      expect(await AppIconService().autoEnabled(), isFalse);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': 0,
      });
      expect(await AppIconService().autoEnabled(), isFalse);
    });

    test(
        'a refused re-point is not recorded, and the next launch with '
        'automatic off heals it', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'app_icon_auto': true,
        'app_icon_pending': 'winter',
        'app_icon_variant': 'winter',
      });
      nativeVariant = 'winter';
      refuseAuto = true;
      final service = AppIconService();
      expect(await service.selectManually(AppIconVariant.summer), isTrue);
      expect(nativeVariant, 'summer');

      final prefs = await SharedPreferences.getInstance();
      // The pending record still names winter: the re-point was refused,
      // so it must not claim the queued switch already holds summer.
      expect(prefs.getString('app_icon_pending'), 'winter');
      expect(prefs.getBool('app_icon_auto'), isFalse);

      // Next launch, automatic off: the stale queued switch is
      // re-pointed at the manual choice before it can land on exit.
      refuseAuto = false;
      calls.clear();
      await service.applyAutoOnLaunch(today: DateTime(2026, 12, 15));
      expect(calls, contains(('setAutoIcon', 'summer')));
      expect(calls.where((c) => c.$1 == 'setIcon'), isEmpty);
      expect(prefs.getString('app_icon_pending'), 'summer');
    });

    test('occasion boundaries around the new year and a leap February', () {
      expect(AppIconSchedule.variantForDate(DateTime(2026, 12, 29)),
          AppIconVariant.winter);
      expect(AppIconSchedule.variantForDate(DateTime(2026, 12, 30)),
          AppIconVariant.newYear);
      expect(AppIconSchedule.variantForDate(DateTime(2027, 1, 3)),
          AppIconVariant.winter);
      // 2028 Eid al-Fitr window ends 28 Feb; the leap day is winter.
      expect(AppIconSchedule.variantForDate(DateTime(2028, 2, 29)),
          AppIconVariant.winter);
    });
  });
}
