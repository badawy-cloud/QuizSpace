// Picking a payment receipt image and preparing the base64 data-URL the
// admin UI already renders from premium_requests.payment_screenshot.
//
// The app has no image_picker; file_picker is the existing picker (the
// profile photo flow uses it), so receipts ride the same door. An
// original JPEG/PNG/WebP under the cap travels untouched — the admin
// reviews the real receipt, not a re-encode. Only an oversized image is
// shrunk (PNG re-encode, longest edge stepped down) until it fits the
// server cap; the server re-checks size and type either way.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

/// Decoded-byte caps, sized under the Edge data-URL character caps
/// (billing ~2 MB, store orders ~1.1 MB by the table check).
const int billingReceiptMaxBytes = 1900000;
const int storeReceiptMaxBytes = 1000000;

class ReceiptPickException implements Exception {
  const ReceiptPickException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ReceiptPick {
  const ReceiptPick({
    required this.dataUrl,
    required this.previewBytes,
    required this.fileName,
  });

  /// data:image/...;base64,… exactly as stored server-side.
  final String dataUrl;

  /// The prepared bytes, for the on-screen preview thumbnail.
  final Uint8List previewBytes;
  final String fileName;
}

/// Mime from the file name, or null for anything the server refuses.
String? receiptMimeForName(String fileName) {
  final lower = fileName.toLowerCase();
  if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
  if (lower.endsWith('.png')) return 'image/png';
  if (lower.endsWith('.webp')) return 'image/webp';
  return null;
}

/// The data-URL for [bytes] when they fit [maxBytes] untouched, else
/// null — the caller shrinks and retries. Pure, so tests pin the caps.
String? receiptDataUrlIfFits(Uint8List bytes, String mime, int maxBytes) {
  if (bytes.isEmpty || bytes.length > maxBytes) return null;
  return 'data:$mime;base64,${base64Encode(bytes)}';
}

/// Shrinks image [bytes] (PNG re-encode, edge stepped down) until they
/// fit [maxBytes]. Returns null when even a small render does not fit —
/// the screen then asks for a smaller screenshot instead of sending a
/// receipt the server would refuse.
Future<Uint8List?> shrinkReceiptPng(Uint8List bytes, int maxBytes) async {
  var current = bytes;
  var guard = 0;
  while (current.length > maxBytes && guard < 8) {
    guard++;
    final ui.Codec codec;
    try {
      codec = await ui.instantiateImageCodec(current);
    } catch (_) {
      return null;
    }
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final longest = math.max(image.width, image.height);
    if (longest <= 320) {
      image.dispose();
      break;
    }
    final scale = (math.sqrt(maxBytes / current.length) * 0.8).clamp(0.2, 0.75);
    final targetW = math.max(1, (image.width * scale).round());
    final targetH = math.max(1, (image.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final shrunk = await picture.toImage(targetW, targetH);
    final data = await shrunk.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    shrunk.dispose();
    picture.dispose();
    if (data == null) return null;
    current = data.buffer.asUint8List();
  }
  return current.length <= maxBytes ? current : null;
}

/// Opens the picker and prepares one receipt. Null means the member
/// backed out; a [ReceiptPickException] carries the Arabic reason.
Future<ReceiptPick?> pickReceiptImage({required int maxBytes}) async {
  final FilePickerResult? picked;
  try {
    picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      allowMultiple: false,
      withData: true,
    );
  } on PlatformException {
    throw const ReceiptPickException('تعذر فتح اختيار الصور. حاول تاني.');
  }
  if (picked == null || picked.files.isEmpty) return null;
  final file = picked.files.first;
  final bytes = file.bytes;
  if (bytes == null || bytes.isEmpty) {
    throw const ReceiptPickException(
        'تعذر قراءة الصورة من الجهاز. جرّب صورة تانية.');
  }
  final mime = receiptMimeForName(file.name);
  if (mime == null) {
    throw const ReceiptPickException(
        'نوع الصورة مش مدعوم. اختر صورة JPG أو PNG أو WebP.');
  }
  final direct = receiptDataUrlIfFits(bytes, mime, maxBytes);
  if (direct != null) {
    return ReceiptPick(
        dataUrl: direct, previewBytes: bytes, fileName: file.name);
  }
  final shrunk = await shrinkReceiptPng(bytes, maxBytes);
  if (shrunk == null) {
    throw const ReceiptPickException(
        'صورة الإيصال كبيرة زيادة حتى بعد تصغيرها. قصّ الصورة على جزء التحويل وجرّب تاني.');
  }
  return ReceiptPick(
    dataUrl: 'data:image/png;base64,${base64Encode(shrunk)}',
    previewBytes: shrunk,
    fileName: file.name,
  );
}
