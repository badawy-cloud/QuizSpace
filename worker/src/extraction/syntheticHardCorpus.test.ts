import { describe, expect, it } from 'vitest';
import { analyseQuestionPaper, analyserToPipelineQuestions } from './questionPaperAnalyser';

// Harder generated banks (round 2-3 training): 120/200-question papers, mixed Arabic/English,
// sparse and duplicated numbering, partial/wording/numeric/pipe-table keys, tables in stems,
// markdown emphasis marks, matching/ordering/select-all (correct only when left unresolved),
// heavy OCR noise with tatweel, circled numbers, ordinal-word options, essay sub-questions.
const cases: Array<{ name: string; input: any; expected: Array<{ n: number; a?: string; t?: string }> }> = [];
function report(name: string, input: any, expected: Array<{ n: number; a?: string; t?: string }>) {
  cases.push({ name, input, expected });
}


// 1. Large 120 EN, key table at end in rows of 10
{
  const qs: string[] = []; const exp: any[] = []; const key: string[] = [];
  const letters=['A','B','C','D'];
  for(let i=1;i<=120;i++){ const c=i%4;
    qs.push(`${i}. Question number ${i} about topic ${i}?\nA) Alpha ${i}\nB) Bravo ${i}\nC) Charlie ${i}\nD) Delta ${i}`);
    exp.push({n:i,a:['Alpha','Bravo','Charlie','Delta'][c]+' '+i});
    key.push(`${i}-${letters[c]}`);
  }
  const keyLines=[]; for(let i=0;i<key.length;i+=10) keyLines.push(key.slice(i,i+10).join(' '));
  report('large-120-key', qs.join('\n')+'\nAnswer Key\n'+keyLines.join('\n'), exp);
}
// 2. Mixed AR/EN alternating, answers under
report('mixed-ar-en', `1. ما عاصمة مصر؟
A) Cairo
B) Riyadh
C) Dubai
D) Doha
Answer: A
2. Which organ pumps blood in the جسم؟
أ) الكبد
ب) القلب
ج) الرئة
د) الكلية
الإجابة: ب
3. ما رمز عنصر iron؟
أ) Fe
ب) Au
ج) Ag
د) Pb
الإجابة الصحيحة: (أ) Fe
4. كم عدد أيام السنة الكبيسة؟ How many days?
A) 364
B) 365
C) 366
D) 367
Answer: C. 366`, [{n:1,a:'Cairo'},{n:2,a:'القلب'},{n:3,a:'Fe'},{n:4,a:'366'}]);

// 3. Non-contiguous numbering with key
report('sparse-numbering', `5. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
9. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
14. ما عاصمة بريطانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
22. ما عاصمة إسبانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
مفتاح الإجابات
5-ب 9-ج 14-أ 22-د`, [{n:5,a:'باريس'},{n:9,a:'روما'},{n:14,a:'لندن'},{n:22,a:'مدريد'}]);

// 4. Partial key: only half covered
report('partial-key', `1. Q one?
A) a1
B) b1
C) c1
D) d1
2. Q two?
A) a2
B) b2
C) c2
D) d2
3. Q three?
A) a3
B) b3
C) c3
D) d3
4. Q four?
A) a4
B) b4
C) c4
D) d4
Answer Key
1-B 3-D`, [{n:1,a:'b1'},{n:2},{n:3,a:'d3'},{n:4}]);

// 5. Table in stem
report('table-stem', `1. الجدول التالي يوضح درجات الحرارة:
اليوم | الحرارة
السبت | 30
الأحد | 35
الاثنين | 28
ما أعلى درجة حرارة؟
أ) 28
ب) 30
ج) 35
د) 40
الإجابة: ج
2. Based on the table below:
Animal | Legs
Spider | 8
Ant | 6
How many legs does a spider have?
A) 6
B) 8
C) 10
D) 4
Answer: B`, [{n:1,a:'35'},{n:2,a:'8'}]);

// 6. Underline / highlight marks as text (markdown-ish from docx exports)
report('underline-markdown', `1. Which organ pumps blood?
A) Liver
B) __Heart__
C) Lung
D) Kidney
2. ما أكبر كوكب؟
أ) الأرض
ب) المريخ
ج) **المشتري**
د) الزهرة
3. Which gas do plants absorb?
A) Oxygen
B) Nitrogen
C) ==Carbon dioxide==
D) Hydrogen`, [{n:1,a:'Heart'},{n:2,a:'المشتري'},{n:3,a:'Carbon dioxide'}]);

// 7. Multi-answer (select all)
report('multi-answer', `1. Which of the following are mammals? (Select all that apply)
A) Whale ✓
B) Shark
C) Bat ✓
D) Octopus
2. أي مما يلي من الفواكه؟ (اختر كل ما ينطبق)
أ) التفاح ✓
ب) الخيار
ج) الموز ✓
د) الجزر`, [{n:1},{n:2}]);

// 8. Matching
report('matching', `1. صل كل حيوان بصوته:
أ) الأسد - الزئير
ب) الكلب - النباح
ج) القط - المواء
الإجابة: أ-الزئير، ب-النباح، ج-المواء
2. Match the country to its capital:
A) France - Paris
B) Italy - Rome
C) Spain - Madrid
Answer: A-Paris, B-Rome, C-Madrid`, [{n:1},{n:2}]);

// 9. Ordering
report('ordering', `1. رتب الكواكب من الأقرب إلى الشمس:
أ) الأرض
ب) عطارد
ج) المريخ
د) الزهرة
الإجابة: ب، د، أ، ج
2. Arrange in ascending order: 5, 2, 9, 1
A) 1, 2, 5, 9
B) 9, 5, 2, 1
C) 2, 1, 5, 9
D) 1, 5, 2, 9
Answer: A`, [{n:1},{n:2,a:'1, 2, 5, 9'}]);

// 10. Noisy OCR: broken letters, tatweel, diacritics, confusions
report('ocr-noise-heavy', `١ـ ما الهرمـون المسؤول عن التبويض؟
ا) FSH
ب) LH ✓
ج) البرولاكتين
د) الأوكسيتوسين
٢ـ كم مدة الحمل في الأبقار؟
أ) ٢٤٠ يوم
ب) ٢٨٠ يوم ✓
ج) ٣٠٠ يوم
د) ٣٣٠ يوم
٣. ما وحـدة قيـاس القـوة؟
أ) الجول
ب) النيوتن ✓
ج) الواط
د) الباسكال`, [{n:1,a:'LH'},{n:2,a:'280 يوم'},{n:3,a:'النيوتن'}]);

// 11. Answer key as vertical table with pipes
report('key-pipe-table', `1. Q one here?
A) a1
B) b1
C) c1
D) d1
2. Q two here?
A) a2
B) b2
C) c2
D) d2
3. Q three here?
A) a3
B) b3
C) c3
D) d3
Answer Key
| Q | Answer |
| 1 | B |
| 2 | C |
| 3 | A |`, [{n:1,a:'b1'},{n:2,a:'c2'},{n:3,a:'a3'}]);

// 12. Key with full wording
report('key-full-wording', `1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
2. ما عاصمة السعودية؟
أ) جدة
ب) مكة
ج) الرياض
د) الدمام
مفتاح الإجابات
1- القاهرة
2- الرياض`, [{n:1,a:'القاهرة'},{n:2,a:'الرياض'}]);

// 13. Negative stem + all of above
report('negative-all-above', `1. أي مما يلي ليس من الثدييات؟
أ) الخفاش
ب) الحوت
ج) القرش
د) الدلفين
الإجابة: ج
2. Which of the following is a mammal?
A) Shark
B) Dolphin
C) Octopus
D) All of the above
Answer: B`, [{n:1,a:'القرش'},{n:2,a:'Dolphin'}]);

// 14. Options with formulas / fractions / units
report('formulas', `1. What is 1/2 + 1/4?
A) 1/6
B) 2/6
C) 3/4 ✓
D) 1
2. سرعة الضوء تقريبًا؟
أ) 300 ألف كم/ث ✓
ب) 150 ألف كم/ث
ج) 30 ألف كم/ث
د) 3 آلاف كم/ث`, [{n:1,a:'3/4'},{n:2,a:'300 ألف كم/ث'}]);

// 15. Stem split across page marker mid-question
report('page-break-mid-question', `1. إذا كان لدى مزارع 50 بقرة ويريد
--- صفحة 2 ---
حساب احتياجاتها من العلف، فما الكمية؟
أ) 10 كجم
ب) 25 كجم
ج) 50 كجم
د) 100 كجم
الإجابة: ب
2. سؤال ثانٍ كامل هنا؟
أ) أول
ب) ثانٍ
ج) ثالث
د) رابع
الإجابة: أ`, [{n:1,a:'25 كجم'},{n:2,a:'أول'}]);

// 16. Answer before options (some exports)
report('answer-before-options', `1. ما عاصمة مصر؟
الإجابة الصحيحة: ب
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
2. What is the capital of France?
Answer: B
A) London
B) Paris
C) Rome
D) Madrid`, [{n:1,a:'القاهرة'},{n:2,a:'Paris'}]);

// 17. Circled numbers / bracketed numbers
report('circled-numbering', `① ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة ✓
ج) الجيزة
د) الأقصر
② ما عاصمة فرنسا؟
أ) لندن
ب) باريس ✓
ج) روما
د) مدريد
③ ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما ✓
د) مدريد`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'},{n:3,a:'روما'}]);

// 18. Q1. / س1: prefixes, and [1]
report('prefix-variants', `Q1. Which organ pumps blood?
A) Liver
B) Heart
C) Lung
D) Kidney
Answer: B
س2: ما أكبر كوكب؟
أ) الأرض
ب) المريخ
ج) المشتري
د) الزهرة
الإجابة: ج
[3] Which gas do plants absorb?
A) Oxygen
B) Nitrogen
C) Carbon dioxide
D) Hydrogen
Answer: C`, [{n:1,a:'Heart'},{n:2,a:'المشتري'},{n:3,a:'Carbon dioxide'}]);

// 19. Bold stem + bold correct, red wrong design (line objects)
report('bold-stem-bold-answer', [
 {text:'1. Which organ pumps blood?',bold:true},
 {text:'A) Liver',bold:false},{text:'B) Heart',bold:true},{text:'C) Lung',bold:false},{text:'D) Kidney',bold:false},
 {text:'2. Which gas do plants absorb?',bold:true},
 {text:'A) Oxygen',bold:false},{text:'B) Nitrogen',bold:false},{text:'C) Carbon dioxide',bold:true},{text:'D) Hydrogen',bold:false},
] as any, [{n:1,a:'Heart'},{n:2,a:'Carbon dioxide'}]);

// 20. Two questions on one line separated
report('options-semicolon', `1. Which is a fruit? A) Potato; B) Apple; C) Carrot; D) Onion
Answer: B
2. ما لون السماء؟ أ) أحمر؛ ب) أزرق؛ ج) أخضر؛ د) أصفر
الإجابة: ب`, [{n:1,a:'Apple'},{n:2,a:'أزرق'}]);

// 21. Fill in blank with options
report('fill-blank', `1. عاصمة مصر هي ______.
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
الإجابة: ب
2. The capital of France is ______.
A) London
B) Paris
C) Rome
D) Madrid
Answer: B`, [{n:1,a:'القاهرة'},{n:2,a:'Paris'}]);

// 22. Case-based: passage then 3 questions
report('passage-case', `اقرأ الفقرة التالية ثم أجب:
زار أحمد حديقة الحيوان ورأى أسدًا وفيلًا وزرافة. كان الفيل أكبر الحيوانات التي رآها.
1. ما أكبر حيوان رآه أحمد؟
أ) الأسد
ب) الفيل
ج) الزرافة
د) النمر
الإجابة: ب
2. أين ذهب أحمد؟
أ) المدرسة
ب) حديقة الحيوان
ج) السوق
د) البحر
الإجابة: ب`, [{n:1,a:'الفيل'},{n:2,a:'حديقة الحيوان'}]);

// 23. Answer key letters lowercase / arabic letters in key for EN options
report('key-lowercase', `1. Q one here?
A) a1
B) b1
C) c1
D) d1
2. Q two here?
A) a2
B) b2
C) c2
D) d2
3. Q three here?
A) a3
B) b3
C) c3
D) d3
4. Q four here?
A) a4
B) b4
C) c4
D) d4
Answer Key
1-b 2-c 3-a 4-d`, [{n:1,a:'b1'},{n:2,a:'c2'},{n:3,a:'a3'},{n:4,a:'d4'}]);

// 24. Duplicate numbering same section (typo in paper: two Q2)
report('duplicate-number-typo', `1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
الإجابة: ب
2. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ب
2. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ج
3. ما عاصمة إسبانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: د`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'},{n:2,a:'روما'},{n:3,a:'مدريد'}]);




report('key-vertical-space', `1. Q one here?
A) a1
B) b1
C) c1
D) d1
2. Q two here?
A) a2
B) b2
C) c2
D) d2
3. Q three here?
A) a3
B) b3
C) c3
D) d3
Answer Key
1 B
2 C
3 A`, [{n:1,a:'b1'},{n:2,a:'c2'},{n:3,a:'a3'}]);

report('key-rtl-letter-first', `1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
2. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
3. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
مفتاح الإجابات
ب 1 ب 2 ج 3`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'},{n:3,a:'روما'}]);

report('tf-inline-tick', `1. الشمس نجم.
صح ✓ / خطأ
2. القمر نجم.
صح / خطأ ✓
3. The sun is a star.
True ✓ / False`, [{n:1,t:'tf',a:'صح'},{n:2,t:'tf',a:'خطأ'},{n:3,t:'tf',a:'True'}]);

report('grid-2x2-options', `1. ما عاصمة مصر؟
أ) الإسكندرية ب) القاهرة ✓
ج) الجيزة د) الأقصر
2. Which is a mammal?
A) Shark B) Dolphin ✓
C) Octopus D) Penguin`, [{n:1,a:'القاهرة'},{n:2,a:'Dolphin'}]);

report('negative-number-options', `1. What is 3 - 8?
A) -5 ✓
B) 5
C) -11
D) 11
2. ما ناتج 2 - 7؟
أ) -5 ✓
ب) 5
ج) -9
د) 9`, [{n:1,a:'-5'},{n:2,a:'-5'}]);

report('answer-is-no-colon', `1. Which organ pumps blood?
A) Liver
B) Heart
C) Lung
D) Kidney
The correct answer is B.
2. ما أكبر كوكب؟
أ) الأرض
ب) المريخ
ج) المشتري
د) الزهرة
الإجابة الصحيحة هي ج.`, [{n:1,a:'Heart'},{n:2,a:'المشتري'}]);

report('answer-dash-label', `1. Which organ pumps blood?
A) Liver
B) Heart
C) Lung
D) Kidney
Answer - B
2. ما أكبر كوكب؟
أ) الأرض
ب) المريخ
ج) المشتري
د) الزهرة
الإجابة - ج`, [{n:1,a:'Heart'},{n:2,a:'المشتري'}]);

report('leading-zeros-spaced-dot', `01. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
الإجابة: ب
02 . ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ب
03. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ج`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'},{n:3,a:'روما'}]);

report('numeric-key-for-letter-options', `1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
2. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
3. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
4. ما عاصمة إسبانيا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
مفتاح الإجابات
1-2 2-2 3-3 4-4`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'},{n:3,a:'روما'},{n:4,a:'مدريد'}]);

report('mixed-types-one-paper', `1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
الإجابة: ب
2. الشمس نجم.
أ) صح
ب) خطأ
الإجابة: أ
3. اشرح دور الكلوروفيل في البناء الضوئي.
الإجابة النموذجية: يمتص ضوء الشمس ويحوّله لطاقة كيميائية.
4. Which organ pumps blood?
A) Liver
B) Heart
C) Lung
D) Kidney
Answer: B`, [{n:1,a:'القاهرة'},{n:2,t:'tf',a:'صح'},{n:3,t:'essay',a:'يمتص ضوء الشمس ويحوّله لطاقة كيميائية.'},{n:4,a:'Heart'}]);

report('repeated-header-footer', `جامعة كفر الشيخ - كلية الطب البيطري
امتحان الفسيولوجي - صفحة 1
1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
الإجابة: ب
جامعة كفر الشيخ - كلية الطب البيطري
امتحان الفسيولوجي - صفحة 2
2. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الإجابة: ب`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'}]);

report('essay-subquestions', `1. ناقش ما يلي:
أ) أسباب نقص الكالسيوم في الأبقار.
ب) طرق الوقاية منه.
الإجابة النموذجية: يحدث نقص الكالسيوم بعد الولادة بسبب سحب الكالسيوم في اللبن، والوقاية بالتغذية المتوازنة.
2. اذكر وظيفتين للكبد.
الإجابة النموذجية: إنتاج العصارة الصفراوية وتخزين الجليكوجين.`,
[{n:1,t:'essay',a:'يحدث نقص الكالسيوم بعد الولادة بسبب سحب الكالسيوم في اللبن، والوقاية بالتغذية المتوازنة.'},
 {n:2,t:'essay',a:'إنتاج العصارة الصفراوية وتخزين الجليكوجين.'}]);

report('figure-placeholder', `1. ما اسم الجهاز الموضح في الشكل؟ [صورة]
أ) الترمومتر
ب) الميزان
ج) البارومتر
د) الساعة
الإجابة: ج
2. Which apparatus is shown? [Figure 2]
A) Ruler
B) Thermometer
C) Scale
D) Clock
Answer: B`, [{n:1,a:'البارومتر'},{n:2,a:'Thermometer'}]);

report('percent-arabic-sign', `1. كم نسبة الماء في جسم الإنسان تقريبًا؟
أ) ٤٠٪
ب) ٦٠٪ ✓
ج) ٨٠٪
د) ٩٠٪
2. What percentage of air is oxygen?
A) 11%
B) 21% ✓
C) 31%
D) 41%`, [{n:1,a:'60٪'},{n:2,a:'21%'}]);

// 200 questions, sections restart, answers under each
{
  const parts: string[]=[]; const exp:any[]=[];
  for(let sec=0;sec<4;sec++){
    parts.push(`القسم ${['الأول','الثاني','الثالث','الرابع'][sec]}: اختيار من متعدد`);
    for(let i=1;i<=50;i++){ const c=(i+sec)%4; const letters=['أ','ب','ج','د'];
      parts.push(`${i}. سؤال القسم ${sec+1} رقم ${i} عن موضوع ما؟\nأ) خيار أول ${sec}-${i}\nب) خيار ثانٍ ${sec}-${i}\nج) خيار ثالث ${sec}-${i}\nد) خيار رابع ${sec}-${i}\nالإجابة: ${letters[c]}`);
      exp.push({n:i,a:['خيار أول','خيار ثانٍ','خيار ثالث','خيار رابع'][c]+` ${sec}-${i}`});
    }
  }
  report('large-200-sections', parts.join('\n'), exp);
}

// duplicate figure stems x10 with key
{
  const parts:string[]=[]; const exp:any[]=[]; const key:string[]=[];
  const answers=['Kymograph','Sphygmomanometer','Thermometer','Barometer','Scale','Ruler','Clock','Microscope','Stethoscope','Centrifuge'];
  for(let i=1;i<=10;i++){
    parts.push(`${i}. What is the name of the apparatus shown in the figure?\nA) ${answers[i-1]}\nB) Other one ${i}\nC) Other two ${i}\nD) Other three ${i}`);
    exp.push({n:i,a:answers[i-1]}); key.push(`${i}-A`);
  }
  report('duplicate-stems-x10-key', parts.join('\n')+'\nAnswer Key\n'+key.join(' '), exp);
}

report('options-arabic-words', `1. ما عاصمة مصر؟
أولاً) الإسكندرية
ثانياً) القاهرة ✓
ثالثاً) الجيزة
رابعاً) الأقصر
2. ما عاصمة فرنسا؟
أولاً) لندن
ثانياً) باريس ✓
ثالثاً) روما
رابعاً) مدريد`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'}]);

report('key-heading-solution', `1. ما عاصمة مصر؟
أ) الإسكندرية
ب) القاهرة
ج) الجيزة
د) الأقصر
2. ما عاصمة فرنسا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
3. ما عاصمة إيطاليا؟
أ) لندن
ب) باريس
ج) روما
د) مدريد
الحل:
1-ب 2-ب 3-ج`, [{n:1,a:'القاهرة'},{n:2,a:'باريس'},{n:3,a:'روما'}]);



describe('synthetic hard extractor corpus', () => {
  for (const bank of cases) {
    it(bank.name, () => {
      const rows: any[] = analyserToPipelineQuestions(analyseQuestionPaper(bank.input)) as any[];
      expect(rows, `${bank.name}: extracted`).toHaveLength(bank.expected.length);
      const wrong: string[] = [];
      bank.expected.forEach((e, i) => {
        const r = rows[i];
        if (!r) { wrong.push(`missing ${e.n}`); return; }
        if (r.number !== e.n) wrong.push(`row ${i + 1} number ${r.number} != ${e.n}`);
        if (e.t && r.type !== e.t) wrong.push(`${e.n} type ${r.type} != ${e.t}`);
        if ((r.correctAnswer || undefined) !== e.a) wrong.push(`${e.n} answer ${r.correctAnswer || '∅'} != ${e.a || '∅'}`);
      });
      expect(wrong, bank.name).toEqual([]);
    });
  }
});
