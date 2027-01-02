// «حسابي» — the account screen on the paper/ink/brass sheet (Phase 3,
// Slice C): cover header with the avatar and its frame overlapping the
// cover edge, edit affordances on the header itself (camera badge,
// «غيّر الغلاف» chip, frame row), odometer stats, a goal-gradient level
// bar, the badge rail, and stamped menu rows. The identity gradient and
// the missing-frame bug died with the old card.
//
// Fail-soft everywhere: no cover (or an old server) draws the ink-lattice
// default, an unknown frame draws the plain avatar, a broken image URL
// falls back to initials/default, and an upload that fails at any step
// leaves the old image exactly as it was.
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../data/photo_cache.dart';
import '../data/quizspace_repository.dart';
import '../design/qs_frames.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/leveling.dart';
import '../models/profile_models.dart';
import '../models/reward_models.dart';
import '../widgets/permissions_sheet.dart';
import '../widgets/profile_badge_rail.dart';
import '../widgets/profile_snow_globe.dart';
import 'admin_overview_screen.dart';
import 'analytics_screen.dart';
import 'settings_screen.dart';
import 'profile_customization_screen.dart';
import 'store_screen.dart';

/// The two frames the database lets anyone equip without inventory
/// (`activate_reward_frame` exempts them), so the picker treats them as
/// owned even when the shelf row does not.
const Set<String> profileFreeFrameIds = {'frame_free_1', 'frame_free_2'};

/// Upload rules for profile images, mirroring the web's constants
/// (`src/lib/avatarImage.ts`, `src/lib/coverImage.ts`): avatar max edge
/// 512, cover max edge 1600, prepared on the device before upload.
///
/// One honest difference: the web encodes webp with a jpeg fallback, but
/// the Flutter engine encodes neither — `dart:ui` writes PNG only. So the
/// prepared image is a bounded PNG (the server accepts webp/jpeg/png),
/// shrunk further if it would pass the size cap, and the stored URL
/// points at the bytes actually uploaded.
abstract final class ProfileImageRules {
  static const int avatarMaxEdge = 512;
  static const int coverMaxEdge = 1600;

  /// The avatars bucket's own limit, checked on the picked file so a huge
  /// camera original is refused before any work happens.
  static const int maxSourceBytes = 10 * 1024 * 1024;

  /// Caps for the prepared image, matching the server's backstop.
  static const int avatarMaxUploadBytes = 2 * 1024 * 1024;
  static const int coverMaxUploadBytes = 6 * 1024 * 1024;

  static const List<String> allowedExtensions = [
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'heic',
    'heif',
  ];

  static int maxEdgeFor(ProfileImageKind kind) =>
      kind == ProfileImageKind.avatar ? avatarMaxEdge : coverMaxEdge;

  static int maxUploadBytesFor(ProfileImageKind kind) =>
      kind == ProfileImageKind.avatar
          ? avatarMaxUploadBytes
          : coverMaxUploadBytes;

  /// Crop aspect (width / height): square avatar, 3:1 cover.
  static double aspectFor(ProfileImageKind kind) =>
      kind == ProfileImageKind.avatar ? 1 : 3;

  static String? extensionOf(String fileName) {
    final dot = fileName.lastIndexOf('.');
    if (dot < 0 || dot == fileName.length - 1) return null;
    return fileName.substring(dot + 1).toLowerCase();
  }

  /// Arabic refusal for a picked file, or null when it may proceed to the
  /// crop sheet. Says what to do next, per house rules.
  static String? validateSource({
    required String fileName,
    required int byteSize,
  }) {
    final extension = extensionOf(fileName);
    if (extension == null || !allowedExtensions.contains(extension)) {
      return 'النوع ده مش صورة نقدر نستخدمها. اختر صورة JPG أو PNG أو WebP وجرّب تاني.';
    }
    if (byteSize <= 0) {
      return 'الصورة فاضية. اختر صورة تانية وجرّب.';
    }
    if (byteSize > maxSourceBytes) {
      return 'الصورة أكبر من 10 ميجابايت. اختر صورة أصغر وجرّب تاني.';
    }
    return null;
  }

  /// The web's `fitWithin`: scale down to [maxEdge] on the longest side,
  /// never upscale.
  static Size fitWithin(int width, int height, int maxEdge) {
    if (width <= 0 || height <= 0) return const Size(1, 1);
    final longest = math.max(width, height);
    if (longest <= maxEdge) return Size(width.toDouble(), height.toDouble());
    final scale = maxEdge / longest;
    return Size(
      math.max(1, (width * scale).round()).toDouble(),
      math.max(1, (height * scale).round()).toDouble(),
    );
  }

  /// Prepared pixel size for a cropped image: the crop's own size capped
  /// at the kind's max edge, aspect preserved.
  static Size targetSize(ProfileImageKind kind, int width, int height) =>
      fitWithin(width, height, maxEdgeFor(kind));
}

/// Shrinks prepared PNG [bytes] until they fit [maxBytes], stepping the
/// longest edge down. Returns the original bytes when they already fit
/// or cannot be decoded (the server cap then decides, with its own
/// Arabic refusal).
Future<Uint8List> shrinkProfileImagePng(Uint8List bytes, int maxBytes) async {
  var current = bytes;
  var guard = 0;
  while (current.length > maxBytes && guard < 8) {
    guard++;
    final codec = await ui.instantiateImageCodec(current);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final longest = math.max(image.width, image.height);
    if (longest <= 96) {
      image.dispose();
      break;
    }
    // Area tracks byte size roughly, so aim straight at the cap instead
    // of inching down: sqrt of the size ratio, with headroom.
    final scale =
        (math.sqrt(maxBytes / current.length) * 0.85).clamp(0.25, 0.8);
    final targetW = math.max(1, (image.width * scale).round());
    final targetH = math.max(1, (image.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(0, 0, targetW.toDouble(), targetH.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final shrunk = await picture.toImage(targetW, targetH);
    final data = await shrunk.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    shrunk.dispose();
    picture.dispose();
    if (data == null) break;
    current = data.buffer.asUint8List();
  }
  return current;
}

/// An upload fraction safe to draw: a NaN tick (a zero-byte total
/// upstream) used to reach `round()` and the progress bar, both of
/// which throw on NaN.
double profileUploadFraction(double fraction) =>
    fraction.isFinite ? fraction.clamp(0.0, 1.0) : 0.0;

/// Whether an upload-progress tick changes anything on screen. The UI
/// shows whole percent (chip text and the progress bar), so ticks inside
/// the same percent used to rebuild the whole account screen for no
/// visible change — upload callbacks can fire many times a second.
bool profileUploadProgressChanged(double current, double next) =>
    (profileUploadFraction(current) * 100).round() !=
    (profileUploadFraction(next) * 100).round();

/// The name the header draws; a whitespace-only name is no name.
String profileDisplayName(String name) =>
    name.trim().isEmpty ? 'عضو Quiz Space' : name.trim();

/// A stat value safe to draw: counts never read negative, however
/// malformed the row behind them.
int profileStatCount(int value) => value < 0 ? 0 : value;

/// Questions answered across completions, each row's total clamped
/// so one malformed negative row cannot subtract from the rest.
int profileAnsweredCount(Iterable<int> totals) =>
    totals.fold(0, (sum, total) => sum + profileStatCount(total));

/// Published quizzes as the library counts them: blank ids dropped,
/// duplicates collapsed, so the profile stat matches the cards.
int profileCreatedQuizCount(Iterable<String> ids) =>
    ids.where((id) => id.trim().isNotEmpty).toSet().length;

/// Frames the picker may draw: blank ids dropped, duplicates
/// collapsed to the first row so selection is unambiguous.
List<StoreItem> visibleProfileFrames(List<StoreItem> frames) {
  final seen = <String>{};
  return [
    for (final frame in frames)
      if (frame.id.trim().isNotEmpty && seen.add(frame.id)) frame,
  ];
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  ProfileModel? _profile;
  Object? _error;
  bool _loading = true;

  /// The admin door opens only on a server-confirmed role for the
  /// signed-in account — never on the cached profile, which a demoted
  /// (or offline) account still carries on the device. Seeded from the
  /// repository's confirmed signal, kept live by its listener so a
  /// promotion/demotion shows on this kept-alive page without waiting
  /// for a resume, and settled by every fresh profile read.
  bool _adminConfirmed = false;

  ProfileImageKind? _uploadKind;
  double _uploadFraction = 0;
  bool _cancelUpload = false;
  String? _coverNote;

  /// Bumped by every load: only the newest generation may write the
  /// profile, the error or the admin flag. Overlapping loads (init,
  /// pull-refresh, returning from the store) used to land in whatever
  /// order the network answered, so an older read could overwrite a
  /// newer one — including a stale admin flag.
  int _loadGeneration = 0;

  /// The auth uid [_profile] was read for. The profile's own id is the
  /// app uid, which cannot be compared with the session, so the owner
  /// is tracked beside it: a kept-alive page must never keep drawing
  /// (or offering the admin door of) the previous account.
  String _profileOwnerUid = '';

  /// The sign-out flow owns the screen from the confirmation dialog
  /// until it settles: two taps used to stack two dialogs, and the
  /// second could fire a second sign-out after the first settled.
  bool _signOutFlowActive = false;

  /// One flow at a time each: double taps used to stack two edit
  /// dialogs / frame sheets / image pickers, and menu rows stacked
  /// duplicate routes.
  bool _editFlowActive = false;
  bool _pickFlowActive = false;
  bool _frameFlowActive = false;
  bool _navBusy = false;
  bool _sheetBusy = false;

  String get _currentUid => widget.repository.currentUser?.uid ?? '';

  @override
  void initState() {
    super.initState();
    _adminConfirmed = widget.repository.confirmedAdminAccess ?? false;
    widget.repository.adminAccess.addListener(_onAdminAccessChanged);
    _load();
  }

  @override
  void didUpdateWidget(ProfileScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      oldWidget.repository.adminAccess
          .removeListener(_onAdminAccessChanged);
      widget.repository.adminAccess.addListener(_onAdminAccessChanged);
      _adminConfirmed = widget.repository.confirmedAdminAccess ?? false;
      _profile = null;
      _profileOwnerUid = '';
      _error = null;
      _loading = true;
      _load();
    }
  }

  @override
  void dispose() {
    widget.repository.adminAccess.removeListener(_onAdminAccessChanged);
    super.dispose();
  }

  void _onAdminAccessChanged() {
    if (!mounted) return;
    // Null means "no confirmed role for the account signed in now" —
    // a revocation on sign-out/account switch, or a confirmed answer
    // that names the previous account. Either way the door closes:
    // keeping the last true here left a previous admin's door standing
    // on the next account's page.
    final confirmed = widget.repository.confirmedAdminAccess ?? false;
    if (confirmed == _adminConfirmed) return;
    setState(() => _adminConfirmed = confirmed);
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    // Captured before any await, rechecked after each: a read that
    // started for one account must not land on whoever signed in next
    // on this kept-alive page.
    final uid = widget.repository.currentUser?.uid ?? '';
    bool superseded() => generation != _loadGeneration;
    bool accountChanged() => (widget.repository.currentUser?.uid ?? '') != uid;
    if (uid.isNotEmpty &&
        _profileOwnerUid.isNotEmpty &&
        _profileOwnerUid != uid) {
      // The page is still drawing the previous account: drop it (and
      // its admin door) before asking for the new account's.
      setState(() {
        _profile = null;
        _profileOwnerUid = '';
        _adminConfirmed = false;
        _error = null;
        _loading = true;
      });
    }
    if (_profile == null && uid.isNotEmpty) {
      // The device's copy first, so a cold start draws the account (cover
      // and frame included) while the server is asked again. Signed
      // out there is no owner to file the cache under, and drawing
      // the previous account's copy would outlive its session.
      try {
        final cached = await widget.repository.cachedOwnProfile();
        if (cached != null &&
            mounted &&
            !superseded() &&
            !accountChanged() &&
            _profile == null) {
          setState(() {
            _profile = cached;
            _profileOwnerUid = uid;
            _loading = false;
          });
        }
      } catch (_) {
        // No cache is a slow start, not a broken one.
      }
    }
    if (superseded() || !mounted) return;
    if (accountChanged()) {
      // Start over for whoever is signed in now instead of asking the
      // server as them and filing the answer under this load.
      if ((widget.repository.currentUser?.uid ?? '').isNotEmpty) {
        unawaited(_load());
      }
      return;
    }
    if (_profile == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final profile = await widget.repository.loadOwnProfile();
      if (!mounted || superseded()) return;
      if (accountChanged()) {
        if ((widget.repository.currentUser?.uid ?? '').isNotEmpty) {
          unawaited(_load());
        }
        return;
      }
      setState(() {
        _profile = profile;
        _profileOwnerUid = uid;
        _error = null;
        _adminConfirmed = profile.isAdmin;
      });
    } catch (error) {
      if (!mounted || superseded() || accountChanged()) return;
      if (_profile == null) {
        setState(() => _error = error);
      } else {
        // A failed refresh over a shown profile used to settle
        // silently, reading as a successful refresh of stale data.
        _note(_errorText(
          error,
          'تعذر تحديث الحساب، واللي شايفه آخر نسخة وصلت. اتأكد من الاتصال وجرّب تاني.',
        ));
      }
    } finally {
      if (mounted && !superseded() && !accountChanged()) {
        setState(() => _loading = false);
      }
    }
  }

  void _note(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  String _errorText(Object error, String fallback) =>
      arabicErrorOrFallback(error, fallback);

  Future<void> _signOut() async {
    if (_signOutFlowActive) return;
    _signOutFlowActive = true;
    // Confirming after an account switch must not sign out whoever
    // signed in next; the dialog was about the account at tap time.
    final uid = _currentUid;
    try {
      final confirmed = await QsDialog.show<bool>(
        context,
        builder: (dialogContext) => _SignOutConfirm(
          onCancel: () => Navigator.of(dialogContext).pop(false),
          onConfirm: () => Navigator.of(dialogContext).pop(true),
        ),
      );
      if (confirmed != true) return;
      if (_currentUid != uid) {
        _note('الحساب اتغيّر، فما سجّلناش خروج حد.');
        return;
      }
      try {
        await widget.repository.signOut();
      } catch (_) {
        _note('تعذر تسجيل الخروج دلوقتي. جرّب تاني.');
      }
    } finally {
      _signOutFlowActive = false;
    }
  }

  Future<void> _editProfile(ProfileModel profile) async {
    if (_editFlowActive) return;
    _editFlowActive = true;
    // The form carries this account's fields; saving after an
    // account switch used to write them onto the next account.
    final uid = _currentUid;
    try {
      final saved = await QsDialog.show<bool>(
        context,
        builder: (dialogContext) => _EditProfileForm(
          profile: profile,
          onSave: (name, bio, location) async {
            if (_currentUid != uid) {
              throw const MobileSessionException(
                'الحساب اتغيّر أثناء التعديل، فما حفظناش حاجة. افتح التعديل من حسابك الحالي.',
              );
            }
            final user = await widget.repository
                .updateOwnProfile(name: name, bio: bio, location: location);
            if (mounted && _currentUid == uid) {
              setState(() {
                _profile = _profile?.copyWith(
                  name: (user['name'] ?? name).toString(),
                  bio: (user['bio'] ?? bio).toString(),
                  location: (user['location'] ?? location).toString(),
                );
              });
            }
          },
        ),
      );
      if (saved == true && _currentUid == uid) _note('اتحفظت بياناتك.');
    } finally {
      _editFlowActive = false;
    }
  }

  Future<void> _pickAndUpload(ProfileImageKind kind) async {
    // Guarded from the tap, not from the upload: double taps used
    // to stack two pickers and two crop sheets before _uploadKind
    // was ever set.
    if (_pickFlowActive || _uploadKind != null) return;
    _pickFlowActive = true;
    try {
      await _pickAndUploadInner(kind);
    } finally {
      _pickFlowActive = false;
    }
  }

  Future<void> _pickAndUploadInner(ProfileImageKind kind) async {
    // The picker/crop/upload chain is long; attaching the result
    // after an account switch used to put this account's image on
    // the next account's profile.
    final uid = _currentUid;
    bool switched() => _currentUid != uid;
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ProfileImageRules.allowedExtensions,
        allowMultiple: false,
        withData: true,
      );
    } on PlatformException {
      _note('تعذر فتح اختيار الصور. حاول تاني.');
      return;
    }
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      _note('تعذر قراءة الصورة من الجهاز. جرّب صورة تانية.');
      return;
    }
    final refusal = ProfileImageRules.validateSource(
      fileName: file.name,
      byteSize: bytes.length,
    );
    if (refusal != null) {
      _note(refusal);
      return;
    }

    final cropped = await QsSheet.show<ProfileCropResult>(
      context,
      builder: (_) => ProfileCropSheet(bytes: bytes, kind: kind),
    );
    if (cropped == null || !mounted) return;
    if (switched()) {
      _note('الحساب اتغيّر، فما رفعناش الصورة على حساب تاني.');
      return;
    }

    setState(() {
      _uploadKind = kind;
      _uploadFraction = 0;
      _cancelUpload = false;
      _coverNote = null;
    });
    try {
      final prepared = await shrinkProfileImagePng(
        cropped.bytes,
        ProfileImageRules.maxUploadBytesFor(kind),
      );
      if (prepared.length > ProfileImageRules.maxUploadBytesFor(kind)) {
        throw const MobileSessionException(
          'الصورة كبيرة زيادة حتى بعد تصغيرها. اختر صورة أصغر وجرّب تاني، صورتك الحالية ما اتغيرتش.',
        );
      }
      if (switched()) {
        throw const MobileSessionException(
          'الحساب اتغيّر أثناء تجهيز الصورة، فما رفعناهاش على حساب تاني.',
        );
      }
      final upload = await widget.repository.requestProfileImageUpload(
        kind: kind,
        mimeType: 'image/png',
        byteSize: prepared.length,
      );
      await widget.repository.uploadProfileImageBytes(
        upload: upload,
        bytes: prepared,
        mimeType: 'image/png',
        onProgress: (fraction) {
          if (!mounted ||
              !profileUploadProgressChanged(_uploadFraction, fraction)) {
            return;
          }
          setState(() => _uploadFraction = profileUploadFraction(fraction));
        },
        isCancelled: () => _cancelUpload,
      );
      // The profile points at the new image only now that the bytes are
      // stored; every failure above left the old image in place.
      if (switched()) {
        throw const MobileSessionException(
          'الحساب اتغيّر أثناء الرفع، فما حطيناش الصورة على حساب تاني.',
        );
      }
      final user = kind == ProfileImageKind.avatar
          ? await widget.repository.updateOwnProfile(photoUrl: upload.publicUrl)
          : await widget.repository
              .updateOwnProfile(coverUrl: upload.publicUrl);
      if (!mounted || switched()) return;
      setState(() {
        _profile = _profile?.copyWith(
          photoUrl: kind == ProfileImageKind.avatar
              ? (user['photo_url'] ?? upload.publicUrl).toString()
              : null,
          coverUrl: kind == ProfileImageKind.cover
              ? (user['cover_url'] ?? upload.publicUrl).toString()
              : null,
        );
      });
      _note(kind == ProfileImageKind.avatar
          ? 'اتغيّرت صورتك.'
          : 'اتغيّر غلاف حسابك.');
    } catch (error) {
      final message = _errorText(
        error,
        'تعذر رفع الصورة. اتأكد من الاتصال وحاول مرة أخرى، صورتك الحالية ما اتغيرتش.',
      );
      if (mounted && message.contains('بيتفعّل على السيرفر')) {
        setState(() => _coverNote = message);
      }
      _note(message);
    } finally {
      if (mounted) {
        setState(() {
          _uploadKind = null;
          _uploadFraction = 0;
          _cancelUpload = false;
        });
      }
    }
  }

  Future<void> _openFramePicker(ProfileModel profile) async {
    if (_frameFlowActive) return;
    _frameFlowActive = true;
    // The sheet previews on this account's avatar and equips on
    // this account; after a switch its actions must not land on
    // the next account.
    final uid = _currentUid;
    void requireSameAccount() {
      if (_currentUid != uid) {
        throw const MobileSessionException(
          'الحساب اتغيّر، فما غيّرناش إطار حساب تاني. افتح الإطارات من حسابك الحالي.',
        );
      }
    }

    var changed = false;
    try {
      await QsSheet.show<void>(
        context,
        builder: (sheetContext) => ProfileFramePickerSheet(
          profile: profile,
          loadFrames: () async {
            requireSameAccount();
            final items = await widget.repository.loadStoreItems();
            requireSameAccount();
            return items.where((item) => item.type == 'frame').toList();
          },
          onEquip: (frameId) async {
            requireSameAccount();
            await widget.repository.equipFrame(frameId);
            if (_currentUid != uid) return;
            changed = true;
            if (mounted) {
              setState(() =>
                  _profile = _profile?.copyWith(activeFrameId: frameId));
            }
          },
          onUnequip: () async {
            requireSameAccount();
            await widget.repository.unequipFrame();
            if (_currentUid != uid) return;
            changed = true;
            if (mounted) {
              setState(() => _profile = _profile?.copyWith(activeFrameId: ''));
            }
          },
          onOpenStore: () {
            Navigator.of(sheetContext).pop();
            _openStore();
          },
        ),
      );
    } finally {
      _frameFlowActive = false;
    }
    if (changed && _currentUid == uid) _note('اتحدّث إطار صورتك.');
  }

  Future<void> _openStore() async {
    if (_navBusy) return;
    _navBusy = true;
    try {
      await Navigator.of(context).push(
        QsRoute(builder: (_) => StoreScreen(repository: widget.repository)),
      );
    } finally {
      _navBusy = false;
    }
    // A frame bought (or equipped) in the store shows here on return.
    if (mounted) await _load();
  }

  Future<void> _open(Widget screen) async {
    // Menu double taps stacked duplicate routes; one push at a
    // time, released when the member comes back.
    if (_navBusy) return;
    _navBusy = true;
    try {
      await Navigator.of(context).push(QsRoute(builder: (_) => screen));
    } finally {
      _navBusy = false;
    }
  }

  Future<void> _openPermissions() async {
    if (_sheetBusy) return;
    _sheetBusy = true;
    try {
      await QsSheet.show<void>(
        context,
        builder: (_) => const PermissionsSheet(),
      );
    } finally {
      _sheetBusy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ProfileView(
      profile: _profile,
      loading: _loading && _profile == null,
      errorMessage: _error == null
          ? null
          : _errorText(
              _error!,
              'تعذر تحميل الحساب. تحقق من الاتصال وحاول مرة أخرى.',
            ),
      onRefresh: _load,
      onEdit: _profile == null ? null : () => _editProfile(_profile!),
      onEditAvatar: () => _pickAndUpload(ProfileImageKind.avatar),
      onEditCover: () => _pickAndUpload(ProfileImageKind.cover),
      onEditFrame: _profile == null ? null : () => _openFramePicker(_profile!),
      onCustomize: () =>
          _open(ProfileCustomizationScreen(repository: widget.repository)),
      onSignOut: _signOut,
      onAnalytics: () => _open(AnalyticsScreen(repository: widget.repository)),
      onSettings: () => _open(SettingsScreen(repository: widget.repository)),
      showAdminDoor: _adminConfirmed,
      // Rechecked at tap time, not only at build: a revocation that
      // landed between the two does not open the panel.
      onAdmin: () {
        if (!_adminConfirmed ||
            widget.repository.confirmedAdminAccess != true) {
          return;
        }
        _open(AdminOverviewScreen(repository: widget.repository));
      },
      onPermissions: _openPermissions,
      uploadKind: _uploadKind,
      uploadFraction: _uploadFraction,
      onCancelUpload: () => setState(() => _cancelUpload = true),
      coverNote: _coverNote,
    );
  }
}

/// Pure account view, renderable without a repository for capture tests.
/// Owns only its scroll offset, for the cover parallax.
class ProfileView extends StatefulWidget {
  const ProfileView({
    super.key,
    required this.profile,
    required this.loading,
    required this.errorMessage,
    required this.onRefresh,
    this.onEdit,
    this.onEditAvatar,
    this.onEditCover,
    this.onEditFrame,
    this.onCustomize,
    this.onSignOut,
    this.onAnalytics,
    this.onSettings,
    this.onAdmin,
    this.showAdminDoor,
    this.onPermissions,
    this.uploadKind,
    this.uploadFraction = 0,
    this.onCancelUpload,
    this.coverNote,
  });

  final ProfileModel? profile;
  final bool loading;
  final String? errorMessage;
  final Future<void> Function() onRefresh;
  final VoidCallback? onEdit;
  final VoidCallback? onEditAvatar;
  final VoidCallback? onEditCover;
  final VoidCallback? onEditFrame;
  final VoidCallback? onCustomize;
  final Future<void> Function()? onSignOut;
  final VoidCallback? onAnalytics;
  final VoidCallback? onSettings;
  final VoidCallback? onAdmin;

  /// Whether the admin door shows. The screen passes the
  /// server-confirmed role; null (capture tests of the pure view)
  /// falls back to the profile's own flag.
  final bool? showAdminDoor;
  final VoidCallback? onPermissions;

  /// Which image is uploading right now, if any, and how far it got.
  final ProfileImageKind? uploadKind;
  final double uploadFraction;
  final VoidCallback? onCancelUpload;

  /// Honest note when cover/photo editing is not live on the server yet.
  final String? coverNote;

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  final ScrollController _scroll = ScrollController();

  /// Scroll offset for the cover parallax only. A notifier, not
  /// setState: scrolling used to rebuild the whole account screen
  /// (stats, badge rail, menu) on every offset change.
  final ValueNotifier<double> _offset = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  void _onScroll() {
    final next = _scroll.hasClients ? _scroll.offset : 0.0;
    // The drift saturates at ±24 (see _ProfileHeader), so deep in the
    // list — header long gone — scrolling notifies nobody at all.
    double drift(double offset) => (offset * .25).clamp(-24.0, 24.0);
    if ((next - _offset.value).abs() > 1 &&
        drift(next) != drift(_offset.value)) {
      _offset.value = next;
    }
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final profile = widget.profile;
    return QsPaper(
      child: RefreshIndicator(
        onRefresh: widget.onRefresh,
        color: t.accent,
        backgroundColor: t.paperRaised,
        child: ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          // The bar floats over the page, so the page carries the room:
          // without it the last row came to rest under the pill
          // (Youssef, 2026-12-26, on the frame where the bar covered text).
          padding:
              EdgeInsets.only(bottom: QsSpace.bottomBarClearanceFor(context)),
          children: [
            if (widget.loading)
              const _ProfileSkeleton()
            else if (widget.errorMessage != null || profile == null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                    QsSpace.page, QsSpace.xl, QsSpace.page, 0),
                child: QsErrorState(
                  title: 'تعذر تحميل الحساب',
                  body: widget.errorMessage ??
                      'تعذر تحميل الحساب. تحقق من الاتصال وحاول مرة أخرى.',
                  onRetry: () => widget.onRefresh(),
                ),
              )
            else ...[
              _ProfileHeader(
                profile: profile,
                parallax: _offset,
                onEdit: widget.onEdit,
                onEditAvatar: widget.onEditAvatar,
                onEditCover: widget.onEditCover,
                uploadKind: widget.uploadKind,
                uploadFraction: widget.uploadFraction,
                onCancelUpload: widget.onCancelUpload,
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.coverNote != null) ...[
                      const SizedBox(height: QsSpace.md),
                      _CoverNote(note: widget.coverNote!),
                    ],
                    const SizedBox(height: QsSpace.md),
                    QsRise(
                      index: 2,
                      child: _FrameRow(
                        profile: profile,
                        onEditFrame: widget.onEditFrame,
                      ),
                    ),
                    const SizedBox(height: QsSpace.md),
                    QsRise(index: 3, child: _LevelCard(profile: profile)),
                    const SizedBox(height: QsSpace.md),
                    QsRise(index: 4, child: _StatsGrid(profile: profile)),
                    const SizedBox(height: QsSpace.lg),
                    QsRise(index: 5, child: ProfileBadgeRail(profile: profile)),
                    const SizedBox(height: QsSpace.lg),
                    QsRise(
                      index: 6,
                      child: Text('حسابك وإعداداته', style: QsType.section(t)),
                    ),
                    const SizedBox(height: QsSpace.sm),
                    QsRise(
                      index: 7,
                      child: Column(
                        children: [
                          if (widget.showAdminDoor ?? profile.isAdmin) ...[
                            _MenuRow(
                              icon: Icons.admin_panel_settings_outlined,
                              // One admin flag on the server, no super
                              // tier: the door says what it is.
                              label: 'لوحة الإدارة',
                              stamped: true,
                              onTap: widget.onAdmin,
                            ),
                            const SizedBox(height: QsSpace.sm),
                          ],
                          _MenuRow(
                            icon: Icons.tune_rounded,
                            label: 'تخصيص الملف',
                            onTap: widget.onCustomize,
                          ),
                          const SizedBox(height: QsSpace.sm),
                          _MenuRow(
                            icon: Icons.insights_outlined,
                            label: 'تحليلاتي',
                            onTap: widget.onAnalytics,
                          ),
                          const SizedBox(height: QsSpace.sm),
                          _MenuRow(
                            icon: Icons.settings_outlined,
                            label: 'الإعدادات',
                            onTap: widget.onSettings,
                          ),
                          const SizedBox(height: QsSpace.sm),
                          _MenuRow(
                            icon: Icons.shield_outlined,
                            label: 'إدارة الصلاحيات',
                            onTap: widget.onPermissions,
                          ),
                          const SizedBox(height: QsSpace.sm),
                          _MenuRow(
                            icon: Icons.logout_rounded,
                            label: 'تسجيل الخروج',
                            danger: true,
                            onTap: widget.onSignOut == null
                                ? null
                                : () => widget.onSignOut!(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.profile,
    required this.parallax,
    this.onEdit,
    this.onEditAvatar,
    this.onEditCover,
    this.uploadKind,
    this.uploadFraction = 0,
    this.onCancelUpload,
  });

  final ProfileModel profile;

  /// Live scroll offset; only the cover listens, so a scroll tick
  /// repaints the cover drift and nothing else on the screen.
  final ValueNotifier<double> parallax;
  final VoidCallback? onEdit;
  final VoidCallback? onEditAvatar;
  final VoidCallback? onEditCover;
  final ProfileImageKind? uploadKind;
  final double uploadFraction;
  final VoidCallback? onCancelUpload;

  /// A band, not a hero. At 168 the cover was the largest surface on the
  /// screen, and the identity sat half on its edge (main, 2026-12-27).
  static const double coverHeight = 116;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final uploading = uploadKind != null;
    final name = profileDisplayName(profile.name);
    final frame = QsFrames.assetFor(profile.activeFrameId);
    final reduceMotion = qsReduceMotion(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            ValueListenableBuilder<double>(
              valueListenable: parallax,
              builder: (context, offset, child) => SizedBox(
                height: coverHeight,
                width: double.infinity,
                child: ClipRect(
                  child: Transform.translate(
                    offset: Offset(
                      0,
                      reduceMotion ? 0.0 : (offset * .25).clamp(-24.0, 24.0),
                    ),
                    child: child,
                  ),
                ),
              ),
              child: QsPressable(
                borderRadius: 0,
                onTap: uploading ? null : onEditCover,
                semanticLabel: 'غيّر الغلاف',
                child: _ProfileCover(coverUrl: profile.coverUrl),
              ),
            ),
            if (!uploading && onEditCover != null)
              PositionedDirectional(
                top: 10,
                end: QsSpace.page,
                child: QsPressable(
                  borderRadius: QsRadius.chip,
                  onTap: onEditCover,
                  semanticLabel: 'غيّر الغلاف',
                  minHitSize: 44,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: t.paperRaised,
                      borderRadius: BorderRadius.circular(QsRadius.chip),
                      border: Border.all(color: t.lineStrong),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.image_outlined, size: 15, color: t.accent),
                        const SizedBox(width: 5),
                        Text(
                          'غيّر الغلاف',
                          style: QsType.micro(t).copyWith(
                            color: t.ink,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (uploading) ...[
              PositionedDirectional(
                top: 10,
                end: QsSpace.page,
                child: _UploadChip(
                  fraction: uploadFraction,
                  onCancel: onCancelUpload,
                ),
              ),
              PositionedDirectional(
                start: 0,
                end: 0,
                bottom: 0,
                child: LinearProgressIndicator(
                  value: profileUploadFraction(uploadFraction),
                  minHeight: 3,
                  backgroundColor: t.paperDeep,
                  valueColor: AlwaysStoppedAnimation(t.accent),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: QsSpace.sm),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: QsSpace.page),
          child: _IdentityCard(
            profile: profile,
            name: name,
            frameAsset: frame,
            onEdit: onEdit,
            onEditAvatar: onEditAvatar,
            uploading: uploading,
            uploadKind: uploadKind,
          ),
        ),
        if (profile.bio.trim().isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.sm, QsSpace.page, 0),
            child: Text(
              profile.bio.trim(),
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: QsType.body(t).copyWith(color: t.inkSoft),
            ),
          ),
      ],
    );
  }
}

/// The cover band. His own image when he has one, otherwise a quiet weave:
/// the drawn default used to be a full-width brass lattice, the loudest
/// thing on the screen and nothing to do with him (main, 2026-12-27).
class _ProfileCover extends StatelessWidget {
  const _ProfileCover({required this.coverUrl});

  final String coverUrl;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final url = coverUrl.trim();
    if (url.isEmpty) {
      return RepaintBoundary(child: CustomPaint(painter: _CoverWeave(t)));
    }
    return Image(
      image: ResizeImage(
        CachedPhoto(url),
        width: (MediaQuery.sizeOf(context).width *
                MediaQuery.devicePixelRatioOf(context) *
                1.15)
            .ceil(),
      ),
      fit: BoxFit.cover,
      width: double.infinity,
      height: double.infinity,
      errorBuilder: (_, __, ___) =>
          RepaintBoundary(child: CustomPaint(painter: _CoverWeave(t))),
    );
  }
}

/// A woven wash, not a pattern wall: deep paper with fine brass threads at
/// a whisper, and a hairline where the band ends.
class _CoverWeave extends CustomPainter {
  const _CoverWeave(this.t);

  final QsTokens t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = t.paperDeep);
    final thread = Paint()
      ..color = t.brass.withValues(alpha: t.isDark ? .13 : .10)
      ..strokeWidth = 1;
    const step = 16.0;
    for (var x = -size.height; x < size.width + size.height; x += step) {
      canvas.drawLine(
          Offset(x, size.height), Offset(x + size.height, 0), thread);
    }
    // One soft light from the top, so the band has a direction rather than
    // reading as a flat rectangle of colour.
    final sheen = Paint()
      ..shader = LinearGradient(
        // Plain alignments: a painter has no text direction to resolve.
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          (t.isDark ? t.ink : t.paper).withValues(alpha: .10),
          (t.isDark ? t.ink : t.ink).withValues(alpha: .06),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, sheen);
    canvas.drawLine(
      Offset(0, size.height - .5),
      Offset(size.width, size.height - .5),
      Paint()
        ..color = t.line
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(_CoverWeave oldDelegate) => oldDelegate.t != t;
}

/// Who this is, on one card: the avatar and its frame, the name, the handle,
/// and the standing pill with the place he is in. Everything sits inside the
/// card - no element straddles the cover's edge.
class _IdentityCard extends StatelessWidget {
  const _IdentityCard({
    required this.profile,
    required this.name,
    required this.frameAsset,
    this.onEdit,
    this.onEditAvatar,
    this.uploading = false,
    this.uploadKind,
  });

  final ProfileModel profile;
  final String name;
  final String? frameAsset;
  final VoidCallback? onEdit;
  final VoidCallback? onEditAvatar;
  final bool uploading;
  final ProfileImageKind? uploadKind;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              QsSnowGlobeAvatarTap(
                photoUrl: profile.photoUrl,
                frameAsset: frameAsset,
                name: name,
                child: QsAvatar(
                  photoUrl: profile.photoUrl,
                  frameAsset: frameAsset,
                  name: name,
                  radius: 32,
                  ringColor: t.paper,
                ),
              ),
              if (onEditAvatar != null)
                PositionedDirectional(
                  end: -8,
                  bottom: -8,
                  child: QsPressable(
                    borderRadius: 999,
                    onTap: uploading ? null : onEditAvatar,
                    semanticLabel: 'غيّر صورتك',
                    // Out of the avatar's middle: at 44 the badge's hit box
                    // covered the centre of the smaller avatar and swallowed
                    // the tap that opens the snow globe.
                    minHitSize: 36,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: t.primaryFill,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.paper, width: 2),
                      ),
                      child: uploadKind == ProfileImageKind.avatar
                          ? Padding(
                              padding: const EdgeInsets.all(6),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: t.onPrimary,
                              ),
                            )
                          : Icon(Icons.photo_camera_rounded,
                              size: 14, color: t.onPrimary),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(width: QsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.title(t),
                ),
                if (profile.customId.trim().isNotEmpty) ...[
                  const SizedBox(height: 1),
                  QsBidiText('@${profile.customId.trim()}',
                      style: QsType.small(t)),
                ],
                const SizedBox(height: QsSpace.sm),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    QsPill(
                      label: profile.isFounder
                          ? 'مؤسس Quiz Space'
                          : profile.isPremium
                              ? 'عضو ماسي'
                              : 'عضو في مساحة التعلّم',
                      icon: profile.isFounder || profile.isPremium
                          ? Icons.workspace_premium_rounded
                          : Icons.school_outlined,
                      tone: QsPillTone.brass,
                      filled: profile.isFounder || profile.isPremium,
                    ),
                    if (profile.displayLocation.trim().isNotEmpty)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.location_on_outlined,
                              size: 14, color: t.inkSoft),
                          const SizedBox(width: 3),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 150),
                            child: Text(
                              profile.displayLocation,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: QsType.small(t),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (onEdit != null) ...[
            const SizedBox(width: QsSpace.sm),
            QsPressable(
              borderRadius: 999,
              onTap: onEdit,
              semanticLabel: 'عدّل بياناتك',
              minHitSize: 44,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  shape: BoxShape.circle,
                  border: Border.all(color: t.lineStrong),
                ),
                child: Icon(Icons.edit_rounded, size: 16, color: t.accent),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _UploadChip extends StatelessWidget {
  const _UploadChip({required this.fraction, this.onCancel});

  final double fraction;
  final VoidCallback? onCancel;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final percent = (profileUploadFraction(fraction) * 100).round();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: t.paperRaised,
        borderRadius: BorderRadius.circular(QsRadius.chip),
        border: Border.all(color: t.lineStrong),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: t.accent),
          ),
          const SizedBox(width: 6),
          Text(
            'بيترفع… $percent%',
            style: QsType.micro(t)
                .copyWith(color: t.ink, fontWeight: FontWeight.w800),
          ),
          if (onCancel != null) ...[
            const SizedBox(width: 8),
            QsPressable(
              borderRadius: QsRadius.chip,
              onTap: onCancel,
              semanticLabel: 'إلغاء الرفع',
              minHitSize: 44,
              child: Text(
                'إلغاء',
                style: QsType.micro(t)
                    .copyWith(color: t.brick, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CoverNote extends StatelessWidget {
  const _CoverNote({required this.note});

  final String note;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.paperDeep,
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.line),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: t.accent),
          const SizedBox(width: QsSpace.sm),
          Expanded(child: Text(note, style: QsType.small(t))),
        ],
      ),
    );
  }
}

class _FrameRow extends StatelessWidget {
  const _FrameRow({required this.profile, this.onEditFrame});

  final ProfileModel profile;
  final VoidCallback? onEditFrame;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final hasFrame = QsFrames.assetFor(profile.activeFrameId) != null;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      onTap: onEditFrame,
      semanticLabel: 'إطار الصورة، اضغط للتغيير',
      child: Row(
        children: [
          QsAvatar(
            photoUrl: profile.photoUrl,
            frameAsset: QsFrames.assetFor(profile.activeFrameId),
            name: profileDisplayName(profile.name),
            radius: 20,
          ),
          const SizedBox(width: QsSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('إطار الصورة',
                    style: QsType.small(t)
                        .copyWith(color: t.ink, fontWeight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  hasFrame
                      ? 'فيه إطار مجهّز على صورتك'
                      : profile.activeFrameId.trim().isEmpty
                          ? 'من غير إطار دلوقتي'
                          : 'إطارك الحالي مش موجود في النسخة دي',
                  style: QsType.micro(t),
                ),
              ],
            ),
          ),
          Text(
            'غيّر الإطار',
            style: QsType.small(t)
                .copyWith(color: t.accent, fontWeight: FontWeight.w800),
          ),
          const SizedBox(width: 2),
          Icon(Icons.chevron_left_rounded, size: 18, color: t.inkFaint),
        ],
      ),
    );
  }
}

/// Goal-gradient level bar on the web roadmap's thresholds (the same
/// table the achievements ladder reads), over the account's real XP,
/// with percent and what remains.
class _LevelCard extends StatelessWidget {
  const _LevelCard({required this.profile});

  final ProfileModel profile;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final xp = profile.xp < 0 ? 0 : profile.xp;
    final standing = qsLevelStanding(xp);
    final level = standing.level;
    final into = standing.intoLevel;
    final levelStep = standing.levelSpan;
    final remaining = standing.remaining;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.primaryFill,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.brass),
                ),
                child: Text(
                  '$level',
                  style: QsType.metric(t)
                      .copyWith(color: t.onPrimary, fontSize: 20),
                ),
              ),
              const SizedBox(width: QsSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('المستوى $level',
                        style: QsType.small(t).copyWith(
                            color: t.ink, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    QsBidiText(
                      '$into / $levelStep XP',
                      style: QsType.micro(t),
                    ),
                  ],
                ),
              ),
              QsOdometer(
                value: xp,
                style: QsType.metric(t).copyWith(fontSize: 20),
                semanticsLabel: 'الخبرة $xp',
              ),
              const SizedBox(width: 4),
              Text('XP',
                  style: QsType.micro(t)
                      .copyWith(color: t.accent, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          QsProgressBar(
            value: into,
            total: levelStep,
            remainingLabel: standing.isMax
                ? 'وصلت لأعلى مستوى'
                : 'باقي $remaining XP للمستوى ${level + 1}',
          ),
        ],
      ),
    );
  }
}

/// The account's numbers, on one card: four values in a row, split by
/// hairlines. The old 2x2 grid drew four identical tiles whatever was in
/// them, which made a number and a percentage look like two buttons
/// (main, 2026-12-27).
class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.profile});

  final ProfileModel profile;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final answered = profileAnsweredCount(
        profile.completions.map((item) => item.totalQuestions));
    // Completions with no valid question total carry no accuracy;
    // drawing the model's 0 there read as «always wrong».
    final hasAccuracy =
        profile.completions.any((item) => item.totalQuestions > 0);
    final cells = <Widget>[
      _StatCell(
        label: 'الدقة',
        value: hasAccuracy ? profile.accuracy.clamp(0, 100) : null,
        suffix: '%',
      ),
      _StatCell(label: 'أسئلة محلولة', value: answered),
      _StatCell(
          label: 'الحلول', value: profileStatCount(profile.quizzesTaken)),
      _StatCell(
        label: 'اختبارات منشورة',
        value: profileCreatedQuizCount(
            profile.createdQuizzes.map((quiz) => quiz.id)),
      ),
    ];
    return QsCard(
      padding: const EdgeInsets.symmetric(vertical: QsSpace.md),
      child: Row(
        children: [
          for (var i = 0; i < cells.length; i++) ...[
            if (i > 0) Container(width: 1, height: 34, color: t.line),
            Expanded(child: cells[i]),
          ],
        ],
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({
    required this.label,
    required this.value,
    this.suffix = '',
  });

  final String label;
  final int? value;
  final String suffix;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: value == null
              ? Text('—', style: QsType.metric(t).copyWith(fontSize: 18))
              : Directionality(
                  textDirection: TextDirection.ltr,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      QsOdometer(
                        value: value!,
                        style: QsType.metric(t).copyWith(fontSize: 18),
                        semanticsLabel: '$label $value$suffix',
                      ),
                      if (suffix.isNotEmpty)
                        Text(suffix,
                            style: QsType.metric(t).copyWith(fontSize: 12)),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: QsType.micro(t).copyWith(height: 1.25),
        ),
      ],
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({
    required this.icon,
    required this.label,
    this.onTap,
    this.stamped = false,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// The admin row: ink-filled with a brass edge, distinct at a glance.
  final bool stamped;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final fg = stamped
        ? t.onPrimary
        : danger
            ? t.brick
            : t.ink;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: label,
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(
            horizontal: QsSpace.md, vertical: QsSpace.sm),
        decoration: BoxDecoration(
          color: stamped ? t.primaryFill : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: stamped ? t.brass : t.lineStrong),
        ),
        child: Row(
          children: [
            Icon(icon,
                size: 20,
                color: stamped
                    ? t.onPrimary
                    : fg == t.brick
                        ? t.brick
                        : t.accent),
            const SizedBox(width: QsSpace.md),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: QsType.button(t, color: fg),
              ),
            ),
            Icon(Icons.chevron_left_rounded,
                size: 18, color: stamped ? t.onPrimary : t.inkFaint),
          ],
        ),
      ),
    );
  }
}

class _ProfileSkeleton extends StatelessWidget {
  const _ProfileSkeleton();

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(height: _ProfileHeader.coverHeight, color: t.paperDeep),
              const PositionedDirectional(
                start: QsSpace.page,
                bottom: -30,
                child: QsSkeletonBox(height: 80, width: 80, radius: 40),
              ),
            ],
          ),
          const SizedBox(height: 44),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: QsSpace.page),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                QsSkeletonBox(height: 26, width: 180, radius: 13),
                SizedBox(height: QsSpace.sm),
                QsSkeletonBox(height: 14, width: 120, radius: 7),
                SizedBox(height: QsSpace.lg),
                QsSkeletonBox(height: 72, radius: QsRadius.card),
                SizedBox(height: QsSpace.md),
                Row(
                  children: [
                    Expanded(
                        child:
                            QsSkeletonBox(height: 76, radius: QsRadius.card)),
                    SizedBox(width: QsSpace.sm),
                    Expanded(
                        child:
                            QsSkeletonBox(height: 76, radius: QsRadius.card)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.lg),
          Center(
            child: Text('بنجهّز حسابك…', style: QsType.micro(t)),
          ),
        ],
      ),
    );
  }
}

class _SignOutConfirm extends StatelessWidget {
  const _SignOutConfirm({required this.onCancel, required this.onConfirm});

  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('تسجيل الخروج؟', style: QsType.title(t)),
        const SizedBox(height: QsSpace.sm),
        Text(
          'هتحتاج تسجّل دخولك تاني عشان ترجع لحسابك واختباراتك.',
          style: QsType.small(t),
        ),
        const SizedBox(height: QsSpace.lg),
        QsPressable(
          borderRadius: 16,
          onTap: onConfirm,
          semanticLabel: 'اخرج من الحساب',
          child: Container(
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: t.brick,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: t.brick),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.logout_rounded,
                    size: 18, color: t.isDark ? t.paper : t.paperRaised),
                const SizedBox(width: 8),
                Text(
                  'اخرج من الحساب',
                  style: QsType.button(
                    t,
                    color: t.isDark ? t.paper : t.paperRaised,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: QsSpace.sm),
        QsGhostButton(label: 'إلغاء', onPressed: onCancel),
      ],
    );
  }
}

class _EditProfileForm extends StatefulWidget {
  const _EditProfileForm({required this.profile, required this.onSave});

  final ProfileModel profile;
  final Future<void> Function(String name, String bio, String location) onSave;

  @override
  State<_EditProfileForm> createState() => _EditProfileFormState();
}

class _EditProfileFormState extends State<_EditProfileForm> {
  late final TextEditingController _name =
      TextEditingController(text: widget.profile.name);
  late final TextEditingController _bio =
      TextEditingController(text: widget.profile.bio);
  late final TextEditingController _location =
      TextEditingController(text: widget.profile.displayLocation);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _bio.dispose();
    _location.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Same-frame double taps could both pass before the button
    // disabled: two saves, and the second pop closed the screen
    // under the dialog.
    if (_saving) return;
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'الاسم لازم يكون مكتوب. اكتب اسمك واحفظ تاني.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(
          _name.text.trim(), _bio.text.trim(), _location.text.trim());
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = error is MobileSessionException
            ? error.message
            : 'تعذر حفظ البروفايل. اتأكد من الاتصال وحاول مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('عدّل بياناتك', style: QsType.title(t)),
          const SizedBox(height: QsSpace.md),
          TextField(
            controller: _name,
            maxLength: 160,
            decoration: const InputDecoration(labelText: 'الاسم'),
          ),
          const SizedBox(height: QsSpace.sm),
          TextField(
            controller: _bio,
            maxLines: 3,
            maxLength: 2000,
            decoration: const InputDecoration(labelText: 'النبذة'),
          ),
          const SizedBox(height: QsSpace.sm),
          TextField(
            controller: _location,
            maxLength: 160,
            decoration: const InputDecoration(labelText: 'الموقع'),
          ),
          if (_error != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              _error!,
              style: QsType.small(t).copyWith(color: t.brick),
            ),
          ],
          const SizedBox(height: QsSpace.lg),
          QsPrimaryButton(
            label: _saving ? 'بيتحفظ…' : 'حفظ',
            icon: Icons.check_rounded,
            busy: _saving,
            onPressed: _saving ? null : _save,
          ),
          const SizedBox(height: QsSpace.sm),
          QsGhostButton(
            label: 'إلغاء',
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          ),
        ],
      ),
    );
  }
}

/// A frame's price in words, from the shelf row's own prices. The server
/// owns the numbers; this only names the currency.
String framePriceLabel(StoreItem item) {
  if (item.pricedInCoins) {
    final n = item.priceCoins;
    return switch (n) {
      1 => 'عملة واحدة',
      2 => 'عملتان',
      >= 3 && <= 10 => '$n عملات',
      _ => '$n عملة',
    };
  }
  if (item.pricedInPoints) {
    final n = item.pricePoints;
    return switch (n) {
      1 => 'نقطة واحدة',
      2 => 'نقطتان',
      >= 3 && <= 10 => '$n نقاط',
      _ => '$n نقطة',
    };
  }
  if (item.pricedInCash) {
    final egp = item.priceEgp;
    return '${egp % 1 == 0 ? egp.toInt() : egp} جنيه';
  }
  // An unknown price (negative sentinel / NaN) is not free; only an
  // explicit zero in every currency is.
  return item.free ? 'مجاني' : 'السعر مش معروف دلوقتي';
}

bool frameIsOwned(StoreItem item, String activeFrameId) =>
    item.owned ||
    profileFreeFrameIds.contains(item.id) ||
    item.id == activeFrameId;

/// The frame picker: owned frames previewed on the member's own avatar
/// with a spring swap, locked frames dimmed with their price and a door
/// to the store. Equipping goes through the repository's one equip door;
/// a refusal stays in the sheet, in Arabic, with the next step.
class ProfileFramePickerSheet extends StatefulWidget {
  const ProfileFramePickerSheet({
    super.key,
    required this.profile,
    required this.loadFrames,
    required this.onEquip,
    required this.onUnequip,
    this.onOpenStore,
  });

  final ProfileModel profile;
  final Future<List<StoreItem>> Function() loadFrames;
  final Future<void> Function(String frameId) onEquip;
  final Future<void> Function() onUnequip;
  final VoidCallback? onOpenStore;

  @override
  State<ProfileFramePickerSheet> createState() =>
      _ProfileFramePickerSheetState();
}

class _ProfileFramePickerSheetState extends State<ProfileFramePickerSheet> {
  List<StoreItem>? _frames;
  Object? _error;
  bool _loading = true;
  bool _busy = false;
  String? _actionError;
  int _loadGeneration = 0;

  /// The frame being previewed; empty means no frame.
  late String _selectedId = widget.profile.activeFrameId;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Retry taps overlap: only the newest read may land, so a slow
    // older answer cannot overwrite (or error over) a newer one.
    final generation = ++_loadGeneration;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final frames = await widget.loadFrames();
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _frames = visibleProfileFrames(frames);
        _loading = false;
      });
    } catch (error) {
      if (!mounted || generation != _loadGeneration) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  StoreItem? get _selected {
    final frames = _frames ?? const <StoreItem>[];
    for (final frame in frames) {
      if (frame.id == _selectedId) return frame;
    }
    return null;
  }


  Future<void> _equip() async {
    // Same-frame double taps: two equips and a second pop closing
    // the screen under the sheet.
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await widget.onEquip(_selectedId);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = error is MobileSessionException
            ? error.message
            : 'تعذر تجهيز الإطار. اتأكد من الاتصال وحاول مرة أخرى.';
      });
    }
  }

  Future<void> _unequip() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await widget.onUnequip();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = error is MobileSessionException
            ? error.message
            : 'تعذر شيل الإطار. اتأكد من الاتصال وحاول مرة أخرى.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final profile = widget.profile;
    final selected = _selected;
    // Computed once from the already-found frame; the old getter
    // re-scanned the catalog on every read in this build.
    final selectedOwned = _selectedId.isEmpty ||
        (selected == null
            ? _selectedId == profile.activeFrameId
            : frameIsOwned(selected, profile.activeFrameId));
    final isActive = _selectedId == profile.activeFrameId;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('إطار صورتك', style: QsType.title(t)),
          const SizedBox(height: 4),
          Text(
            'جرّب الإطار على صورتك الأول، وبعدين جهّزه.',
            style: QsType.small(t),
          ),
          const SizedBox(height: QsSpace.md),
          Center(
            child: QsPop(
              trigger: _selectedId,
              child: QsAvatar(
                photoUrl: profile.photoUrl,
                frameAsset: QsFrames.assetFor(_selectedId),
                name: profileDisplayName(profile.name),
                radius: 46,
              ),
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          Center(
            child: Text(
              _selectedId.isEmpty
                  ? 'من غير إطار'
                  : (selected?.nameAr.trim().isNotEmpty == true
                      ? selected!.nameAr.trim()
                      : 'إطارك الحالي'),
              style: QsType.small(t)
                  .copyWith(color: t.ink, fontWeight: FontWeight.w800),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 2),
          Center(
            child: Text(
              isActive
                  ? 'ده المجهّز دلوقتي'
                  : selectedOwned
                      ? 'عندك الإطار ده'
                      : selected == null
                          ? ''
                          : 'مقفول — ${qsIsolate(framePriceLabel(selected))} في المتجر',
              style: QsType.micro(t),
            ),
          ),
          const SizedBox(height: QsSpace.md),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: QsSpace.lg),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error != null)
            QsErrorState(
              title: 'تعذر تحميل الإطارات',
              body: _error is MobileSessionException &&
                      (_error as MobileSessionException)
                          .message
                          .trim()
                          .isNotEmpty
                  ? (_error as MobileSessionException).message
                  : 'اتأكد من الاتصال وحاول مرة أخرى. إطارك الحالي زي ما هو.',
              onRetry: _load,
            )
          else if ((_frames ?? const []).isEmpty)
            QsEmptyState(
              icon: Icons.crop_free_rounded,
              title: 'مفيش إطارات في المتجر دلوقتي',
              body: 'ارجع بعد شوية، أو كمّل من غير إطار.',
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: QsSpace.sm,
                crossAxisSpacing: QsSpace.sm,
                childAspectRatio: 0.82,
              ),
              itemCount: _frames!.length,
              itemBuilder: (context, index) {
                final frame = _frames![index];
                return _FrameCell(
                  frame: frame,
                  profile: profile,
                  selected: frame.id == _selectedId,
                  active: frame.id == profile.activeFrameId,
                  onTap: _busy
                      ? null
                      : () => setState(() {
                            _selectedId = frame.id;
                            _actionError = null;
                          }),
                );
              },
            ),
          if (_actionError != null) ...[
            const SizedBox(height: QsSpace.sm),
            Text(
              _actionError!,
              style: QsType.small(t).copyWith(color: t.brick),
            ),
          ],
          const SizedBox(height: QsSpace.lg),
          if (!selectedOwned && selected != null)
            QsPrimaryButton(
              label: 'هاته من المتجر — ${qsIsolate(framePriceLabel(selected))}',
              icon: Icons.storefront_outlined,
              onPressed: _busy ? null : widget.onOpenStore,
            )
          else
            QsPrimaryButton(
              label: isActive ? 'ده إطارك الحالي' : 'استخدم الإطار',
              icon: Icons.check_rounded,
              busy: _busy,
              onPressed:
                  _busy || isActive || _selectedId.isEmpty ? null : _equip,
            ),
          if (profile.activeFrameId.isNotEmpty) ...[
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'من غير إطار',
              icon: Icons.crop_free_rounded,
              onPressed: _busy ? null : _unequip,
            ),
          ],
        ],
      ),
    );
  }
}

class _FrameCell extends StatelessWidget {
  const _FrameCell({
    required this.frame,
    required this.profile,
    required this.selected,
    required this.active,
    this.onTap,
  });

  final StoreItem frame;
  final ProfileModel profile;
  final bool selected;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final owned = frameIsOwned(frame, profile.activeFrameId);
    final name = frame.nameAr.trim().isNotEmpty
        ? frame.nameAr.trim()
        : frame.name.trim().isNotEmpty
            ? frame.name.trim()
            : 'إطار';
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: owned
          ? '$name${active ? ' — المجهّز دلوقتي' : ' — عندك'}'
          : '$name — مقفول، ${framePriceLabel(frame)}',
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: QsSpace.xs, vertical: QsSpace.sm),
        decoration: BoxDecoration(
          color: selected ? t.paperDeep : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
            color: selected ? t.brass : t.lineStrong,
            width: selected ? 1.8 : 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Opacity(
                  opacity: owned ? 1 : 0.45,
                  child: QsAvatar(
                    photoUrl: profile.photoUrl,
                    frameAsset: QsFrames.assetFor(frame.id),
                    name: profileDisplayName(profile.name),
                    radius: 26,
                  ),
                ),
                if (!owned)
                  PositionedDirectional(
                    end: -4,
                    bottom: -4,
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: t.paperRaised,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.lineStrong),
                      ),
                      child:
                          Icon(Icons.lock_rounded, size: 12, color: t.inkSoft),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: QsType.micro(t).copyWith(
                color: owned ? t.ink : t.inkFaint,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 2),
            QsBidiText(
              active
                  ? 'المجهّز'
                  : owned
                      ? 'عندك'
                      : framePriceLabel(frame),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: QsType.micro(t).copyWith(
                color: active ? t.accent : t.inkFaint,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the crop sheet hands back: prepared PNG bytes at the kind's size.
class ProfileCropResult {
  const ProfileCropResult({required this.bytes, required this.kind});

  final Uint8List bytes;
  final ProfileImageKind kind;
}

/// Pan/zoom crop sheet: square for the avatar, 3:1 for the cover, built
/// on [InteractiveViewer] and a repaint boundary — no new package. The
/// capture is taken at the kind's pixel size (avatar 512, cover 1600
/// wide), never upscaled past the source crop.
class ProfileCropSheet extends StatefulWidget {
  const ProfileCropSheet({super.key, required this.bytes, required this.kind});

  final Uint8List bytes;
  final ProfileImageKind kind;

  @override
  State<ProfileCropSheet> createState() => _ProfileCropSheetState();
}

class _ProfileCropSheetState extends State<ProfileCropSheet> {
  final GlobalKey _boundaryKey = GlobalKey();
  final TransformationController _transform = TransformationController();
  Size? _sourceSize;
  bool _unreadable = false;
  bool _capturing = false;

  @override
  void initState() {
    super.initState();
    _decode();
  }

  Future<void> _decode() async {
    try {
      final codec = await ui.instantiateImageCodec(widget.bytes);
      final frame = await codec.getNextFrame();
      final size =
          Size(frame.image.width.toDouble(), frame.image.height.toDouble());
      frame.image.dispose();
      if (mounted) setState(() => _sourceSize = size);
    } catch (_) {
      if (mounted) setState(() => _unreadable = true);
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  Future<void> _confirm(double boxWidth) async {
    if (_capturing) return;
    setState(() => _capturing = true);
    try {
      final boundary = _boundaryKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) throw StateError('no boundary');
      final targetWidth = widget.kind == ProfileImageKind.avatar
          ? ProfileImageRules.avatarMaxEdge
          : ProfileImageRules.coverMaxEdge;
      // Never upscale past the source: a small photo stays small and
      // sharp instead of becoming a large blur.
      final source = _sourceSize;
      final scale = _transform.value.getMaxScaleOnAxis();
      final sourceCropWidth = source == null
          ? targetWidth.toDouble()
          : source.width /
              math.max(1, scale) *
              (boxWidth / math.max(boxWidth, source.width));
      final effectiveTarget =
          math.min(targetWidth.toDouble(), math.max(64, sourceCropWidth));
      var ratio = effectiveTarget / boxWidth;
      Uint8List? png;
      for (var attempt = 0; attempt < 4; attempt++) {
        final image = await boundary.toImage(pixelRatio: ratio);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (data == null) break;
        png = data.buffer.asUint8List();
        if (png.length <= ProfileImageRules.maxUploadBytesFor(widget.kind)) {
          break;
        }
        ratio *= 0.75;
      }
      if (png == null) throw StateError('no png');
      if (mounted) {
        Navigator.of(context)
            .pop(ProfileCropResult(bytes: png, kind: widget.kind));
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _capturing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'تعذر تجهيز الصورة. جرّب صورة تانية، صورتك الحالية ما اتغيرتش.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final isAvatar = widget.kind == ProfileImageKind.avatar;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final boxWidth = isAvatar
        ? math.min(screenWidth - QsSpace.page * 2, 320.0)
        : screenWidth - QsSpace.page * 2;
    final boxHeight = boxWidth / ProfileImageRules.aspectFor(widget.kind);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.sm, QsSpace.page, QsSpace.xl),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(isAvatar ? 'ظبّط صورتك' : 'ظبّط الغلاف', style: QsType.title(t)),
          const SizedBox(height: 4),
          Text(
            'حرّك الصورة وكبّرها لحد ما تملا الإطار زي ما تحب.',
            style: QsType.small(t),
          ),
          const SizedBox(height: QsSpace.md),
          if (_unreadable)
            QsErrorState(
              title: 'مش قادرين نقرا الصورة دي',
              body: 'جرّب صورة JPG أو PNG من جهازك، صورتك الحالية ما اتغيرتش.',
              onRetry: () => Navigator.of(context).pop(),
            )
          else ...[
            Center(
              child: Container(
                width: boxWidth,
                height: boxHeight,
                decoration: BoxDecoration(
                  color: t.paperDeep,
                  borderRadius: BorderRadius.circular(QsRadius.tile),
                  border: Border.all(color: t.brass, width: 1.6),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(QsRadius.tile - 2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        key: _boundaryKey,
                        child: InteractiveViewer(
                          transformationController: _transform,
                          minScale: 1,
                          maxScale: 4,
                          boundaryMargin: const EdgeInsets.all(80),
                          child: Image.memory(
                            widget.bytes,
                            // Bound the decode: a 10 MB camera original
                            // was decoded at full size to fill a
                            // ~320dp box. Twice the output edge keeps
                            // pixels in hand for a zoomed crop (the
                            // capture never exceeds the output edge).
                            cacheWidth:
                                ProfileImageRules.maxEdgeFor(widget.kind) * 2,
                            width: boxWidth,
                            height: boxHeight,
                            fit: BoxFit.cover,
                            filterQuality: FilterQuality.high,
                            errorBuilder: (context, error, stack) =>
                                const SizedBox.shrink(),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _CropGuidePainter(
                            color: t.paperRaised.withValues(alpha: 0.55),
                            circle: isAvatar,
                          ),
                        ),
                      ),
                      if (_sourceSize == null)
                        Center(
                          child: CircularProgressIndicator(color: t.accent),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: QsSpace.lg),
            QsPrimaryButton(
              label: _capturing ? 'بيتجهّز…' : 'استخدم الصورة',
              icon: Icons.check_rounded,
              busy: _capturing,
              onPressed: _sourceSize == null || _capturing
                  ? null
                  : () => _confirm(boxWidth),
            ),
            const SizedBox(height: QsSpace.sm),
            QsGhostButton(
              label: 'إلغاء',
              onPressed: _capturing ? null : () => Navigator.of(context).pop(),
            ),
          ],
        ],
      ),
    );
  }
}

class _CropGuidePainter extends CustomPainter {
  const _CropGuidePainter({required this.color, required this.circle});

  final Color color;
  final bool circle;

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = color
      ..strokeWidth = 1;
    for (var i = 1; i < 3; i++) {
      final x = size.width * i / 3;
      final y = size.height * i / 3;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
    }
    if (circle) {
      canvas.drawCircle(
        Offset(size.width / 2, size.height / 2),
        size.shortestSide / 2 - 6,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
  }

  @override
  bool shouldRepaint(_CropGuidePainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.circle != circle;
}
