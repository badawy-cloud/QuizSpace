// Every video the app builds is a silent mascot clip, so the app must never ask
// the phone for audio focus: that request is what paused the music playing in
// another app when a quiz opened (Youssef, 22 Dec 07:49).
//
// video_player_android passes `!options.mixWithOthers` as ExoPlayer's
// handleAudioFocus, so the default (mixWithOthers false) takes focus on
// prepare, and Android then stops whatever was playing. These pin every
// VideoPlayerController in lib/ to the silent options and fail loudly if a new
// one is added without them.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/widgets/mascot/mascot_video_options.dart';

void main() {
  test('the mascot options ask for no audio focus', () {
    expect(qsSilentVideoOptions().mixWithOthers, isTrue);
  });

  test('every video player in the app is built with those options', () {
    final constructor = RegExp(r'VideoPlayerController\.\w+\s*\(');
    final offenders = <String>[];
    var found = 0;

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      // Whitespace flattened so a call split over several lines still reads as
      // one run of text.
      final source = entity.readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');
      for (final match in constructor.allMatches(source)) {
        found++;
        final call = source.substring(
            match.start, (match.start + 240).clamp(0, source.length));
        if (!call.contains('mixWithOthers: true') &&
            !call.contains('qsSilentVideoOptions()')) {
          offenders.add('${entity.path}: ${call.substring(0, 90)}');
        }
      }
    }

    expect(found, greaterThanOrEqualTo(2),
        reason: 'the scan must see the companion and the mascot players');
    expect(offenders, isEmpty,
        reason: 'a video player without the silent options takes audio focus '
            'and pauses the member\'s music:\n${offenders.join('\n')}');
  });
}
