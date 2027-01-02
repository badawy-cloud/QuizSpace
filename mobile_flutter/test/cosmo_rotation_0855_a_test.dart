// Cosmo rotation 08:55 (a): the pure guards behind this round's fixes —
// over-long prompts refused before the composer clears, one client id
// per turn (reused by retry), malformed stored cards never taking the
// history read down, only safe links handed to other apps, and blank
// history rows not standing as empty bubbles.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/screens/cosmo_screen.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart';

void main() {
  group('cosmoPromptTooLong', () {
    test('accepts a normal question and one exactly at the limit', () {
      expect(cosmoPromptTooLong('اشرح الخلية'), isFalse);
      expect(cosmoPromptTooLong('a' * cosmoMaxPromptLength), isFalse);
    });

    test('refuses one character past the limit', () {
      expect(cosmoPromptTooLong('a' * (cosmoMaxPromptLength + 1)), isTrue);
    });

    test('surrounding whitespace does not count against the member', () {
      expect(
        cosmoPromptTooLong('  ${'a' * cosmoMaxPromptLength}  '),
        isFalse,
      );
      expect(cosmoPromptTooLong('   '), isFalse);
    });
  });

  group('cosmoClientMessageId', () {
    test('is stable for the same turn, so a retry reuses it verbatim', () {
      expect(
        cosmoClientMessageId(millis: 123, sequence: 4),
        cosmoClientMessageId(millis: 123, sequence: 4),
      );
    });

    test('two turns in the same millisecond still differ', () {
      expect(
        cosmoClientMessageId(millis: 123, sequence: 4),
        isNot(cosmoClientMessageId(millis: 123, sequence: 5)),
      );
    });
  });

  group('cosmoStringKeyedMap', () {
    test('passes a string-keyed map through', () {
      expect(cosmoStringKeyedMap({'a': 1}), {'a': 1});
    });

    test('rejects non-maps and non-string keys instead of throwing', () {
      expect(cosmoStringKeyedMap(null), isNull);
      expect(cosmoStringKeyedMap('nope'), isNull);
      expect(cosmoStringKeyedMap([1, 2]), isNull);
      expect(cosmoStringKeyedMap({1: 'x'}), isNull);
      expect(cosmoStringKeyedMap({'ok': 1, 2: 'x'}), isNull);
    });
  });

  group('cosmoRestoredAction', () {
    test('restores a stored file card', () {
      final action = cosmoRestoredAction<CosmoFileAction>(
        {
          'cosmoFile': {
            'type': 'file',
            'format': 'txt',
            'title': 'ملخص',
            'content': 'النقط المهمة',
          },
        },
        'cosmoFile',
      );
      expect(action, isNotNull);
      expect(action!.title, 'ملخص');
    });

    test('malformed metadata draws nothing and never throws', () {
      expect(cosmoRestoredAction<CosmoFileAction>(null, 'cosmoFile'), isNull);
      expect(
        cosmoRestoredAction<CosmoFileAction>(
            {'cosmoFile': 'junk'}, 'cosmoFile'),
        isNull,
      );
      expect(
        cosmoRestoredAction<CosmoFileAction>({
          'cosmoFile': {1: 'x'}
        }, 'cosmoFile'),
        isNull,
      );
      expect(
        cosmoRestoredAction<CosmoFileAction>({
          'cosmoFile': {'type': 'file'}
        }, 'cosmoFile'),
        isNull,
      );
    });

    test('a card of another kind is not drawn as this kind', () {
      expect(
        cosmoRestoredAction<CosmoImageAction>(
          {
            'cosmoImage': {
              'type': 'file',
              'format': 'txt',
              'title': 'ملخص',
              'content': 'x',
            },
          },
          'cosmoImage',
        ),
        isNull,
      );
    });
  });

  group('cosmoSafeExternalLink', () {
    test('allows plain http/https, mailto and tel', () {
      expect(cosmoSafeExternalLink('https://example.com/a?b=1'),
          'https://example.com/a?b=1');
      expect(cosmoSafeExternalLink('http://example.com'), isNotNull);
      expect(cosmoSafeExternalLink('mailto:a@example.com'), isNotNull);
      expect(cosmoSafeExternalLink('tel:+201000000000'), isNotNull);
    });

    test('refuses unsafe schemes and host-less addresses', () {
      expect(cosmoSafeExternalLink('javascript:alert(1)'), isNull);
      expect(cosmoSafeExternalLink('file:///etc/passwd'), isNull);
      expect(cosmoSafeExternalLink('intent://scan'), isNull);
      expect(cosmoSafeExternalLink('https:///path-only'), isNull);
      expect(cosmoSafeExternalLink('mailto:'), isNull);
      expect(cosmoSafeExternalLink(''), isNull);
      expect(cosmoSafeExternalLink('   '), isNull);
    });

    test('refuses embedded credentials that disguise the real host', () {
      expect(
        cosmoSafeExternalLink('https://trusted.example@evil.example/'),
        isNull,
      );
    });

    test('refuses whitespace/control smuggling and over-long links', () {
      expect(cosmoSafeExternalLink('https://example.com/a b'), isNull);
      expect(cosmoSafeExternalLink('https://example.com/\n'), isNull);
      expect(
        cosmoSafeExternalLink('https://example.com/${'a' * 4000}'),
        isNull,
      );
    });
  });

  group('cosmoDropBlankMessages', () {
    test('drops blank rows, keeps words and card-only rows', () {
      const file = CosmoFileAction(format: 'txt', title: 'ملخص', content: 'x');
      final kept = cosmoDropBlankMessages(const [
        CosmoMessage(fromUser: false, text: ''),
        CosmoMessage(fromUser: true, text: '   '),
        CosmoMessage(fromUser: false, text: 'إجابة'),
        CosmoMessage(fromUser: false, text: '', file: file),
        CosmoMessage(fromUser: true, text: '', attachmentName: 'lecture.pdf'),
        CosmoMessage(fromUser: true, text: ' ', attachmentName: '  '),
      ]);
      expect(kept.map((m) => m.text), ['إجابة', '', '']);
      expect(kept[1].file, isNotNull);
      expect(kept[2].attachmentName, 'lecture.pdf');
    });
  });
}
