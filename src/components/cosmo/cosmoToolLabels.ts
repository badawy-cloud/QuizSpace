/** The words a running tool uses, kept apart from the chips UI so a caller can say what is
 *  happening without pulling the chips' file/chart code into its bundle. */

export const RUNNING_LABELS_AR: Record<string, string> = {
  search_my_quizzes: 'أبحث في اختباراتك...',
  search_public_quizzes: 'أبحث في الاختبارات العامة...',
  web_search: 'أبحث في الويب...',
  summarize_text: 'ألخّص النص...',
  open_page: 'أفتح الصفحة...',
  open_quiz: 'أفتح الاختبار...',
  explain_on_whiteboard: 'أجهّز السبورة...',
  generate_quiz: 'أبدأ توليد الاختبار...',
  create_file: 'أجهّز الملف...',
  create_chart: 'أرسم الرسم البياني...',
  read_file: 'بقرأ المرفق...',
  pdf_pages: 'بجهّز ملف PDF...',
  pdf_fill_form: 'بعبّي النموذج...',
  ocr: 'بقرأ الصفحات المصوّرة...',
  generate_image: 'ببدأ توليد الصورة...',
  design_question_pages: 'بصمّم الأسئلة في صور وPDF...',
};

export const RUNNING_LABELS_EN: Record<string, string> = {
  search_my_quizzes: 'Searching your quizzes...',
  search_public_quizzes: 'Searching public quizzes...',
  web_search: 'Searching the web...',
  summarize_text: 'Summarizing the text...',
  open_page: 'Opening the page...',
  open_quiz: 'Opening the quiz...',
  explain_on_whiteboard: 'Preparing the whiteboard...',
  generate_quiz: 'Building the quiz...',
  create_file: 'Building the file...',
  create_chart: 'Drawing the chart...',
  read_file: 'Reading the attachment...',
  pdf_pages: 'Preparing the PDF...',
  pdf_fill_form: 'Filling the form...',
  ocr: 'Reading the scanned pages...',
  generate_image: 'Generating the image...',
  design_question_pages: 'Designing question pages...',
};

/** The words for a step that is running right now, so a task list can say what it is doing. */
export function toolRunningLabel(name: string, isAr: boolean): string {
  return (isAr ? RUNNING_LABELS_AR[name] : RUNNING_LABELS_EN[name]) ?? '...';
}
