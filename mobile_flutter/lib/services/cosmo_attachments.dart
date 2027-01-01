import 'dart:convert';
import 'dart:io';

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

  bool get isImage => mimeType.startsWith('image/');

  Map<String, Object?> toRequestJson() =>
      {'name': name, 'mimeType': mimeType, 'data': data};

  String get sizeLabel {
    if (sizeBytes >= 1024 * 1024) {
      final mb = sizeBytes / (1024 * 1024);
      return '${mb.toStringAsFixed(mb >= 10 ? 0 : 1)} م.ب';
    }
    final kb = (sizeBytes / 1024).ceil();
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
    'docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'md': 'text/markdown',
    'txt': 'text/plain',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'webp': 'image/webp',
  };

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot < 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static String mimeFor(String name) =>
      _mimeByExtension[extensionOf(name)] ?? 'application/octet-stream';

  static bool isSupported(String name) =>
      _mimeByExtension.containsKey(extensionOf(name));

  /// Why a study-hub file cannot be saved, in Arabic, or null when it
  /// can. Same extensions and 10 MiB ceiling as [pick], so the form
  /// can refuse before reserve is ever called.
  static String? studyFileError(String name, int sizeBytes) {
    if (!isSupported(name)) {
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


  /// The attachment for bytes the app already has, checked against the same
  /// ceiling as a picked file. The picker ends here, and so does the UAT run.
  static CosmoAttachment fromBytes(String name, List<int> bytes) {
    if (!isSupported(name)) {
      throw const CosmoAttachmentException(
          'الملف غير مدعوم أو أكبر من 10 ميجابايت. اضغط الملف أو ارفع جزءًا منه.');
    }
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const CosmoAttachmentException(
          'الملف غير مدعوم أو أكبر من 10 ميجابايت. اضغط الملف أو ارفع جزءًا منه.');
    }
    return CosmoAttachment(
      name: name,
      mimeType: mimeFor(name),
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
    }
    if (result == null || result.files.isEmpty) return null;

    final picked = result.files.single;
    final name = picked.name;
    if (!isSupported(name)) {
      throw const CosmoAttachmentException(
          'الملف غير مدعوم أو أكبر من 10 ميجابايت. اضغط الملف أو ارفع جزءًا منه.');
    }
    if (picked.size > maxBytes) {
      throw const CosmoAttachmentException(
          'الملف غير مدعوم أو أكبر من 10 ميجابايت. اضغط الملف أو ارفع جزءًا منه.');
    }

    List<int> bytes;
    try {
      if (picked.bytes != null) {
        bytes = picked.bytes!;
      } else if (picked.path != null) {
        bytes = await File(picked.path!).readAsBytes();
      } else {
        throw const CosmoAttachmentException(
            'تعذر قراءة الملف. جرّب تختاره تاني.');
      }
    } on FileSystemException {
      throw const CosmoAttachmentException(
          'تعذر قراءة الملف. جرّب تختاره تاني.');
    }

    if (bytes.isEmpty) {
      throw const CosmoAttachmentException(
          'الملف ده فاضي. اختر ملفًا فيه محتوى وجرّب تاني.');
    }
    if (bytes.length > maxBytes) {
      throw const CosmoAttachmentException(
          'الملف غير مدعوم أو أكبر من 10 ميجابايت. اضغط الملف أو ارفع جزءًا منه.');
    }

    return CosmoAttachment(
      name: name,
      mimeType: mimeFor(name),
      sizeBytes: bytes.length,
      data: base64Encode(bytes),
    );
  }
}
