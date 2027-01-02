// «الدعم الفني» — the contact channels the site publishes, and the
// questions people actually ask, on the paper/ink/brass sheet (Phase 3,
// Slice I). The page is static on the web too, so there is nothing to
// fetch here.
//
// Each channel card is one primary action: a tap opens the same address
// the web's card links to (wa.me / mailto: / tel:) through url_launcher.
// The copy button beside the value is the quiet second door, and when no
// app can take the address the tap falls back to copying, so a channel is
// never a dead tap. Values (phone, email) are bidi-isolated so they keep
// their own order inside the Arabic page.
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_motion.dart';
import '../widgets/feedback_sheet.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

/// Which token paints a row's icon. Tones are roles, never literal
/// colours, so both themes re-ink the same sheet.
enum _Tone { success, accent, brick }

extension on _Tone {
  Color of(QsTokens t) => switch (this) {
        _Tone.success => t.success,
        _Tone.accent => t.accent,
        _Tone.brick => t.brick,
      };
}

class _SupportHighlight {
  const _SupportHighlight(
      {required this.title,
      required this.body,
      required this.icon,
      required this.tone});

  final String title;
  final String body;
  final IconData icon;
  final _Tone tone;
}

class _SupportChannel {
  const _SupportChannel({
    required this.title,
    required this.body,
    required this.value,
    required this.copyValue,
    required this.copyLabel,
    required this.uri,
    required this.icon,
    required this.tone,
    this.primary = false,
  });

  final String title;
  final String body;
  final String value;
  final String copyValue;
  final String copyLabel;

  /// The same address the web's card links to.
  final String uri;
  final IconData icon;
  final _Tone tone;

  /// The one channel the page pushes first (WhatsApp, the fast reply).
  final bool primary;
}

const _highlights = [
  _SupportHighlight(
    title: 'حماية وأمان تام',
    body: 'بياناتك الشخصية وتعليمك محمية وفق أعلى معايير الأمان.',
    icon: Icons.verified_user_rounded,
    tone: _Tone.success,
  ),
  _SupportHighlight(
    title: 'استجابة فائقة السرعة',
    body: 'فريق دعم متواجد لخدمتك وحل مشاكلك في أسرع وقت ممكن.',
    icon: Icons.bolt_rounded,
    tone: _Tone.accent,
  ),
  _SupportHighlight(
    title: 'خدمة VIP مميزة',
    body: 'نولي اهتماماً خاصاً بكل تفاصيل رحلتك الأكاديمية معنا.',
    icon: Icons.star_rounded,
    tone: _Tone.brick,
  ),
];

const _channels = [
  _SupportChannel(
    title: 'محادثة واتساب الفورية',
    body: 'تواصل معنا مباشرة عبر واتساب للرد السريع وحل أي استفسار فني أو أكاديمي.',
    value: '+20 101 899 5002',
    copyValue: 'https://wa.me/201018995002',
    copyLabel: 'تم نسخ رابط واتساب',
    uri: 'https://wa.me/201018995002',
    icon: Icons.chat_rounded,
    tone: _Tone.success,
    primary: true,
  ),
  _SupportChannel(
    title: 'البريد الإلكتروني الرسمي',
    body: 'راسلنا في أي وقت للاستفسارات الرسمية والشراكات الأكاديمية وسنرد خلال 24 ساعة.',
    value: 'youssefbadawy5002@gmail.com',
    copyValue: 'youssefbadawy5002@gmail.com',
    copyLabel: 'تم نسخ البريد الإلكتروني',
    uri: 'mailto:youssefbadawy5002@gmail.com',
    icon: Icons.alternate_email_rounded,
    tone: _Tone.accent,
  ),
  _SupportChannel(
    title: 'الدعم الهاتفي المباشر',
    body: 'فريق الدعم الفني جاهز لاستقبال مكالماتكم واستفساراتكم العاجلة طوال أيام الأسبوع.',
    value: '+20 101 899 5002',
    copyValue: '01018995002',
    copyLabel: 'تم نسخ رقم الهاتف',
    uri: 'tel:+201018995002',
    icon: Icons.call_rounded,
    tone: _Tone.brick,
  ),
];

class _Faq {
  const _Faq({required this.question, required this.answer});

  final String question;
  final String answer;
}

const _faqs = [
  _Faq(
    question: 'حسابي اتعمل على الموقع، أدخل بيه هنا إزاي؟',
    answer:
        'كلمة سر حساب الموقع مش بتشتغل في التطبيق. سجّل هنا بنفس البريد الإلكتروني، وأول ما تأكّد بريدك الحسابين بيتربطوا ويبقى نفس الحساب بنفس الاختبارات والنقاط.',
  ),
  _Faq(
    question: 'نسيت كلمة المرور، أعمل إيه؟',
    answer:
        'من شاشة تسجيل الدخول اضغط «نسيت كلمة المرور؟» واكتب بريدك، وهنبعتلك رابط تعيين كلمة مرور جديدة على نفس البريد.',
  ),
  _Faq(
    question: 'إزاي أغيّر مظهر التطبيق بين الفاتح والداكن؟',
    answer:
        'من «الإعدادات» ثم «المظهر» اختار فاتح أو داكن أو النظام، ولو اخترت النظام التطبيق هيمشي مع مظهر الهاتف. نفس الاختيار موجود في أسفل القائمة الجانبية.',
  ),
  _Faq(
    question: 'النجوم والعملات بتتكسب إزاي؟',
    answer:
        'العب ألعاب المستويات في «المكافآت والألعاب» وكل مستوى تخلّصه بيكسبك نجوم ونقاط، وتقدر تبدّل النجوم بعملات من «المتجر» وتشتري بيها إطارات ومزايا.',
  ),
  _Faq(
    question: 'التطبيق بيطلب تحديث ومش بيفتح، أعمل إيه؟',
    answer:
        'نزّل النسخة الجديدة من شاشة التحديث اللي ظهرتلك وثبّتها فوق النسخة الحالية. حسابك واختباراتك ونقاطك محفوظة على حسابك ومش هتضيع مع التحديث.',
  ),
];

/// The copyright year, read once when the page is first built rather
/// than hardcoded — the sheet still said 2026 in January 2027.
final int _copyrightYear = DateTime.now().year;

class SupportScreen extends StatelessWidget {
  const SupportScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);

    return QsPaper(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
        children: [
          rise(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: t.primaryFill,
                        borderRadius: BorderRadius.circular(QsRadius.tile),
                        border: Border.all(color: t.brass),
                        boxShadow: t.hardShadow(dx: 2, dy: 2),
                      ),
                      child: Icon(Icons.headset_mic_rounded,
                          color: t.onPrimary, size: 24),
                    ),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text('مركز الدعم الفني والخدمات',
                          style: QsType.hero(t).copyWith(fontSize: 24)),
                    ),
                  ],
                ),
                const SizedBox(height: QsSpace.sm),
                Text(
                  'نحن هنا لضمان حصولك على أفضل تجربة تعليمية متميزة في QuizSpace. تواصل مع فريقنا الاحترافي في أي وقت.',
                  style: QsType.body(t).copyWith(color: t.inkSoft),
                ),
              ],
            ),
          ),
          const SizedBox(height: QsSpace.md),
          rise(
            QsCard(
              padding: const EdgeInsets.all(QsSpace.md),
              onTap: () => showFeedbackSheet(
                context,
                pageUrl: 'app:/support',
                pageTitle: 'مركز الدعم الفني والخدمات',
              ),
              borderColor: t.brass,
              child: Row(
                children: [
                  QsIconTile(
                      icon: Icons.edit_note_rounded, tone: t.accent, size: 46),
                  const SizedBox(width: QsSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('قول لنا رأيك',
                            style: QsType.cardTitle(t)
                                .copyWith(fontSize: 15.5)),
                        const SizedBox(height: 2),
                        Text(
                            'مشكلة، اقتراح، أو ملاحظة — بتتحفظ معاها الشاشة اللي كنت فيها، وتوصل لفريقنا على طول.',
                            style: QsType.small(t)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_left_rounded, color: t.inkFaint),
                ],
              ),
            ),
          ),
          const SizedBox(height: QsSpace.lg),
          rise(
            QsCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  for (var i = 0; i < _highlights.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: t.line),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: QsSpace.md, vertical: QsSpace.sm + 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          QsIconTile(
                              icon: _highlights[i].icon,
                              tone: _highlights[i].tone.of(t),
                              size: 42),
                          const SizedBox(width: QsSpace.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_highlights[i].title,
                                    style: QsType.cardTitle(t)
                                        .copyWith(fontSize: 15.5)),
                                const SizedBox(height: 2),
                                Text(_highlights[i].body,
                                    style: QsType.small(t)),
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
          ),
          const SizedBox(height: QsSpace.xl),
          rise(const QsSectionHeader(
            title: 'قنوات التواصل',
            subtitle: 'اضغط على أي قناة عشان تفتحها على طول وتتواصل معانا فورًا.',
          )),
          const SizedBox(height: QsSpace.sm),
          for (var i = 0; i < _channels.length; i++) ...[
            if (i > 0) const SizedBox(height: QsSpace.sm),
            rise(_ChannelCard(channel: _channels[i])),
          ],
          const SizedBox(height: QsSpace.xl),
          rise(const QsSectionHeader(
            title: 'أسئلة شائعة',
            subtitle: 'إجابات سريعة قبل ما تحتاج تكلّمنا.',
          )),
          const SizedBox(height: QsSpace.sm),
          rise(const _FaqAccordion()),
          const SizedBox(height: QsSpace.xl),
          // The copyright is a Latin run inside an Arabic page: isolated,
          // on its own line, so the © and the year never reorder.
          Center(
            child: Column(
              children: [
                Text(
                  'صنع بكل حب لدعم رحلتك التعليمية في العالم العربي',
                  style: QsType.micro(t),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                QsBidiText('© $_copyrightYear Quiz Space', style: QsType.micro(t)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChannelCard extends StatefulWidget {
  const _ChannelCard({required this.channel});

  final _SupportChannel channel;

  @override
  State<_ChannelCard> createState() => _ChannelCardState();
}

class _ChannelCardState extends State<_ChannelCard> {
  _SupportChannel get channel => widget.channel;

  /// One open/copy at a time: a double tap used to launch the
  /// external app twice (or queue two copy snackbars).
  bool _busy = false;

  Future<void> _copy() async {
    if (_busy) return;
    _busy = true;
    final messenger = ScaffoldMessenger.maybeOf(context);
    var copied = true;
    try {
      await Clipboard.setData(ClipboardData(text: channel.copyValue));
    } catch (_) {
      copied = false;
    } finally {
      _busy = false;
    }
    // A refused clipboard used to throw into the void: the tap looked
    // dead and nothing was copied. Say which happened.
    messenger?.showSnackBar(
      SnackBar(
          content:
              Text(copied ? channel.copyLabel : 'النسخ ما تمش. جرّب تاني.'),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating),
    );
  }

  /// Opens the channel the way the web's card does, and falls back to
  /// copying when the device has nothing that can take the address.
  Future<void> _open() async {
    if (_busy) return;
    _busy = true;
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(channel.uri),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      opened = false;
    } finally {
      _busy = false;
    }
    if (!opened && mounted) await _copy();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    final tone = channel.tone.of(t);
    return QsCard(
      padding: const EdgeInsets.all(QsSpace.md),
      onTap: _open,
      // No semanticLabel: it would exclude the copy button inside from
      // the semantics tree. Merged, the card reads title + value + copy.
      borderColor: channel.primary ? t.brass : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              QsIconTile(icon: channel.icon, tone: tone, size: 46),
              const SizedBox(width: QsSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(channel.title,
                              style: QsType.cardTitle(t)
                                  .copyWith(fontSize: 15.5)),
                        ),
                        if (channel.primary) ...[
                          const SizedBox(width: QsSpace.xs),
                          const QsPill(label: 'الأسرع ردًا', filled: true),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(channel.body, style: QsType.small(t)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: QsSpace.sm),
          Divider(height: 1, color: t.line),
          const SizedBox(height: QsSpace.xs),
          Row(
            children: [
              Expanded(
                // Anchored to the start edge like the rest of the card;
                // the isolate keeps the Latin run's own order, and the
                // fitted box shrinks a long email instead of ellipsising
                // the address someone came to copy.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: AlignmentDirectional.centerStart,
                  child: QsBidiText(
                    channel.value,
                    maxLines: 1,
                    style: QsType.body(t).copyWith(
                        fontWeight: FontWeight.w800, color: t.ink),
                  ),
                ),
              ),
              const SizedBox(width: QsSpace.xs),
              IconButton(
                tooltip: 'نسخ',
                onPressed: _copy,
                constraints:
                    const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: Icon(Icons.copy_rounded, size: 18, color: t.accent),
              ),
              Icon(Icons.open_in_new_rounded, size: 18, color: t.inkFaint),
            ],
          ),
        ],
      ),
    );
  }
}

/// One question open at a time. The answer springs open on
/// [QsMotion.springSoft] — height and fade together, interruptible, so a
/// second tap mid-flight retargets instead of queueing. Reduced motion
/// shows the final state at once.
class _FaqAccordion extends StatefulWidget {
  const _FaqAccordion();

  @override
  State<_FaqAccordion> createState() => _FaqAccordionState();
}

class _FaqAccordionState extends State<_FaqAccordion> {
  int? _openIndex;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (var i = 0; i < _faqs.length; i++) ...[
            if (i > 0) Divider(height: 1, color: t.line),
            _FaqTile(
              faq: _faqs[i],
              open: _openIndex == i,
              onTap: () =>
                  setState(() => _openIndex = _openIndex == i ? null : i),
            ),
          ],
        ],
      ),
    );
  }
}

class _FaqTile extends StatefulWidget {
  const _FaqTile(
      {required this.faq, required this.open, required this.onTap});

  final _Faq faq;
  final bool open;
  final VoidCallback onTap;

  @override
  State<_FaqTile> createState() => _FaqTileState();
}

class _FaqTileState extends State<_FaqTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController.unbounded(vsync: this, value: widget.open ? 1 : 0);

  @override
  void didUpdateWidget(covariant _FaqTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.open == widget.open) return;
    if (qsReduceMotion(context)) {
      _controller.value = widget.open ? 1 : 0;
      return;
    }
    _controller.animateWith(SpringSimulation(
      QsMotion.springSoft,
      _controller.value,
      widget.open ? 1 : 0,
      _controller.velocity,
    ));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QsPressable(
          borderRadius: QsRadius.tile,
          onTap: widget.onTap,
          semanticLabel: widget.faq.question,
          child: Container(
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(
                horizontal: QsSpace.md, vertical: QsSpace.sm),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.faq.question,
                    style: QsType.cardTitle(t).copyWith(
                      fontSize: 14.5,
                      color: widget.open ? t.accent : t.ink,
                    ),
                  ),
                ),
                const SizedBox(width: QsSpace.xs),
                AnimatedRotation(
                  turns: widget.open ? 0.5 : 0,
                  duration: qsReduceMotion(context)
                      ? Duration.zero
                      : QsMotion.tabSwitch,
                  curve: QsMotion.easeTravel,
                  child: Icon(Icons.keyboard_arrow_down_rounded,
                      size: 22, color: t.accent),
                ),
              ],
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _controller,
          builder: (context, child) {
            final v = _controller.value.clamp(0.0, 1.0);
            if (v == 0) return const SizedBox.shrink();
            return ClipRect(
              child: Align(
                alignment: AlignmentDirectional.topStart,
                heightFactor: v,
                child: Opacity(opacity: v, child: child),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.md, 0, QsSpace.md, QsSpace.md),
            child: Text(widget.faq.answer, style: QsType.small(t)),
          ),
        ),
      ],
    );
  }
}
