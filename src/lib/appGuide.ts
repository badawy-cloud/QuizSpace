/**
 * The app guide: what the robot says on each tab, and when it says it.
 *
 * Two kinds of appearance, both once:
 *  - intro: the first time a person opens a tab, a few steps on what the tab is for.
 *  - update: after that, when the tab has a feature the person has not been told about.
 *
 * To announce a feature, add an entry to the tab's `updates` list with a new, unique id.
 * People who have already seen the tab's intro get one "what is new" card for it; people who
 * have not yet seen the intro get the intro (which is written to cover the current feature set)
 * and the update is marked as told, so nobody hears the same thing twice.
 */

export interface GuideText {
  ar: string;
  en: string;
}

export interface GuideStep {
  title: GuideText;
  body: GuideText;
  /**
   * The piece of the page this step explains: the value of a `data-guide` attribute on that element
   * (see guideSelector). Omit for a step about the page as a whole. If the element is not on the
   * page (a feature that is off for this plan, say) the step is skipped rather than pointing at nothing.
   */
  target?: string;
}

export const guideSelector = (target: string): string => `[data-guide="${target}"]`;

export interface GuideUpdate {
  /** Unique and permanent. Never reuse an id. */
  id: string;
  title: GuideText;
  body: GuideText;
}

export interface TabGuide {
  name: GuideText;
  steps: GuideStep[];
  updates: GuideUpdate[];
}

const t = (ar: string, en: string): GuideText => ({ ar, en });

export const TAB_GUIDES: Record<string, TabGuide> = {
  landing: {
    name: t('الرئيسية', 'Home'),
    steps: [
      { target: 'home-start', title: t('من هنا تبدأ', 'Start here'), body: t('أنا المرشد بتاعك، وهظهرلك في كل صفحة أول مرة تدخلها. من هنا تبدأ: اختبار جديد أو اختبار جاهز تلعبه.', 'I am your guide, and I turn up on each page the first time you open it. Start here: a new quiz, or one that is ready to play.') },
    ],
    updates: [],
  },
  explore: {
    name: t('استكشاف', 'Explore'),
    steps: [
      { target: 'explore-search', title: t('دوّر بسرعة', 'Search fast'), body: t('اكتب اسم الاختبار أو موضوعه هنا، والقايمة بتتقلّى وإنت بتكتب.', 'Type a quiz name or topic here and the list narrows as you type.') },
      { target: 'explore-feed', title: t('لك أو الأحدث', 'For you or latest'), body: t('بدّل بين «لك» و«الأحدث» تشوف اللي يناسبك، وكل اختبار جنبه تشغيل ونجمة للحفظ.', 'Switch between For you and Latest to see what fits you. Every quiz card has play and a star to save it.') },
    ],
    updates: [],
  },
  categories: {
    name: t('التصنيفات', 'Categories'),
    steps: [
      { target: 'categories-head', title: t('تصفح بالمادة', 'Browse by subject'), body: t('اختار التصنيف اللي تذاكره وهتشوف الاختبارات الخاصة بيه بس.', 'Pick the subject you are studying and see only its quizzes.') },
    ],
    updates: [],
  },
  create: {
    name: t('إنشاء اختبار', 'Create a quiz'),
    steps: [
      { target: 'create-head', title: t('اعمل اختبارك هنا', 'Build your quiz here'), body: t('الصفحة دي بتحوّل موضوع أو ملف أو نص لأسئلة جاهزة، وتقدر تعدّل كل سؤال بنفسك بعد كده.', 'This page turns a topic, a file or some text into ready questions, and you can edit every question yourself afterwards.') },
      { target: 'create-chooser', title: t('اختار طريقة الإنشاء', 'Choose a creation method'), body: t('كل طريقة ليها صفحتها لوحدها: استخراج أو توليد من ملف أو صورة، من نص، من موضوع، أو يدوي. اختر واحدة وكمّل فيها للآخر.', 'Every method has its own page: extract or generate from a file or image, from text, from a topic, or by hand. Pick one and finish on its page.') },
    ],
    updates: [],
  },
  'my-quizzes': {
    name: t('اختباراتي', 'My quizzes'),
    steps: [
      { target: 'my-quizzes-head', title: t('كل اختباراتك في مكان واحد', 'All your quizzes in one place'), body: t('الاختبارات اللي عملتها بتظهر هنا. شغّلها، عدّلها، أو شاركها مع غيرك.', 'The quizzes you made show up here. Play them, edit them or share them with others.') },
    ],
    updates: [],
  },
  whiteboard: {
    name: t('السبورة الذكية', 'AI Whiteboard'),
    steps: [
      { target: 'whiteboard-head', title: t('شرح بخط الإيد', 'A lesson in handwriting'), body: t('اكتب اللي عايز تفهمه والسبورة بتشرحه خطوة خطوة بخط إيد وصوت، زي مدرس قدامك.', 'Tell it what you want to understand and the board explains it step by step, in handwriting and voice, like a teacher in front of you.') },
    ],
    updates: [],
  },
  classrooms: {
    name: t('الفصول الدراسية', 'Classrooms'),
    steps: [
      { target: 'classrooms-head', title: t('فصل لمجموعتك', 'A class for your group'), body: t('اعمل فصل أو انضم لفصل موجود. فيه شات للفصل وتحديات للطلاب.', 'Create a class or join one. Each class has its own chat and challenges for students.') },
    ],
    updates: [],
  },
  rewards: {
    name: t('الألعاب والمكافآت', 'Games and rewards'),
    steps: [
      { target: 'games-hub-head', title: t('ركن الألعاب', 'The games corner'), body: t('هنا بتلعب وتكسب عملات ونقاط. هعرّفك على كل حاجة فيه.', 'Play here and earn coins and points. I will show you around.') },
      { target: 'games-stats', title: t('شريط مستواك', 'Your status bar'), body: t('مستواك وعملاتك ونقاطك بتتحدث هنا وإنت بتلعب.', 'Your level, coins and points update here as you play.') },
      { target: 'games-guide', title: t('مرشد الألعاب', 'The games guide'), body: t('الروبوت بيعرّفك بالألعاب وبيوديك على طول لكلمة السر. صندوق الهدايا اليومي بقى في الصفحة الرئيسية.', 'The robot shows you the games and takes you straight to the secret word. The daily gift box now lives on the home page.') },
      { target: 'games-wheel', title: t('عجلة الحظ الكونية', 'Cosmic lucky wheel'), body: t('لفة واحدة في اليوم، وبتكسب بيها عملات أو نقاط خبرة.', 'One spin a day, and it pays coins or XP.') },
      { target: 'games-secret', title: t('كلمة السر', 'Secret word'), body: t('شدّ على الحروف في الشبكة ولاقي كل كلمات المستوى من غير وقت. ولما تلاقيها كلها تظهر الفزورة وتكوّن كلمة السر من حروفها.', 'Drag across the grid and find every word in the level, with no clock. When they are all found the riddle appears and you spell the secret from their letters.') },
      { target: 'games-memory', title: t('تطابق الذاكرة', 'Memory match'), body: t('اقلب البطاقات وطابق الرموز قبل ما الوقت يخلص.', 'Flip the cards and match the symbols before time runs out.') },
      { target: 'games-leaderboard', title: t('المتصدرين', 'Leaderboard'), body: t('شوف ترتيبك بين اللاعبين ومستواك.', 'See your rank among players and your level.') },
    ],
    updates: [],
  },
  community: {
    name: t('المجتمع', 'Community'),
    steps: [
      { target: 'community-head', title: t('ناس بتذاكر زيك', 'People studying like you'), body: t('شوف اللي بينشره غيرك وتفاعل معاهم، وتابع مين خلّص اختبارات قريب.', 'See what others post, join in, and see who finished quizzes recently.') },
      { target: 'community-composer', title: t('شارك إنت كمان', 'Post something yourself'), body: t('اكتب سؤالك أو رأيك هنا وانشره للمجتمع.', 'Write your question or your take here and post it to the community.') },
    ],
    updates: [],
  },
  leaderboard: {
    name: t('لوحة المتصدرين', 'Leaderboard'),
    steps: [
      { target: 'leaderboard-head', title: t('ترتيبك', 'Your rank'), body: t('هنا بتشوف مين في المقدمة وترتيبك بينهم. حل أكتر وهتطلع.', 'See who is in front and where you stand. Solve more and you climb.') },
    ],
    updates: [],
  },
  achievements: {
    name: t('سجل الإنجازات', 'Achievements'),
    steps: [
      { target: 'achievements-head', title: t('شاراتك ومستواك', 'Your badges and level'), body: t('الشارات اللي كسبتها بتتجمع هنا. وكل ما تجمع نقاط خبرة مستواك بيزيد.', 'The badges you earn collect here. As you gather XP your level goes up.') },
    ],
    updates: [],
  },
  store: {
    name: t('المتجر', 'Store'),
    steps: [
      { target: 'store-head', title: t('خصص شكلك', 'Style your profile'), body: t('اشتري إطارات وتخصيصات لملفك واختباراتك بالعملات اللي كسبتها.', 'Spend the coins you earned on frames and extras for your profile and quizzes.') },
    ],
    updates: [],
  },
  profile: {
    name: t('الملف الشخصي', 'Profile'),
    steps: [
      { target: 'profile-head', title: t('ده ملفك', 'This is your profile'), body: t('بياناتك واختباراتك وإنجازاتك في مكان واحد، وتقدر تخصص شكل ملفك.', 'Your details, quizzes and achievements in one place, and you can style your profile.') },
    ],
    updates: [],
  },
  bookmarks: {
    name: t('المحفوظات', 'Saved'),
    steps: [
      { target: 'bookmarks-head', title: t('اللي حفظته', 'What you saved'), body: t('أي اختبار دُست على النجمة بتاعته في الاستكشاف أو الرئيسية بتلاقيه هنا.', 'Any quiz you starred in Explore or on the home page is here.') },
    ],
    updates: [],
  },
  analytics: {
    name: t('لوحة التحليلات', 'Analytics'),
    steps: [
      { target: 'analytics-head', title: t('أداؤك بالأرقام', 'Your performance in numbers'), body: t('شوف نتايجك وتطورك مع الوقت وعرف نقاط ضعفك.', 'See your results and progress over time and spot your weak points.') },
    ],
    updates: [],
  },
};

export type GuideMode = { kind: 'intro'; steps: GuideStep[] } | { kind: 'update'; updates: GuideUpdate[] };

export interface GuideState {
  /** Tabs whose intro has been shown. */
  intro: string[];
  /** Update ids that have been shown. */
  updates: string[];
}

export const EMPTY_GUIDE_STATE: GuideState = { intro: [], updates: [] };

/** What a person has been told, from two records (browser and server): a tab or update counts as told if either has it. */
export function mergeGuideStates(a: GuideState, b: GuideState | null | undefined): GuideState {
  if (!b) return a;
  return {
    intro: Array.from(new Set([...a.intro, ...b.intro])),
    updates: Array.from(new Set([...a.updates, ...b.updates])),
  };
}

export function guideStorageKey(userId: string | null | undefined): string {
  return `quizspace_app_guide:${userId || 'guest'}`;
}

export function readGuideState(storage: Pick<Storage, 'getItem'>, userId: string | null | undefined): GuideState {
  try {
    const raw = storage.getItem(guideStorageKey(userId));
    if (!raw) return { intro: [], updates: [] };
    const parsed = JSON.parse(raw) as Partial<GuideState>;
    return {
      intro: Array.isArray(parsed.intro) ? parsed.intro.filter((x): x is string => typeof x === 'string') : [],
      updates: Array.isArray(parsed.updates) ? parsed.updates.filter((x): x is string => typeof x === 'string') : [],
    };
  } catch {
    return { intro: [], updates: [] };
  }
}

export function writeGuideState(storage: Pick<Storage, 'setItem'>, userId: string | null | undefined, state: GuideState): void {
  try {
    storage.setItem(guideStorageKey(userId), JSON.stringify(state));
  } catch {
    // Storage can be full or blocked. The guide then simply may appear again; it never breaks the page.
  }
}

/** What, if anything, the robot should say on this tab right now. */
export function decideGuide(tab: string, state: GuideState, guides: Record<string, TabGuide> = TAB_GUIDES): GuideMode | null {
  const guide = guides[tab];
  if (!guide) return null;
  if (!state.intro.includes(tab)) return { kind: 'intro', steps: guide.steps };
  const unseen = guide.updates.filter((u) => !state.updates.includes(u.id));
  return unseen.length ? { kind: 'update', updates: unseen } : null;
}

/** Record that the robot has said what decideGuide returned, so it never says it again. */
export function markGuideShown(tab: string, mode: GuideMode, state: GuideState, guides: Record<string, TabGuide> = TAB_GUIDES): GuideState {
  const intro = state.intro.includes(tab) ? state.intro : [...state.intro, tab];
  const toMark = mode.kind === 'update' ? mode.updates.map((u) => u.id) : (guides[tab]?.updates ?? []).map((u) => u.id);
  const updates = Array.from(new Set([...state.updates, ...toMark]));
  return { intro, updates };
}
