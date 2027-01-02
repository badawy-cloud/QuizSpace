// Home/dashboard rotation (06:55, implementer B): shell navigation
// logic — back-button action, initial-tab resolution, badge-load
// staleness, and deep links queueing behind the platform gate.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/screens/native_app_shell.dart';
import 'package:quizspace_mobile/services/deep_link_service.dart';

void main() {
  group('shellBackActionFor', () {
    test('back from a thumb destination returns home, not out', () {
      for (final id in ['explore', 'rewards', 'profile', 'create']) {
        expect(shellBackActionFor(id, drawerOpen: false),
            ShellBackAction.goHome,
            reason: id);
      }
    });

    test('back from home leaves the app', () {
      expect(shellBackActionFor('landing', drawerOpen: false),
          ShellBackAction.exit);
    });

    test('back with the drawer open closes it first', () {
      expect(shellBackActionFor('landing', drawerOpen: true),
          ShellBackAction.closeDrawer);
      expect(shellBackActionFor('explore', drawerOpen: true),
          ShellBackAction.closeDrawer);
    });

    test('non-bar tabs keep the old exit behaviour', () {
      // Settings in particular owns a mid-save back guard; the shell
      // must not jump home underneath it.
      for (final id in ['settings', 'aichat', 'admin', 'store', 'messages']) {
        expect(shellBackActionFor(id, drawerOpen: false),
            ShellBackAction.exit,
            reason: id);
        expect(shellBackActionFor(id, drawerOpen: true),
            ShellBackAction.exit,
            reason: id);
      }
    });
  });

  group('shellInitialDestination', () {
    const known = {'landing', 'explore', 'admin', 'notifications', 'profile'};

    test('no start lands home', () {
      final start = shellInitialDestination(null, known);
      expect(start.tabId, 'landing');
      expect(start.pendingAdmin, isFalse);
      expect(start.openNotifications, isFalse);
    });

    test('a known tab opens directly', () {
      expect(shellInitialDestination('profile', known).tabId, 'profile');
    });

    test('admin waits for the role answer instead of mounting', () {
      final start = shellInitialDestination('admin', known);
      expect(start.tabId, 'landing');
      expect(start.pendingAdmin, isTrue);
    });

    test('notifications is a sheet over home, not a page', () {
      final start = shellInitialDestination('notifications', known);
      expect(start.tabId, 'landing');
      expect(start.openNotifications, isTrue);
      expect(start.pendingAdmin, isFalse);
    });

    test('an unknown id falls back home', () {
      final start = shellInitialDestination('no-such-tab', known);
      expect(start.tabId, 'landing');
      expect(start.pendingAdmin, isFalse);
      expect(start.openNotifications, isFalse);
    });
  });

  group('shellBadgeLoadApplies', () {
    test('the freshest load for the signed-in account applies', () {
      expect(
          shellBadgeLoadApplies(
              generation: 3,
              currentGeneration: 3,
              loadUid: 'a',
              currentUid: 'a'),
          isTrue);
    });

    test('a superseded load does not resurrect a cleared badge', () {
      expect(
          shellBadgeLoadApplies(
              generation: 2,
              currentGeneration: 3,
              loadUid: 'a',
              currentUid: 'a'),
          isFalse);
    });

    test('an answer for the previous account is dropped', () {
      expect(
          shellBadgeLoadApplies(
              generation: 3,
              currentGeneration: 3,
              loadUid: 'a',
              currentUid: 'b'),
          isFalse);
    });
  });

  group('shellClampBadgeCount', () {
    test('negative counts clamp to zero', () {
      expect(shellClampBadgeCount(-1), 0);
      expect(shellClampBadgeCount(-99), 0);
    });

    test('zero and positive counts pass through', () {
      expect(shellClampBadgeCount(0), 0);
      expect(shellClampBadgeCount(7), 7);
    });
  });

  group('shellTargetQueuesBehindGate', () {
    test('legal pages stay reachable past the gate', () {
      expect(shellTargetQueuesBehindGate(DeepLinkKind.legal), isFalse);
    });

    test('every other target queues until the gate lifts', () {
      for (final kind in DeepLinkKind.values) {
        if (kind == DeepLinkKind.legal) continue;
        expect(shellTargetQueuesBehindGate(kind), isTrue, reason: '$kind');
      }
    });
  });
}
