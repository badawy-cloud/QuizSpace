import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

/// Saves every screenshot a test takes into build/uat-screenshots/, which the
/// Android emulator workflow uploads as the run's artifact.
///
/// The path is relative to the working directory of `flutter drive`, which is
/// mobile_flutter/, so the files land inside the project and not somewhere the
/// artifact step has to guess at.
Future<void> main() async {
  await integrationDriver(
    onScreenshot: (String name, List<int> bytes, [Map<String, Object?>? args]) async {
      final file = File('build/uat-screenshots/$name.png');
      await file.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      stdout.writeln('screenshot ${file.path} (${bytes.length} bytes)');
      return true;
    },
  );
}
