// The lanyard/profile share card and the avatar/cover preset galleries.
//
// The web profile carries a 3D lanyard card; the phone renders the same
// identity as a stamped paper badge on a strap, locally, and saves it as
// a PNG in the app documents with the profile link one tap away (no
// share package exists in the app, so save + copy is the honest pair,
// as with the result card). There is no QR package either, so the card
// prints the profile URL instead of faking a code.
//
// The galleries render the web's preset catalogs from the site origin:
// avatar presets (webp + the SVG set, via flutter_svg) and cover
// presets. Picking one hands the absolute URL to the caller, which
// saves it through update_profile; the Edge allowlist carries the same
// paths.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:path_provider/path_provider.dart';

import '../data/photo_cache.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../models/parity_depth3b_models.dart';
import '../models/profile_models.dart';

/// The public profile link the card prints and copies.
String qsProfileUrl(ProfileModel profile) {
  final handle = profile.customId.trim();
  final id = handle.isEmpty ? profile.id : handle;
  return '$qsSiteOrigin/#/profile/${Uri.encodeComponent(id)}';
}

/// The badge itself, pure for captures: strap, clip, stamped card with
/// photo, name, @handle, level/division and the profile URL.
class LanyardCardView extends StatelessWidget {
  const LanyardCardView({
    super.key,
    required this.profile,
    this.photoProvider,
  });

  final ProfileModel profile;
  final ImageProvider? photoProvider;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final level = LevelRoadmap.levelForXp(profile.xp);
    final handle = profile.customId.trim();
    return SizedBox(
      width: 300,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The strap: two brass-edged ribbons meeting at the clip.
          SizedBox(
            height: 64,
            child: Stack(
              alignment: Alignment.topCenter,
              children: [
                Positioned(
                  top: 0,
                  left: 108,
                  child: Transform.rotate(
                    angle: 0.42,
                    child: Container(
                      width: 16,
                      height: 84,
                      decoration: BoxDecoration(
                        color: t.ink,
                        border: Border.all(color: t.brass, width: 1.4),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  right: 108,
                  child: Transform.rotate(
                    angle: -0.42,
                    child: Container(
                      width: 16,
                      height: 84,
                      decoration: BoxDecoration(
                        color: t.ink,
                        border: Border.all(color: t.brass, width: 1.4),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 0,
                  child: Container(
                    width: 34,
                    height: 20,
                    decoration: BoxDecoration(
                      color: t.paperRaised,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: t.brass, width: 1.6),
                    ),
                    child: Center(
                      child: Container(
                        width: 16,
                        height: 5,
                        decoration: BoxDecoration(
                          color: t.brass,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            width: 300,
            padding: const EdgeInsets.all(QsSpace.lg),
            decoration: BoxDecoration(
              color: t.paperRaised,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: t.brass, width: 1.8),
              boxShadow: t.hardShadow(dx: 4, dy: 4),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const QsLogo(size: 40),
                const SizedBox(height: QsSpace.md),
                QsAvatar(
                  photoUrl: qsAbsoluteAssetUrl(profile.photoUrl),
                  photoProvider: photoProvider,
                  name: profile.name,
                  radius: 52,
                ),
                const SizedBox(height: QsSpace.md),
                Text(
                  profile.name.isEmpty ? 'عضو QuizSpace' : profile.name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: QsType.title(t),
                ),
                if (handle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  QsBidiText('@$handle',
                      textAlign: TextAlign.center,
                      style: QsType.body(t).copyWith(color: t.accent)),
                ],
                const SizedBox(height: QsSpace.md),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    QsPill(
                      label:
                          'مستوى $level · ${LevelRoadmap.divisionTitle(level)}',
                      icon: Icons.map_rounded,
                    ),
                    if (profile.isPremium)
                      const QsPill(
                          label: 'بريميوم',
                          icon: Icons.workspace_premium_rounded),
                    if (profile.isFounder)
                      const QsPill(label: 'عضو مؤسس', icon: Icons.star_rounded),
                  ],
                ),
                const SizedBox(height: QsSpace.md),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      horizontal: QsSpace.md, vertical: 10),
                  decoration: BoxDecoration(
                    color: t.paperDeep,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: t.lineStrong),
                  ),
                  child: QsBidiText(
                    qsProfileUrl(profile),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: QsType.small(t),
                  ),
                ),
                const SizedBox(height: QsSpace.sm),
                Text('تعلّم. نافس. تصدّر المدار.',
                    textAlign: TextAlign.center, style: QsType.micro(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the lanyard sheet: the card, save-as-PNG, copy link, copy text.
Future<void> showLanyardSheet(
  BuildContext context, {
  required ProfileModel profile,
}) {
  return QsSheet.show<void>(
    context,
    builder: (_) => _LanyardSheet(profile: profile),
  );
}

class _LanyardSheet extends StatefulWidget {
  const _LanyardSheet({required this.profile});

  final ProfileModel profile;

  @override
  State<_LanyardSheet> createState() => _LanyardSheetState();
}

class _LanyardSheetState extends State<_LanyardSheet> {
  final GlobalKey _cardKey = GlobalKey();
  bool _saving = false;
  String? _note;

  Future<void> _saveImage() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _note = null;
    });
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) throw StateError('no boundary');
      final image = await boundary.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('no png');
      final directory = await getApplicationDocumentsDirectory();
      final file = File(
          '${directory.path}/quizspace-profile-card-${DateTime.now().millisecondsSinceEpoch}.png');
      await file.writeAsBytes(data.buffer.asUint8List(), flush: true);
      if (!mounted) return;
      setState(() => _note =
          'اتحفظت بطاقة ملفك كصورة في ملفات التطبيق. انسخ الرابط كمان والصقه معاها في أي مكان تشاركه فيه.');
    } catch (_) {
      if (mounted) {
        setState(() =>
            _note = 'تعذر حفظ الصورة على الجهاز. انسخ رابط ملفك وشاركه بيه.');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _copy(String text, String note) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _note = note);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final profile = widget.profile;
    final url = qsProfileUrl(profile);
    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(
            QsSpace.page, 0, QsSpace.page, QsSpace.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('بطاقة ملفك', style: QsType.title(t)),
            const SizedBox(height: 4),
            Text('احفظها صورة أو انسخ رابط ملفك وشاركه.',
                style: QsType.small(t)),
            const SizedBox(height: QsSpace.md),
            Center(
              child: RepaintBoundary(
                key: _cardKey,
                child: Container(
                  color: t.paper,
                  padding: const EdgeInsets.all(QsSpace.md),
                  child: LanyardCardView(profile: profile),
                ),
              ),
            ),
            if (_note != null) ...[
              const SizedBox(height: QsSpace.md),
              Text(_note!, style: QsType.small(t)),
            ],
            const SizedBox(height: QsSpace.md),
            QsPrimaryButton(
              label: 'حفظ البطاقة كصورة',
              icon: Icons.save_alt_rounded,
              busy: _saving,
              onPressed: _saving ? null : _saveImage,
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: QsGhostButton(
                    label: 'نسخ الرابط',
                    icon: Icons.link_rounded,
                    onPressed: () => _copy(url, 'اتنسخ رابط ملفك.'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: QsGhostButton(
                    label: 'نسخ نص المشاركة',
                    icon: Icons.share_rounded,
                    onPressed: () => _copy(
                      'ده ملفي على QuizSpace: ${profile.name}${profile.customId.trim().isEmpty ? '' : ' (@${profile.customId.trim()})'} — تعالى نافسني: $url',
                      'اتنسخ نص المشاركة.',
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One preset tile's art: SVG presets through flutter_svg, raster
/// presets through the photo cache, initials/icon fallback offline.
class PresetArt extends StatelessWidget {
  const PresetArt({
    super.key,
    required this.url,
    required this.isSvg,
    this.fit = BoxFit.cover,
    this.provider,
  });

  final String url;
  final bool isSvg;
  final BoxFit fit;

  /// Local art for captures/tests, instead of the network fetch.
  final ImageProvider? provider;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    if (provider != null) {
      return Image(image: provider!, fit: fit);
    }
    if (isSvg) {
      return SvgPicture.network(
        url,
        fit: fit,
        placeholderBuilder: (_) => _PresetFallback(color: t.paperDeep),
      );
    }
    // Grid tiles are a quarter/half screen wide; the preset art was
    // decoded at full size for every tile in both galleries.
    return LayoutBuilder(
      builder: (context, constraints) {
        final tileWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        return Image(
          image: ResizeImage(
            CachedPhoto(url),
            width: (tileWidth * MediaQuery.devicePixelRatioOf(context))
                .ceil()
                .clamp(1, 1 << 30),
          ),
          fit: fit,
          errorBuilder: (_, __, ___) =>
              _PresetFallback(color: t.paperDeep),
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : _PresetFallback(color: t.paperDeep),
        );
      },
    );
  }
}

class _PresetFallback extends StatelessWidget {
  const _PresetFallback({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Container(
      color: color,
      child: Center(
        child: Icon(Icons.image_outlined, color: t.inkFaint, size: 22),
      ),
    );
  }
}

/// The avatar preset gallery: the web catalog, girls/boys as the web
/// groups them, selected ring on the current photo.
class AvatarPresetGallery extends StatelessWidget {
  const AvatarPresetGallery({
    super.key,
    required this.selectedUrl,
    required this.onPick,
    this.presets = qsAvatarPresets,
    this.artProvider,
  });

  final String selectedUrl;
  final ValueChanged<AvatarPreset> onPick;
  final List<AvatarPreset> presets;
  final ImageProvider? Function(String url)? artProvider;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final selected = qsAbsoluteAssetUrl(selectedUrl);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (title, group) in [
          ('شخصيات بنات', presets.where((preset) => preset.isGirl).toList()),
          ('شخصيات أولاد', presets.where((preset) => !preset.isGirl).toList()),
        ]) ...[
          Text(title, style: QsType.section(t)),
          const SizedBox(height: QsSpace.sm),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.82,
            ),
            itemCount: group.length,
            itemBuilder: (context, index) {
              final preset = group[index];
              final isSelected = selected == preset.url;
              return Semantics(
                button: true,
                selected: isSelected,
                label: preset.labelAr,
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => onPick(preset),
                  child: Container(
                    decoration: BoxDecoration(
                      color: t.paperDeep,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isSelected ? t.brass : t.lineStrong,
                        width: isSelected ? 2.4 : 1,
                      ),
                    ),
                    child: Column(
                      children: [
                        Expanded(
                          child: ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(15)),
                            child: PresetArt(
                                url: preset.url,
                                isSvg: preset.isSvg,
                                provider: artProvider?.call(preset.url)),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 5),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              preset.labelAr,
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              style: QsType.micro(t),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: QsSpace.md),
        ],
      ],
    );
  }
}

/// The cover preset gallery: the site's public/covers set.
class CoverPresetGallery extends StatelessWidget {
  const CoverPresetGallery({
    super.key,
    required this.selectedUrl,
    required this.onPick,
    this.presets = qsCoverPresets,
    this.artProvider,
  });

  final String selectedUrl;
  final ValueChanged<CoverPreset> onPick;
  final List<CoverPreset> presets;
  final ImageProvider? Function(String url)? artProvider;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final selected = qsAbsoluteAssetUrl(selectedUrl);
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 2.1,
      ),
      itemCount: presets.length,
      itemBuilder: (context, index) {
        final preset = presets[index];
        final isSelected = selected == preset.url;
        return Semantics(
          button: true,
          selected: isSelected,
          label: preset.labelAr,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onPick(preset),
            child: Container(
              decoration: BoxDecoration(
                color: t.paperDeep,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: isSelected ? t.brass : t.lineStrong,
                  width: isSelected ? 2.4 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(15),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    PresetArt(
                        url: preset.url,
                        isSvg: false,
                        provider: artProvider?.call(preset.url)),
                    PositionedDirectional(
                      start: 8,
                      bottom: 8,
                      child: QsPill(label: preset.labelAr),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
