import { stripInternalMarkers } from './pdfColumns';
import type { AllowedQuestionType } from './extraction/types';
import { parseAllowedQuestionTypes } from './extraction/prompts';
import { detectOutputLanguage, languageClosing, languageDirective, languageExamples, literalExamples } from './transcriptionLanguage';

/** Builds the one-pass composition prompt for a complete scanned-PDF transcript. */
export function buildTranscriptionQuizPrompt(
  transcription: string,
  customInstruction: string,
  allowed: AllowedQuestionType[] = parseAllowedQuestionTypes(customInstruction),
  literal = false,
): string {
  // Our own markers never reach a model: they exist so a reader can restart at a column boundary.
  transcription = stripInternalMarkers(transcription);
  // The rule is stated in the language the answer has to be written in, and the example is in that
  // language too: an Arabic-only prompt with an Arabic example is what taught the model to answer an
  // English sheet in Arabic.
  // A document that already IS a question paper must come back as those questions. The composition
  // prompt below asks the model to write a quiz about the content, which on an exam paper produces
  // invented stems and guessed answers. This prompt asks for a copy, in the same text protocol.
  if (literal) {
    // Extraction is a different job from composition, and it asks for a different answer shape. The
    // plain-text protocol was the composer's; an extractor writes JSON, because the whole reply is a
    // list of what the document already says and there is nothing for the model to narrate.
    const language = detectOutputLanguage(transcription);
    const typeLine = allowed.length >= 3
      ? 'استخدم النوع الذي يطابق شكل السؤال في المصدر: mcq أو tf أو essay.'
      : `الأنواع المسموحة فقط: ${allowed.join(', ')}. لا تكتب أي سؤال من نوع آخر.`;
    return `أنت مستخرج أسئلة، ولست مؤلف اختبار. هذا جزء من ورقة أسئلة موجودة بالفعل، ومهمتك أن تنقل ما فيها لا أن تصنع شيئًا. ${languageDirective(language)}

القواعد، وكلها إلزامية:
- لا تؤلف سؤالًا جديدًا، ولا تعيد صياغة سؤال موجود، ولا تلخص، ولا تدمج سؤالين، ولا تحذف سؤالًا.
- لا تضف معلومة أو رقمًا أو اسمًا غير موجود في النص.
- انسخ نص كل سؤال وخياراته كما وردت بالحرف، وبنفس ترتيبها في المصدر.
- النسخ الحرفي شرط لا يقبل التأويل: لا تصحح الإملاء، ولا ترتّب الكلمات، ولا تستبدل مرادفًا بمرادف، ولا تحذف كلمة زائدة، ولا تكمل كلمة ناقصة. إن كتب المصدر «افلاس الحصان» فاكتب «افلاس الحصان»، وإن كتب «الحفن العضلي» فاكتبها كما هي، ولو بدا لك أنها خطأ.
- ابدأ نص السؤال من أول كلمة في السؤال في المصدر وانتهِ عند علامة الاستفهام أو النقطتين كما هي، ثم انقل كل خيار بحروفه وأرقامه ووحداته كما هي. لا تعِد صياغة السؤال بأسلوب أوضح ولا تترجمه.
- سبب هذا الشرط: تُطابَق الخيارات مع موضع السؤال في النص، وأي إعادة صياغة تجعل الخيارات غير قابلة للإثبات فتُحذف. الحرفية أهم من الجمال.
- لا تنسخ أي مثال أو صيغة من هذه التعليمات؛ التعليمات ليست جزءًا من الملف.
- ضع الإجابة فقط إذا كان النص يعلّمها تعليمًا ظاهرًا: علامة ✓ أو ✔ بجانب الخيار، أو خط عريض/تظليل على الخيار، أو سطر إجابة مكتوب، أو مفتاح إجابات في نهاية الملف. إن لم يعلّم النص الإجابة، فاجعل correctIndex فارغًا (null) واترك correctAnswer فارغًا؛ لا تخمّن ولا تستنتج من معرفتك.
- ${typeLine} وخيارين فقط في tf، ولا خيارات في essay.
- كل سؤال يحمل حقل number: رقمه التسلسلي في هذا الرد بدءًا من 1، بالترتيب الذي ورد به في المصدر.
- إن لم يحتوِ هذا الجزء على أي سؤال، فأعد {"questions":[]} ولا تكتب شيئًا آخر.
- أعد JSON فقط، بلا أي شرح أو مقدمة أو نص قبل JSON أو بعده.

الشكل المطلوب بالضبط:
{"questions":[{"number":1,"text":"نص السؤال كما في المصدر","type":"mcq","options":["الخيار الأول","الخيار الثاني"],"correctIndex":0,"correctAnswer":"نص الإجابة الصحيحة"}]}

تعليمات إضافية: ${customInstruction.slice(0, 2000)}

التفريغ الكامل لهذا الجزء:
${transcription}`;
  }
  const language = detectOutputLanguage(transcription);
  const typeInstruction = allowed.length >= 3
    ? 'استخدم الأنواع الثلاثة كلها: mcq و tf و essay، واختر لكل حقيقة النوع الذي يناسبها.'
    : `الأنواع المسموحة فقط: ${allowed.join(', ')}. لا تكتب أي سؤال من نوع آخر، وحوّل كل سؤال إلى أحد هذه الأنواع.`;
  return `أنت تؤلف اختبارًا من هذا الجزء من التفريغ. ${languageDirective(language)} لا تلخص المصدر ولا تخترع معلومات. غطِّ كل حقيقة تعليمية مفيدة مختلفة في هذا الجزء، بما فيها فقراته المتأخرة. لا تتوقف عند مقدمة الجزء أو أول حقائقه؛ مرّ على النص من أوله إلى آخره. اكتب الأسئلة بصيغة نصية ثابتة، لا JSON. سطر يبدأ بـ * يفتح سؤالًا، وبعد النجمة اكتب نوع السؤال بين قوسين مربعين: [mcq] أو [tf] أو [essay]. كل سطر يبدأ بـ + هو خيار واحد، وضع = في نهاية سطر الخيار الصحيح فقط. في السؤال المقالي لا تكتب أي خيار، ولا تكتب سطر الإجابة النموذجية إلا إذا كان المصدر يطبع إجابة نموذجية لهذا السؤال بعينه. إن لم يطبع المصدر إجابة، فاحذف سطر الإجابة كله ولا تكتب بديلًا عنه ولا تلميحًا ولا وصفًا لما ينبغي أن تحتويه الإجابة. اترك سطرًا فارغًا بين كل سؤال والذي يليه. ثلاثة أمثلة حرفية:\n\n${languageExamples(language)}\n\nاجعل الخيارات بين 2 و6 في mcq، وخيارين فقط في tf، ولا خيارات في essay. وضع = واحدًا فقط في كل سؤال من mcq أو tf، ولا تكتب = في essay إلا في سطر الإجابة النموذجية. لا تكتب أي شرح ولا أي نص خارج هذه الصيغة. ولا تستخدم الشرطة الطويلة (—) في أي نص تكتبه، ولا تكتب تعليمات أو إرشادات بين قوسين مثل (Answer should describe …)؛ الإجابة النموذجية نص من المصدر لا تعليمات للطالب. يجب أن تطابق الإجابة الصحيحة الخيار المشار إليه. ${typeInstruction} ${languageClosing(language)} تعليمات إضافية: ${customInstruction.slice(0, 2000)}

طريقة التأليف الإلزامية: امسح هذا الجزء كاملًا بترتيبه، وغطِّ كل حقيقة تعليمية مفيدة فيه من أوله إلى آخره. أنشئ سجلًا داخليًا للأسئلة التي أضفتها بالفعل، ومع كل سؤال سجّل الحقيقة التي يختبرها بصيغة (الموضوع + العلاقة أو الحدث + القيمة/التاريخ/القيد عند وجوده). قبل إضافة سؤال جديد، قارن الحقيقة المقصودة دلاليًا مع حقائق كل الأسئلة السابقة في السجل. لا تقارن تشابه الكلمات فقط؛ اسأل هل الإجابة على السؤال الجديد هي الإجابة نفسها للحقيقة نفسها التي يختبرها سؤال سابق. إذا كانت نعم، ادمجهما في سؤال واحد بدل إضافة سؤال: أبقِ الصياغة الأوضح، وأبقِ الخيارات الأكثر دقة وتحديدًا، وأضف أي قيد مفيد من السؤال الآخر. لا تكرر حقيقة واحدة بصياغة مختلفة أو بسؤال مباشر وآخر حسابي إذا كان كلاهما يختبر النتيجة نفسها. مثال: «متى حُوّل مجرى النهر؟» و«في أي شهر تم تحويل مجرى النهر؟» تكرار إذا كان كلاهما يختبر تاريخ التحويل نفسه. أما السعة القصوى والتخزين الميت فحقيقتان مختلفتان، حتى لو وردتا معًا في الحساب نفسه.

قاعدة إلزامية للصياغة: كل سطر يبدأ بـ * يجب أن يكون سؤالًا، لا جملة خبرية. ابنِ نص السؤال من كلمات المصدر نفسه فقط. إذا كان المصدر يذكر حقيقة بصيغة خبرية، فحوّلها إلى سؤال عنها، مثل «حسب النص، أين يقع السد العالي؟» بدل «السد العالي يقع جنوب أسوان». لا تضف واقعة أو رقمًا أو اسمًا غير موجود في المصدر لتجعل الجملة سؤالًا. وأي صف لا يمكن تحويله إلى سؤال إلا بإضافة معلومة من خارج المصدر يُحذف ولا يُخرَج كجملة خبرية. الوصف العام للموضوع ليس سؤالًا ولا يُخرَج.

بعد تغطية هذا الجزء كاملًا، أخرج الأسئلة المحتفظ بها فقط وبترقيم متتابع يبدأ من 1. عدد الأسئلة هو عدد الحقائق المفيدة المختلفة التي بقيت بعد الدمج، وليس عددًا مستهدفًا مسبقًا. لا تملأ العدد بأسئلة جديدة لتعويض المكرر، ولا تعِد إنشاء سؤال محذوف بصياغة أخرى. لا تُسقط حقيقة أخرى مفيدة غير مكررة لمجرد أن عدد الأسئلة قلّ.

التفريغ الكامل:
${transcription}`;
}
