/// What a member is told when a file could not be read.
///
/// The worker answers a failed job with its own words, and some of those words
/// are codes: `PDF_TEXT_LAYER_REJECTED|pdfjs|13890` is the one he hit on his own
/// PDF, and it reached the screen exactly as written. A member should never see
/// our vocabulary, and never see a code where an explanation and a next step
/// belong. Everything the app shows about a failed extraction goes through here.
library;

import 'dart:convert';
import 'mobile_ai_service.dart'
    show workerErrorMessage, workerMessageLeaksSecret;

/// The worker's way of saying a PDF's own text layer cannot be read.
const String pdfTextLayerRejectedCode = 'PDF_TEXT_LAYER_REJECTED';

/// A parsed rejection: which reader produced the unreadable text and how much of
/// it there was. The counts are not shown to a member; they are kept so a test
/// and a log can tell one rejection from another.
class PdfTextLayerRejection {
  const PdfTextLayerRejection({
    required this.reader,
    required this.chars,
    this.arabicMessage = '',
  });

  final String reader;
  final int chars;

  /// The worker's own sentence for a member, when the rejection carried one.
  /// Newer jobs send it; a job queued before that shape existed does not.
  final String arabicMessage;

  /// Reads a rejection out of a job error, or null for anything else.
  ///
  /// Two shapes exist. A job queued since the worker started writing sentences
  /// reports JSON: `{"code":"PDF_TEXT_LAYER_REJECTED","reader":"pdfjs",
  /// "chars":13890,"message":{"ar":"…","en":"…"}}`. Anything older reports the
  /// pipe form `PDF_TEXT_LAYER_REJECTED|<reader>|<chars>`. Both are read here so
  /// neither reaches a member as a code.
  static PdfTextLayerRejection? parse(String message) {
    final text = message.trim();
    if (text.isEmpty) return null;
    if (text.startsWith('{')) {
      final fromJson = _fromJson(text);
      if (fromJson != null) return fromJson;
    }
    if (!text.startsWith('$pdfTextLayerRejectedCode|')) return null;
    final parts = text.split('|');
    final reader = parts.length > 1 ? parts[1].trim() : '';
    final parsed = parts.length > 2 ? double.tryParse(parts[2].trim()) : null;
    // Clamp before rounding: a huge-but-finite count (1e20) must not
    // saturate/throw inside an error path.
    final chars = parsed == null || !parsed.isFinite
        ? 0
        : parsed.clamp(0, 100000000).round();
    return PdfTextLayerRejection(reader: reader, chars: chars < 0 ? 0 : chars);
  }

  static PdfTextLayerRejection? _fromJson(String text) {
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;
    final map = decoded;
    String scalarText(Object? value) => value is String
        ? value
        : value is num && value.isFinite
            ? value.toString()
            : '';
    final code =
        scalarText(map['code'] ?? map['error'] ?? map['error_code']).trim();
    if (code != pdfTextLayerRejectedCode) return null;
    final reader = scalarText(map['reader']).trim();
    final rawChars = map['chars'];
    // NaN/Infinity would make `.round()` throw inside an error path;
    // a string count ("13890", "13890.0") is still a count.
    final parsedChars = rawChars is num
        ? rawChars.toDouble()
        : double.tryParse(scalarText(rawChars).trim());
    final chars = parsedChars == null || !parsedChars.isFinite
        ? 0
        : parsedChars.clamp(0, 100000000).round();
    // The sentence is the part a member reads. It is taken only when it is
    // written in Arabic; an English-only payload leaves the app to say it its
    // own way.
    var arabic = '';
    final message = map['message'];
    if (message is Map) {
      final arValue = message['ar'];
      final ar = arValue is String ? arValue.trim() : '';
      if (ar.isNotEmpty) arabic = ar;
    } else if (message is String) {
      arabic = message.trim();
    }
    if (arabic.isNotEmpty && !RegExp(r'[\u0600-\u06FF]').hasMatch(arabic)) {
      arabic = '';
    }
    return PdfTextLayerRejection(
      reader: reader,
      chars: chars < 0 ? 0 : chars,
      arabicMessage: arabic,
    );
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

/// What the member reads when the phone stopped watching a job that is still
/// running on the worker. The work is not lost, so the line says so.
const String extractionKeepsRunningMessage =
    'الملف لسه بيتقرأ في الخلفية، والمهمة محفوظة. تقدر تقفل التطبيق، '
    'وأول ما ترجع للشاشة هنكمّل من نفس المكان بدل ما نقرا الملف من الأول.';

/// What the member reads when a remembered job is older than the retention
/// window: the file itself is gone, so nothing can be resumed.
const String extractionJobExpiredMessage =
    'الملف اللي رفعته قبل كده اتشال بعد مدة الاحتفاظ بيه (3 ساعات بالكتير)، '
    'فمش هنقدر نكمّل قراءته. ارفعه تاني ونكمّل من الأول.';

/// Said where the member picks a file, before they find out by losing one.
const String extractionRetentionNote =
    'الملف المرفوع بيتحفظ 3 ساعات بالكتير وبعدين بيتحذف.';

/// A failed file job, said by the door the member chose.
///
/// Extraction and generation are separate doors and neither falls back into
/// the other: a file with no extractable questions does not quietly become
/// generated ones, and a failed generation does not pretend the file's own
/// questions were read. The line names what did not happen and the door to
/// pick instead, the same separation the web creator states.
String fileJobFailureMessage({required String mode, required String? raw}) {
  if (mode == 'generate') {
    return '${generationFacingFileError(raw)} '
        'ما استخرجناش أسئلة موجودة في الملف بدلها؛ '
        'لو الملف فيه أسئلة جاهزة اختر «استخراج الأسئلة الموجودة».';
  }
  final base = memberFacingExtractionError(raw);
  return '$base ما ولّدناش أسئلة جديدة بدلها؛ '
      'لو عايز أسئلة جديدة من شرح الملف اختر «توليد أسئلة جديدة» بنفسك.';
}

/// A failed generation, in generation's own words.
///
/// The job underneath is shared with extraction, and its failures arrive
/// wearing extraction's vocabulary («تعذر استخراج الأسئلة»، «خدمة
/// الاستخراج»). A member who asked for new questions must never be told an
/// extraction failed — they never asked for one. Known sentences are
/// re-said as the generation failure they actually were, keeping the
/// actionable part (sign in, photograph the pages, the plan); anything
/// still carrying extraction's words after that becomes the plain
/// generation line rather than reaching the screen mislabelled.
String generationFacingFileError(String? raw) {
  var message = memberFacingExtractionError(raw);
  if (message == extractionTextLayerMessage || message.contains('طبقة النص')) {
    return 'طبقة النص في الملف ده مش مقروءة، فالتطبيق مش قادر يقرأ شرح '
        'الملف عشان يولّد منه أسئلة جديدة. صوّر صفحات الملف أو اعملهم '
        'سكان وارفعهم صور، أو جرّب نسخة تانية من الملف.';
  }
  const rewrites = <String, String>{
    'سجّل الدخول أولًا لاستخراج الأسئلة من ملف':
        'سجّل الدخول أولًا لتوليد أسئلة جديدة من ملف',
    'تعذر تأمين جلسة الاستخراج': 'تعذر تأمين جلسة التوليد',
    extractionLimitMessage:
        'خلصت استخدامات الملفات النهاردة. المجاني له 3 مرات في اليوم '
            '(توليد أو استخراج من ملف)، والحد بيتجدد بعد منتصف الليل '
            'بتوقيت UTC، أو رقّي باقتك عشان تزود الحد.',
    'خدمة الاستخراج غير مضبوطة في نسخة التطبيق الحالية':
        'خدمة توليد الأسئلة من الملف غير مضبوطة في نسخة التطبيق الحالية',
    'خدمة الاستخراج غير متاحة الآن':
        'خدمة توليد الأسئلة من الملف غير متاحة الآن',
    'خدمة الاستخراج اتأخرت': 'خدمة توليد الأسئلة من الملف اتأخرت',
    'تعذر الوصول لخدمة الاستخراج': 'تعذر الوصول لخدمة توليد الأسئلة من الملف',
    'تعذر بدء الاستخراج': 'تعذر بدء توليد الأسئلة من الملف',
    'تعذر استخراج الأسئلة من الملف': 'تعذر توليد أسئلة جديدة من شرح الملف',
    'مفيش أسئلة اتقرأت من الملف ده': 'مفيش أسئلة جديدة اتولّدت من شرح الملف ده',
    'الملف فاضي. اختر ملفًا فيه أسئلة': 'الملف فاضي. اختر ملفًا فيه شرح',
    extractionUnknownFailureMessage:
        'حصلت مشكلة في توليد أسئلة جديدة من شرح الملف، والتطبيق مش قادر '
            'يوضّح السبب. جرّب تاني، ولو اتكررت جرّب ملف تاني أو ابعتلنا '
            'من مركز التواصل.',
  };
  for (final entry in rewrites.entries) {
    message = message.replaceAll(entry.key, entry.value);
  }
  // The worker's own limit sentence in the other word order
  // («استخراج أو توليد») still carries استخراج, so the door filter
  // below replaced the one actionable fact — the day's uses are
  // spent — with a generic line inviting a retry that cannot work.
  if (message.contains('استخراج') &&
      (message.contains('استخدامات الملفات') ||
          message.contains('حد الاستخدام') ||
          message.contains('الحد اليومي'))) {
    return 'خلصت استخدامات الملفات النهاردة. المجاني له 3 مرات في اليوم '
        '(توليد أو استخراج من ملف)، والحد بيتجدد بعد منتصف الليل '
        'بتوقيت UTC، أو رقّي باقتك عشان تزود الحد.';
  }
  if (message.contains('استخراج') ||
      message.contains('اتستخرج') ||
      message.contains('المستخرج')) {
    return 'تعذر توليد أسئلة جديدة من شرح الملف ده. جرّب ملفًا أوضح '
        'أو عددًا أقل من الأسئلة.';
  }
  return message;
}

/// What the member reads for any other failure whose own words are ours.
const String extractionUnknownFailureMessage =
    'حصلت مشكلة في قراءة الملف، والتطبيق مش قادر يوضّح السبب. جرّب تاني، '
    'ولو اتكررت جرّب ملف تاني أو ابعتلنا من مركز التواصل.';

/// What a member reads when the day's file uses are spent. Extraction is
/// included for every plan — Free gets 3 file uses a day, extraction or
/// generation — so a refusal here is the daily limit, never a paywall on
/// extraction itself. The worker's own Arabic sentence normally carries the
/// member's exact limit; this is the fallback when it says nothing usable.
const String extractionLimitMessage =
    'خلصت استخدامات الملفات النهاردة. المجاني له 3 مرات في اليوم '
    '(استخراج أو توليد من ملف)، والحد بيتجدد بعد منتصف الليل بتوقيت UTC، '
    'أو رقّي باقتك عشان تزود الحد.';

/// Turns a refused extraction request into a line the member can act on.
///
/// The worker's refusal reaches the app in more than one shape — an Arabic
/// `error` sentence, a `code` such as `plan_required`, or a bare status — so
/// this reads both fields through the same mapping the AI routes use instead
/// of letting a plan refusal fall through to a generic failure that invites a
/// retry which can never work (main, 2026-12-27).
String extractionRefusalMessage({
  required int status,
  required Map<String, dynamic> body,
}) =>
    workerErrorMessage(
      status: status,
      body: body,
      paidMessage: extractionLimitMessage,
      failureMessage: extractionFailureMessage,
    );

/// Said when the worker refused a request and said nothing usable about why.
const String extractionFailureMessage =
    'خدمة الاستخراج غير متاحة الآن. حاول مرة أخرى.';

/// Arabic letters, so "is this written for a member?" is a fact and not a guess.
final RegExp _arabic = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]');

/// Our own vocabulary: SCREAMING_SNAKE codes, snake_case codes, a bare status,
/// or a payload. None of these belongs on a member's screen.
final RegExp _internalCode = RegExp(
  r'[A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+' // PDF_TEXT_LAYER_REJECTED
  r'|\b[a-z][a-z0-9]*(?:_[a-z0-9]+)+\b' // cosmo_save_failed, not_available
  r'|\b(?:HTTP|status|code)\s*[:=]?\s*[1-5]\d\d\b'
  r'|\b[1-5]\d\d\b\s*(?:failed|error)', // "Job creation failed: 409"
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
  final rejection = PdfTextLayerRejection.parse(message);
  if (rejection != null) {
    // A job that carries the worker's own Arabic sentence gets that sentence:
    // it is written for a member and it describes what the worker did with the
    // file. A job old enough to carry only the pipe form falls back to the
    // app's own line, because the worker of that day did nothing for it.
    final sentence = rejection.arabicMessage;
    return sentence.isNotEmpty &&
            sentence.runes.length <= 600 &&
            !_internalCode.hasMatch(sentence) &&
            !workerMessageLeaksSecret(sentence)
        ? sentence
        : extractionTextLayerMessage;
  }
  // An Arabic sentence carrying a URL or token (a signed storage link in a
  // worker error, say) is not safe to echo back, however member-facing its
  // words look.
  if (workerMessageLeaksSecret(message)) {
    return extractionUnknownFailureMessage;
  }
  if (_internalCode.hasMatch(message)) return extractionUnknownFailureMessage;
  if (!_arabic.hasMatch(message)) return extractionUnknownFailureMessage;
  // A member sentence is short. A multi-kilobyte Arabic payload is a
  // log or a dump wearing Arabic, not words written for the member.
  if (message.runes.length > 600) return extractionUnknownFailureMessage;
  return message;
}

/// A worker warning/progress line fit to show, or null to drop it.
///
/// Warnings ride the job payload and at least one screen joins them
/// raw into its note, so the gate lives at the parse: Arabic only,
/// no code, no link/token, and capped — a warning is a sentence,
/// not a page. Dropping beats inventing a replacement here: the
/// result summary already states what landed.
String? memberFacingExtractionWarning(String? raw) {
  final message = (raw ?? '').trim();
  if (message.isEmpty) return null;
  if (!_arabic.hasMatch(message)) return null;
  if (_internalCode.hasMatch(message)) return null;
  if (workerMessageLeaksSecret(message)) return null;
  if (message.runes.length > 320) {
    return '${String.fromCharCodes(message.runes.take(319))}…';
  }
  return message;
}

/// What the member reads when picking a file failed on the device.
///
/// The picker's own exception can carry platform English or a code;
/// it reaches the screen only when it is already member Arabic.
/// This is not a job failure, so neither door's failure copy (which
/// would claim a job ran) is borrowed for it.
String memberFacingFilePickError(String? raw) {
  final message = (raw ?? '').trim();
  if (message.isNotEmpty &&
      message.runes.length <= 600 &&
      _arabic.hasMatch(message) &&
      !_internalCode.hasMatch(message) &&
      !workerMessageLeaksSecret(message)) {
    return message;
  }
  return 'تعذر قراءة الملف من الجهاز. جرّب ملفًا آخر.';
}
