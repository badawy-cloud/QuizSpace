import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizspace_mobile/design/qs_fonts.dart';
import 'package:quizspace_mobile/design/qs_tokens.dart';

/// Prints the laid-out advance width of the two specimen strings under the
/// app's own styles and under each bundled file loaded alone, so the face a
/// string is drawn with can be identified from numbers instead of eyes.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('font advance probe', () async {
    final app = FontLoader(QsFont.family)
      ..addFont(rootBundle.load(QsFont.semiBoldAsset))
      ..addFont(rootBundle.load(QsFont.heavyAsset));
    await app.load();
    final semi = FontLoader('ProbeSemi')..addFont(rootBundle.load(QsFont.semiBoldAsset));
    await semi.load();
    final heavy = FontLoader('ProbeHeavy')..addFont(rootBundle.load(QsFont.heavyAsset));
    await heavy.load();

    const heading = 'صندوق الغموض اليومي';
    const line = 'صندوق واحد كل يوم، وسلسلة سبعة أيام';

    double width(String text, TextStyle style) {
      final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.rtl)..layout();
      return double.parse(tp.width.toStringAsFixed(2));
    }

    final out = <String>[];
    void row(String label, String text, TextStyle style) {
      out.add('$label\t${width(text, style)}');
    }

    const t = QsTokens.light;
    row('heading  app style  (QsType.title w900)', heading, QsType.title(t));
    row('heading  ProbeHeavy alone              ', heading, const TextStyle(fontFamily: 'ProbeHeavy', fontSize: 21));
    row('heading  ProbeSemi alone               ', heading, const TextStyle(fontFamily: 'ProbeSemi', fontSize: 21));
    row('heading  app family @ w400             ', heading, const TextStyle(fontFamily: QsFont.family, fontSize: 21, fontWeight: FontWeight.w400));
    row('line     app style  (QsType.body w600) ', line, QsType.body(t));
    row('line     ProbeSemi alone               ', line, const TextStyle(fontFamily: 'ProbeSemi', fontSize: 14));
    row('line     ProbeHeavy alone              ', line, const TextStyle(fontFamily: 'ProbeHeavy', fontSize: 14));
    row('line     app family @ w800             ', line, const TextStyle(fontFamily: QsFont.family, fontSize: 14, fontWeight: FontWeight.w800));
    row('line     app family @ w400             ', line, const TextStyle(fontFamily: QsFont.family, fontSize: 14, fontWeight: FontWeight.w400));

    stdout.writeln('---PROBE---');
    for (final l in out) {
      stdout.writeln(l);
    }
    stdout.writeln('---END---');
  });
}
