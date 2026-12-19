// Legal pages, ported faithfully from the web's src/pages/LegalPage.tsx
// (Arabic copy, all six pages: terms, privacy, cookies, acceptable-use,
// contact, portfolio — there is no separate refund page on the web; refunds
// live inside the terms' subscriptions section). The wording below is the
// site's, verbatim; only the presentation is native. If the site's text
// changes, this file changes with it — never edit the copy here alone.
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/qs_motion.dart';
import '../design/qs_tokens.dart';
import '../design/qs_widgets.dart';

class LegalSection {
  const LegalSection(this.title, this.body);

  final String title;
  final String body;
}

class LegalPageContent {
  const LegalPageContent({
    required this.key,
    required this.icon,
    required this.title,
    required this.intro,
    required this.sections,
  });

  /// The web route key (`#/legal/<key>`), so deep links land on the page.
  final String key;
  final IconData icon;
  final String title;
  final String intro;
  final List<LegalSection> sections;
}

/// The portfolio address the web page links to.
const legalPortfolioUrl = 'https://jo-badawy.lovable.app/';

const legalPages = <LegalPageContent>[
  LegalPageContent(
    key: 'terms',
    icon: Icons.description_outlined,
    title: 'شروط استخدام Quiz Space',
    intro:
        'Quiz Space منصة تعليمية تساعد المستخدمين على إنشاء الاختبارات، مراجعة المحتوى، مشاركة الاختبارات، ومتابعة التقدم. باستخدام المنصة، توافق على هذه الشروط وعلى استخدامها بطريقة قانونية وتعليمية مسؤولة.',
    sections: [
      LegalSection('طبيعة المنصة',
          'Quiz Space أداة تعليمية وتنظيمية وليست مؤسسة تعليمية معتمدة، ولا تمنح شهادة أو درجة رسمية من تلقاء نفسها. النتائج، الدرجات، والتفسيرات داخل المنصة مخصصة للمراجعة والتدريب ولا تحل محل المعلم أو المصدر الأكاديمي المعتمد.'),
      LegalSection('الحساب وحماية بيانات الدخول',
          'يجب تقديم بيانات صحيحة عند إنشاء الحساب. أنت مسؤول عن كلمة المرور وكل نشاط يتم من خلال حسابك، ويجب إبلاغنا إذا اشتبهت في دخول غير مصرح به. لا تنشئ حسابات متعددة للتحايل على حدود الاستخدام أو الاشتراكات.'),
      LegalSection('إنشاء الاختبارات والمحتوى المرفوع',
          'تحتفظ بملكية النصوص والملفات والصور التي ترفعها، وتمنح Quiz Space إذنًا تقنيًا محدودًا لمعالجتها وتخزينها وعرضها فقط لتشغيل ميزات الاستخراج وإنشاء الاختبارات والحفظ والمشاركة التي تختارها. يجب أن تملك حق استخدام كل محتوى ترفعه، وألا يحتوي على بيانات شخصية أو سرية لا تحتاجها المنصة.'),
      LegalSection('الاختبارات المنشورة والمحتوى العام',
          'إذا جعلت اختبارًا أو ملفًا أو منشورًا متاحًا للعامة، فأنت مسؤول عن دقته وملاءمته وحقوق نشره. لا تضع في اختبار عام إجابات أو بيانات طالب أو معلومات خاصة أو مواد محمية لا تملك إذن نشرها.'),
      LegalSection('الذكاء الاصطناعي والاستخراج',
          'قد تستخدم المنصة الذكاء الاصطناعي لاستخراج النص، تحليل الصفحات، إنشاء الأسئلة، اقتراح الإجابات أو شرحها. قد تحدث أخطاء أو إجابات ناقصة أو غير دقيقة؛ لذلك يجب مراجعة الناتج مقابل المصدر قبل نشر الاختبار أو استخدامه في الدراسة أو التقييم.'),
      LegalSection('النزاهة الأكاديمية',
          'لا تستخدم Quiz Space للغش أو انتحال عمل طالب آخر أو تسريب اختبارات سرية أو تقديم إجابات مولدة آليًا على أنها عمل شخصي عندما تمنع قواعد المؤسسة ذلك. مسؤولية الالتزام بسياسة المدرسة أو الجامعة أو المعلم تقع على المستخدم.'),
      LegalSection('الاشتراكات والمدفوعات',
          'إذا فعّلت اشتراكًا أو خدمة مدفوعة، تُطبق تفاصيل الخطة والسعر وطريقة الدفع المعروضة وقت الطلب. لا تمنح العضوية صلاحية تجاوز قواعد المحتوى أو الأمان. تُرسل طلبات الدعم أو الاسترداد عبر قنوات التواصل، وتخضع للسياسة المعروضة وللقانون الواجب التطبيق.'),
      LegalSection('التعليق والتعديل وتوافر الخدمة',
          'يجوز لنا تقييد أو تعليق الحساب أو إزالة محتوى يخالف هذه الشروط أو يعرّض المستخدمين أو الخدمة للخطر. قد تتغير الميزات أو تتوقف مؤقتًا للصيانة والأمان. نبذل جهدًا معقولًا لحماية المسودات والبيانات، لكن لا نضمن تشغيل الخدمة دون انقطاع أو فقدانًا مستحيلًا للبيانات.'),
      LegalSection('حدود المسؤولية',
          'تستخدم المنصة على مسؤوليتك. لا نضمن أن كل سؤال أو إجابة أو نتيجة تحليل آلي صحيحة أو مناسبة لكل مستوى دراسي. قبل اعتماد أي نتيجة في قرار تعليمي أو اختبار رسمي، راجعها مع المصدر أو المختص.'),
      LegalSection('التحديثات',
          'قد نحدّث هذه الشروط عند إضافة ميزات أو تغييرات جوهرية. استمرارك في استخدام المنصة بعد نشر التحديث يعني قبول النسخة المعدلة، مع بقاء الحقوق الإلزامية التي يمنحها القانون للمستخدم.'),
    ],
  ),
  LegalPageContent(
    key: 'privacy',
    icon: Icons.shield_outlined,
    title: 'سياسة الخصوصية',
    intro:
        'تشرح هذه السياسة ما قد تعالجه Quiz Space لتشغيل الحسابات والاختبارات والميزات التعليمية، وكيف يمكنك التحكم في بياناتك أو طلب حذفها.',
    sections: [
      LegalSection('بيانات الحساب',
          'قد نعالج الاسم والبريد وإعدادات اللغة والثيم ومعرّف الحساب وصورة الملف الشخصي وبيانات تسجيل الدخول اللازمة للمصادقة. نستخدمها لتشغيل الحساب، حفظ المحتوى، مزامنة التفضيلات، وتقديم الدعم.'),
      LegalSection('بيانات التعلم والاختبارات',
          'قد نعالج الاختبارات التي تنشئها، الإجابات، المحاولات، الدرجات، التقدم، النقاط، الشارات، التحديات، المفضلة، والتفاعلات التي تختار حفظها. نستخدمها لعرض النتائج، تشغيل التنافس، تحسين المراجعة، وحماية الحساب من إساءة الاستخدام.'),
      LegalSection('الملفات والصور',
          'عند رفع PDF أو مستند أو صورة، قد تتم معالجته لاستخراج النص أو إنشاء الأسئلة أو إرفاق صورة بسؤال، ثم يُخزن في التخزين المخصص عند حفظه. لا ترفع سجلات طبية أو أرقام هوية أو بيانات أطفال أو مستندات سرية إلا إذا كان لديك أساس واضح وموافقة لازمة لذلك.'),
      LegalSection('معالجة الذكاء الاصطناعي',
          'قد يُرسل النص أو الصور الضرورية من الملف إلى مزود الذكاء الاصطناعي المختار لتقديم الاستخراج أو التوليد أو الشرح. راجع طبيعة الملف قبل رفعه، ولا تستخدم المنصة لمعالجة بيانات حساسة لا تحتاجها الميزة.'),
      LegalSection('المحتوى العام والملفات المنشورة',
          'إذا نشرت اختبارًا أو تفاعلًا للعامة، قد يظهر عنوانه ومحتواه واسم المنشئ والنتائج العامة وفقًا لإعدادات المنصة. يمكنك تعديل المحتوى أو حذفه عندما تتيح الواجهة ذلك، مع احتمال بقاء نسخ فنية مؤقتة أو سجلات أمان لازمة.'),
      LegalSection('مزودو الخدمات',
          'قد نعتمد على Supabase للمصادقة وقاعدة البيانات والتخزين، وCloudflare لتشغيل الحافة والمهام، ومزودي الذكاء الاصطناعي والمعالجة والإشعارات والدفع عند تفعيل هذه الميزات. نعطي كل مزود الحد اللازم لتقديم خدمته ولا نضع مفاتيح الخدمات السرية في الواجهة.'),
      LegalSection('الدفع والبيانات المالية',
          'تُعالج بيانات الدفع عبر مزود الدفع أو القناة المعروضة، ولا ينبغي إرسال أرقام البطاقات أو كلمات المرور في رسائل الدعم أو حقول رفع الإيصالات. قد نحتفظ بحالة الطلب والمبلغ والطريقة والإيصال اللازمين لمراجعة الاشتراك والنزاعات.'),
      LegalSection('الأمان والاحتفاظ',
          'نستخدم ضوابط المصادقة والصلاحيات والتخزين المناسبة للمساعدة في حماية البيانات. نحتفظ بالمعلومات ما دامت لازمة لتشغيل الحساب، تقديم الخدمة، حل النزاعات، منع الاحتيال، أو الوفاء بالتزامات قانونية، ثم نحذف أو نجهّلها عندما يكون ذلك ممكنًا.'),
      LegalSection('الأطفال والقُصّر',
          'Quiz Space ليست موجهة لجمع بيانات الأطفال دون إشراف. إذا كان المستخدم قاصرًا، فيجب استخدام المنصة بموافقة وإشراف ولي الأمر أو المؤسسة التعليمية وبما يتوافق مع القانون المحلي. تواصل معنا إذا أرسلت بيانات قاصر دون قصد.'),
      LegalSection('حقوقك وطلباتك',
          'يمكنك طلب الوصول إلى بياناتك أو تصحيحها أو حذفها أو معرفة طريقة استخدامها عبر صفحة التواصل. قد نطلب التحقق من ملكية الحساب، وقد نحتفظ بحد أدنى من السجلات عندما يفرض القانون أو يتطلب الأمان ذلك.'),
    ],
  ),
  LegalPageContent(
    key: 'cookies',
    icon: Icons.cookie_outlined,
    title: 'سياسة ملفات الارتباط والتخزين المحلي',
    intro:
        'يستخدم Quiz Space تقنيات المتصفح الضرورية لتشغيل الجلسة وحفظ التفضيلات والمسودات وتحسين الأداء.',
    sections: [
      LegalSection('التقنيات الضرورية',
          'نستخدم بيانات الجلسة والتخزين المحلي لتذكر تسجيل الدخول، اللغة، الثيم، حالة التنبيهات، إعدادات الواجهة، وبعض المسودات المحلية. تعطيلها قد يمنع أجزاء من المنصة من العمل.'),
      LegalSection('مسودات الاختبارات',
          'قد تُحفظ بعض المسودات أو حالة الاستئناف على جهازك حتى تعود إليها. التخزين المحلي ليس نسخة احتياطية مضمونة؛ استخدم الحفظ على الحساب عندما تريد الاحتفاظ الدائم.'),
      LegalSection('الأداء والأخطاء',
          'قد تُرسل مؤشرات تقنية محدودة عن الأداء والأخطاء لمساعدتنا في اكتشاف الأعطال وتحسين سرعة المنصة. لا نستخدم هذه السياسة لبيع بياناتك الشخصية.'),
      LegalSection('التحكم والحذف',
          'يمكنك حذف بيانات الموقع من إعدادات المتصفح. قد يؤدي ذلك إلى تسجيل خروجك أو حذف تفضيلاتك ومسوداتك المحلية، لكنه لا يحذف تلقائيًا المحتوى المحفوظ على حسابك.'),
    ],
  ),
  LegalPageContent(
    key: 'acceptable-use',
    icon: Icons.gavel_rounded,
    title: 'سياسة الاستخدام المقبول',
    intro:
        'تحمي هذه السياسة المستخدمين والمحتوى التعليمي وتوضح السلوكيات التي لا تناسب Quiz Space.',
    sections: [
      LegalSection('احترام المستخدمين',
          'يُمنع التهديد أو التحرش أو الكراهية أو التمييز أو انتحال شخصية طالب أو معلم أو موظف.'),
      LegalSection('النزاهة الأكاديمية',
          'لا تستخدم المنصة للغش أو تسريب امتحان أو سرقة إجابات أو تقديم عمل شخص آخر أو مخرجات الذكاء الاصطناعي كعمل شخصي عند منع ذلك.'),
      LegalSection('حقوق النشر والخصوصية',
          'لا ترفع أو تنشر كتبًا أو ملازم أو صورًا أو اختبارات لا تملك حق استخدامها، ولا تضع بيانات طلاب أو أطفال أو مرضى أو أي معلومات خاصة داخل اختبار عام.'),
      LegalSection('سلامة الخدمة',
          'يُمنع اختراق الحسابات، اختبار الثغرات دون إذن، تعطيل الخدمة، نشر برمجيات خبيثة، استخراج البيانات بالجملة، أو تجاوز حدود الخطط أو أنظمة الدفع.'),
      LegalSection('المحتوى التعليمي المسؤول',
          'لا تنشر أسئلة أو شروحات تحرض على العنف أو الاحتيال أو إيذاء النفس أو نشاط غير قانوني. يجب مراجعة المحتوى المولد آليًا قبل مشاركته.'),
      LegalSection('الإبلاغ والتنفيذ',
          'أبلغنا عبر صفحة التواصل عن المحتوى الضار أو انتهاك الحقوق أو الخلل الأمني. قد نزيل المحتوى أو نحد الحساب أو نطلب معلومات إضافية للتحقق.'),
    ],
  ),
  LegalPageContent(
    key: 'contact',
    icon: Icons.mail_outline_rounded,
    title: 'مركز التواصل وطلبات البيانات',
    intro:
        'استخدم هذه الصفحة لمعرفة طريقة التواصل بشأن الدعم، الخصوصية، المحتوى، الاشتراكات، أو بلاغات الأمان.',
    sections: [
      LegalSection('الدعم التقني',
          'افتح صفحة الدعم من القائمة، واذكر الجهاز والمتصفح والخطوات التي سببت المشكلة. لا ترسل كلمة المرور أو مفاتيح API.'),
      LegalSection('الخصوصية وحذف الحساب',
          'اذكر البريد المرتبط بالحساب والطلب المطلوب بوضوح، مثل الوصول إلى البيانات أو تصحيحها أو حذف الحساب. قد نطلب إثبات ملكية الحساب.'),
      LegalSection('المحتوى والحقوق',
          'إذا وجدت اختبارًا أو صورة أو ملفًا ينتهك حقوقك، أرسل الرابط ووصف الحق الذي تملكه. لا ترفع نسخة إضافية من المادة المخالفة.'),
      LegalSection('الاشتراكات والإيصالات',
          'للاستفسار عن طلب دفع أو إيصال، استخدم رقم الطلب أو البريد والمبلغ والطريقة الظاهرة في الطلب. لا ترسل بيانات بطاقة كاملة.'),
      LegalSection('بلاغات الأمان',
          'أرسل وصفًا خاصًا للخلل وخطوات إعادة إنتاجه. لا تستغل الخلل أو تصل إلى بيانات مستخدمين آخرين.'),
    ],
  ),
  LegalPageContent(
    key: 'portfolio',
    icon: Icons.star_outline_rounded,
    title: 'بورتفوليو يوسف بدوي',
    intro:
        'Quiz Space مشروع تعليمي يجمع بين بناء أدوات الاختبارات والذكاء الاصطناعي وتجارب التعلم الرقمية.',
    sections: [
      LegalSection('عن يوسف',
          'د. يوسف بدوي مهتم بالطب البيطري، الذكاء الاصطناعي التطبيقي، تصميم المنتجات الرقمية، والسرد البصري.'),
      LegalSection('صلة البورتفوليو بالمشروع',
          'يعرض البورتفوليو الخلفية المهنية والأعمال التي تساعد على فهم توجه Quiz Space في الجمع بين التعليم والتقنية والتجربة البصرية.'),
      LegalSection('زيارة البورتفوليو',
          'يفتح الرابط الخارجي في صفحة مستقلة حتى تظل جلسة Quiz Space وبياناتك داخل المنصة.'),
    ],
  )
];

LegalPageContent? legalPageByKey(String key) {
  for (final page in legalPages) {
    if (page.key == key) return page;
  }
  return null;
}

/// «الشروط والسياسات» — the index of the six legal pages. Reached from
/// settings and the drawer footer; each row opens its page as a route.
class LegalScreen extends StatelessWidget {
  const LegalScreen({super.key, this.onOpenPage});

  /// Test/capture hook; without it rows push [LegalPageScreen] themselves.
  final ValueChanged<LegalPageContent>? onOpenPage;

  void _open(BuildContext context, LegalPageContent page) {
    final hook = onOpenPage;
    if (hook != null) {
      hook(page);
      return;
    }
    Navigator.of(context)
        .push(QsRoute(builder: (_) => LegalPageScreen(page: page)));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return QsPaper(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
            QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
        children: [
          if (Navigator.of(context).canPop()) ...[
            const _LegalBackButton(),
            const SizedBox(height: QsSpace.md),
          ],
          QsRise(
            child: Text('الشروط والسياسات',
                style: QsType.hero(t).copyWith(fontSize: 24)),
          ),
          const SizedBox(height: 6),
          QsRise(
            index: 1,
            child: Text(
              'نفس النصوص المنشورة على موقع Quiz Space، تقدر تقراها من هنا من غير ما تخرج من التطبيق.',
              style: QsType.small(t),
            ),
          ),
          const SizedBox(height: QsSpace.lg),
          for (var i = 0; i < legalPages.length; i++)
            QsRise(
              index: 2 + i.clamp(0, 5),
              child: Padding(
                padding: const EdgeInsets.only(bottom: QsSpace.sm),
                child: QsCard(
                  padding: const EdgeInsets.symmetric(
                      horizontal: QsSpace.md, vertical: QsSpace.md),
                  onTap: () => _open(context, legalPages[i]),
                  semanticLabel: legalPages[i].title,
                  child: Row(
                    children: [
                      QsIconTile(icon: legalPages[i].icon, tone: t.accent),
                      const SizedBox(width: QsSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(legalPages[i].title,
                                style: QsType.cardTitle(t)
                                    .copyWith(fontSize: 15.5)),
                            const SizedBox(height: 2),
                            Text(
                              legalPages[i].intro,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: QsType.micro(t).copyWith(height: 1.5),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: QsSpace.xs),
                      Icon(Icons.chevron_left_rounded, color: t.inkFaint),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One legal page: title, intro on a brass-edged card, then the sections as
/// an editorial long document — brass rule, heading, body, divider. No card
/// per section; the text is the material.
class LegalPageScreen extends StatelessWidget {
  const LegalPageScreen({super.key, required this.page});

  final LegalPageContent page;

  Future<void> _openPortfolio(BuildContext context) async {
    final opened = await launchUrl(Uri.parse(legalPortfolioUrl),
        mode: LaunchMode.externalApplication);
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر فتح الرابط دلوقتي. جرّب تاني.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Scaffold(
      backgroundColor: t.paper,
      body: SafeArea(
        child: QsPaper(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
                QsSpace.page, QsSpace.lg, QsSpace.page, QsSpace.xl),
            children: [
              if (Navigator.of(context).canPop()) ...[
                const _LegalBackButton(),
                const SizedBox(height: QsSpace.md),
              ],
              QsRise(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    QsIconTile(icon: page.icon, tone: t.accent, size: 52),
                    const SizedBox(width: QsSpace.sm),
                    Expanded(
                      child: Text(page.title,
                          style: QsType.hero(t).copyWith(fontSize: 23)),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: QsSpace.md),
              QsRise(
                index: 1,
                child: QsCard(
                  borderColor: t.brass,
                  child: Text(page.intro,
                      style: QsType.body(t).copyWith(height: 1.75)),
                ),
              ),
              const SizedBox(height: QsSpace.lg),
              for (var i = 0; i < page.sections.length; i++) ...[
                QsRise(
                  index: 2 + i.clamp(0, 5),
                  child: _LegalSectionView(section: page.sections[i]),
                ),
                if (i < page.sections.length - 1) ...[
                  const SizedBox(height: QsSpace.md),
                  Divider(height: 1, color: t.line),
                  const SizedBox(height: QsSpace.md),
                ],
              ],
              if (page.key == 'portfolio') ...[
                const SizedBox(height: QsSpace.lg),
                QsPrimaryButton(
                  label: 'فتح البورتفوليو الشخصي',
                  icon: Icons.open_in_new_rounded,
                  onPressed: () => _openPortfolio(context),
                ),
              ],
              const SizedBox(height: QsSpace.lg),
              Text(
                'النص ده هو نفسه المنشور على موقع Quiz Space.',
                textAlign: TextAlign.center,
                style: QsType.micro(t),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LegalSectionView extends StatelessWidget {
  const _LegalSectionView({required this.section});

  final LegalSection section;

  @override
  Widget build(BuildContext context) {
    final t = context.qs;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(width: 14, height: 2, color: t.brass),
            const SizedBox(width: 8),
            Expanded(
              child: Text(section.title,
                  style: QsType.cardTitle(t).copyWith(fontSize: 15.5)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(section.body, style: QsType.body(t).copyWith(height: 1.8)),
      ],
    );
  }
}

class _LegalBackButton extends StatelessWidget {
  const _LegalBackButton();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: const QsBackButton(),
    );
  }
}
