// What a member reads when a file could not be read. The worker answers a
// failed job with its own words, and some of those are codes: his own PDF came
// back as PDF_TEXT_LAYER_REJECTED|pdfjs|13890 and that string reached the
// screen unchanged. These tests hold the line between our vocabulary and his.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/extraction_errors.dart';

void main() {
  group('a text layer the worker could not read', () {
    test('is recognised and explained, never shown as a code', () {
      const raw = 'PDF_TEXT_LAYER_REJECTED|pdfjs|13890';
      final rejection = PdfTextLayerRejection.parse(raw);
      expect(rejection, isNotNull);
      expect(rejection!.reader, 'pdfjs');
      expect(rejection.chars, 13890);

      final shown = memberFacingExtractionError(raw);
      expect(shown, extractionTextLayerMessage);
      expect(shown.contains('PDF_TEXT_LAYER_REJECTED'), isFalse,
          reason: 'the member saw the worker code before this');
      expect(shown.contains('13890'), isFalse);
      expect(shown.contains('طبقة النص'), isTrue,
          reason: 'it has to say what is wrong with the file');
      expect(shown.contains('سكان'), isTrue,
          reason: 'and what to do instead');
    });

    test('the other reader parses the same way', () {
      final rejection =
          PdfTextLayerRejection.parse('PDF_TEXT_LAYER_REJECTED|pdf-text-fallback|25889');
      expect(rejection!.reader, 'pdf-text-fallback');
      expect(rejection.chars, 25889);
    });
  });

  group('anything else carrying our vocabulary', () {
    test('a status code is replaced, not shown', () {
      final shown = memberFacingExtractionError('Job creation failed: 409');
      expect(shown, extractionUnknownFailureMessage);
      expect(shown.contains('409'), isFalse);
    });

    test('a snake_case server code is replaced', () {
      expect(memberFacingExtractionError('cosmo_save_failed'),
          extractionUnknownFailureMessage);
      expect(memberFacingExtractionError('not_available'),
          extractionUnknownFailureMessage);
    });

    test('an English failure with no Arabic is replaced', () {
      expect(memberFacingExtractionError('Provider chain exhausted'),
          extractionUnknownFailureMessage);
    });

    test('an empty error still says something a member can act on', () {
      expect(memberFacingExtractionError(''), extractionUnknownFailureMessage);
      expect(memberFacingExtractionError(null), extractionUnknownFailureMessage);
    });
  });

  group('a message written for a member', () {
    test('is passed through untouched', () {
      const arabic = 'مفيش أسئلة صالحة اتقرأت من الملف ده. جرّب ملفًا أوضح.';
      expect(memberFacingExtractionError(arabic), arabic);
    });

    test('is passed through even when it mentions a page count', () {
      const arabic = 'الصفحة 3 ما اتقريتش. لم يتم إنشاء اختبار من قراءة ناقصة.';
      expect(memberFacingExtractionError(arabic), arabic);
    });
  });
}
