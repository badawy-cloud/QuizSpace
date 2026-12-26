import 'package:flutter/material.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';
import '../services/feedback_service.dart';
import 'account_widgets.dart';

/// The member's own words to the team, on the app's paper sheet.
///
/// Three kinds, one message, an email only if they want an answer. The send is
/// the web's own endpoint, so a row from the phone lands beside a row from the
/// site with no second inbox for anyone to forget.
///
/// Opened through [showFeedbackSheet]. The sheet never closes itself on a
/// failure: the member's words stay on screen with the reason under them.
Future<void> showFeedbackSheet(
  BuildContext context, {
  required String pageUrl,
  required String pageTitle,
}) async {
  await QsSheet.show<void>(
    context,
    builder: (_) => FeedbackSheet(pageUrl: pageUrl, pageTitle: pageTitle),
  );
}

class FeedbackSheet extends StatefulWidget {
  const FeedbackSheet({
    super.key,
    required this.pageUrl,
    required this.pageTitle,
    this.service = const FeedbackService(),
  });

  /// Where they were when they wrote it — the same two facts the web sends,
  /// so a report can be read without asking the member what screen they meant.
  final String pageUrl;
  final String pageTitle;

  final FeedbackService service;

  @override
  State<FeedbackSheet> createState() => _FeedbackSheetState();
}

class _FeedbackSheetState extends State<FeedbackSheet> {
  final _message = TextEditingController();
  final _email = TextEditingController();
  FeedbackKind _kind = FeedbackKind.problem;
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _message.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.submit(
        kind: _kind,
        message: _message.text,
        email: _email.text,
        pageUrl: widget.pageUrl,
        pageTitle: widget.pageTitle,
      );
      if (!mounted) return;
      setState(() {
        _busy = false;
        _sent = true;
      });
    } on FeedbackException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = error.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    var index = 0;
    QsRise rise(Widget child) => QsRise(index: index++, child: child);

    return QsSheetSurface(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.xs, QsSpace.page, QsSpace.lg),
        child: _sent ? _sentBody(context, rise) : _formBody(context, t, rise),
      ),
    );
  }

  Widget _formBody(
      BuildContext context, QsTokens t, QsRise Function(Widget) rise) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        rise(Row(
          children: [
            QsIconTile(icon: Icons.forum_outlined, tone: t.accent, size: 44),
            const SizedBox(width: QsSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('قول لنا', style: QsType.cardTitle(t).copyWith(fontSize: 18)),
                  const SizedBox(height: 2),
                  Text('كلمتك بتوصل لفريق QuizSpace نفسه، وبتتحفظ معاها الشاشة اللي كنت فيها.',
                      style: QsType.small(t)),
                ],
              ),
            ),
          ],
        )),
        const SizedBox(height: QsSpace.md),
        rise(QsFilterChips(
          labels: [for (final kind in FeedbackKind.values) kind.label],
          selected: _kind.label,
          onSelect: (label) => setState(() {
            _kind = FeedbackKind.values
                .firstWhere((kind) => kind.label == label);
          }),
        )),
        const SizedBox(height: QsSpace.xs),
        rise(Text(_kind.hint, style: QsType.micro(t).copyWith(color: t.inkSoft))),
        const SizedBox(height: QsSpace.md),
        rise(_field(
          t,
          label: 'رسالتك',
          controller: _message,
          hint: 'اكتب اللي حصل بالتفصيل، أو اللي نفسك فيه.',
          minLines: 5,
          maxLines: 8,
          maxLength: FeedbackService.maxMessage,
          autofocus: true,
        )),
        const SizedBox(height: QsSpace.md),
        rise(_field(
          t,
          label: 'إيميلك (اختياري)',
          controller: _email,
          hint: 'لو عايز نرد عليك، سيب إيميلك هنا.',
          keyboardType: TextInputType.emailAddress,
        )),
        if (_error != null) ...[
          const SizedBox(height: QsSpace.sm),
          rise(QsAccountBanner(
              text: _error!, color: t.brick, icon: Icons.error_outline_rounded)),
        ],
        const SizedBox(height: QsSpace.md),
        rise(QsPrimaryButton(
          key: const Key('qs-feedback-send'),
          label: 'ابعت',
          icon: Icons.send_rounded,
          busy: _busy,
          onPressed: _busy ? null : _send,
        )),
      ],
    );
  }

  Widget _sentBody(BuildContext context, QsRise Function(Widget) rise) {
    final t = context.qs;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: QsSpace.sm),
        rise(Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: t.paperRaised,
              shape: BoxShape.circle,
              border: Border.all(color: t.success),
              boxShadow: t.hardShadow(dx: 2, dy: 2),
            ),
            child: Icon(Icons.check_rounded, color: t.success, size: 36),
          ),
        )),
        const SizedBox(height: QsSpace.md),
        rise(Text('وصلتنا',
            textAlign: TextAlign.center,
            style: QsType.cardTitle(t).copyWith(fontSize: 20))),
        const SizedBox(height: QsSpace.xs),
        rise(Text(
          _email.text.trim().isEmpty
              ? 'شكرًا إنك قلت. فريقنا هيقراها، ولو محتاجين حاجة هنكتب لك هنا.'
              : 'شكرًا إنك قلت. لو محتاجين نرجع لك، هنبعت على الإيميل اللي كتبته.',
          textAlign: TextAlign.center,
          style: QsType.small(t).copyWith(color: t.inkSoft),
        )),
        const SizedBox(height: QsSpace.lg),
        rise(QsPrimaryButton(
          label: 'تمام',
          onPressed: () => Navigator.of(context).maybePop(),
        )),
      ],
    );
  }

  Widget _field(
    QsTokens t, {
    required String label,
    required TextEditingController controller,
    String? hint,
    int minLines = 1,
    int maxLines = 1,
    int? maxLength,
    TextInputType? keyboardType,
    bool autofocus = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label,
            style: QsType.small(t).copyWith(fontWeight: FontWeight.w800)),
        const SizedBox(height: QsSpace.xs),
        TextField(
          controller: controller,
          autofocus: autofocus,
          minLines: minLines,
          maxLines: maxLines,
          maxLength: maxLength,
          keyboardType: keyboardType,
          style: QsType.body(t),
          decoration: InputDecoration(
            hintText: hint,
            counterStyle: QsType.micro(t).copyWith(color: t.inkSoft),
            filled: true,
            fillColor: t.paper,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(QsRadius.card),
              borderSide: BorderSide(color: t.lineStrong),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(QsRadius.card),
              borderSide: BorderSide(color: t.lineStrong),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(QsRadius.card),
              borderSide: BorderSide(color: t.accent, width: 1.6),
            ),
          ),
        ),
      ],
    );
  }
}
