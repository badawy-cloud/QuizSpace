// Profile image upload rules: the web's constants, Arabic refusals with
// a next step, and the prepared-size math. Pure logic, no network.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/models/profile_models.dart';
import 'package:quizspace_mobile/screens/profile_screen.dart';

void main() {
  group('web constants', () {
    test('avatar max edge 512, cover max edge 1600', () {
      expect(ProfileImageRules.avatarMaxEdge, 512);
      expect(ProfileImageRules.coverMaxEdge, 1600);
      expect(ProfileImageRules.maxEdgeFor(ProfileImageKind.avatar), 512);
      expect(ProfileImageRules.maxEdgeFor(ProfileImageKind.cover), 1600);
    });

    test('crop aspects: square avatar, 3:1 cover', () {
      expect(ProfileImageRules.aspectFor(ProfileImageKind.avatar), 1);
      expect(ProfileImageRules.aspectFor(ProfileImageKind.cover), 3);
    });
  });

  group('source validation', () {
    test('accepts the image types the picker offers', () {
      for (final name in ['a.jpg', 'b.JPEG', 'c.png', 'd.webp', 'e.gif']) {
        expect(
          ProfileImageRules.validateSource(fileName: name, byteSize: 1024),
          isNull,
          reason: name,
        );
      }
    });

    test('refuses non-images in Arabic with the next step', () {
      final refusal = ProfileImageRules.validateSource(
        fileName: 'notes.pdf',
        byteSize: 1024,
      );
      expect(refusal, isNotNull);
      expect(refusal, contains('JPG'));
    });

    test('refuses empty and over-10MB files', () {
      expect(
        ProfileImageRules.validateSource(fileName: 'a.jpg', byteSize: 0),
        isNotNull,
      );
      final refusal = ProfileImageRules.validateSource(
        fileName: 'a.jpg',
        byteSize: ProfileImageRules.maxSourceBytes + 1,
      );
      expect(refusal, contains('10'));
      expect(
        ProfileImageRules.validateSource(
          fileName: 'a.jpg',
          byteSize: ProfileImageRules.maxSourceBytes,
        ),
        isNull,
      );
    });
  });

  group('fitWithin (the web prepare step)', () {
    test('shrinks the longest edge, keeps aspect', () {
      expect(ProfileImageRules.fitWithin(4000, 3000, 512),
          const Size(512, 384));
      expect(ProfileImageRules.fitWithin(3000, 4000, 1600),
          const Size(1200, 1600));
    });

    test('never upscales a small image', () {
      expect(
          ProfileImageRules.fitWithin(200, 200, 512), const Size(200, 200));
    });

    test('degenerate sizes stay safe', () {
      expect(ProfileImageRules.fitWithin(0, 0, 512), const Size(1, 1));
    });

    test('target size per kind', () {
      expect(ProfileImageRules.targetSize(ProfileImageKind.avatar, 1024, 1024),
          const Size(512, 512));
      expect(ProfileImageRules.targetSize(ProfileImageKind.cover, 3200, 1067),
          const Size(1600, 534));
    });
  });

  group('shrinkProfileImagePng', () {
    Future<Uint8List> noisePng(int side) async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      var seed = 7;
      for (var y = 0; y < side; y += 8) {
        for (var x = 0; x < side; x += 8) {
          seed = (seed * 1103515245 + 12345) & 0x7fffffff;
          canvas.drawRect(
            Rect.fromLTWH(x.toDouble(), y.toDouble(), 8, 8),
            Paint()..color = Color(0xFF000000 | (seed & 0xFFFFFF)),
          );
        }
      }
      final image = await recorder.endRecording().toImage(side, side);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      return data!.buffer.asUint8List();
    }

    testWidgets('bytes under the cap pass through untouched', (tester) async {
      await tester.runAsync(() async {
        final png = await noisePng(64);
        final out = await shrinkProfileImagePng(png, 1024 * 1024);
        expect(out, same(png));
      });
    });

    testWidgets('bytes over the cap shrink until they fit', (tester) async {
      await tester.runAsync(() async {
        final png = await noisePng(512);
        final cap = png.length ~/ 3;
        final out = await shrinkProfileImagePng(png, cap);
        expect(out.length, lessThan(png.length));
        // Still a decodable PNG.
        final codec = await ui.instantiateImageCodec(out);
        final frame = await codec.getNextFrame();
        expect(frame.image.width, lessThan(512));
        frame.image.dispose();
      });
    });
  });
}
