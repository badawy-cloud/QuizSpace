import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/quizspace_repository.dart';
import '../design/qs_frames.dart';
import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';
import '../models/parity_depth_models.dart';
import '../models/profile_models.dart';
import '../models/reward_models.dart';
import '../services/onboarding_store.dart';
import 'profile_screen.dart'
    show
        ProfileCropResult,
        ProfileCropSheet,
        ProfileImageRules,
        frameIsOwned,
        framePriceLabel,
        shrinkProfileImagePng;
import '../widgets/profile_share_card.dart';
import 'referral_screen.dart';
import 'store_screen.dart';

/// «تخصيص الملف»: one place for the whole identity — avatar, cover, frame,
/// verification badge, name/bio/location, gender/birthdate and the social
/// visibility toggle. Everything saves through the same Edge doors the
/// profile screen uses; nothing here invents a second write path.
/// A stored birthdate the date picker can actually open on. A
/// malformed or future value (a bad server row, a clock-skewed
/// write) used to reach `showDatePicker` as an initial date outside
/// its first/last bounds, which asserts and crashes the tap; it is
/// treated as unset instead, and saving writes it back empty rather
/// than re-storing the impossible date.
DateTime? profileBirthdateOrNull(String value, {DateTime? now}) {
  final parsed = DateTime.tryParse(value.trim());
  if (parsed == null) return null;
  final today = now ?? DateTime.now();
  final date = DateTime(parsed.year, parsed.month, parsed.day);
  if (date.isBefore(DateTime(1900)) ||
      date.isAfter(DateTime(today.year, today.month, today.day))) {
    return null;
  }
  return date;
}

/// One choice per frame id. A duplicated catalog row rendered the
/// same frame twice, and a row with no id counted as owned (its id
/// equals the empty active frame) and tapping it unequipped the
/// member's frame instead of equipping anything.
List<StoreItem> dedupeProfileFrames(List<StoreItem> frames) {
  final seen = <String>{};
  return [
    for (final frame in frames)
      if (frame.id.isNotEmpty && seen.add(frame.id)) frame,
  ];
}

/// One choice per badge id; a blank-id badge duplicated the
/// «بدون علامة» choice under a different label.
List<VerificationBadgeOption> dedupeVerificationBadges(
    List<VerificationBadgeOption> badges) {
  final seen = <String>{};
  return [
    for (final badge in badges)
      if (badge.id.isNotEmpty && seen.add(badge.id)) badge,
  ];
}

class ProfileCustomizationScreen extends StatefulWidget {
  const ProfileCustomizationScreen({super.key, required this.repository});

  final QuizSpaceRepository repository;

  @override
  State<ProfileCustomizationScreen> createState() =>
      _ProfileCustomizationScreenState();
}

class _ProfileCustomizationScreenState
    extends State<ProfileCustomizationScreen> {
  ProfileModel? _profile;
  VerificationBadgesResult? _badges;
  List<StoreItem> _frames = const [];
  bool _loading = true;
  String? _error;
  String? _note;
  ProfileImageKind? _uploadKind;
  bool _savingFields = false;

  /// True from the first tap on a photo door until the upload
  /// settles. [_uploadKind] only rose after the picker and crop, so
  /// a second tap meanwhile stacked a second picker/crop (or a
  /// preset save raced the upload and the slower one won the photo).
  bool _pickingImage = false;

  /// One equip/badge save at a time: rapid taps on two frames fired
  /// both saves and whichever answer landed last painted the
  /// profile, even when the server had stored the other one.
  bool _equippingFrame = false;
  bool _equippingQuizFrame = false;
  bool _pickingBadge = false;

  /// The account this form belongs to. A direct account switch with
  /// the screen still mounted must not show the previous account's
  /// fields, let alone save them onto the new account.
  String? _ownerUid;
  bool _ownerCheckScheduled = false;

  String? get _currentUid {
    try {
      return widget.repository.currentUser?.uid;
    } catch (_) {
      return null;
    }
  }

  bool get _ownerGone => _currentUid != _ownerUid;

  /// True when the signed-in account is no longer the form's owner:
  /// everything resets to the new account and reloads, and the
  /// caller's action does not run.
  bool _ownerChanged() {
    if (!_ownerGone) return false;
    _ownerUid = _currentUid;
    if (mounted) {
      setState(() {
        _profile = null;
        _badges = null;
        _frames = const [];
        _pendingOnboarding = null;
        _note = null;
        _error = null;
        _loading = true;
      });
    }
    _load();
    return true;
  }

  /// Onboarding answers captured locally at sign-up, waiting for the
  /// account fields that now exist. Prefilled, saved with the form, then
  /// cleared from the device.
  OnboardingAnswers? _pendingOnboarding;

  @override
  void initState() {
    super.initState();
    _ownerUid = _currentUid;
    _load();
  }

  Future<void> _load() async {
    final ownerAtStart = _currentUid;
    setState(() {
      _loading = _profile == null;
      _error = null;
    });
    try {
      final profile = await widget.repository.loadOwnProfile();
      // Pending onboarding answers are read before the form first
      // builds: arriving after, they never reached the fields (no
      // didUpdateWidget adopts them) and saving wrote empty
      // gender/birthdate over the captured answers, then cleared them.
      final pending = await const OnboardingStore()
          .answersFor(widget.repository.currentUser?.email);
      if (!mounted) return;
      if (_currentUid != ownerAtStart) {
        // The account switched under this load: this profile (and
        // the form built from it) belongs to the previous account.
        _ownerChanged();
        return;
      }
      setState(() {
        _profile = profile;
        _loading = false;
        if ((pending.gender.isNotEmpty || pending.birthdate.isNotEmpty) &&
            profile.gender.isEmpty &&
            profile.birthdate.isEmpty) {
          _pendingOnboarding = pending;
          _note =
              'لقينا بيانات كتبتها وقت التسجيل على الجهاز. راجعها واحفظ عشان تتسجل في حسابك.';
        }
      });
      // Sections fail soft on their own: a badge catalog that is not live
      // yet hides its picker, it never blocks the rest of the page.
      // Independent sections, started together: awaiting one before
      // asking for the other serialised two round trips for nothing.
      final badgesFuture = widget.repository
          .loadVerificationBadges()
          .then<VerificationBadgesResult?>((value) => value)
          .catchError((_) => null);
      final framesFuture = widget.repository
          .loadStoreItems()
          .then((items) => items.where((item) => item.type == 'frame').toList())
          .catchError((_) => <StoreItem>[]);
      final badges = await badgesFuture;
      final frames = await framesFuture;
      if (!mounted) return;
      if (_currentUid != ownerAtStart) {
        _ownerChanged();
        return;
      }
      setState(() {
        _badges = badges == null
            ? null
            : VerificationBadgesResult(
                eligible: badges.eligible,
                activeBadgeId: badges.activeBadgeId,
                badges: dedupeVerificationBadges(badges.badges),
              );
        _frames = dedupeProfileFrames(frames);
      });
    } catch (error) {
      if (!mounted) return;
      if (_currentUid != ownerAtStart) {
        _ownerChanged();
        return;
      }
      setState(() {
        _loading = false;
        _error = arabicErrorOrFallback(
            error, 'تعذر تحميل ملفك. تحقق من الاتصال وحاول مرة أخرى.');
      });
    }
  }

  void _showNote(String message) {
    // A result earned under the previous account is not announced
    // over the new account's form.
    if (!mounted || _ownerGone) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _pickImage(ProfileImageKind kind) async {
    if (_ownerChanged()) return;
    if (_pickingImage || _uploadKind != null) return;
    _pickingImage = true;
    try {
      await _pickImageOnce(kind);
    } finally {
      _pickingImage = false;
    }
  }

  Future<void> _pickImageOnce(ProfileImageKind kind) async {
    final FilePickerResult? picked;
    try {
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ProfileImageRules.allowedExtensions,
        allowMultiple: false,
        withData: true,
      );
    } on PlatformException {
      _showNote('تعذر فتح اختيار الصور. حاول تاني.');
      return;
    }
    if (picked == null || picked.files.isEmpty || !mounted) return;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      _showNote('تعذر قراءة الصورة من الجهاز. جرّب صورة تانية.');
      return;
    }
    final refusal = ProfileImageRules.validateSource(
      fileName: file.name,
      byteSize: bytes.length,
    );
    if (refusal != null) {
      _showNote(refusal);
      return;
    }
    final cropped = await QsSheet.show<ProfileCropResult>(
      context,
      builder: (_) => ProfileCropSheet(bytes: bytes, kind: kind),
    );
    if (cropped == null || !mounted) return;
    if (_ownerChanged()) return;
    setState(() => _uploadKind = kind);
    try {
      final prepared = await shrinkProfileImagePng(
        cropped.bytes,
        ProfileImageRules.maxUploadBytesFor(kind),
      );
      if (prepared.length > ProfileImageRules.maxUploadBytesFor(kind)) {
        throw const MobileSessionException(
            'الصورة كبيرة زيادة حتى بعد تصغيرها. اختر صورة أصغر، صورتك الحالية ما اتغيرتش.');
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
      );
      final user = kind == ProfileImageKind.avatar
          ? await widget.repository.updateOwnProfile(photoUrl: upload.publicUrl)
          : await widget.repository
              .updateOwnProfile(coverUrl: upload.publicUrl);
      if (!mounted) return;
      if (_ownerChanged()) return;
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
      _showNote(kind == ProfileImageKind.avatar
          ? 'اتغيّرت صورتك.'
          : 'اتغيّر غلاف حسابك.');
    } catch (error) {
      _showNote(arabicErrorOrFallback(
          error, 'تعذر رفع الصورة. صورتك الحالية ما اتغيرتش، حاول مرة أخرى.'));
    } finally {
      if (mounted) setState(() => _uploadKind = null);
    }
  }

  Future<void> _saveFields(CustomizationFields fields) async {
    if (_ownerChanged()) return;
    // The button disables on rebuild, but two taps in one frame both
    // reached here and wrote the profile twice.
    if (_savingFields) return;
    setState(() => _savingFields = true);
    try {
      final user = await widget.repository.updateOwnProfile(
        name: fields.name,
        customId: fields.customId,
        bio: fields.bio,
        // The display location only; the server rewrites the social
        // marker inside the stored payload from the boolean.
        location: fields.location,
        gender: fields.gender,
        birthdate: fields.birthdate,
        onboarded: true,
        socialVisible: fields.socialVisible,
      );
      if (!mounted) return;
      if (_ownerChanged()) return;
      setState(() {
        _profile = _profile?.copyWith(
          name: (user['name'] ?? fields.name).toString(),
          customId: (user['custom_id'] ?? fields.customId).toString(),
          bio: (user['bio'] ?? fields.bio).toString(),
          location: (user['location'] ?? fields.location).toString(),
          gender: (user['gender'] ?? fields.gender).toString(),
          birthdate: (user['birthdate'] ?? fields.birthdate).toString(),
          onboarded: true,
        );
        _pendingOnboarding = null;
        _note = null;
      });
      await const OnboardingStore().clearAnswers();
      _showNote('اتحفظ تخصيص ملفك.');
    } catch (error) {
      _showNote(arabicErrorOrFallback(
          error, 'تعذر حفظ بياناتك. حاول مرة أخرى.'));
      rethrow;
    } finally {
      if (mounted) setState(() => _savingFields = false);
    }
  }

  /// A catalog preset saves through the same profile door as an upload;
  /// the Edge allowlist carries the exact preset paths.
  Future<void> _applyPreset(ProfileImageKind kind, String url) async {
    if (_ownerChanged()) return;
    if (_pickingImage || _uploadKind != null) return;
    setState(() => _uploadKind = kind);
    try {
      final user = kind == ProfileImageKind.avatar
          ? await widget.repository.updateOwnProfile(photoUrl: url)
          : await widget.repository.updateOwnProfile(coverUrl: url);
      if (!mounted) return;
      if (_ownerChanged()) return;
      setState(() {
        _profile = _profile?.copyWith(
          photoUrl: kind == ProfileImageKind.avatar
              ? (user['photo_url'] ?? url).toString()
              : null,
          coverUrl: kind == ProfileImageKind.cover
              ? (user['cover_url'] ?? url).toString()
              : null,
        );
      });
      _showNote(kind == ProfileImageKind.avatar
          ? 'اتغيّرت صورتك للشخصية الجاهزة.'
          : 'اتغيّر غلافك للغلاف الجاهز.');
    } catch (error) {
      _showNote(arabicErrorOrFallback(
          error, 'تعذر تطبيق الاختيار الجاهز. صورتك الحالية ما اتغيرتش.'));
    } finally {
      if (mounted) setState(() => _uploadKind = null);
    }
  }

  Future<void> _equipFrame(String frameId) async {
    if (_ownerChanged() || _equippingFrame) return;
    _equippingFrame = true;
    try {
      if (frameId.isEmpty) {
        await widget.repository.unequipFrame();
      } else {
        await widget.repository.equipFrame(frameId);
      }
      if (!mounted || _ownerChanged()) return;
      setState(() => _profile = _profile?.copyWith(activeFrameId: frameId));
      _showNote('اتحدّث إطار صورتك.');
    } catch (error) {
      if (!_ownerGone) {
        _showNote(arabicErrorOrFallback(
            error, 'تعذر تجهيز الإطار. حاول مرة أخرى.'));
      }
    } finally {
      _equippingFrame = false;
    }
  }

  Future<void> _equipQuizFrame(String frameId) async {
    if (_ownerChanged() || _equippingQuizFrame) return;
    _equippingQuizFrame = true;
    try {
      if (frameId.isEmpty) {
        await widget.repository.unequipQuizFrame();
      } else {
        await widget.repository.equipQuizFrame(frameId);
      }
      if (!mounted || _ownerChanged()) return;
      setState(
          () => _profile = _profile?.copyWith(activeQuizFrameId: frameId));
      _showNote('اتحدّث إطار بطاقات اختباراتك.');
    } catch (error) {
      if (!_ownerGone) {
        _showNote(arabicErrorOrFallback(
            error, 'تعذر تجهيز إطار البطاقات. حاول مرة أخرى.'));
      }
    } finally {
      _equippingQuizFrame = false;
    }
  }

  Future<void> _pickBadge(String? badgeId) async {
    if (_ownerChanged() || _pickingBadge) return;
    _pickingBadge = true;
    try {
      await widget.repository.setVerificationBadge(badgeId);
      if (!mounted || _ownerChanged()) return;
      setState(() {
        _profile = _profile?.copyWith(activeVerificationBadgeId: badgeId ?? '');
        final badges = _badges;
        if (badges != null) {
          _badges = VerificationBadgesResult(
            eligible: badges.eligible,
            activeBadgeId: badgeId ?? '',
            badges: badges.badges,
          );
        }
      });
      _showNote(badgeId == null || badgeId.isEmpty
          ? 'اتشالت علامة التوثيق من جنب اسمك.'
          : 'اتحفظت علامة التوثيق.');
    } catch (error) {
      if (!_ownerGone) {
        _showNote(arabicErrorOrFallback(
            error, 'تعذر حفظ علامة التوثيق. حاول مرة أخرى.'));
      }
    } finally {
      _pickingBadge = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Passive switch: the previous account's fields must not stay on
    // screen (or be saved) until somebody taps something.
    if (_ownerGone && !_ownerCheckScheduled) {
      _ownerCheckScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _ownerCheckScheduled = false;
        if (mounted) _ownerChanged();
      });
    }
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      appBar: AppBar(
        backgroundColor: t.paperRaised,
        title: const Text('تخصيص الملف'),
      ),
      body: QsPaper(
        child: _loading
            ? const Padding(
                padding: EdgeInsets.all(QsSpace.page),
                child: QsPageSkeleton(label: 'بنجهّز ملفك…'),
              )
            : _error != null || _profile == null
                ? Padding(
                    padding: const EdgeInsets.all(QsSpace.page),
                    child: QsErrorState(
                      title: 'تعذر فتح التخصيص',
                      body: _error ?? 'حاول مرة أخرى.',
                      onRetry: _load,
                    ),
                  )
                : ProfileCustomizationView(
                    // A new owner gets fresh field controllers; the
                    // view's state otherwise kept the previous
                    // account's typed name/handle/bio over the new
                    // profile.
                    key: ValueKey('${_ownerUid ?? ''}|${_profile!.id}'),
                    profile: _profile!,
                    badges: _badges,
                    frames: _frames,
                    note: _note,
                    uploadKind: _uploadKind,
                    savingFields: _savingFields,
                    pendingGender: _pendingOnboarding?.gender ?? '',
                    pendingBirthdate: _pendingOnboarding?.birthdate ?? '',
                    onPickAvatar: () => _pickImage(ProfileImageKind.avatar),
                    onPickCover: () => _pickImage(ProfileImageKind.cover),
                    onSaveFields: _saveFields,
                    onEquipFrame: _equipFrame,
                    onEquipQuizFrame: _equipQuizFrame,
                    onPickBadge: _pickBadge,
                    onOpenStore: () => Navigator.of(context).push(
                      QsRoute(
                          builder: (_) =>
                              StoreScreen(repository: widget.repository)),
                    ),
                    onCheckHandle: widget.repository.checkHandle,
                    onPickAvatarPreset: (preset) =>
                        _applyPreset(ProfileImageKind.avatar, preset.url),
                    onPickCoverPreset: (preset) =>
                        _applyPreset(ProfileImageKind.cover, preset.url),
                    onOpenLanyard: () =>
                        showLanyardSheet(context, profile: _profile!),
                    onOpenReferral: () => Navigator.of(context).push(
                      QsRoute(
                          builder: (_) =>
                              ReferralScreen(repository: widget.repository)),
                    ),
                  ),
      ),
    );
  }
}

/// What the fields form hands back on save.
class CustomizationFields {
  const CustomizationFields({
    required this.name,
    this.customId = '',
    required this.bio,
    required this.location,
    required this.gender,
    required this.birthdate,
    required this.socialVisible,
  });

  final String name;

  /// The @handle, normalized by the repository; empty clears it.
  final String customId;
  final String bio;
  final String location;
  final String gender;
  final String birthdate;
  final bool socialVisible;
}

/// Pure customization view, renderable without a repository for captures.
class ProfileCustomizationView extends StatefulWidget {
  const ProfileCustomizationView({
    super.key,
    required this.profile,
    required this.badges,
    required this.frames,
    required this.onPickAvatar,
    required this.onPickCover,
    required this.onSaveFields,
    required this.onEquipFrame,
    required this.onPickBadge,
    this.note,
    this.uploadKind,
    this.savingFields = false,
    this.pendingGender = '',
    this.pendingBirthdate = '',
    this.onOpenStore,
    this.onCheckHandle,
    this.onPickAvatarPreset,
    this.onPickCoverPreset,
    this.onOpenLanyard,
    this.onOpenReferral,
    this.onEquipQuizFrame,
  });

  final ProfileModel profile;
  final VerificationBadgesResult? badges;
  final List<StoreItem> frames;
  final String? note;
  final ProfileImageKind? uploadKind;
  final bool savingFields;
  final String pendingGender;
  final String pendingBirthdate;
  final VoidCallback onPickAvatar;
  final VoidCallback onPickCover;
  final Future<void> Function(CustomizationFields fields) onSaveFields;
  final Future<void> Function(String frameId) onEquipFrame;
  final Future<void> Function(String? badgeId) onPickBadge;
  final VoidCallback? onOpenStore;

  /// Handle availability, preset picks and the share doors. Optional so
  /// captures render the sections without a repository; a null callback
  /// hides its door rather than offering a dead one.
  final Future<HandleCheck> Function(String handle)? onCheckHandle;
  final ValueChanged<AvatarPreset>? onPickAvatarPreset;
  final ValueChanged<CoverPreset>? onPickCoverPreset;
  final VoidCallback? onOpenLanyard;
  final VoidCallback? onOpenReferral;

  /// Quiz-card frame equip; null hides the section (captures/tests).
  final Future<void> Function(String frameId)? onEquipQuizFrame;

  @override
  State<ProfileCustomizationView> createState() =>
      _ProfileCustomizationViewState();
}

class _ProfileCustomizationViewState extends State<ProfileCustomizationView> {
  late final TextEditingController _name;
  late final TextEditingController _handle;
  late final TextEditingController _bio;
  late final TextEditingController _location;
  late String _gender;
  late DateTime? _birthdate;
  late bool _socialVisible;
  String? _formError;
  bool _checkingHandle = false;
  String? _handleNote;
  bool _handleOk = false;

  /// Owned/locked frame partition, memoised on the frames list identity
  /// and the active frame: build() used to run two full `where` passes
  /// over the catalog on every rebuild — including every keystroke in
  /// the form below.
  List<StoreItem>? _partitionSource;
  String? _partitionActiveId;
  List<StoreItem> _ownedFrames = const [];
  List<StoreItem> _lockedFrames = const [];

  static final _handleInputFormatter =
      FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_@]'));

  @override
  void initState() {
    super.initState();
    final profile = widget.profile;
    _name = TextEditingController(text: profile.name);
    _handle = TextEditingController(text: profile.customId);
    _bio = TextEditingController(text: profile.bio);
    _location = TextEditingController(text: profile.displayLocation);
    _gender = profile.gender.isNotEmpty ? profile.gender : widget.pendingGender;
    final birthdate = profile.birthdate.isNotEmpty
        ? profile.birthdate
        : widget.pendingBirthdate;
    _birthdate = profileBirthdateOrNull(birthdate);
    _socialVisible = profile.socialVisible;
  }

  @override
  void dispose() {
    _name.dispose();
    _handle.dispose();
    _bio.dispose();
    _location.dispose();
    super.dispose();
  }

  String get _birthdateLabel {
    final date = _birthdate;
    if (date == null) return 'اختر تاريخ ميلادك';
    return '${date.year}/${date.month}/${date.day}';
  }

  Future<void> _pickBirthdate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthdate ?? DateTime(now.year - 18, now.month, now.day),
      firstDate: DateTime(1900),
      lastDate: now,
      helpText: 'تاريخ الميلاد',
    );
    if (picked != null && mounted) setState(() => _birthdate = picked);
  }

  Future<void> _checkHandle() async {
    final check = widget.onCheckHandle;
    final handle = qsNormalizeHandle(_handle.text);
    if (check == null) return;
    if (handle.isEmpty) {
      setState(() {
        _handleOk = true;
        _handleNote = 'من غير معرف: ملفك هيتفتح بمعرف حسابك.';
      });
      return;
    }
    if (handle != widget.profile.customId && !qsHandleShapeValid(handle)) {
      setState(() {
        _handleOk = false;
        _handleNote =
            'المعرف لازم يكون من ٣ لـ ٢٤ حرفًا إنجليزيًا صغيرًا أو رقمًا أو _.';
      });
      return;
    }
    if (handle != widget.profile.customId && qsHandleReserved(handle)) {
      setState(() {
        _handleOk = false;
        _handleNote = 'المعرف ده محجوز للمنصة. جرّب معرفًا تاني.';
      });
      return;
    }
    if (handle == widget.profile.customId) {
      setState(() {
        _handleOk = true;
        _handleNote = 'ده معرفك الحالي.';
      });
      return;
    }
    setState(() {
      _checkingHandle = true;
      _handleNote = null;
    });
    try {
      final result = await check(handle);
      if (!mounted) return;
      // The field moved on while checking: this verdict names the old
      // text, not what is written now.
      if (qsNormalizeHandle(_handle.text) != handle) {
        setState(() => _checkingHandle = false);
        return;
      }
      setState(() {
        _checkingHandle = false;
        _handleOk = result.available;
        _handleNote = result.available
            ? 'المعرف @$handle متاح. احفظ بياناتك عشان يبقى بتاعك.'
            : result.reason == 'invalid'
                ? 'المعرف ده مش مسموح. جرّب معرفًا تاني.'
                : 'المعرف @$handle محجوز لعضو تاني.';
      });
    } catch (error) {
      if (!mounted) return;
      if (qsNormalizeHandle(_handle.text) != handle) {
        setState(() => _checkingHandle = false);
        return;
      }
      setState(() {
        _checkingHandle = false;
        _handleOk = false;
        _handleNote = arabicErrorOrFallback(
            error, 'تعذر التأكد من المعرف دلوقتي. جرّب تاني.');
      });
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      setState(
          () => _formError = 'الاسم لازم يكون مكتوب. اكتب اسمك واحفظ تاني.');
      return;
    }
    final handle = qsNormalizeHandle(_handle.text);
    // The handle already on the account is exempt: legacy values keep
    // saving; only a new or changed handle is judged.
    if (handle.isNotEmpty &&
        handle != widget.profile.customId &&
        !qsHandleShapeValid(handle)) {
      setState(() => _formError =
          'المعرف لازم يكون من ٣ لـ ٢٤ حرفًا إنجليزيًا صغيرًا أو رقمًا أو _.');
      return;
    }
    if (handle.isNotEmpty &&
        handle != widget.profile.customId &&
        qsHandleReserved(handle)) {
      setState(() => _formError = 'المعرف ده محجوز للمنصة. جرّب معرفًا تاني.');
      return;
    }
    setState(() => _formError = null);
    final date = _birthdate;
    try {
      await widget.onSaveFields(CustomizationFields(
        name: _name.text.trim(),
        customId: handle,
        bio: _bio.text.trim(),
        location: _location.text.trim(),
        gender: _gender,
        birthdate: date == null
            ? ''
            : '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        socialVisible: _socialVisible,
      ));
    } catch (_) {
      // The screen already said why; the form keeps what was typed.
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final profile = widget.profile;
    final badges = widget.badges;
    if (!identical(_partitionSource, widget.frames) ||
        _partitionActiveId != profile.activeFrameId) {
      _partitionSource = widget.frames;
      _partitionActiveId = profile.activeFrameId;
      final owned = <StoreItem>[];
      final locked = <StoreItem>[];
      for (final item in widget.frames) {
        (frameIsOwned(item, profile.activeFrameId) ? owned : locked)
            .add(item);
      }
      _ownedFrames = owned;
      _lockedFrames = locked;
    }
    final ownedFrames = _ownedFrames;
    final lockedFrames = _lockedFrames;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
          QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
      children: [
        QsRise(
          child: Text('شكلك قدام الناس',
              style: QsType.hero(t).copyWith(fontSize: 24)),
        ),
        const SizedBox(height: 6),
        QsRise(
          index: 1,
          child: Text(
            'الصورة والغلاف والإطار وعلامة التوثيق وبياناتك، كلها من مكان واحد وبتتحفظ في حسابك.',
            style: QsType.small(t).copyWith(height: 1.6),
          ),
        ),
        if (widget.note != null) ...[
          const SizedBox(height: QsSpace.md),
          _NoteBox(text: widget.note!),
        ],
        const SizedBox(height: QsSpace.lg),
        QsRise(
          index: 2,
          child: QsCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                QsCoverHeader(
                  coverUrl: profile.coverUrl.isEmpty ? null : profile.coverUrl,
                  height: 140,
                  avatar: QsAvatar(
                    photoUrl: profile.photoUrl,
                    frameAsset: QsFrames.assetFor(profile.activeFrameId),
                    name: profile.name,
                    radius: 36,
                    ringColor: t.paper,
                  ),
                  title: profile.name,
                  subtitle:
                      profile.customId.isEmpty ? null : '@${profile.customId}',
                  onCoverTap: widget.onPickCover,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      QsSpace.md, 0, QsSpace.md, QsSpace.md),
                  child: Row(
                    children: [
                      Expanded(
                        child: QsGhostButton(
                          label: widget.uploadKind == ProfileImageKind.avatar
                              ? 'بيترفع...'
                              : 'غيّر الصورة',
                          icon: Icons.photo_camera_rounded,
                          onPressed: widget.uploadKind == null
                              ? widget.onPickAvatar
                              : null,
                        ),
                      ),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: QsGhostButton(
                          label: widget.uploadKind == ProfileImageKind.cover
                              ? 'بيترفع...'
                              : 'غيّر الغلاف',
                          icon: Icons.image_rounded,
                          onPressed: widget.uploadKind == null
                              ? widget.onPickCover
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (widget.onPickAvatarPreset != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 3,
            child: QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('شخصيات جاهزة للصورة',
                      style: QsType.section(t).copyWith(fontSize: 18)),
                  const SizedBox(height: 6),
                  Text(
                    'نفس شخصيات الموقع الجاهزة. اختر واحدة وهتتحفظ على طول.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                  const SizedBox(height: QsSpace.md),
                  AvatarPresetGallery(
                    selectedUrl: profile.photoUrl,
                    onPick: widget.onPickAvatarPreset!,
                  ),
                ],
              ),
            ),
          ),
        ],
        if (widget.onPickCoverPreset != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 3,
            child: QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('أغلفة جاهزة',
                      style: QsType.section(t).copyWith(fontSize: 18)),
                  const SizedBox(height: 6),
                  Text(
                    'أغلفة المنصة الجاهزة. اختر غلافًا وهيتحفظ على طول.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                  const SizedBox(height: QsSpace.md),
                  CoverPresetGallery(
                    selectedUrl: profile.coverUrl,
                    onPick: widget.onPickCoverPreset!,
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: QsSpace.lg),
        QsRise(
          index: 3,
          child: QsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('إطار الصورة',
                    style: QsType.section(t).copyWith(fontSize: 18)),
                const SizedBox(height: 6),
                Text(
                  'الإطارات اللي عندك تقدر تجهّزها على طول. الباقي من المتجر.',
                  style: QsType.small(t).copyWith(height: 1.6),
                ),
                const SizedBox(height: QsSpace.md),
                Wrap(
                  spacing: QsSpace.sm,
                  runSpacing: QsSpace.sm,
                  children: [
                    _FrameChoice(
                      label: 'من غير إطار',
                      photoUrl: profile.photoUrl,
                      name: profile.name,
                      frameAsset: null,
                      selected: profile.activeFrameId.isEmpty,
                      onTap: () => widget.onEquipFrame(''),
                    ),
                    for (final frame in ownedFrames)
                      _FrameChoice(
                        label:
                            frame.nameAr.isNotEmpty ? frame.nameAr : frame.name,
                        photoUrl: profile.photoUrl,
                        name: profile.name,
                        frameAsset: QsFrames.assetFor(frame.id),
                        selected: profile.activeFrameId == frame.id,
                        onTap: () => widget.onEquipFrame(frame.id),
                      ),
                  ],
                ),
                if (lockedFrames.isNotEmpty) ...[
                  const SizedBox(height: QsSpace.md),
                  for (final frame in lockedFrames.take(4))
                    Padding(
                      padding: const EdgeInsets.only(bottom: QsSpace.sm),
                      child: Row(
                        children: [
                          Icon(Icons.lock_outline_rounded,
                              size: 17, color: t.inkSoft),
                          const SizedBox(width: QsSpace.sm),
                          Expanded(
                            child: Text(
                              frame.nameAr.isNotEmpty
                                  ? frame.nameAr
                                  : frame.name,
                              style: QsType.small(t),
                            ),
                          ),
                          QsPill(label: framePriceLabel(frame)),
                        ],
                      ),
                    ),
                  if (widget.onOpenStore != null)
                    QsGhostButton(
                      label: 'شوف الإطارات في المتجر',
                      icon: Icons.storefront_rounded,
                      onPressed: widget.onOpenStore,
                    ),
                ],
              ],
            ),
          ),
        ),
        if (widget.onEquipQuizFrame != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 4,
            child: QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('إطار بطاقات الاختبار',
                      style: QsType.section(t).copyWith(fontSize: 18)),
                  const SizedBox(height: 6),
                  Text(
                    'الإطار اللي يميّز بطاقات اختباراتك في التصفح. الشفق والدائرة والمنشور للباقات المدفوعة، والموجة والنبض من المتجر — والسيرفر هو اللي يتحقق.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                  const SizedBox(height: QsSpace.md),
                  Wrap(
                    spacing: QsSpace.sm,
                    runSpacing: QsSpace.sm,
                    children: [
                      _QuizFrameChoice(
                        label: 'من غير إطار',
                        selected: profile.activeQuizFrameId.isEmpty,
                        onTap: () => widget.onEquipQuizFrame!(''),
                      ),
                      for (final frame in _quizCardFrames)
                        _QuizFrameChoice(
                          label: frame.$2,
                          selected: profile.activeQuizFrameId == frame.$1,
                          onTap: () => widget.onEquipQuizFrame!(frame.$1),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
        if (badges != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 4,
            child: QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('علامة التوثيق',
                      style: QsType.section(t).copyWith(fontSize: 18)),
                  const SizedBox(height: 6),
                  Text(
                    badges.eligible
                        ? 'العلامة اللي تظهر جنب اسمك. اختر واحدة أو شيلها خالص.'
                        : 'اشترك في باقة مدفوعة لفتح علامات التوثيق.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                  if (badges.eligible) ...[
                    const SizedBox(height: QsSpace.md),
                    Wrap(
                      spacing: QsSpace.sm,
                      runSpacing: QsSpace.sm,
                      children: [
                        _BadgeChoice(
                          label: 'بدون علامة',
                          imageUrl: '',
                          none: true,
                          selected: badges.activeBadgeId.isEmpty,
                          onTap: () => widget.onPickBadge(null),
                        ),
                        for (final badge in badges.badges)
                          _BadgeChoice(
                            label: badge.label,
                            imageUrl: badge.imageUrl,
                            selected: badges.activeBadgeId == badge.id,
                            onTap: () => widget.onPickBadge(badge.id),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: QsSpace.lg),
        QsRise(
          index: 5,
          child: QsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('بياناتك',
                    style: QsType.section(t).copyWith(fontSize: 18)),
                const SizedBox(height: QsSpace.md),
                TextField(
                  controller: _name,
                  maxLength: 160,
                  decoration: const InputDecoration(
                      labelText: 'الاسم',
                      prefixIcon: Icon(Icons.person_outline_rounded)),
                ),
                const SizedBox(height: 4),
                TextField(
                  controller: _handle,
                  maxLength: 24,
                  autocorrect: false,
                  inputFormatters: [_handleInputFormatter],
                  decoration: const InputDecoration(
                    labelText: 'المعرف @',
                    hintText: 'ahmed_dev',
                    prefixIcon: Icon(Icons.alternate_email_rounded),
                    helperText:
                        'حروف إنجليزية صغيرة وأرقام و _ بس. ده عنوان ملفك وكود دعوتك.',
                  ),
                  // Only rebuild when there is a verdict to clear:
                  // setState per keystroke rebuilt this whole page
                  // (galleries, frame choices, every field) to clear
                  // a note that was already gone.
                  onChanged: (_) {
                    if (_handleNote == null && !_handleOk) return;
                    setState(() {
                      _handleNote = null;
                      _handleOk = false;
                    });
                  },
                ),
                if (widget.onCheckHandle != null) ...[
                  const SizedBox(height: QsSpace.sm),
                  QsGhostButton(
                    label: _checkingHandle ? 'بيتأكد…' : 'اتأكد إن المعرف متاح',
                    icon: Icons.verified_outlined,
                    onPressed: _checkingHandle ? null : _checkHandle,
                  ),
                ],
                if (_handleNote != null) ...[
                  const SizedBox(height: QsSpace.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        _handleOk
                            ? Icons.verified_rounded
                            : Icons.info_outline_rounded,
                        size: 18,
                        color: _handleOk ? t.success : t.brick,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(_handleNote!,
                              style: QsType.small(t).copyWith(height: 1.6))),
                    ],
                  ),
                ],
                const SizedBox(height: 4),
                TextField(
                  controller: _bio,
                  maxLines: 3,
                  maxLength: 2000,
                  decoration: const InputDecoration(
                      labelText: 'النبذة',
                      prefixIcon: Icon(Icons.notes_rounded)),
                ),
                const SizedBox(height: 4),
                TextField(
                  controller: _location,
                  maxLength: 160,
                  decoration: const InputDecoration(
                      labelText: 'الموقع',
                      prefixIcon: Icon(Icons.location_on_outlined)),
                ),
                const SizedBox(height: QsSpace.md),
                Text('النوع',
                    style:
                        QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: QsSpace.sm),
                Row(
                  children: [
                    Expanded(
                      child: _ChoiceChip(
                        label: 'ذكر',
                        selected: _gender == 'male',
                        onTap: () => setState(() => _gender = 'male'),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: _ChoiceChip(
                        label: 'أنثى',
                        selected: _gender == 'female',
                        onTap: () => setState(() => _gender = 'female'),
                      ),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: _ChoiceChip(
                        label: 'مش هقول',
                        selected: _gender.isEmpty,
                        onTap: () => setState(() => _gender = ''),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                QsGhostButton(
                  label: 'تاريخ الميلاد: $_birthdateLabel',
                  icon: Icons.cake_outlined,
                  onPressed: _pickBirthdate,
                ),
                const SizedBox(height: QsSpace.md),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('إظهار إحصائياتك الاجتماعية',
                              style: QsType.small(t)
                                  .copyWith(fontWeight: FontWeight.w800)),
                          Text(
                            _socialVisible
                                ? 'المتابعين واللي بتتابعهم ظاهرين في ملفك العام.'
                                : 'مخفية عن الزوار، وانت بس اللي شايفها.',
                            style: QsType.micro(t).copyWith(height: 1.6),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _socialVisible,
                      onChanged: (value) =>
                          setState(() => _socialVisible = value),
                    ),
                  ],
                ),
                if (_formError != null) ...[
                  const SizedBox(height: QsSpace.sm),
                  Text(_formError!,
                      style: QsType.small(t).copyWith(color: t.brick)),
                ],
                const SizedBox(height: QsSpace.lg),
                QsPrimaryButton(
                  label: widget.savingFields ? 'بيتحفظ…' : 'احفظ بياناتي',
                  icon: Icons.check_rounded,
                  busy: widget.savingFields,
                  onPressed: widget.savingFields ? null : _save,
                ),
              ],
            ),
          ),
        ),
        if (widget.onOpenLanyard != null || widget.onOpenReferral != null) ...[
          const SizedBox(height: QsSpace.lg),
          QsRise(
            index: 6,
            child: QsCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('شارك ملفك',
                      style: QsType.section(t).copyWith(fontSize: 18)),
                  const SizedBox(height: 6),
                  Text(
                    'بطاقة ملفك بصورتك ومعرفك ومستواك، وكود دعوة تكسب بيه انت وصحابك نقاط.',
                    style: QsType.small(t).copyWith(height: 1.6),
                  ),
                  const SizedBox(height: QsSpace.md),
                  if (widget.onOpenLanyard != null)
                    QsPrimaryButton(
                      label: 'بطاقة ملفي',
                      icon: Icons.badge_rounded,
                      onPressed: widget.onOpenLanyard,
                    ),
                  if (widget.onOpenLanyard != null &&
                      widget.onOpenReferral != null)
                    const SizedBox(height: 10),
                  if (widget.onOpenReferral != null)
                    QsGhostButton(
                      label: 'ادعُ صاحبك',
                      icon: Icons.group_add_rounded,
                      onPressed: widget.onOpenReferral,
                    ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _NoteBox extends StatelessWidget {
  const _NoteBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      padding: const EdgeInsets.all(QsSpace.md),
      decoration: BoxDecoration(
        color: t.brass.withValues(alpha: t.isDark ? .16 : .12),
        borderRadius: BorderRadius.circular(QsRadius.tile),
        border: Border.all(color: t.brass.withValues(alpha: .45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 18, color: t.accent),
          const SizedBox(width: QsSpace.sm),
          Expanded(
              child: Text(text, style: QsType.small(t).copyWith(height: 1.6))),
        ],
      ),
    );
  }
}

class _ChoiceChip extends StatelessWidget {
  const _ChoiceChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: label,
      child: AnimatedContainer(
        duration: QsMotion.press,
        curve: QsMotion.easeEnter,
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? t.primaryFill : t.paperDeep,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(color: selected ? t.brass : t.lineStrong),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: QsType.micro(t).copyWith(
            color: selected ? t.onPrimary : t.inkSoft,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}

/// The five quiz-card frames, same ids and Arabic names as the web picker
/// (`PREMIUM_QUIZ_CARD_FRAMES`). Entitlement is the server's call.
const _quizCardFrames = <(String, String)>[
  ('quiz_frame_electric', 'الموجة الكهربائية'),
  ('quiz_frame_aurora', 'انسياب الشفق'),
  ('quiz_frame_cyber', 'الدائرة السيبرانية'),
  ('quiz_frame_crystal', 'منشور الكريستال'),
  ('quiz_frame_solar', 'نبض شمسي'),
];

class _QuizFrameChoice extends StatelessWidget {
  const _QuizFrameChoice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: 'إطار بطاقات $label',
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding:
            const EdgeInsets.symmetric(horizontal: QsSpace.sm, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? t.paperDeep : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
              color: selected ? t.brass : t.lineStrong,
              width: selected ? 1.6 : 1),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.web_asset_rounded,
                size: 20, color: selected ? t.accent : t.inkSoft),
            const SizedBox(width: QsSpace.sm),
            Flexible(
              child: Text(
                label,
                style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FrameChoice extends StatelessWidget {
  const _FrameChoice({
    required this.label,
    required this.photoUrl,
    required this.name,
    required this.frameAsset,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String photoUrl;
  final String name;
  final String? frameAsset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: 'إطار $label',
      child: Container(
        width: 96,
        padding: const EdgeInsets.symmetric(vertical: QsSpace.sm),
        decoration: BoxDecoration(
          color: selected ? t.paperDeep : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
              color: selected ? t.brass : t.lineStrong,
              width: selected ? 1.6 : 1),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Column(
          children: [
            QsAvatar(
              photoUrl: photoUrl,
              frameAsset: frameAsset,
              name: name,
              radius: 24,
            ),
            const SizedBox(height: 6),
            Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 2,
              style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }
}

class _BadgeChoice extends StatelessWidget {
  const _BadgeChoice({
    required this.label,
    required this.imageUrl,
    required this.selected,
    required this.onTap,
    this.none = false,
  });

  final String label;
  final String imageUrl;
  final bool selected;
  final bool none;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final url = imageUrl.startsWith('http')
        ? imageUrl
        : 'https://quiz-space.live$imageUrl';
    return QsPressable(
      borderRadius: QsRadius.tile,
      onTap: onTap,
      semanticLabel: 'علامة $label',
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding:
            const EdgeInsets.symmetric(horizontal: QsSpace.sm, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? t.paperDeep : t.paperRaised,
          borderRadius: BorderRadius.circular(QsRadius.tile),
          border: Border.all(
              color: selected ? t.brass : t.lineStrong,
              width: selected ? 1.6 : 1),
          boxShadow: selected ? t.hardShadow(dx: 2, dy: 2) : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (imageUrl.isEmpty)
              Icon(none ? Icons.block_rounded : Icons.verified_rounded,
                  size: 20, color: none ? t.inkSoft : t.accent)
            else
              Image.network(
                url,
                width: 24,
                height: 24,
                cacheWidth:
                    (24 * MediaQuery.devicePixelRatioOf(context)).ceil(),
                errorBuilder: (_, __, ___) =>
                    Icon(Icons.verified_rounded, size: 22, color: t.accent),
              ),
            const SizedBox(width: QsSpace.sm),
            Flexible(
              child: Text(
                label,
                style: QsType.micro(t).copyWith(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
