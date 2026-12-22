import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './questionPaperAnalyser';
import { COLUMN_BREAK } from '../pdfTextLines';

type Expected = { number: number; type?: string; answer?: string };
type Bank = { name: string; input: any; expected: Expected[] };

const banks: Bank[] = [
  {
    name: 'ar-text-answer-under-duplicate-stem',
    input: `1. ما اسم الجهاز الموضح في الشكل؟
أ) الترمومتر
ب) الميزان
ج) البارومتر
د) الساعة
الإجابة الصحيحة: (ج) البارومتر
2. ما اسم الجهاز الموضح في الشكل؟
أ) الترمومتر
ب) الميزان
ج) البارومتر
د) الساعة
الإجابة الصحيحة: (ب) الميزان
3. أي مما يلي من الثدييات؟
أ) القرش
ب) الخفاش
ج) الأخطبوط
د) البطريق
الإجابة الصحيحة: (ب) الخفاش`,
    expected: [{number:1,answer:'البارومتر'},{number:2,answer:'الميزان'},{number:3,answer:'الخفاش'}],
  },
  {
    name: 'ar-key-table-one-line-arabic-indic',
    input: `١. ما عاصمة مصر؟
أ) الإسكندرية ب) القاهرة ج) الجيزة د) الأقصر
٢. كم عدد أيام الأسبوع؟
أ) خمسة ب) ستة ج) سبعة د) ثمانية
٣. ما لون السماء الصافية؟
أ) أحمر ب) أزرق ج) أخضر د) أصفر
مفتاح الإجابات
١-ب ٢-ج ٣-ب`,
    expected: [{number:1,answer:'القاهرة'},{number:2,answer:'سبعة'},{number:3,answer:'أزرق'}],
  },
  {
    name: 'ar-no-key',
    input: `1. ما أكبر كوكب؟
أ) الأرض
ب) المريخ
ج) المشتري
د) الزهرة
2. ما رمز الماء؟
أ) CO2
ب) H2O
ج) O2
د) NaCl`,
    expected: [{number:1},{number:2}],
  },
  {
    name: 'en-answer-under-one-line-duplicate',
    input: `1. What instrument is shown?
A) Ruler B) Thermometer C) Scale D) Clock
Answer: B. It measures temperature.
2. What instrument is shown?
A) Ruler B) Thermometer C) Scale D) Clock
Answer: C. It measures mass.
3. Which gas do plants absorb?
A) Oxygen B) Nitrogen C) Carbon dioxide D) Hydrogen
Correct Answer: C`,
    expected: [{number:1,answer:'Thermometer'},{number:2,answer:'Scale'},{number:3,answer:'Carbon dioxide'}],
  },
  {
    name: 'en-key-table-five-options',
    input: `1. Which is a prime number?
A. 9
B. 15
C. 17
D. 21
E. 27
2. Which is the largest ocean?
A. Atlantic
B. Indian
C. Arctic
D. Southern
E. Pacific
Answer Key
1-C 2-E`,
    expected: [{number:1,answer:'17'},{number:2,answer:'Pacific'}],
  },
  {
    name: 'en-ticks-no-key',
    input: `1. Which organ pumps blood?
A) Liver
B) Heart ✓
C) Lung
D) Kidney
2. Which metal is liquid at room temperature?
A) Iron
B) Copper
C) Mercury ✓
D) Silver`,
    expected: [{number:1,answer:'Heart'},{number:2,answer:'Mercury'}],
  },
  {
    name: 'scan-ar-badge-cards',
    input: `صدر الإعلان العالمي لحقوق الإنسان في عام:
1
1945 ب)
1954 ج)
1966 د)
1948 (أ) ✓
الإجابة الصحيحة: (أ) 1948
عدد مواد الإعلان العالمي لحقوق الإنسان:
2
أ) 20 مادة
ب) 50 مادة
ج) 10 مواد
30 مادة (د ✓
الإجابة الصحيحة: (د) 30 مادة`,
    expected: [{number:1,answer:'1948'},{number:2,answer:'30 مادة'}],
  },
  {
    name: 'scan-ocr-reversed-markers',
    input: `١. ما الهرمون المسؤول عن التبويض؟
FSH )أ
LH )ب ✓
البرولاكتين )ج
الأوكسيتوسين )د
٢. ما مدة دورة الشبق في الأبقار؟
18 يوم )أ
21 يوم )ب ✓
24 يوم )ج
28 يوم )د`,
    expected: [{number:1,answer:'LH'},{number:2,answer:'21 يوم'}],
  },
  {
    name: 'tf-ar-en',
    input: `1. الشمس نجم في المجموعة الشمسية.
أ) صح
ب) خطأ
الإجابة الصحيحة: (أ) صح
2. Water boils at 50 degrees Celsius at sea level.
A) True
B) False
Answer: B
3. هل الأرض مسطحة؟
الإجابة الصحيحة: (ب) خطأ`,
    expected: [{number:1,type:'tf',answer:'صح'},{number:2,type:'tf',answer:'False'},{number:3,type:'tf',answer:'خطأ'}],
  },
  {
    name: 'essay-ar-en-model-answer',
    input: `1. اشرح دور الكلوروفيل في البناء الضوئي.
الإجابة النموذجية: يمتص الكلوروفيل ضوء الشمس ويحوّل طاقته إلى طاقة كيميائية.
2. Explain why the sky appears blue.
Answer: Air molecules scatter blue light more strongly than other colours.`,
    expected: [{number:1,type:'essay',answer:'يمتص الكلوروفيل ضوء الشمس ويحوّل طاقته إلى طاقة كيميائية.'},{number:2,type:'essay',answer:'Air molecules scatter blue light more strongly than other colours.'}],
  },
  {
    name: 'mixed-sections-restart-numbering',
    input: `القسم الأول: اختيار من متعدد
1. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة الصحيحة: (ب) باريس
2. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة الصحيحة: (ج) روما
القسم الثاني: صح وخطأ
1. الماء يغلي عند 100 درجة مئوية عند مستوى سطح البحر.
أ) صح
ب) خطأ
الإجابة الصحيحة: (أ) صح
2. القمر نجم مضيء بذاته.
أ) صح
ب) خطأ
الإجابة الصحيحة: (ب) خطأ`,
    expected: [{number:1,answer:'باريس'},{number:2,answer:'روما'},{number:1,type:'tf',answer:'صح'},{number:2,type:'tf',answer:'خطأ'}],
  },
  {
    name: 'answer-label-variants',
    input: `1. ما أكبر محيط؟
أ) الأطلسي
ب) الهندي
ج) الهادئ
د) المتجمد
الإجابة: ج
2. Which is a mammal?
A) Shark
B) Dolphin
C) Octopus
D) Penguin
Ans: B
3. ما رمز الذهب؟
أ) Ag
ب) Fe
ج) Au
د) Pb
الجواب الصحيح: ج`,
    expected: [{number:1,answer:'الهادئ'},{number:2,answer:'Dolphin'},{number:3,answer:'Au'}],
  },
  {
    name: 'numeric-and-bullet-options',
    input: `1. كم عدد أضلاع المثلث؟
1) ضلعان
2) ثلاثة أضلاع ✓
3) أربعة أضلاع
4) خمسة أضلاع
2. أي مما يلي فاكهة؟
- الخيار
- التفاح ✓
- الجزر
- البطاطس`,
    expected: [{number:1,answer:'ثلاثة أضلاع'},{number:2,answer:'التفاح'}],
  },
  {
    name: 'wrapped-stem-and-options',
    input: `1. إذا كان لدى مزارع قطيع من الأبقار ويريد تحسين
إنتاج الحليب، فما العامل الأهم؟
أ) توفير علف متوازن
وماء نظيف باستمرار
ب) تقليل عدد مرات الحلب
ج) إلغاء الرعاية البيطرية
د) حبس الأبقار طوال اليوم
الإجابة الصحيحة: (أ) توفير علف متوازن وماء نظيف باستمرار`,
    expected: [{number:1,answer:'توفير علف متوازن وماء نظيف باستمرار'}],
  },
  {
    name: 'bold-red-text-layer',
    input: [
      {text:'1. Which planet is closest to the Sun?',bold:false},
      {text:'A) Venus',bold:false},
      {text:'B) Mercury',bold:true},
      {text:'C) Mars',bold:false},
      {text:'D) Earth',bold:false},
      {text:'2. Which gas is needed for burning?',bold:false},
      {text:'A) Nitrogen',bold:false},
      {text:'B) Carbon dioxide',bold:false},
      {text:'C) Oxygen',bold:false,red:true},
      {text:'D) Helium',bold:false},
    ],
    expected: [{number:1,answer:'Mercury'},{number:2,answer:'Oxygen'}],
  },
  {
    name: 'unnumbered-shape',
    input: `What is the capital of Japan?
A) Seoul
B) Tokyo
C) Beijing
D) Bangkok
Answer: B
Which animal is a mammal?
A) Shark
B) Dolphin
C) Octopus
D) Penguin
Answer: B`,
    expected: [{number:1,answer:'Tokyo'},{number:2,answer:'Dolphin'}],
  },
];

banks.push(
  {
    name: 'key-heading-and-row-variants',
    input: `1. ما عاصمة اليابان؟
أ) سيول
ب) طوكيو
ج) بكين
د) بانكوك
2. Which planet is red?
A) Venus
B) Mars
C) Jupiter
D) Saturn
مفتاح الإجابة
ب-1 B-2`,
    expected: [{number:1,answer:'طوكيو'},{number:2,answer:'Mars'}],
  },
  {
    name: 'parenthesised-and-bare-options',
    input: `1. Which is a fruit?
(A) Potato
(B) Apple
(C) Carrot
(D) Onion
Answer: B
2. ما لون ورق الشجر غالبًا؟
أ أحمر ب أزرق ج أخضر د أصفر
الإجابة: ج`,
    expected: [{number:1,answer:'Apple'},{number:2,answer:'أخضر'}],
  },
  {
    name: 'roman-numbering',
    input: `I. Which organ pumps blood?
A) Liver
B) Heart
C) Lung
D) Kidney
Answer: B
II. Which gas do plants absorb?
A) Oxygen
B) Nitrogen
C) Carbon dioxide
D) Hydrogen
Answer: C
III. The Earth is flat.
A) True
B) False
Answer: B`,
    expected: [{number:1,answer:'Heart'},{number:2,answer:'Carbon dioxide'},{number:3,type:'tf',answer:'False'}],
  },
  {
    name: 'tick-versus-printed-label',
    input: `1. ما لون السماء في يوم صاف؟
أ) أحمر ✓
ب) أزرق
ج) أخضر
د) أصفر
الإجابة الصحيحة: (ب) أزرق
2. Which is a mammal?
A) Shark ✓
B) Dolphin
C) Octopus
D) Penguin
Answer: B. Dolphin`,
    expected: [{number:1,answer:'أزرق'},{number:2,answer:'Dolphin'}],
  },
  {
    name: 'label-letter-wording-disagree',
    input: `1. أي تركيب يمتص الضوء؟
أ) الكلوروفيل
ب) الجدار الخلوي
ج) النواة
د) السيتوبلازم
الإجابة الصحيحة: (ب) الكلوروفيل`,
    expected: [{number:1}],
  },
  {
    name: 'six-options-ar-en',
    input: `1. أي مما يلي من الفواكه؟
أ) الخيار
ب) الجزر
ج) البطاطس
د) البصل
ه) التفاح
و) الخس
الإجابة: ه
2. Which is the sixth letter?
A) A
B) B
C) C
D) D
E) E
F) F
Answer: F`,
    expected: [{number:1,answer:'التفاح'},{number:2,answer:'F'}],
  },
  {
    name: 'numeric-values-and-stem-numbers',
    input: `1. In a trial, 35 of 140 steers gained weight. What percentage is that?
A) 20%
B) 25% ✓
C) 30%
D) 40%
2. ما درجة الحرارة الطبيعية؟
أ) 36.5
ب) 37.5 ✓
ج) 38.5
د) 39.5`,
    expected: [{number:1,answer:'25%'},{number:2,answer:'37.5'}],
  },
  {
    name: 'page-markers-headers-footers',
    input: `امتحان الأحياء
1. ما وحدة بناء الكائن الحي؟
أ) العضو
ب) الخلية
ج) النسيج
د) الجهاز
الإجابة: ب
--- صفحة 2 ---
2. ما العضية المسؤولة عن إنتاج الطاقة؟
أ) النواة
ب) الريبوسوم
ج) الميتوكوندريا
د) الجولجي
الإجابة: ج
صفحة 2 من 2`,
    expected: [{number:1,answer:'الخلية'},{number:2,answer:'الميتوكوندريا'}],
  },
  {
    name: 'unnumbered-arabic-shape',
    input: `ما عاصمة اليابان؟
أ) سيول
ب) طوكيو
ج) بكين
د) بانكوك
الإجابة: ب
أي حيوان من الثدييات؟
أ) القرش
ب) الدلفين
ج) الأخطبوط
د) البطريق
الإجابة: ب`,
    expected: [{number:1,answer:'طوكيو'},{number:2,answer:'الدلفين'}],
  },
  {
    name: 'answer-wording-only',
    input: `1. ما أكبر كوكب؟
أ) الأرض
ب) المريخ
ج) المشتري
د) الزهرة
الإجابة الصحيحة: المشتري
2. Which organ pumps blood?
A) Liver
B) Heart
C) Lung
D) Kidney
Answer: Heart`,
    expected: [{number:1,answer:'المشتري'},{number:2,answer:'Heart'}],
  },
  {
    name: 'tf-inline-options',
    input: `1. الشمس نجم.
صح / خطأ
الإجابة: صح
2. The moon is a star.
True / False
Answer: False`,
    expected: [{number:1,type:'tf',answer:'صح'},{number:2,type:'tf',answer:'False'}],
  },
  {
    name: 'essay-numbered-subpoints',
    input: `1. اذكر وظيفتين للجذور واشرح كل وظيفة.
الإجابة النموذجية: امتصاص الماء والأملاح من التربة، وتثبيت النبات في مكانه.
2. Enumerate two functions of the liver.
Answer: The liver produces bile and stores glycogen.`,
    expected: [{number:1,type:'essay',answer:'امتصاص الماء والأملاح من التربة، وتثبيت النبات في مكانه.'},{number:2,type:'essay',answer:'The liver produces bile and stores glycogen.'}],
  },
);

banks.push(
  {
    name: 'two-column-stride',
    input: `1. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ب
3. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ج
${COLUMN_BREAK}
2. ما عاصمة بريطانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: أ
4. ما عاصمة إسبانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: د`,
    expected: [{number:1,answer:'باريس'},{number:3,answer:'روما'},{number:2,answer:'لندن'},{number:4,answer:'مدريد'}],
  },
  {
    name: 'ocr-noise-markers',
    input: `١- أي هرمون يسبب التبويض؟
ا) FSH
ب) LH √
ج) البرولاكتين
د) الأوكسيتوسين
٢- كم عدد أيام الأسبوع؟
أ) خمسة
ب) ستة
ج) سبعة √
د) ثمانية`,
    expected: [{number:1,answer:'LH'},{number:2,answer:'سبعة'}],
  },
  {
    name: 'duplicate-option-wording',
    input: `1. أي مما يلي صحيح عن الماء؟
أ) يغلي عند 100 درجة
ب) يغلي عند 100 درجة
ج) يتجمد عند 10 درجات
د) لا يتبخر
الإجابة الصحيحة: (ب) يغلي عند 100 درجة`,
    expected: [{number:1,answer:'يغلي عند 100 درجة'}],
  },
  {
    name: 'explanation-after-answer',
    input: `1. Which instrument records uterine contractions?
A) Kymograph
B) Barometer
C) Thermometer
D) Scale
Answer: A
The kymograph records contractions on a moving drum.
2. Which instrument measures pressure?
A) Kymograph
B) Barometer
C) Thermometer
D) Scale
Answer: B
A barometer measures atmospheric pressure.`,
    expected: [{number:1,answer:'Kymograph'},{number:2,answer:'Barometer'}],
  },
  {
    name: 'stem-with-sublist',
    input: `1. Which of the following are mammals?
1) Whale
2) Shark
A) 1 only
B) 2 only
C) Both
D) Neither
Answer: A
2. Which of the following are birds?
1) Penguin
2) Bat
A) 1 only
B) 2 only
C) Both
D) Neither
Answer: A`,
    expected: [{number:1,answer:'1 only'},{number:2,answer:'1 only'}],
  },
  {
    name: 'restarted-sections-ambiguous-key',
    input: `القسم الأول
1. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
2. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
القسم الثاني
1. ما عاصمة بريطانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
2. ما عاصمة إسبانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
مفتاح الإجابات
1 ب 2 ج`,
    expected: [{number:1},{number:2},{number:1},{number:2}],
  },
  {
    name: 'all-bold-options-no-answer',
    input: [
      {text:'1. Which organ pumps blood?'},
      {text:'A) Liver',bold:true},{text:'B) Heart',bold:true},{text:'C) Lung',bold:true},{text:'D) Kidney',bold:true},
      {text:'2. Which gas do plants absorb?'},
      {text:'A) Oxygen',bold:true},{text:'B) Nitrogen'},{text:'C) Carbon dioxide'},{text:'D) Hydrogen'},
    ] as any,
    expected: [{number:1},{number:2,answer:'Oxygen'}],
  },
);

describe('synthetic extractor corpus', () => {
  // Generated banks covering both scripts, text-layer and scanned-transcription shapes, answers
  // under each question, key tables, no key, repeated stems, one-line and multi-line options,
  // true/false and essay. A bank with no key is correct only when its rows stay unresolved.
  for (const bank of banks) {
    it(bank.name, () => {
      const analysis = analyseQuestionPaper(bank.input as any);
      const rows = analyserToPipelineQuestions(analysis) as any[];
      expect(rows, `${bank.name}: extracted`).toHaveLength(bank.expected.length);
      const wrong: string[] = [];
      bank.expected.forEach((expected, index) => {
        const row = rows[index];
        if (!row) { wrong.push(`missing ${expected.number}`); return; }
        if (row.number !== expected.number) wrong.push(`row ${index + 1} number ${row.number} != ${expected.number}`);
        if (expected.type && row.type !== expected.type) wrong.push(`${expected.number} type ${row.type} != ${expected.type}`);
        if ((row.correctAnswer || undefined) !== expected.answer) {
          wrong.push(`${expected.number} answer ${row.correctAnswer || '∅'} != ${expected.answer || '∅'}`);
        }
        if (row.type !== 'essay' && row.options.length < 2) wrong.push(`${expected.number} has ${row.options.length} options`);
      });
      expect(wrong, bank.name).toEqual([]);
    });
  }
});
