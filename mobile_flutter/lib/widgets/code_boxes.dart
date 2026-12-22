import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/qs_tokens.dart';

/// Six digits in six boxes, the way a security code is typed everywhere else.
///
/// A single text field with a «000000» hint reads as a form; a code reads as a
/// code when each digit has its own box, the caret moves on by itself, a pasted
/// code lands whole, and the screen submits the moment the last digit is in.
/// Backspace on an empty box steps back, so a wrong digit costs one tap.
class QsCodeBoxes extends StatefulWidget {
  const QsCodeBoxes({
    super.key,
    this.length = 6,
    this.enabled = true,
    this.autofocus = true,
    this.onCompleted,
    this.onChanged,
  });

  final int length;
  final bool enabled;
  final bool autofocus;

  /// Fired once, with the whole code, when the last box is filled.
  final ValueChanged<String>? onCompleted;
  final ValueChanged<String>? onChanged;

  @override
  State<QsCodeBoxes> createState() => QsCodeBoxesState();
}

class QsCodeBoxesState extends State<QsCodeBoxes> {
  late final List<TextEditingController> _controllers = List.generate(
      widget.length, (_) => TextEditingController());
  late final List<FocusNode> _nodes =
      List.generate(widget.length, (_) => FocusNode());

  @override
  void initState() {
    super.initState();
    if (widget.autofocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _nodes.first.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    for (final node in _nodes) {
      node.dispose();
    }
    super.dispose();
  }

  String get code => _controllers.map((c) => c.text).join();

  void clear() {
    for (final controller in _controllers) {
      controller.clear();
    }
    _nodes.first.requestFocus();
  }

  void _fill(List<String> digits, {int from = 0}) {
    for (var i = 0; i < digits.length && from + i < widget.length; i++) {
      _controllers[from + i].text = digits[i];
    }
    final last = (from + digits.length).clamp(0, widget.length - 1);
    _nodes[last].requestFocus();
    _afterEdit();
  }

  void _afterEdit() {
    final value = code;
    widget.onChanged?.call(value);
    if (value.length == widget.length && !value.contains(RegExp(r'\D'))) {
      widget.onCompleted?.call(value);
    }
  }

  void _onChanged(int index, String raw) {
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) {
      // Cleared with backspace: the caret stays here, the code shrinks.
      _controllers[index].text = '';
      widget.onChanged?.call(code);
      return;
    }
    if (digits.length > 1) {
      // A pasted code: spread it from this box, or from the start when it is
      // the whole code, which is how a one-time code arrives from a message.
      _fill(digits.split(''), from: digits.length >= widget.length ? 0 : index);
      return;
    }
    _controllers[index].text = digits;
    _controllers[index].selection =
        TextSelection.collapsed(offset: digits.length);
    if (index < widget.length - 1) {
      _nodes[index + 1].requestFocus();
    }
    _afterEdit();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var i = 0; i < widget.length; i++)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: _box(i, t),
            ),
        ],
      ),
    );
  }

  Widget _box(int index, QsTokens t) {
    return SizedBox(
      width: 44,
      height: 56,
      child: TextField(
          key: ValueKey('code-box-$index'),
          controller: _controllers[index],
          focusNode: _nodes[index],
          enabled: widget.enabled,
          autofocus: widget.autofocus && index == 0,
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          keyboardType: TextInputType.number,
          textInputAction: index == widget.length - 1
              ? TextInputAction.done
              : TextInputAction.next,
          autofillHints: index == 0 ? const [AutofillHints.oneTimeCode] : null,
          style: QsType.cardTitle(t).copyWith(fontSize: 22, letterSpacing: 0),
          decoration: InputDecoration(
            counterText: '',
            contentPadding: EdgeInsets.zero,
            filled: true,
            fillColor: t.paperDeep,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(QsRadius.tile),
              borderSide: BorderSide(color: t.lineStrong),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(QsRadius.tile),
              borderSide: BorderSide(color: t.lineStrong),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(QsRadius.tile),
              borderSide: BorderSide(color: t.accent, width: 1.6),
            ),
          ),
          // Digits only, so a stray letter never sits in a box; a pasted code
          // arrives in one box and is spread by _onChanged.
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(widget.length),
          ],
          onChanged: (value) => _onChanged(index, value),
      ),
    );
  }
}
