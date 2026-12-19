// Classroom message encryption: the app must read what the web wrote
// and write what the web can read (src/lib/encryption.ts — PBKDF2
// 100k/SHA-256, salt = classId, AES-256-GCM, wire
// E2EE::AES-GCM::<iv>::<ciphertext+tag>).
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/classroom_crypto.dart';

void main() {
  group('web interop vector', () {
    // Produced by the web algorithm itself (Node WebCrypto, the same
    // calls encryption.ts makes) for classId 'class-interop-42', IV
    // 01..0c and the plaintext below. If this fails, the fleets have
    // diverged and classroom messages stop crossing over.
    const classId = 'class-interop-42';
    const plaintext =
        'أهلاً بالفصل! الدرس بكرة الساعة ٥ — bring your notebook.';
    const wire =
        'E2EE::AES-GCM::AQIDBAUGBwgJCgsM::lLjiMM3Gg9GvDDo0g4/fiC7MWXddrzoR5jCE+/wG+Zyco/qTkym92+Qdu0CrPxwgLsGulNQjc9cvws0GdX3kWlcVwpNZLYCcUn2PEn6SE/nLUznF9BmqDdH/uGm1XZkYTJzNGAs=';

    test('decrypts a web-written message', () {
      expect(decryptClassroomMessage(wire, classId), plaintext);
    });

    test('encrypts to the identical wire bytes for the same IV', () {
      final iv = Uint8List.fromList(List.generate(12, (i) => i + 1));
      expect(
        encryptClassroomMessage(plaintext, classId, ivOverride: iv),
        wire,
      );
    });

    test('a different class id cannot open it', () {
      expect(decryptClassroomMessage(wire, 'class-other'),
          'تعذر فك تشفير الرسالة');
    });
  });

  group('round trip and shape', () {
    test('random-IV round trip, Arabic and quiz embed', () {
      const classId = 'cls-1';
      for (final text in [
        'رسالة قصيرة',
        '[QUIZ_EMBED:quiz-9:اختبار الأحياء]',
        'طويلة ' * 200,
      ]) {
        final wire = encryptClassroomMessage(text, classId);
        expect(isClassroomWireFormat(wire), isTrue);
        expect(decryptClassroomMessage(wire, classId), text);
      }
    });

    test('plain legacy rows pass through, broken wire reads honestly', () {
      expect(decryptClassroomMessage('نص قديم', 'cls-1'), 'نص قديم');
      expect(decryptClassroomMessage('E2EE::AES-GCM::x', 'cls-1'),
          'رسالة بصيغة غير معروفة');
      expect(isClassroomWireFormat('E2EE::AES-GCM::x::y'), isFalse);
      expect(isClassroomWireFormat('hello'), isFalse);
    });

    test('tampered ciphertext fails the tag', () {
      final wire = encryptClassroomMessage('سر', 'cls-1');
      final parts = wire.split('::');
      final sealed = base64Decode(parts[3]);
      sealed[0] ^= 1;
      final tampered = 'E2EE::AES-GCM::${parts[2]}::${base64Encode(sealed)}';
      expect(
          decryptClassroomMessage(tampered, 'cls-1'), 'تعذر فك تشفير الرسالة');
    });
  });

  group('AES-256-GCM primitive (NIST-style vector)', () {
    test('zero key, zero IV, empty plaintext tag', () {
      // McGrew–Viega GCM test case: K=0, IV=0, P empty ->
      // T = dc... for AES-128; for AES-256 the known tag is
      // 530f8afbc74536b9a963b4f1c4cb738b.
      final sealed = aesGcmEncrypt(Uint8List(32), Uint8List(12), const <int>[]);
      expect(
        sealed.map((b) => b.toRadixString(16).padLeft(2, '0')).join(),
        '530f8afbc74536b9a963b4f1c4cb738b',
      );
      expect(aesGcmDecrypt(Uint8List(32), Uint8List(12), sealed), isEmpty);
    });
  });
}
