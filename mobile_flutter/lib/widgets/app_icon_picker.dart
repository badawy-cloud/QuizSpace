// «أيقونة التطبيق» — the launcher-icon picker in settings: an automatic
// switch (season + Ramadan + the two Eids + New Year) over a grid of the
// nine hand-drawn variants. Picking one by hand turns automatic mode
// off, so the choice sticks; «استعادة الافتراضية» is the same manual
// pick of the default variant, spelled out as its own door.
import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/app_icon_service.dart';

class AppIconPicker extends StatefulWidget {
  const AppIconPicker({super.key, this.service});

  /// Injectable so tests drive a fake channel instead of Android.
  final AppIconService? service;

  @override
  State<AppIconPicker> createState() => _AppIconPickerState();
}

class _AppIconPickerState extends State<AppIconPicker> {
  late final AppIconService _service = widget.service ?? AppIconService();
  AppIconVariant _current = AppIconVariant.defaultIcon;
  bool _auto = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final auto = await _service.autoEnabled();
    final current = await _service.currentVariant();
    if (!mounted) return;
    setState(() {
      _auto = auto;
      _current = current;
    });
  }

  Future<void> _pick(AppIconVariant variant) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await _service.selectManually(variant);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) {
        _current = variant;
        _auto = false;
      }
    });
    _report(ok, 'بقت أيقونة «${variant.label}» هي أيقونة التطبيق.');
  }

  Future<void> _setAuto(bool enabled) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await _service.setAuto(enabled);
    final current = await _service.currentVariant();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _auto = enabled;
      _current = current;
    });
    if (enabled) {
      _report(ok, 'الأيقونة هتتغير لوحدها مع الفصول والمناسبات.');
    }
  }

  void _report(bool ok, String success) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content:
          Text(ok ? success : 'تعذر تغيير الأيقونة على الجهاز ده. جرّب تاني.'),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QsPressable(
            borderRadius: QsRadius.tile,
            squashX: 1.005,
            squashY: 0.985,
            onTap: _busy ? null : () => _setAuto(!_auto),
            child: Container(
              constraints: const BoxConstraints(minHeight: 64),
              padding: const EdgeInsets.symmetric(vertical: QsSpace.xs),
              child: Row(
                children: [
                  QsIconTile(
                      icon: Icons.auto_awesome_rounded,
                      tone: _auto ? t.accent : t.inkFaint,
                      size: 38),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('تتغير لوحدها مع المناسبات',
                            style: QsType.cardTitle(t).copyWith(fontSize: 15)),
                        const SizedBox(height: 2),
                        Text(
                          'الفصول الأربعة ورمضان والعيدين ورأس السنة. '
                          'تواريخ رمضان والعيدين تقريبية وممكن تختلف يوم.',
                          style: QsType.micro(t),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: QsSpace.sm),
                  QsAnimatedSwitch(
                    value: _auto,
                    semanticLabel: 'تتغير لوحدها مع المناسبات',
                    onChanged: _busy ? null : _setAuto,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: QsSpace.sm),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: AppIconVariant.values.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: QsSpace.sm,
              crossAxisSpacing: QsSpace.sm,
              childAspectRatio: 0.82,
            ),
            itemBuilder: (context, index) {
              final variant = AppIconVariant.values[index];
              return _IconChoice(
                variant: variant,
                selected: variant == _current,
                onTap: _busy ? null : () => _pick(variant),
              );
            },
          ),
          const SizedBox(height: QsSpace.sm),
          Text(
            'الأيقونة الجديدة ممكن تاخد لحظات على ما تظهر على الشاشة '
            'الرئيسية، وبعض اللانشرات بتحتاج إعادة تشغيل.',
            style: QsType.micro(t),
          ),
          const SizedBox(height: QsSpace.sm),
          OutlinedButton.icon(
            onPressed:
                _busy || (_current == AppIconVariant.defaultIcon && !_auto)
                    ? null
                    : () => _pick(AppIconVariant.defaultIcon),
            icon: const Icon(Icons.restart_alt_rounded, size: 19),
            label: const Text('استعادة الأيقونة الافتراضية'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              foregroundColor: t.ink,
              side: BorderSide(color: t.lineStrong),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(QsRadius.tile)),
              textStyle: QsType.button(t),
            ),
          ),
        ],
      ),
    );
  }
}

/// One variant in the grid: its real preview, its name, and — when it is
/// the icon on the launcher now — a brass ring and a check.
class _IconChoice extends StatelessWidget {
  const _IconChoice({
    required this.variant,
    required this.selected,
    required this.onTap,
  });

  final AppIconVariant variant;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPressable(
      borderRadius: QsRadius.tile,
      squashX: 1.02,
      squashY: 0.97,
      semanticLabel: 'أيقونة ${variant.label}',
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
                duration: qsReduceMotion(context)
                    ? Duration.zero
                    : QsMotion.tabSwitch,
                curve: QsMotion.easeTravel,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: selected ? t.brass : t.lineStrong,
                    width: selected ? 2.4 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child:
                      Image.asset(variant.previewAsset, width: 62, height: 62),
                ),
              ),
              if (selected)
                PositionedDirectional(
                  top: -7,
                  end: -7,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: t.brass,
                      shape: BoxShape.circle,
                      border: Border.all(color: t.paperRaised, width: 1.6),
                    ),
                    child:
                        Icon(Icons.check_rounded, size: 13, color: t.onBrass),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            variant.label,
            style: QsType.micro(t).copyWith(
              fontSize: 12.5,
              color: selected ? t.ink : t.inkSoft,
              fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
