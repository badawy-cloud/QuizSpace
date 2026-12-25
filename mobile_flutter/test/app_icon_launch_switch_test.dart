// The launch-time icon switch must never be the immediate one.
//
// Why this test exists. Switching the launcher icon disables the
// activity-alias the running activity was started through, and Android
// finishes an activity whose component has just been disabled. On a fresh
// install the automatic switch (winter, in December) therefore closed the app
// about a second after its first frame: the first thing a new member saw. The
// app now asks for the deferred switch at launch (`setAutoIcon`, applied when
// the app next leaves the screen) and keeps the immediate one (`setIcon`) for a
// manual pick in settings, where the person expects to see the change at once.
//
// This test reads the calls the app makes on that channel, so the immediate
// verb coming back to the launch path fails here instead of on someone's phone.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/app_icon_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const MethodChannel _channel = MethodChannel(AppIconService.channelName);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late String nativeVariant;
  late List<String> calls;
  late List<String> applied;

  setUp(() {
    nativeVariant = 'default';
    calls = <String>[];
    applied = <String>[];
    SharedPreferences.setMockInitialValues(<String, Object>{'app_icon_auto': true});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getCurrentIcon':
          return nativeVariant;
        case 'setIcon':
          nativeVariant = (call.arguments as Map)['variant'] as String;
          applied.add(nativeVariant);
          return true;
        case 'setAutoIcon':
          return true;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  test('a fresh start asks for the deferred switch, never the immediate one', () async {
    // 15 December is winter, and the phone is on the default icon: exactly the
    // fresh-install case that used to close the app.
    await AppIconService().applyAutoOnLaunch(today: DateTime(2026, 12, 15));
    expect(calls, contains('setAutoIcon'));
    expect(calls, isNot(contains('setIcon')),
        reason: 'the launch path must not disable the alias the activity runs on');
    expect(applied, isEmpty);
  });

  test('a start that is already on the right icon asks for nothing', () async {
    nativeVariant = 'winter';
    await AppIconService().applyAutoOnLaunch(today: DateTime(2026, 12, 15));
    expect(calls, isNot(contains('setAutoIcon')));
    expect(calls, isNot(contains('setIcon')));
  });

  test('a manual pick still switches at once', () async {
    await AppIconService().selectManually(AppIconVariant.summer);
    expect(applied, <String>['summer'],
        reason: 'a person who taps an icon expects to see it change');
  });

  test('turning the automatic mode off leaves the icon where it is', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{'app_icon_auto': false});
    await AppIconService().applyAutoOnLaunch(today: DateTime(2026, 12, 15));
    expect(calls, isNot(contains('setAutoIcon')));
    expect(calls, isNot(contains('setIcon')));
  });
}
