// What a member reads when a file could not be read. The worker answers a
// failed job with its own words, and some of those are codes: his own PDF came
// back as PDF_TEXT_LAYER_REJECTED|pdfjs|13890 and that string reached the
// screen unchanged. These tests hold the line between our vocabulary and his.
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/services/extraction_errors.dart';
import 'package:quizspace_mobile/services/mobile_ai_service.dart'
    show workerErrorMessage;

void main() {
  // A refusal has to reach the member as something they can act on. The
  // worker says it in more than one shape, so each shape is pinned here: a
  // plan refusal is an offer, never "something went wrong, try again".
  test('the limit line is what the create screen shows a free account', () {
    // The service throws the refusal as a MobileSessionException and the
    // create screen puts that message through memberFacingExtractionError
    // before it draws it. If that filter rewrote the paid line, a free
    // account would read the generic failure again and the routing would
    // have bought nothing (main, 2026-12-27 07:16).
    expect(memberFacingExtractionError(extractionLimitMessage),
        extractionLimitMessage);
  });

  group('extraction refusals', () {
    test('a plan_required code is the limit message', () {
      expect(
        extractionRefusalMessage(
            status: 403, body: const {'code': 'plan_required'}),
        extractionLimitMessage,
      );
    });

    test('a plan_required error string is the limit message too', () {
      expect(
        extractionRefusalMessage(
            status: 403, body: const {'error': 'plan_required'}),
        extractionLimitMessage,
      );
    });

    test('a 403 with no code and no Arabic is the limit message', () {
      expect(
        extractionRefusalMessage(status: 403, body: const {}),
        extractionLimitMessage,
      );
    });

    test('the worker\'s own Arabic refusal passes through', () {
      const sentence = 'الاستخراج متاح في خطتك الحالية من أول الشهر الجاي.';
      expect(
        extractionRefusalMessage(status: 403, body: const {'error': sentence}),
        sentence,
      );
    });

    test('a server failure stays a plain failure', () {
      expect(
        extractionRefusalMessage(status: 500, body: const {}),
        extractionFailureMessage,
      );
    });

    test('a busy worker says so', () {
      expect(
        extractionRefusalMessage(status: 429, body: const {}),
        contains('مشغولة'),
      );
    });
  });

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
      expect(shown.contains('سكان'), isTrue, reason: 'and what to do instead');
    });

    test('the newer JSON shape is read, sentence and all', () {
      const raw =
          '{"code":"PDF_TEXT_LAYER_REJECTED","reader":"pdfjs","chars":13890,'
          '"message":{"ar":"طبقة النص داخل الملف مش مقروءة (13890 حرفًا)، فقرأنا صفحاته كصور بدلًا منها.",'
          '"en":"The file\'s own text layer could not be read (13890 characters), so its pages were read as images instead."}}';
      final rejection = PdfTextLayerRejection.parse(raw);
      expect(rejection, isNotNull,
          reason: 'a JSON rejection is still a rejection');
      expect(rejection!.reader, 'pdfjs');
      expect(rejection.chars, 13890);
      expect(rejection.arabicMessage,
          startsWith('طبقة النص داخل الملف مش مقروءة'));

      final shown = memberFacingExtractionError(raw);
      expect(shown, rejection.arabicMessage,
          reason:
              'the worker writes that sentence for a member, so it is shown as written');
      expect(shown.contains('PDF_TEXT_LAYER_REJECTED'), isFalse);
      expect(shown.contains('{'), isFalse);
    });

    test('a JSON rejection with no sentence gets the app\'s own line', () {
      const raw =
          '{"code":"PDF_TEXT_LAYER_REJECTED","reader":"pdf-text-fallback","chars":0}';
      expect(PdfTextLayerRejection.parse(raw), isNotNull);
      expect(memberFacingExtractionError(raw), extractionTextLayerMessage);
    });

    test('JSON that is not a rejection is not mistaken for one', () {
      expect(PdfTextLayerRejection.parse('{"code":"not_available"}'), isNull);
      expect(PdfTextLayerRejection.parse('{"broken":'), isNull);
      expect(memberFacingExtractionError('{"code":"not_available"}'),
          extractionUnknownFailureMessage);
    });

    test('the other reader parses the same way', () {
      final rejection = PdfTextLayerRejection.parse(
          'PDF_TEXT_LAYER_REJECTED|pdf-text-fallback|25889');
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
      expect(
          memberFacingExtractionError(null), extractionUnknownFailureMessage);
    });
  });

  group('a message carrying a URL or token', () {
    test('is never passed through, however Arabic it is', () {
      const leaked =
          'تعذر قراءة الملف من https://storage.example.test/file.pdf?token=abc123 جرّب تاني.';
      final shown = memberFacingExtractionError(leaked);
      expect(shown, extractionUnknownFailureMessage);
      expect(shown.contains('storage.example'), isFalse);
      expect(shown.contains('abc123'), isFalse);
    });

    test('a bearer token in Arabic words is replaced too', () {
      final shown = memberFacingExtractionError(
          'انتهت الجلسة Bearer eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.payload');
      expect(shown, extractionUnknownFailureMessage);
    });

    test('the worker refusal mapping applies the same guard', () {
      final shown = workerErrorMessage(
        status: 500,
        body: const {
          'error': 'حصلت مشكلة، شوف https://example.test/x?signature=zzz'
        },
        paidMessage: 'مدفوع',
        failureMessage: 'الخدمة غير متاحة.',
      );
      expect(shown, 'الخدمة غير متاحة.');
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
