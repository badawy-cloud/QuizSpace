// Google Drive backup from the app, same narrow scope and same file
// format as the website: drive.file, so Quiz Space only ever sees the
// files it created itself, in the member's own Drive. The snapshot
// itself is built/restored by the account-security Edge Function; this
// service only moves the file with the member's own Google token.
// Note: drive.file visibility is per OAuth client, so copies the
// website created may not list here (different Google client) — the
// file format is identical and local export/import bridges the two.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_auth/firebase_auth.dart' as firebase;
import 'package:google_sign_in/google_sign_in.dart';

import '../security/pinned_http.dart';

class DriveBackupException implements Exception {
  const DriveBackupException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DriveBackupFileInfo {
  const DriveBackupFileInfo({
    required this.id,
    required this.name,
    this.createdTime,
    this.description,
    this.sizeBytes,
  });

  final String id;
  final String name;
  final DateTime? createdTime;
  final String? description;
  final int? sizeBytes;
}

class DriveBackupService {
  DriveBackupService();

  static const String driveFileScope =
      'https://www.googleapis.com/auth/drive.file';
  static const String folderName = 'Quiz Space Backups';
  static const String _driveApi = 'https://www.googleapis.com/drive/v3/files';
  static const String _driveUpload =
      'https://www.googleapis.com/upload/drive/v3/files';

  String? _accessToken;
  String? _folderId;
  bool _initialized = false;

  /// The Quiz Space account this Drive token was connected under.
  /// The token used to float free of the account: connect as A,
  /// switch to B on the same phone, and B's backup landed in A's
  /// Drive (or A's backup restored into B). Now the connection is
  /// stamped at connect, dropped the moment auth changes away, and
  /// rechecked before every upload/restore.
  String? _boundUid;
  StreamSubscription<firebase.User?>? _authSub;

  bool get connected => _accessToken != null;

  /// Largest backup accepted back from Drive. A restore file is
  /// JSON of quizzes/attempts; anything past this is not one of
  /// ours, and streaming it unbounded into memory helps nobody.
  static const int maxDownloadBytes = 32 * 1024 * 1024;

  static String _currentUid() {
    try {
      return firebase.FirebaseAuth.instance.currentUser?.uid ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Throws (and disconnects) unless the signed-in account is still
  /// the one that connected Drive.
  void _assertBoundAccount() {
    final bound = _boundUid;
    if (bound == null || bound.isEmpty || _currentUid() != bound) {
      disconnect();
      throw const DriveBackupException(
          'اتغيّر الحساب المسجل، فاتفصل Drive حفاظًا على نسخك. اربطه من جديد بالحساب الحالي.');
    }
  }

  void _watchAuth() {
    _authSub?.cancel();
    try {
      _authSub = firebase.FirebaseAuth.instance.authStateChanges().listen(
        (user) {
          if (_boundUid != null && user?.uid != _boundUid) disconnect();
        },
        onError: (_) {},
      );
    } catch (_) {
      // No Firebase yet: the per-call recheck still guards.
    }
  }

  Future<void> _ensureInitialized() async {
    if (_initialized) return;
    const defined = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');
    final serverClientId = defined.isEmpty
        ? '14310881484-jf8mf8hj33boe7jmc0lajp4fbi74nh12.apps.googleusercontent.com'
        : defined;
    await GoogleSignIn.instance.initialize(serverClientId: serverClientId);
    _initialized = true;
  }

  /// Asks Google for the drive.file scope. The member picks the account
  /// and can refuse; nothing is stored server-side.
  Future<void> connect() async {
    final uid = _currentUid();
    if (uid.isEmpty) {
      throw const DriveBackupException(
          'سجّل دخولك لحسابك الأول، وبعدين اربط Google Drive.');
    }
    await _ensureInitialized();
    try {
      final authorization = await GoogleSignIn.instance.authorizationClient
          .authorizeScopes(const [driveFileScope]);
      _accessToken = authorization.accessToken;
    } on GoogleSignInException catch (error) {
      throw DriveBackupException(switch (error.code) {
        GoogleSignInExceptionCode.canceled =>
          'أُلغي ربط Drive قبل منح الإذن. جرّب تاني واضغط «السماح».',
        _ =>
          'تعذر ربط Google Drive. تأكد إن حساب Google مسجل على الجهاز وحاول تاني.',
      });
    }
    if (_accessToken == null || _accessToken!.isEmpty) {
      _accessToken = null;
      throw const DriveBackupException(
          'لم تُمنح صلاحية الوصول إلى Google Drive، فلم يُحفظ شيء.');
    }
    // Stamp before the folder round-trip, and clear everything if
    // that fails: a half-connected token left standing read as
    // "connected" in the UI and failed later, mid-backup.
    _boundUid = uid;
    try {
      _folderId = await _ensureFolder();
    } catch (_) {
      disconnect();
      rethrow;
    }
    if (_currentUid() != uid) {
      disconnect();
      throw const DriveBackupException(
          'اتغيّر الحساب أثناء ربط Drive، فما اتربطش. جرّب تاني بالحساب الحالي.');
    }
    _watchAuth();
  }

  void disconnect() {
    _accessToken = null;
    _folderId = null;
    _boundUid = null;
    _authSub?.cancel();
    _authSub = null;
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    Object? jsonBody,
    List<int>? rawBody,
    String? contentType,
  }) async {
    final token = _accessToken;
    if (token == null) {
      throw const DriveBackupException('اربط Google Drive الأول.');
    }
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    try {
      final request = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 15));
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.acceptHeader, 'application/json');
      if (jsonBody != null) {
        request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
        request.add(utf8.encode(jsonEncode(jsonBody)));
      } else if (rawBody != null) {
        if (contentType != null) {
          request.headers.set(HttpHeaders.contentTypeHeader, contentType);
        }
        request.add(rawBody);
      }
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      final text = await response.transform(utf8.decoder).join();
      if (response.statusCode == 403 &&
          (text.contains('SERVICE_DISABLED') ||
              text.contains('accessNotConfigured') ||
              text.contains('drive.googleapis.com'))) {
        disconnect();
        throw const DriveBackupException(
            'خدمة Google Drive متوقفة في مشروع التطبيق على Google Cloud. '
            'لازم يتفعّل Google Drive API للمشروع، وبعدها جرّب من جديد. '
            'لحد ما يتفعّل، استخدم تنزيل ملف النسخة تحت.');
      }
      if (response.statusCode == 401 || response.statusCode == 403) {
        disconnect();
        throw const DriveBackupException(
            'انتهت صلاحية الاتصال بـ Google Drive أو الإذن ناقص. أعد الربط واختر «السماح» لصلاحية Drive.');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const DriveBackupException(
            'تعذر إكمال العملية مع Google Drive. حاول مرة أخرى.');
      }
      if (text.trim().isEmpty) return <String, dynamic>{};
      final decoded = jsonDecode(text);
      return decoded is Map
          ? Map<String, dynamic>.from(decoded)
          : <String, dynamic>{'value': decoded};
    } on DriveBackupException {
      rethrow;
    } on SocketException {
      throw const DriveBackupException(
          'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _ensureFolder() async {
    final query = Uri.encodeQueryComponent(
        "name = '$folderName' and mimeType = 'application/vnd.google-apps.folder' and trashed = false");
    final found = await _request(
        'GET', Uri.parse('$_driveApi?q=$query&fields=files(id,name)'));
    final files = found['files'];
    if (files is List && files.isNotEmpty && files.first is Map) {
      return (files.first as Map)['id']?.toString() ?? '';
    }
    final created = await _request('POST', Uri.parse(_driveApi), jsonBody: {
      'name': folderName,
      'mimeType': 'application/vnd.google-apps.folder',
    });
    return created['id']?.toString() ?? '';
  }

  Future<List<DriveBackupFileInfo>> listBackups() async {
    _assertBoundAccount();
    _folderId ??= await _ensureFolder();
    final query =
        Uri.encodeQueryComponent("'$_folderId' in parents and trashed = false");
    final body = await _request(
      'GET',
      Uri.parse(
          '$_driveApi?q=$query&orderBy=createdTime desc&fields=files(id,name,createdTime,description,size)'),
    );
    final files = body['files'];
    if (files is! List) return const [];
    return files.whereType<Map>().map((row) {
      final map = Map<String, dynamic>.from(row);
      return DriveBackupFileInfo(
        id: map['id']?.toString() ?? '',
        name: map['name']?.toString() ?? '',
        createdTime: DateTime.tryParse(map['createdTime']?.toString() ?? ''),
        description: map['description']?.toString(),
        sizeBytes: int.tryParse(map['size']?.toString() ?? ''),
      );
    }).toList();
  }

  Future<void> uploadBackup({
    required String fileName,
    required String description,
    required String jsonText,
  }) async {
    _assertBoundAccount();
    _folderId ??= await _ensureFolder();
    _assertBoundAccount();
    // Random per upload: a fixed boundary appearing inside the
    // backup JSON (a quiz about multipart, say) would split the
    // part early and corrupt the file.
    final random = Random.secure();
    final boundary = 'quiz-space-backup-'
        '${List.generate(24, (_) => random.nextInt(16).toRadixString(16)).join()}';
    final metadata = jsonEncode({
      'name': fileName,
      'description': description,
      'parents': [_folderId],
      'mimeType': 'application/json',
    });
    final payload = utf8.encode(
      '--$boundary\r\n'
      'Content-Type: application/json; charset=UTF-8\r\n\r\n'
      '$metadata\r\n'
      '--$boundary\r\n'
      'Content-Type: application/json\r\n\r\n'
      '$jsonText\r\n'
      '--$boundary--',
    );
    await _request(
      'POST',
      Uri.parse('$_driveUpload?uploadType=multipart'),
      rawBody: payload,
      contentType: 'multipart/related; boundary=$boundary',
    );
  }

  Future<String> downloadBackup(String fileId) async {
    _assertBoundAccount();
    final token = _accessToken;
    if (token == null) {
      throw const DriveBackupException('اربط Google Drive الأول.');
    }
    final client =
        createPinnedHttpClient(connectionTimeout: const Duration(seconds: 8));
    try {
      final request = await client
          .getUrl(Uri.parse('$_driveApi/$fileId?alt=media'))
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw const DriveBackupException(
            'تعذر تنزيل النسخة من Drive. حاول مرة أخرى.');
      }
      if (response.contentLength > maxDownloadBytes) {
        throw const DriveBackupException(
            'الملف ده أكبر من أي نسخة احتياطية متوقعة، فما اتنزّلش.');
      }
      // Stream with a hard cap: content-length can lie or be absent.
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > maxDownloadBytes) {
          throw const DriveBackupException(
              'الملف ده أكبر من أي نسخة احتياطية متوقعة، فما اتنزّلش.');
        }
      }
      return utf8.decode(bytes);
    } on DriveBackupException {
      rethrow;
    } on SocketException {
      throw const DriveBackupException(
          'مفيش اتصال بالإنترنت. راجع الشبكة وحاول مرة أخرى.');
    } finally {
      client.close(force: true);
    }
  }
}

/// quiz-space-backup-2026-12-20-140507.json — seconds included so two
/// backups inside one minute are two files, not a name collision.
String backupFileName(DateTime at) {
  String pad(int value) => value.toString().padLeft(2, '0');
  return 'quiz-space-backup-${at.year}-${pad(at.month)}-${pad(at.day)}-'
      '${pad(at.hour)}${pad(at.minute)}${pad(at.second)}.json';
}

String backupDescription(Map<String, dynamic> snapshot) {
  final quizzes = snapshot['quizzes'];
  final attempts = snapshot['attempts'];
  var questions = 0;
  if (quizzes is List) {
    for (final quiz in quizzes) {
      if (quiz is Map && quiz['questions'] is List) {
        questions += (quiz['questions'] as List).length;
      }
    }
  }
  return 'Quiz Space backup - ${quizzes is List ? quizzes.length : 0} quizzes - '
      '$questions questions - ${attempts is List ? attempts.length : 0} attempts - '
      '${snapshot['createdAt'] ?? ''}';
}
