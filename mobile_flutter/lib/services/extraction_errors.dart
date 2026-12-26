/// What a member is told when a file could not be read.
///
/// The worker answers a failed job with its own words, and some of those words
/// are codes: `PDF_TEXT_LAYER_REJECTED|pdfjs|13890` is the one he hit on his own
/// PDF, and it reached the screen exactly as written. A member should never see
/// our vocabulary, and never see a code where an explanation and a next step
/// belong. Everything the app shows about a failed extraction goes through here.
library;

/// The worker's way of saying a PDF's own text layer cannot be read.
const String pdfTextLayerRejectedCode = 'PDF_TEXT_LAYER_REJECTED';

/// A parsed rejection: which reader produced the unreadable text and how much of
/// it there was. The counts are not shown to a member; they are kept so a test
/// and a log can tell one rejection from another.
class PdfTextLayerRejection {
  const PdfTextLayerRejection({required this.reader, required this.chars});

  final String reader;
  final int chars;

  /// Reads `PDF_TEXT_LAYER_REJECTED|<reader>|<chars>` out of a job error, or
  /// null for anything else.
  static PdfTextLayerRejection? parse(String message) {
    final text = message.trim();
    if (!text.startsWith('$pdfTextLayerRejectedCode|')) return null;
    final parts = text.split('|');
    final reader = parts.length > 1 ? parts[1].trim() : '';
    final chars = parts.length > 2 ? int.tryParse(parts[2].trim()) ?? 0 : 0;
    return PdfTextLayerRejection(reader: reader, chars: chars < 0 ? 0 : chars);
  }
}

/// What the member reads when the file's text layer could not be read.
///
/// The web draws the pages in the browser and reads them as images, so it can
/// say the pages were read as images. This app cannot draw a PDF page, so it
/// says the truth instead of borrowing a sentence it did not earn: the text
/// layer is unreadable, and the way through is photos or a scan.
const String extractionTextLayerMessage =
    'طبقة النص في الملف ده مش مقروءة، فالتطبيق مش قادر يقرأ الأسئلة منها. '
    'صوّر صفحات الملف أو اعملهم سكان وارفعهم صور، أو جرّب نسخة تانية من الملف.';

/// What the member reads for any other failure whose own words are ours.
const String extractionUnknownFailureMessage =
    'حصلت مشكلة في قراءة الملف، والتطبيق مش قادر يوضّح السبب. جرّب تاني، '
    'ولو اتكررت جرّب ملف تاني أو ابعتلنا من مركز التواصل.';

/// Arabic letters, so "is this written for a member?" is a fact and not a guess.
final RegExp _arabic = RegExp(r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]');

/// Our own vocabulary: SCREAMING_SNAKE codes, snake_case codes, a bare status,
/// or a payload. None of these belongs on a member's screen.
final RegExp _internalCode = RegExp(
  r'[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+'          // PDF_TEXT_LAYER_REJECTED
  r'|\b[a-z][a-z0-9]*(?:_[a-z0-9]+)+\b'     // cosmo_save_failed, not_available
  r'|\b(?:HTTP|status|code)\s*[:=]?\s*[1-5]\d\d\b'
  r'|\b[1-5]\d\d\b\s*(?:failed|error)',     // "Job creation failed: 409"
  caseSensitive: false,
);

/// Turns whatever a failed extraction reported into a line a member can read
/// and act on.
///
/// A message the worker already wrote in Arabic is passed through untouched:
/// it was written for a member. Anything carrying a code, a status or no
/// Arabic at all is replaced, so a new code added to the worker tomorrow shows
/// the honest generic line instead of reaching the screen.
String memberFacingExtractionError(String? raw) {
  final message = (raw ?? '').trim();
  if (message.isEmpty) return extractionUnknownFailureMessage;
  if (PdfTextLayerRejection.parse(message) != null) {
    return extractionTextLayerMessage;
  }
  if (_internalCode.hasMatch(message)) return extractionUnknownFailureMessage;
  if (!_arabic.hasMatch(message)) return extractionUnknownFailureMessage;
  return message;
}
