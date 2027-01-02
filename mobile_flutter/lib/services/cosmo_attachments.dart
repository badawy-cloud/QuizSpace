import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

/// One file the player attached to a Cosmo message.
///
/// The shape is the one the web composer sends to the worker (`name`,
/// `mimeType`, base64 `data`), so Cosmo reads the file on the server exactly as
/// it does for the website: vision for images and PDFs, text extraction for
/// documents, and the edit/convert tools when the prompt asks for them.
class CosmoAttachment {
  const CosmoAttachment({
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.data,
  });

  final String name;
  final String mimeType;
  final int sizeBytes;

  /// Base64 payload without the data-URL prefix, as the worker expects it.
  final String data;

  bool get isImage => mimeType.toLowerCase().startsWith('image/');

  Map<String, Object?> toRequestJson() =>
      {'name': name, 'mimeType': mimeType, 'data': data};

  String get sizeLabel {
    if (sizeBytes <= 0) return '0 ك.ب';
    // Under a kilobyte the honest unit is bytes: «1 ك.ب» for a 12-byte
    // note overstates it by two orders of magnitude.
    if (sizeBytes < 1024) return '$sizeBytes بايت';
    final kb = (sizeBytes / 1024).ceil();
    // 1,048,575 bytes ceil to 1024 ك.ب, which reads as a broken unit;
    // promote at the rounded boundary, and decide the MB decimals from
    // the rounded value so 9.96 MB does not print as «10.0».
    if (kb >= 1024) {
      final mb = sizeBytes / (1024 * 1024);
      final rounded = double.parse(mb.toStringAsFixed(1));
      return '${rounded.toStringAsFixed(rounded >= 10 ? 0 : 1)} م.ب';
    }
    return '$kb ك.ب';
  }
}

/// A refusal the player should read, in their own language.
class CosmoAttachmentException implements Exception {
  const CosmoAttachmentException(this.message);

  final String message;

  @override
  String toString() => message;
}

abstract final class CosmoAttachments {
  /// The worker's own ceiling: 10 MB for the files on one message together
  /// (`COSMO_MAX_UPLOAD_BYTES`). Kept equal here so an oversized file is
  /// refused instantly instead of after a slow upload.
  static const int maxBytes = 10 * 1024 * 1024;

  /// Two files in one message, the worker's `COSMO_MAX_ATTACHMENTS`.
  static const int maxCount = 2;

  static const List<String> extensions = [
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'md',
    'txt',
    'png',
    'jpg',
    'jpeg',
    'webp',
  ];

  /// The image extensions, so the composer's «الصور» door opens the same
  /// picker filtered to pictures. The app has no camera capture of its own:
  /// there is no image_picker in the build and adding one is a native
  /// dependency, not a patch - so a camera row would be a row that does
  /// nothing, and there isn't one (Youssef, 2026-12-27).
  static const List<String> imageExtensions = ['png', 'jpg', 'jpeg', 'webp'];

  static const Map<String, String> _mimeByExtension = {
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx':
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'md': 'text/markdown',
    'txt': 'text/plain',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
  };

  static final RegExp _pathSeparator = RegExp(r'[/\\]');
  // Control characters, the characters no filesystem accepts in a name,
  // and the invisible direction controls (bidi overrides/isolates, the
  // Arabic/Latin direction marks, word joiner, soft hyphen, zero-width
  // space): those let a name display as a different extension than the
  // one it carries, or hide a suffix after the real extension.
  static final RegExp _unsafeNameChars = RegExp(
      r'[\x00-\x1F\x7F:*?"<>|\u00AD\u061C\u180E\u200B\u200E\u200F'
      r'\u202A-\u202E\u2060\u2066-\u2069\uFEFF]');
  static final RegExp _trailingDotsOrSpaces = RegExp(r'[.\s]+$');
  static final RegExp _leadingDotsOrSpaces = RegExp(r'^[.\s]+');

  static String extensionOf(String name) {
    // The extension belongs to the basename: a dot in a folder part of a
    // path («my.files/lecture») is not one, and stray spaces around a
    // picked name do not change its type.
    final base = name.trim().split(_pathSeparator).last.trim();
    final dot = base.lastIndexOf('.');
    if (dot < 0 || dot == base.length - 1) return '';
    return base.substring(dot + 1).trim().toLowerCase();
  }

  /// [text] cut to at most [maxLength] code units without splitting a
  /// surrogate pair: a lone half of an emoji in a name renders as a
  /// replacement box and can make the worker's JSON parser refuse it.
  static String _truncate(String text, int maxLength) {
    if (text.length <= maxLength) return text;
    var cut = text.substring(0, maxLength);
    final last = cut.codeUnitAt(cut.length - 1);
    if (last >= 0xD800 && last <= 0xDBFF) {
      cut = cut.substring(0, cut.length - 1);
    }
    // A cut right after a zero-width joiner leaves half an emoji
    // sequence dangling; the joiner alone renders as nothing useful.
    while (cut.endsWith('\u200D')) {
      cut = cut.substring(0, cut.length - 1);
    }
    return cut;
  }

  static String mimeFor(String name) =>
      _mimeByExtension[extensionOf(name)] ?? 'application/octet-stream';

  static bool isSupported(String name) =>
      _mimeByExtension.containsKey(extensionOf(name));

  /// Why a study-hub file cannot be saved, in Arabic, or null when it
  /// can. Same extensions and 10 MiB ceiling as [pick], so the form
  /// can refuse before reserve is ever called.
  static String? studyFileError(String name, int sizeBytes) {
    // Judged on the sanitised name, like the picker and [fromBytes]: a
    // stored path or an invisible suffix must not make the same file
    // acceptable through one door and refused through another.
    if (!isSupported(safeName(name))) {
      return 'نوع الملف ده مش مدعوم. المدعوم: PDF وWord وExcel '
          'وPowerPoint ونص (txt/md) وصور (jpg/png/webp).';
    }
    if (sizeBytes <= 0) {
      return 'الملف ده فاضي. اختر ملفًا فيه محتوى وجرّب تاني.';
    }
    if (sizeBytes > maxBytes) {
      return 'حجم الملف لازم يكون 10 ميجابايت أو أقل. '
          'اضغطه أو ارفع جزءًا منه.';
    }
    return null;
  }

  /// [studyFileError] as a throw, for the upload path.
  static void validateStudyFile(String name, int sizeBytes) {
    final error = studyFileError(name, sizeBytes);
    if (error != null) throw CosmoAttachmentException(error);
  }

  /// A name safe to send and to show: basename only (a picked or stored
  /// name can carry a path), no control characters, and short enough that
  /// no filesystem or server filename limit is the thing that refuses it.
  /// The extension is kept whole, since it decides the type.
  static String safeName(String name) {
    final base = name
        .split(_pathSeparator)
        .last
        .replaceAll(_unsafeNameChars, ' ')
        .trim();
    final ext = extensionOf(base);
    // A very long «extension» is not one this app supports, and keeping
    // it whole would break the length promise below; cap the whole
    // name instead of preserving a suffix no door accepts.
    if (ext.isEmpty || ext.length > 20) {
      final capped = _truncate(base, 100)
          .replaceAll(_trailingDotsOrSpaces, '')
          .replaceAll(_leadingDotsOrSpaces, '')
          .trim();
      // A name of nothing but dots/spaces/invisibles must still show
      // as something on the chip, not as a blank.
      return capped.isEmpty ? 'file' : capped;
    }
    var stem = base
        .substring(0, base.length - ext.length - 1)
        .replaceAll(_trailingDotsOrSpaces, '')
        // A leading dot makes a hidden file on most filesystems; the
        // name sent and shown should be the visible one.
        .replaceAll(_leadingDotsOrSpaces, '')
        .trim();
    if (stem.isEmpty) stem = 'file';
    stem = _truncate(stem, 90)
        .replaceAll(_trailingDotsOrSpaces, '')
        .trim();
    if (stem.isEmpty) stem = 'file';
    return '$stem.$ext';
  }

  /// Whether [data] is exactly the padded base64 of [sizeBytes] bytes:
  /// the right length, padding only where the size puts it, and no
  /// character outside the alphabet (a data-URL prefix, whitespace from
  /// a copy-paste, or a truncated payload all fail here, on the phone,
  /// instead of at the worker after the quota is spent).
  static bool _isExactBase64(String data, int sizeBytes) {
    if (data.length != ((sizeBytes + 2) ~/ 3) * 4) return false;
    final padding = (3 - sizeBytes % 3) % 3;
    final bodyEnd = data.length - padding;
    for (var i = 0; i < data.length; i++) {
      final unit = data.codeUnitAt(i);
      if (i >= bodyEnd) {
        if (unit != 0x3D) return false; // '='
      } else if (!((unit >= 0x41 && unit <= 0x5A) || // A-Z
          (unit >= 0x61 && unit <= 0x7A) || // a-z
          (unit >= 0x30 && unit <= 0x39) || // 0-9
          unit == 0x2B || // +
          unit == 0x2F)) {
        // /
        return false;
      }
    }
    // Canonical form: the unused low bits of the last real character
    // are zero in anything base64Encode produced. Non-zero bits mean
    // the payload was hand-assembled or corrupted, and some decoders
    // refuse what others silently accept.
    if (padding > 0 && data.isNotEmpty) {
      final lastReal = _base64Value(data.codeUnitAt(bodyEnd - 1));
      final unusedMask = padding == 2 ? 0x0F : 0x03;
      if (lastReal & unusedMask != 0) return false;
    }
    return true;
  }

  static int _base64Value(int unit) {
    if (unit >= 0x41 && unit <= 0x5A) return unit - 0x41;
    if (unit >= 0x61 && unit <= 0x7A) return unit - 0x61 + 26;
    if (unit >= 0x30 && unit <= 0x39) return unit - 0x30 + 52;
    return unit == 0x2B ? 62 : 63;
  }

  /// Refuses a whole message's attachments before anything is sent: more
  /// files than the worker takes, a combined size over its ceiling, or a
  /// payload whose base64 does not match the size it claims. The composer
  /// checks as files are picked; this is the fail-closed backstop for
  /// every other door, so an oversized turn never spends quota or memory
  /// building a request the worker will only refuse.
  static void validateForMessage(List<CosmoAttachment> attachments) {
    if (attachments.length > maxCount) {
      throw const CosmoAttachmentException(
          'ممكن ترفق ملفين بس في الرسالة الواحدة.');
    }
    var total = 0;
    for (final attachment in attachments) {
      if (!isSupported(attachment.name) ||
          // The name and type that reach the worker are the sanitised
          // ones the composer picked; anything else (a path, a bidi
          // spoof, a mime that disagrees with the extension) did not
          // come through the picker and is not sent as-is.
          attachment.name != safeName(attachment.name) ||
          attachment.mimeType != mimeFor(attachment.name) ||
          attachment.sizeBytes <= 0 ||
          attachment.sizeBytes > maxBytes ||
          !_isExactBase64(attachment.data, attachment.sizeBytes)) {
        throw const CosmoAttachmentException(
            'في ملف مرفق غير صالح. شيله وارفعه تاني.');
      }
      total += attachment.sizeBytes;
    }
    if (total > maxBytes) {
      throw const CosmoAttachmentException(
          'حجم الملفات المرفقة مع بعض لازم يكون 10 ميجابايت أو أقل. '
          'اضغطها أو ارفع جزءًا منها.');
    }
  }

  /// The attachment for bytes the app already has, checked against the same
  /// ceiling as a picked file. The picker ends here, and so does the UAT run.
  static CosmoAttachment fromBytes(String name, List<int> bytes) {
    // Sanitise first, like the picker does: a stored path or a name
    // with stray spaces is the same file, and only the safe basename
    // is ever shown or sent.
    final safe = safeName(name);
    if (!isSupported(safe)) {
      throw const CosmoAttachmentException(
          'نوع الملف ده مش مدعوم. المدعوم: PDF وWord وExcel '
          'وPowerPoint ونص (txt/md) وصور (jpg/png/webp).');
    }
    if (bytes.isEmpty) {
      throw const CosmoAttachmentException(
          'الملف ده فاضي. اختر ملفًا فيه محتوى وجرّب تاني.');
    }
    if (bytes.length > maxBytes) {
      throw const CosmoAttachmentException(
          'حجم الملف لازم يكون 10 ميجابايت أو أقل. '
          'اضغطه أو ارفع جزءًا منه.');
    }
    // A plain List<int> can hold values no byte can; base64Encode
    // would throw a raw ArgumentError the player cannot read. A
    // Uint8List cannot hold them, so it skips the scan.
    if (bytes is! Uint8List) {
      for (final byte in bytes) {
        if (byte < 0 || byte > 255) {
          throw const CosmoAttachmentException(
              'تعذر قراءة الملف. جرّب تختاره تاني.');
        }
      }
    }
    return CosmoAttachment(
      name: safe,
      mimeType: mimeFor(safe),
      sizeBytes: bytes.length,
      data: base64Encode(bytes),
    );
  }

  /// Opens the system picker. Returns null when the player backs out, and
  /// throws [CosmoAttachmentException] with a message worth showing otherwise.
  static Future<CosmoAttachment?> pick({bool imagesOnly = false}) async {
    FilePickerResult? result;
    try {
      result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: imagesOnly ? imageExtensions : extensions,
        allowMultiple: false,
        withData: false,
      );
    } on PlatformException {
      throw const CosmoAttachmentException(
          'تعذر فتح اختيار الملفات. حاول تاني.');
    } on MissingPluginException {
      throw const CosmoAttachmentException(
          'تعذر فتح اختيار الملفات. حاول تاني.');
    } on Exception {
      // Any other picker failure is still the player's to read in
      // Arabic, not a raw plugin exception in English.
      throw const CosmoAttachmentException(
          'تعذر فتح اختيار الملفات. حاول تاني.');
    }
    if (result == null || result.files.isEmpty) return null;

    // allowMultiple is false, but a plugin returning more than one
    // file must not turn into a StateError crash; the first is the
    // one he picked.
    final picked = result.files.first;
    final name = safeName(picked.name);
    if (!isSupported(name)) {
      throw const CosmoAttachmentException(
          'نوع الملف ده مش مدعوم. المدعوم: PDF وWord وExcel '
          'وPowerPoint ونص (txt/md) وصور (jpg/png/webp).');
    }
    if (picked.size > maxBytes) {
      throw const CosmoAttachmentException(
          'حجم الملف لازم يكون 10 ميجابايت أو أقل. '
          'اضغطه أو ارفع جزءًا منه.');
    }

    List<int> bytes;
    try {
      if (picked.bytes != null) {
        bytes = picked.bytes!;
      } else if (picked.path != null) {
        // Streamed with the ceiling enforced as bytes land: the picker's
        // reported size can be 0 or stale for a content-URI file, and
        // readAsBytes would pull a several-hundred-megabyte file whole
        // into memory before the length check below ever ran.
        final buffer = BytesBuilder();
        await for (final chunk in File(picked.path!).openRead()) {
          // Refuse before copying the chunk in, so the ceiling is a
          // ceiling on memory held, not only on the file accepted.
          if (buffer.length + chunk.length > maxBytes) {
            throw const CosmoAttachmentException(
                'حجم الملف لازم يكون 10 ميجابايت أو أقل. '
                'اضغطه أو ارفع جزءًا منه.');
          }
          buffer.add(chunk);
        }
        bytes = buffer.takeBytes();
      } else {
        throw const CosmoAttachmentException(
            'تعذر قراءة الملف. جرّب تختاره تاني.');
      }
    } on FileSystemException {
      throw const CosmoAttachmentException(
          'تعذر قراءة الملف. جرّب تختاره تاني.');
    }

    // One door for the empty/oversize refusals and the payload shape,
    // so a picked file and a stored file are judged identically.
    return fromBytes(name, bytes);
  }
}
