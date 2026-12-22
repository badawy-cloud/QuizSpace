import type { AllowedQuestionType, ExtractionJobRow } from './types';

export function detectSourceLanguage(text: string): 'ar' | 'en' | 'unknown' {
  const sample = String(text || '').slice(0, 120_000);
  const arabic = (sample.match(/[\u0600-\u06ff]/g) || []).length;
  const latin = (sample.match(/[A-Za-z]/g) || []).length;
  if (arabic >= 8 && arabic >= latin * 0.2) return 'ar';
  if (latin >= 8 && latin >= arabic * 0.2) return 'en';
  return 'unknown';
}

export function sourceLanguageInstruction(text = ''): string {
  const language = detectSourceLanguage(text);
  if (language === 'ar') return 'اكتب العنوان والوصف وجميع الأسئلة والخيارات والإجابات والشروح بالعربية، بنفس لغة المصدر. لا تترجم المحتوى إلى الإنجليزية.';
  if (language === 'en') return 'Write the title, description, questions, options, answers, and explanations in English, matching the source language. Do not translate the content into Arabic.';
  return 'Detect the dominant language of the source and write the entire quiz in that same language. Do not translate it into another language.';
}

/**
 * A question bank must not be treated like ordinary lecture notes. The
 * uploaded source can contain hundreds of numbered MCQs followed by a
 * separately numbered essay section, so the automatic Generate path needs to
 * preserve the source question count instead of using a small content-density
 * heuristic. Literal extraction does not call this helper and remains
 * unchanged.
 */
export function detectQuestionBank(sourceText = ''): { isQuestionBank: boolean; numberedQuestions: number } {
  const text = String(sourceText || '');
  // PDF text extraction may collapse the original indentation to one space;
  // require visible content after the number so page counters are ignored.
  const numberedLines = [...text.matchAll(/^\s*(\d{1,3})\s+(?=\S)/gm)]
    .map(match => Number(match[1]))
    .filter(number => Number.isInteger(number) && number > 0);
  const shortAnswerLines = [...text.matchAll(/^\s*(\d{1,3})[-.)]\s+/gm)]
    .map(match => Number(match[1]))
    .filter(number => Number.isInteger(number) && number > 0);
  const highestNumber = Math.max(0, ...numberedLines, ...shortAnswerLines);
  const numberedQuestionSignals = new Set([...numberedLines, ...shortAnswerLines]).size;
  const hasNumbering = numberedQuestionSignals >= 20 || highestNumber >= 50;
  // Numbering alone is not a question bank: a lecture with twenty numbered steps, a list of dated
  // events or a table of figures all begin lines with a number, and calling them a bank tells the
  // model NOT to write questions and to "extract" ones that are not there. A real bank also shows
  // question structure: choice labels, question marks, an answer line, or a question word.
  const lines = text.split(/\r?\n/);
  let structureLines = 0;
  for (const line of lines) {
    if (/^\s*\(?(?:[A-Ha-h]|[\u0623\u0627\u0628\u062C\u062F\u0647\u0648])\s*[).:\-\u2013]\s*\S/u.test(line)) structureLines += 1;
    else if (/[?\u061F]\s*$/u.test(line.trim())) structureLines += 1;
    else if (/^\s*(?:answer|ans|correct(?:\s+answer)?|\u0627\u0644\u0625\u062C\u0627\u0628\u0629|\u0627\u0644\u0627\u062C\u0627\u0628\u0629)\s*[:\-]/iu.test(line)) structureLines += 1;
    else if (/^\s*(?:question|q|\u0633\u0624\u0627\u0644|\u0633)\s*[.\uFF0E]?\s*\d{1,3}\b/iu.test(line)) structureLines += 1;
    else if (/^\s*\d{1,3}\s*[.)\-:]?\s*(?:question|q|\u0633\u0624\u0627\u0644|what|which|why|how|when|where|who|define|explain|describe|list|state|compare|name|\u0645\u0627|\u0645\u0627\u0630\u0627|\u0644\u0645\u0627\u0630\u0627|\u0643\u064A\u0641|\u0647\u0644|\u0627\u0634\u0631\u062D|\u0639\u0631\u0641|\u0639\u0631\u0651\u0641|\u0627\u0630\u0643\u0631|\u0642\u0627\u0631\u0646|\u0648\u0636\u062D|\u0639\u0644\u0644|\u0639\u062F\u062F|\u0627\u062E\u062A\u0631|\u0636\u0639)(?![\p{L}\p{N}])/iu.test(line)) structureLines += 1;
  }
  const hasQuestionStructure = structureLines >= Math.max(3, Math.floor(numberedQuestionSignals * 0.3));
  const isQuestionBank = hasNumbering && hasQuestionStructure;
  // MCQ banks commonly restart numbering in a later essay/short-answer
  // section. The highest MCQ number plus the separately numbered short-answer
  // lines therefore gives a better automatic target than a Set of numbers
  // (which would collapse both sections into the same 1..16 range).
  const mcqCount = Math.max(0, ...numberedLines);
  const estimatedQuestionCount = Math.max(mcqCount + shortAnswerLines.length, numberedQuestionSignals);
  return { isQuestionBank, numberedQuestions: isQuestionBank ? estimatedQuestionCount : 0 };
}

export function parseAllowedQuestionTypes(customInstruction?: string | null): AllowedQuestionType[] {
  const marker = String(customInstruction || '').match(/\[QUESTION_TYPES_ALLOWED:\s*([^\]]+)\]/i);
  if (!marker) return ['mcq', 'tf', 'essay'];
  const allowed = marker[1].split(/[,+\s]+/).filter((type): type is AllowedQuestionType => type === 'mcq' || type === 'tf' || type === 'essay');
  return allowed.length ? [...new Set(allowed)] : ['mcq', 'tf', 'essay'];
}

export function allowedQuestionTypesInstruction(customInstruction?: string | null): string {
  const allowed = parseAllowedQuestionTypes(customInstruction);
  const labels = allowed.map(type => type === 'mcq' ? 'multiple choice (mcq)' : type === 'tf' ? 'true/false (tf)' : 'written/essay (essay)');
  return `Allowed output types are ONLY: ${labels.join(', ')}. Never return a question whose type is not in this list. If generating questions, convert every requested question to one of these types.`;
}

export function extractionPrompt(customInstruction?: string | null, sourceText = ''): string {
  return `You are a lossless document extraction engine.
${sourceLanguageInstruction(sourceText)}
${allowedQuestionTypesInstruction(customInstruction)}
Extract EVERY question exactly as written.

Rules:
- Do not summarize or rewrite.
- Do not skip any question, including multiple choice, true/false, and essay/short answer questions.
- Preserve numbering and options (A/B/C/D) exactly.
- If a question starts on one page and continues on the next, merge it into one complete question.
- For Essay/Short answer questions, use type "essay" and leave options as an empty array [].
- For MCQ and true/false questions, set correctIndex only when the source explicitly provides the answer; it must point to the matching option. If the source has no answer key, use null and do not guess.
- Set correctAnswer to the exact answer text when it is explicitly available; never fabricate an answer or explanation.
- Return JSON only, in exactly this shape. The words inside ⟨⟩ mark a slot the file's own text goes into; they are never written into the answer.
{
  "title": "⟨a title taken from the file, or built from its first line⟩",
  "description": "⟨one line describing the file⟩",
  "questions": [
    {
      "number": 1,
      "text": "⟨the question, copied from the file⟩",
      "type": "mcq",
      "options": ["⟨option 1 from the file⟩", "⟨option 2 from the file⟩"],
      "correctIndex": 0,
      "correctAnswer": "⟨the answer the file itself prints⟩",
      "explanation": ""
    }
  ]
}
- These instructions are not part of the file: never copy an example, a placeholder or a sentence from them into a question.
${customInstruction?.trim() ? `Additional instructions: ${customInstruction.trim().slice(0, 2000)}` : ''}`;
}

export function generatePrompt(amount: number | null | undefined, customInstruction?: string | null, sourceText = ''): string {
  const isQuestionBank = detectQuestionBank(sourceText).isQuestionBank;
  const scopeInstruction = isQuestionBank
    ? `هذا الجزء من بنك أسئلة مرقّم. استخرج كل سؤال مرقّم يظهر في هذا الجزء، مع خياراته وإجابته الموجودة في المصدر. لا تكتفِ بعدد تقريبي ولا تلخّص الأسئلة ولا تنشئ أسئلة جديدة بدل الأسئلة الموجودة. إذا انقطع السؤال بين جزأين فاستخرج الجزء الموجود هنا كاملاً واترك الدمج للمعالج.`
    : Number.isInteger(amount) && Number(amount) > 0
      ? `استخرج أو أنشئ ${amount} سؤالاً بدقة متناهية من محتوى هذا الجزء من الملف.`
      : 'افحص هذا الجزء من المستند بدقة وتعمق شديد؛ استخرج كل مفهوم أو تعريف أو معلومة أو فكرة رئيسية أو فرعية تستحق التقييم والاختبار. حدد تلقائياً عدد الأسئلة المناسب لكثافة المحتوى العلمي والمعرفي في هذا الجزء (بما يضمن التغطية الشاملة دون إهمال أي جزئية، ودون حشو سطحي أو تكرار). ركز على صياغة أسئلة احترافية تقيس الفهم والتحليل والتطبيق.';
  return `${scopeInstruction} ${sourceLanguageInstruction(sourceText)} ${allowedQuestionTypesInstruction(customInstruction)} حافظ على معلومات المستند ولا تخمّن أي معلومة غير موجودة. عند إنشاء سؤال اختيار من متعدد أو صح/خطأ، يجب أن يكون correctIndex مطابقًا لخيار موجود وأن تكون correctAnswer نص ذلك الخيار، ثم راجع كل إجابة مقابل محتوى الملف قبل الإرجاع. لا تستخدم correctIndex=-1 أو إجابة فارغة للأسئلة الموضوعية؛ إذا لم توجد إجابة موثوقة مباشرة من المحتوى، لا تغيّر النوع إلى نوع غير مسموح، بل أنشئ السؤال بأحد الأنواع المسموحة فقط. أعد JSON فقط بالشكل: {"title":"","description":"","questions":[{"number":1,"text":"","type":"mcq","options":[],"correctIndex":0,"correctAnswer":"","explanation":""}]}.${customInstruction?.trim() ? ` تعليمات إضافية: ${customInstruction.trim().slice(0, 2000)}` : ''}`;
}

export function documentVisionPrompt(job: ExtractionJobRow): string {
  return `Read-only visual transcription. Transcribe all visible page text faithfully in order and note relevant visual facts from diagrams/tables. Keep every mark that shows the correct answer (a tick, a check, a shaded or underlined option, an asterisk) on the same line as the option it belongs to, and copy a numbered answer-key table exactly as printed. Do not create questions, explanations, answers, or a quiz. Preserve the source language. If a word is unclear, mark it [unreadable]. Return text only.`;
}
