/**
 * Drawn diagrams for the board.
 *
 * The board used to stamp OpenMoji stickers: a phone icon floating in the middle of the text, a
 * plug off to one side, nothing drawn by the teacher. A lesson board should look drawn. Every
 * illustration here is built from the same primitives the model draws with (line, polyline,
 * circle, rectangle, arc) in a 100x100 box, and the player strokes each part with the same pen
 * motion it uses for handwriting.
 */
export type Prim =
  | { k: 'line'; x1: number; y1: number; x2: number; y2: number }
  | { k: 'poly'; pts: [number, number][]; close?: boolean }
  | { k: 'circle'; cx: number; cy: number; r: number }
  | { k: 'rect'; x: number; y: number; w: number; h: number; rx?: number }
  | { k: 'arc'; cx: number; cy: number; r: number; a0: number; a1: number };

export interface Glyph { parts: Prim[] }

const line = (x1: number, y1: number, x2: number, y2: number): Prim => ({ k: 'line', x1, y1, x2, y2 });
const poly = (pts: [number, number][], close = false): Prim => ({ k: 'poly', pts, close });
const circle = (cx: number, cy: number, r: number): Prim => ({ k: 'circle', cx, cy, r });
const rect = (x: number, y: number, w: number, h: number, rx = 0): Prim => ({ k: 'rect', x, y, w, h, rx });
const arc = (cx: number, cy: number, r: number, a0: number, a1: number): Prim => ({ k: 'arc', cx, cy, r, a0, a1 });

/** A cloud outline: the top edge of a few overlapping circles standing on one flat base, so the
 *  bumps meet in dips instead of stacking as separate arcs. Drawn as one closed stroke. */
function cloudOutline(): [number, number][] {
  const circles: [number, number, number][] = [[24, 56, 16], [44, 44, 22], [66, 52, 20], [82, 62, 10]];
  const pts: [number, number][] = [];
  for (let x = 8; x <= 92; x += 2) {
    const tops = circles
      .filter(([cx, , r]) => Math.abs(x - cx) <= r)
      .map(([cx, cy, r]) => cy - Math.sqrt(Math.max(0, r * r - (x - cx) ** 2)));
    if (!tops.length) continue;
    pts.push([x, +Math.min(72, Math.min(...tops)).toFixed(1)]);
  }
  pts.push([92, 72], [8, 72]);
  return pts;
}

export const GLYPHS: Record<string, Glyph> = {
  /** A device: phone or tablet. */
  phone: {
    parts: [
      rect(30, 8, 40, 84, 8),
      line(44, 18, 56, 18),
      circle(50, 82, 3),
    ],
  },
  plug: {
    parts: [
      poly([[36, 10], [36, 30]]),
      poly([[64, 10], [64, 30]]),
      rect(28, 30, 44, 26, 6),
      poly([[50, 56], [50, 74]]),
      arc(50, 74, 14, 180, 0),
    ],
  },
  bulb: {
    parts: [
      circle(50, 38, 22),
      poly([[43, 60], [43, 72]]),
      poly([[57, 60], [57, 72]]),
      poly([[43, 72], [57, 72]]),
      poly([[50, 16], [50, 60]]),
      poly([[40, 28], [50, 40], [60, 28]]),
      line(50, 72, 50, 86),
    ],
  },
  battery: {
    parts: [
      rect(10, 32, 70, 36, 6),
      rect(80, 42, 8, 16, 2),
      poly([[30, 50], [44, 50]]),
      poly([[37, 43], [37, 57]]),
      poly([[58, 50], [70, 50]]),
    ],
  },
  magnet: {
    parts: [
      poly([[22, 78], [22, 42]]),
      arc(50, 42, 28, 180, 0),
      poly([[78, 42], [78, 78]]),
      rect(14, 78, 16, 14, 2),
      rect(70, 78, 16, 14, 2),
    ],
  },
  resistor: {
    parts: [
      line(6, 50, 24, 50),
      poly([[24, 50], [30, 34], [38, 66], [46, 34], [54, 66], [62, 34], [70, 50]]),
      line(70, 50, 94, 50),
    ],
  },
  book: {
    parts: [
      poly([[50, 24], [16, 16], [16, 80], [50, 88]], true),
      poly([[50, 24], [84, 16], [84, 80], [50, 88]]),
      line(50, 24, 50, 88),
      line(26, 34, 42, 38),
      line(26, 46, 42, 50),
    ],
  },
  clock: {
    parts: [circle(50, 50, 34), line(50, 50, 50, 28), line(50, 50, 66, 58)],
  },
  drop: {
    // A water drop: a rounded dome at the top, one point at the bottom. The top is a wide arc, not a
    // second point: a shape that comes to a point at both ends reads as a leaf or an almond, not water.
    parts: [poly([[50, 92], [62, 74], [72, 58], [77, 44], [76, 34], [70, 26], [62, 21], [54, 19], [46, 19], [38, 21], [30, 26], [24, 34], [23, 44], [28, 58], [38, 74]], true)],
  },
  cycle: {
    // A cycle: a closed loop with two arrowheads, for steps that describe a process rather than an object.
    parts: [arc(50, 50, 26, 20, 160), arc(50, 50, 26, 200, 340), poly([[64, 24], [76, 40], [56, 44]]), poly([[36, 76], [24, 60], [44, 56]])],
  },
  sun: {
    parts: [
      circle(50, 50, 20),
      line(50, 8, 50, 18), line(50, 82, 50, 92),
      line(8, 50, 18, 50), line(82, 50, 92, 50),
      line(20, 20, 27, 27), line(73, 73, 80, 80),
      line(80, 20, 73, 27), line(27, 73, 20, 80),
    ],
  },
  cloud: {
    // Bumpy top, flat closed bottom, drawn the way a teacher draws a cloud: one outline, one stroke.
    parts: [poly(cloudOutline(), true)],
  },
  rain: {
    // A cloud with rain falling out of it, for the step where the water comes down.
    parts: [poly(cloudOutline(), true), line(34, 76, 29, 90), line(50, 78, 45, 92), line(66, 76, 61, 90)],
  },
  tree: {
    parts: [
      line(50, 92, 50, 54),
      poly([[50, 54], [32, 66]]),
      poly([[50, 62], [68, 72]]),
      circle(50, 36, 24),
    ],
  },
  flask: {
    parts: [
      poly([[42, 10], [42, 34], [22, 82], [78, 82], [58, 34], [58, 10]]),
      line(36, 10, 64, 10),
      line(30, 62, 70, 62),
    ],
  },
  ruler: {
    parts: [
      rect(10, 36, 80, 28, 3),
      line(24, 36, 24, 50), line(38, 36, 38, 46), line(52, 36, 52, 50), line(66, 36, 66, 46), line(80, 36, 80, 50),
    ],
  },
  /** A pyramid: two faces, the courses of stone, and the edge between the faces. */
  pyramid: {
    parts: [
      poly([[50, 8], [8, 86], [92, 86]], true),
      line(50, 8, 50, 86),
      line(33, 50, 67, 50),
      line(23, 68, 77, 68),
    ],
  },
  /** A river: two banks with the water running between them. */
  river: {
    parts: [
      poly([[6, 30], [26, 24], [46, 32], [66, 26], [94, 34]]),
      poly([[6, 52], [26, 46], [46, 54], [66, 48], [94, 56]]),
      poly([[10, 76], [30, 70], [50, 78], [70, 72], [90, 78]]),
    ],
  },
  /** A cartouche with carved signs inside it: hieroglyphic writing. */
  hieroglyphs: {
    parts: [
      rect(26, 8, 48, 84, 24),
      line(40, 26, 60, 26),
      circle(50, 44, 7),
      poly([[42, 66], [50, 56], [58, 66]]),
      line(50, 70, 50, 80),
    ],
  },
  /** A cup seen from the side: body, handle and the line of the liquid. */
  cup: {
    parts: [
      poly([[28, 24], [72, 24], [64, 84], [36, 84]], true),
      arc(78, 50, 11, 285, 75),
      line(36, 40, 62, 40),
    ],
  },
  laptop: {
    parts: [rect(22, 18, 56, 40, 4), poly([[10, 74], [90, 74], [80, 60], [20, 60]], true)],
  },
  person: {
    parts: [circle(50, 28, 14), poly([[50, 44], [50, 70]]), poly([[28, 54], [50, 50], [72, 54]]), poly([[50, 70], [34, 92]]), poly([[50, 70], [66, 92]])],
  },
  house: {
    parts: [poly([[50, 14], [88, 44]]), poly([[50, 14], [12, 44]]), rect(22, 44, 56, 42, 2), rect(42, 62, 16, 24, 1)],
  },
  car: {
    parts: [poly([[14, 64], [24, 40], [70, 40], [86, 64]], true), rect(14, 64, 72, 12, 3), circle(30, 80, 8), circle(70, 80, 8)],
  },
  gear: {
    parts: [circle(50, 50, 22), circle(50, 50, 8), line(50, 12, 50, 28), line(50, 72, 50, 88), line(12, 50, 28, 50), line(72, 50, 88, 50), line(24, 24, 35, 35), line(65, 65, 76, 76), line(76, 24, 65, 35), line(35, 65, 24, 76)],
  },
  check: { parts: [poly([[18, 54], [42, 78], [84, 24]])] },
  cross: { parts: [line(22, 22, 78, 78), line(78, 22, 22, 78)] },
  question: { parts: [arc(50, 36, 20, 200, 20), poly([[50, 56], [50, 68]]), circle(50, 82, 4)] },
  wave: { parts: [arc(34, 50, 20, 300, 60), arc(34, 50, 34, 300, 60), arc(34, 50, 48, 300, 60)] },
  star: { parts: [poly([[50, 10], [61, 38], [90, 40], [68, 60], [75, 88], [50, 72], [25, 88], [32, 60], [10, 40], [39, 38]], true)] },
  graph: { parts: [line(16, 12, 16, 84), line(16, 84, 90, 84), poly([[22, 70], [38, 54], [52, 62], [72, 30], [84, 36]])] },
  scale: {
    parts: [line(50, 16, 50, 78), line(16, 30, 84, 30), poly([[16, 30], [8, 52]]), poly([[16, 30], [24, 52]]), arc(16, 52, 8, 0, 180), poly([[84, 30], [76, 52]]), poly([[84, 30], [92, 52]]), arc(84, 52, 8, 0, 180), line(34, 84, 66, 84)],
  },
  leaf: {
    parts: [
      poly([[50, 12], [70, 32], [76, 56], [58, 80], [50, 92], [42, 80], [24, 56], [30, 32]], true),
      line(50, 20, 50, 86),
      poly([[50, 40], [36, 32]]), poly([[50, 56], [66, 48]]), poly([[50, 70], [38, 64]]),
    ],
  },
  heart: {
    parts: [
      poly([[50, 88], [24, 62], [14, 44], [20, 28], [36, 22], [50, 34], [64, 22], [80, 28], [86, 44], [76, 62]], true),
      line(50, 44, 50, 76),
    ],
  },
};

/** Keyword tokens (English) mapped to a glyph. Longest match wins, so "mobile phone" beats "phone". */
const TOKENS: Record<string, string> = {
  phone: 'phone', mobile: 'phone', smartphone: 'phone', device: 'phone', tablet: 'phone', cellphone: 'phone', app: 'phone', call: 'phone',
  plug: 'plug', socket: 'plug', outlet: 'plug', charger: 'plug', cable: 'plug', connection: 'plug', wire: 'plug',
  bulb: 'bulb', light: 'bulb', lamp: 'bulb', idea: 'bulb', bright: 'bulb', electricity: 'bulb', current: 'bulb', voltage: 'bulb',
  battery: 'battery', cell: 'battery', energy: 'battery', power: 'battery', source: 'battery',
  magnet: 'magnet', magnetic: 'magnet', magnetism: 'magnet', pole: 'magnet', attract: 'magnet',
  resistor: 'resistor', resistance: 'resistor', ohm: 'resistor', circuit: 'resistor',
  book: 'book', lesson: 'book', study: 'book', read: 'book', notes: 'book', notebook: 'book',
  clock: 'clock', time: 'clock', watch: 'clock', hour: 'clock', minute: 'clock',
  water: 'drop', drop: 'drop', liquid: 'drop', rain: 'drop', evaporation: 'drop', sea: 'drop',
  sun: 'sun', heat: 'sun', solar: 'sun', day: 'sun',
  cloud: 'cloud', sky: 'cloud', weather: 'cloud', steam: 'cloud', vapor: 'cloud',
  tree: 'tree', plant: 'tree', leaf: 'tree', nature: 'tree', forest: 'tree', growth: 'tree',
  flask: 'flask', chemistry: 'flask', experiment: 'flask', lab: 'flask', solution: 'flask', reaction: 'flask',
  ruler: 'ruler', measure: 'ruler', length: 'ruler', geometry: 'ruler', math: 'ruler', triangle: 'ruler',
  laptop: 'laptop', computer: 'laptop', screen: 'laptop', internet: 'laptop', code: 'laptop', software: 'laptop',
  person: 'person', human: 'person', student: 'person', teacher: 'person', body: 'person', people: 'person',
  house: 'house', home: 'house', building: 'house', city: 'house', school: 'house',
  car: 'car', vehicle: 'car', transport: 'car', travel: 'car', road: 'car', speed: 'car',
  gear: 'gear', machine: 'gear', engine: 'gear', work: 'gear', tool: 'gear', settings: 'gear',
  check: 'check', correct: 'check', true: 'check', right: 'check', success: 'check', yes: 'check',
  cross: 'cross', wrong: 'cross', false: 'cross', error: 'cross', no: 'cross', mistake: 'cross',
  question: 'question', ask: 'question', why: 'question', what: 'question', unknown: 'question',
  wave: 'wave', sound: 'wave', frequency: 'wave', signal: 'wave', radio: 'wave', vibration: 'wave',
  star: 'star', important: 'star', favorite: 'star', goal: 'star', award: 'star',
  graph: 'graph', chart: 'graph', data: 'graph', increase: 'graph', decrease: 'graph', statistics: 'graph',
  scale: 'scale', balance: 'scale', weight: 'scale', mass: 'scale', compare: 'scale', justice: 'scale',
  pyramid: 'pyramid', egypt: 'pyramid', tomb: 'pyramid', pharaoh: 'pyramid',
  river: 'river', nile: 'river', stream: 'river',
  hieroglyph: 'hieroglyphs', hieroglyphs: 'hieroglyphs', papyrus: 'hieroglyphs', cartouche: 'hieroglyphs',
  cup: 'cup', mug: 'cup', glass: 'cup',
};

/** Split a sticker name/keyword into lowercase tokens ("mobile-phone" -> ["mobile","phone"]). */
const tokensOf = (value: string) => value.toLowerCase().split(/[^a-z]+/).filter(Boolean);

/** Arabic keywords carry the lesson's real subject; the sticker catalog is English, so map both. */
const AR_TOKENS: Record<string, string> = {
  نبات: 'tree', نباتات: 'tree', نبته: 'leaf', ورقه: 'leaf', ورق: 'leaf', شجر: 'tree', شجره: 'tree', بذره: 'tree', نمو: 'tree', زرع: 'tree',
  ضوئي: 'leaf', ضوئيه: 'leaf', خليه: 'cell', خلايا: 'cell', عضيه: 'cell', عضيات: 'cell',
  حيوان: 'tree', حيوانيه: 'tree', حيوانات: 'tree', فقاريات: 'tree', لافقاريات: 'tree', تصنيف: 'tree',
  كسر: 'ruler', كسور: 'ruler', مقام: 'ruler', بسط: 'ruler', طرح: 'ruler', معادله: 'ruler', معادلات: 'ruler',
  قوه: 'gear', قوي: 'gear', حركه: 'car', تسارع: 'car', نيوتن: 'gear', قانون: 'gear', قوانين: 'gear',
  ضوء: 'sun', شمس: 'sun', شمسي: 'sun', حراره: 'sun', اشعه: 'sun', نهار: 'sun',
  ماء: 'drop', مياه: 'drop', قطره: 'drop', مطر: 'rain', هطول: 'rain', امطار: 'rain', ثلج: 'rain', برد: 'rain', شتاء: 'rain', نهر: 'river', نيل: 'river', انهار: 'river', بحر: 'drop', بحيره: 'drop', تبخر: 'drop', سائل: 'drop',
  هرم: 'pyramid', اهرام: 'pyramid', اهرامات: 'pyramid', مقبره: 'pyramid', فرعون: 'pyramid', فراعنه: 'pyramid',
  هيروغليفي: 'hieroglyphs', هيروغليفيه: 'hieroglyphs', هيروغليفيا: 'hieroglyphs', برديه: 'hieroglyphs',
  كوب: 'cup', كاس: 'cup', اكواب: 'cup', كوبايه: 'cup',
  سحاب: 'cloud', سحابه: 'cloud', بخار: 'cloud', تكثف: 'cloud', غيوم: 'cloud', سماء: 'cloud',
  قلب: 'heart', دم: 'heart', دموي: 'heart', دمويه: 'heart', شرايين: 'heart', نبض: 'heart', دوران: 'heart',
  كهرباء: 'plug', تيار: 'plug', جهد: 'plug', مقبس: 'plug', قابس: 'plug', سلك: 'plug', توصيل: 'plug', شحن: 'plug',
  لمبه: 'bulb', مصباح: 'bulb', فكره: 'bulb', افكار: 'bulb', اضواء: 'bulb', اضاءه: 'bulb',
  بطاريه: 'battery', طاقه: 'battery', مصدر: 'battery', وقود: 'battery',
  مغناطيس: 'magnet', مغناطيسي: 'magnet', قطب: 'magnet', جذب: 'magnet',
  مقاومه: 'resistor', دائره: 'resistor', مقاوم: 'resistor',
  كتاب: 'book', درس: 'book', تعلم: 'book', قراءه: 'book', ملاحظات: 'book', مرجع: 'book', صفحه: 'book',
  وقت: 'clock', ساعه: 'clock', زمن: 'clock', دقيقه: 'clock', ثانيه: 'clock', سرعه_زمن: 'clock',
  كيمياء: 'flask', تجربه: 'flask', محلول: 'flask', تفاعل: 'flask', مختبر: 'flask', تفاعلات: 'flask',
  رياضيات: 'ruler', هندسه: 'ruler', مسطره: 'ruler', قياس: 'ruler', طول: 'ruler', مثلث: 'ruler', زاويه: 'ruler',
  حاسوب: 'laptop', كمبيوتر: 'laptop', شاشه: 'laptop', انترنت: 'laptop', برمجه: 'laptop', تطبيق: 'laptop', رقمي: 'laptop',
  شخص: 'person', انسان: 'person', طالب: 'person', معلم: 'person', جسم: 'person', بشر: 'person', طفل: 'person',
  بيت: 'house', منزل: 'house', مدرسه: 'house', مدينه: 'house', مبنى: 'house', فصل: 'house',
  سياره: 'car', مركبه: 'car', نقل: 'car', طريق: 'car', سرعه: 'car', مواصلات: 'car',
  اله: 'gear', محرك: 'gear', ترس: 'gear', اداه: 'gear', عمل: 'gear', ماكينه: 'gear',
  صح: 'check', صحيح: 'check', نجاح: 'check', اجابه: 'check', تاكيد: 'check',
  خطا: 'cross', غلط: 'cross', خطأ: 'cross', رفض: 'cross',
  سوال: 'question', لماذا: 'question', ماذا: 'question', كيف: 'question', استفهام: 'question',
  صوت: 'wave', موجه: 'wave', تردد: 'wave', اشاره: 'wave', اهتزاز: 'wave', موجات: 'wave',
  نجمه: 'star', مهم: 'star', هدف: 'star', جائزه: 'star', نجوم: 'star',
  بيانات: 'graph', احصاء: 'graph', زياده: 'graph', نقص: 'graph', احصاءات: 'graph', نسبه: 'graph', مخطط: 'graph',
  ميزان: 'scale', وزن: 'scale', كتله: 'scale', توازن: 'scale', مقارنه: 'scale',
  رياح: 'wave', ريح: 'wave', هواء: 'wave', نسيم: 'wave', عاصفه: 'wave',
  جليد: 'rain', برق: 'plug', رعد: 'wave',
  ارض: 'house', تربه: 'tree', جبل: 'house', سهول: 'house', صحراء: 'sun',
  محيط: 'drop', شلال: 'drop', فيضان: 'drop',
  قمر: 'star', نجم: 'star', فضاء: 'star', كوكب: 'star', مدار: 'cycle',
  دوره: 'cycle', عمليه: 'cycle', مرحله: 'cycle', تكرر: 'cycle', استمرار: 'cycle',
  حياه: 'tree', تكاثر: 'tree', بذور: 'tree', اوراق: 'leaf', زهره: 'leaf', جذور: 'tree',
  رئه: 'wave', تنفس: 'wave', اوكسجين: 'wave',
  عين: 'person', اذن: 'person', عضو: 'person', اعضاء: 'person',
  ذره: 'atom', ذرات: 'atom', جزيء: 'atom', جزيئات: 'atom', عنصر: 'atom',
  رطوبه: 'drop',
};

const arNormalise = (s: string) => s
  .replace(/[\u064B-\u0652\u0670\u0640]/g, '')
  .replace(/[أإآٱ]/g, 'ا')
  .replace(/ى/g, 'ي')
  .replace(/ة/g, 'ه');

const arTokensOf = (value: string) => arNormalise(value).split(/[^\u0621-\u064A]+/).filter(Boolean);

/** Arabic carries the article and suffixes the catalog does not, so try the bare word and its stem too. */
function arMatch(token: string): string | undefined {
  const bare = token.replace(/^ال/, '');
  if (AR_TOKENS[bare]) return AR_TOKENS[bare];
  const stem = bare.replace(/(يه|ات|ين|ون|ان|ي|ه)$/, '');
  if (stem && stem !== bare && AR_TOKENS[stem]) return AR_TOKENS[stem];
  if (bare.length >= 4) {
    let best: string | undefined; let bestLen = 0;
    for (const [key, glyph] of Object.entries(AR_TOKENS)) {
      if (key.length >= 4 && bare.includes(key) && key.length > bestLen) { bestLen = key.length; best = glyph; }
    }
    return best;
  }
  return undefined;
}

/** Marks used when the content names nothing the board can draw. The light bulb is deliberately absent:
 *  it is an idea mark, not the answer to every unmatched illustration, and using it everywhere is what
 *  made a lesson look like one pasted picture repeated. */
const NEUTRAL = ['question', 'star', 'graph', 'book', 'gear', 'check'];

const hashOf = (value: string) => {
  let h = 2166136261;
  for (let i = 0; i < value.length; i += 1) { h ^= value.charCodeAt(i); h = Math.imul(h, 16777619); }
  return Math.abs(h);
};

/**
 * Choose the drawn diagram for a sticker/illustration node. The model's keyword wins over its catalog
 * name, in English or Arabic, and the node's own text is the last resort. When nothing matches, the
 * mark is picked from the node itself rather than being the same lamp every time, so two unmatched
 * illustrations in one lesson do not look identical.
 */
/** Every glyph the text names, in order, with no fallback: what a lesson is about, in drawing terms. */
export function glyphsInText(text: string): string[] {
  const out: string[] = [];
  const add = (g?: string) => { if (g && GLYPHS[g] && !out.includes(g)) out.push(g); };
  for (const token of tokensOf(text)) add(GLYPHS[token] ? token : TOKENS[token]);
  for (const token of arTokensOf(text)) add(arMatch(token));
  return out;
}

/** Glyphs that belong with a subject glyph: the fence around a lesson's own domain, not a single word. */
const RELATIVES: Record<string, string[]> = {
  drop: ['rain', 'cloud', 'sun', 'cycle'],
  rain: ['cloud', 'drop', 'sun', 'cycle'],
  cloud: ['rain', 'drop', 'sun', 'cycle'],
  sun: ['cloud', 'drop', 'tree', 'leaf'],
  tree: ['leaf', 'sun', 'drop'],
  leaf: ['tree', 'sun', 'drop'],
  heart: ['person', 'wave'],
  wave: ['heart', 'gear', 'plug'],
  cell: ['heart', 'flask'],
  flask: ['cell', 'gear'],
  gear: ['wave', 'plug', 'battery'],
  plug: ['battery', 'bulb', 'gear'],
  battery: ['plug', 'bulb'],
  graph: ['ruler', 'scale'],
  ruler: ['graph', 'scale'],
  pyramid: ['sun'],
  river: ['drop', 'tree'],
  hieroglyphs: ['book'],
  cup: ['drop'],
};

/** Widen a lesson's subject to the glyphs that belong with it, so a water lesson may draw rain and sun. */
export function subjectFamily(seed: string[]): string[] {
  const out: string[] = [];
  for (const glyph of seed) {
    for (const g of [glyph, ...(RELATIVES[glyph] ?? [])]) {
      if (GLYPHS[g] && !out.includes(g)) out.push(g);
    }
  }
  return out;
}

/** A relationship mark answers an abstract step; it is not the first answer to a topic that names a thing. */
const RELATION = new Set(['cycle']);

/** Every glyph the words name, most specific first, relationships last. */
/** How specifically an Arabic word names its glyph: the length of the longest table key inside it. */
function arScore(token: string): number {
  const bare = token.replace(/^\u0627\u0644/, '');
  let best = 0;
  for (const key of Object.keys(AR_TOKENS)) if (bare.includes(key) && key.length > best) best = key.length;
  return best;
}

export function glyphCandidates(raw: (string | undefined)[]): string[] {
  const found: string[] = [];
  const arabic: { glyph: string; score: number }[] = [];
  for (const source of raw) {
    if (!source || !source.trim()) continue;
    for (const token of tokensOf(source)) {
      if (GLYPHS[token]) found.push(token);
      else if (TOKENS[token] && GLYPHS[TOKENS[token]]) found.push(TOKENS[token]);
    }
    for (const token of arTokensOf(source)) {
      const glyph = arMatch(token);
      if (glyph && GLYPHS[glyph]) arabic.push({ glyph, score: arScore(token) });
    }
  }
  // A word that names a thing outright beats one that merely contains it: «الهيروغليفية» is
  // hieroglyphs, not the «كتاب» (book) hiding inside «الكتابة».
  arabic.sort((a, b) => b.score - a.score);
  for (const hit of arabic) found.push(hit.glyph);
  const unique = [...new Set(found)];
  return [...unique.filter(g => !RELATION.has(g)), ...unique.filter(g => RELATION.has(g))];
}

export function resolveDiagramGlyph(name?: string, keyword?: string, text?: string, seed?: string, family?: string[]): string {
  const sources = [keyword, name, text].filter((s): s is string => !!s && !!s.trim());
  const candidates = glyphCandidates(sources);
  if (candidates.length) return candidates[0];
  const pool = family && family.length ? family.filter(g => GLYPHS[g]) : [];
  if (pool.length) return pool[hashOf(`${seed ?? ''}|${sources.join('|')}`) % pool.length];
  return NEUTRAL[hashOf(`${seed ?? ''}|${sources.join('|')}`) % NEUTRAL.length];
}

export function diagramGlyph(key: string): Glyph {
  return GLYPHS[key] ?? GLYPHS.bulb;
}

/** SVG path data for a primitive, in the 100x100 glyph box. */
/** The ink bounds of a glyph in its 100-unit box, so the player can size the drawing rather than
 *  the box: a droplet that uses half its box should still read at the size the layout asked for. */
/** How much of the space a drawing is given its ink should fill. */
export const INK_FILL = 0.85;

export interface InkBounds { x0: number; y0: number; x1: number; y1: number }

/**
 * The scale that makes a glyph's ink, not its 100-unit box, fill the space it was given. A glyph that
 * draws small inside its box (a drop uses about two thirds of it) therefore comes out the same
 * visual size as one that fills its box edge to edge, so no drawing reads as a stray mark.
 */
export function inkScale(ink: InkBounds, w: number, h: number): number {
  const inkW = Math.max(1, ink.x1 - ink.x0);
  const inkH = Math.max(1, ink.y1 - ink.y0);
  return Math.min((w * INK_FILL) / inkW, (h * INK_FILL) / inkH);
}

export function glyphBounds(glyph: Glyph): { x0: number; y0: number; x1: number; y1: number } {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  const add = (x: number, y: number) => { x0 = Math.min(x0, x); y0 = Math.min(y0, y); x1 = Math.max(x1, x); y1 = Math.max(y1, y); };
  for (const p of glyph.parts) {
    if (p.k === 'line') { add(p.x1, p.y1); add(p.x2, p.y2); }
    else if (p.k === 'poly') { for (const [x, y] of p.pts) add(x, y); }
    else if (p.k === 'circle') { add(p.cx - p.r, p.cy - p.r); add(p.cx + p.r, p.cy + p.r); }
    else if (p.k === 'rect') { add(p.x, p.y); add(p.x + p.w, p.y + p.h); }
    else if (p.k === 'arc') {
      const rad = (d: number) => (d * Math.PI) / 180;
      for (let a = p.a0; a <= p.a1; a += 5) add(p.cx + p.r * Math.cos(rad(a)), p.cy + p.r * Math.sin(rad(a)));
      add(p.cx + p.r * Math.cos(rad(p.a1)), p.cy + p.r * Math.sin(rad(p.a1)));
    }
  }
  if (!Number.isFinite(x0)) return { x0: 0, y0: 0, x1: 100, y1: 100 };
  return { x0, y0, x1, y1 };
}

/** The glyphs that actually draw a thing, best first: used when the step's words name nothing specific. */
export const CONCRETE = ['cloud', 'drop', 'sun', 'tree', 'leaf', 'heart', 'cell', 'atom', 'flask', 'gear', 'cycle', 'book', 'graph', 'star'];

/**
 * Pick the drawing for one step from that step's own words, never from the lesson topic, and never a
 * glyph the lesson has already used. A repeated drawing is a resolver failure, so the fallback picks
 * another concrete glyph rather than returning the same one again.
 */
/** The object a glyph draws, ignoring its variant: a cloud with rain is still a cloud, and one
 *  lesson may not show the same object twice however it is dressed. */
export function glyphObject(name: string): string {
  const base = name.toLowerCase().split('-')[0];
  if (base.endsWith('ny')) return base.slice(0, -2);
  if (base.endsWith('ies')) return base.slice(0, -3) + 'y';
  if (base.endsWith('es')) return base.slice(0, -2);
  if (base.endsWith('s')) return base.slice(0, -1);
  if (base.endsWith('y')) return base.slice(0, -1);
  return base;
}

export function resolveStepGlyph(sources: string[], used: Set<string>, seed: string, family: string[] = []): string {
  void seed;
  // The step's words are only allowed to name something inside the lesson's own subject: a water
  // lesson must not answer "محلول" with a chemistry flask just because that word is in the table.
  const allowed = new Set([...family, ...RELATION]);
  const candidates = glyphCandidates(sources).filter(g => !family.length || allowed.has(g));
  const sequence = sources.some(t => /←|ثم.+ثم|يستمر|لا يتوقف|بلا توقف|دوره|دورة/.test(t));
  if (sequence && !used.has(glyphObject('cycle')) && GLYPHS.cycle) return 'cycle';
  const free = candidates.find(g => !used.has(glyphObject(g)));
  if (free) return free;
  // Before an unrelated object, a glyph from the lesson's own subject: a water lesson must never
  // answer with a flask or a cross just because a step's words named nothing drawable.
  const inSubject = family.find(g => GLYPHS[g] && !used.has(glyphObject(g)));
  if (inSubject) return inSubject;
  // Nothing in the step's words, nothing in the lesson's subject, no relationship: draw nothing.
  // A clean text board teaches; an object from another domain teaches the wrong thing.
  return '';
}

export function primPath(p: Prim): string {
  switch (p.k) {
    case 'line':
      return `M ${p.x1} ${p.y1} L ${p.x2} ${p.y2}`;
    case 'poly':
      return `M ${p.pts.map(([x, y]) => `${x} ${y}`).join(' L ')}${p.close ? ' Z' : ''}`;
    case 'circle':
      return `M ${p.cx - p.r} ${p.cy} a ${p.r} ${p.r} 0 1 0 ${p.r * 2} 0 a ${p.r} ${p.r} 0 1 0 ${-p.r * 2} 0`;
    case 'rect': {
      const r = Math.min(p.rx ?? 0, p.w / 2, p.h / 2);
      const { x, y, w, h } = p;
      if (!r) return `M ${x} ${y} L ${x + w} ${y} L ${x + w} ${y + h} L ${x} ${y + h} Z`;
      return `M ${x + r} ${y} L ${x + w - r} ${y} Q ${x + w} ${y} ${x + w} ${y + r} L ${x + w} ${y + h - r} Q ${x + w} ${y + h} ${x + w - r} ${y + h} L ${x + r} ${y + h} Q ${x} ${y + h} ${x} ${y + h - r} L ${x} ${y + r} Q ${x} ${y} ${x + r} ${y} Z`;
    }
    case 'arc': {
      const rad = (deg: number) => (deg * Math.PI) / 180;
      const x0 = p.cx + p.r * Math.cos(rad(p.a0));
      const y0 = p.cy + p.r * Math.sin(rad(p.a0));
      const x1 = p.cx + p.r * Math.cos(rad(p.a1));
      const y1 = p.cy + p.r * Math.sin(rad(p.a1));
      const large = Math.abs(p.a1 - p.a0) > 180 ? 1 : 0;
      const sweep = p.a1 > p.a0 ? 1 : 0;
      return `M ${x0.toFixed(2)} ${y0.toFixed(2)} A ${p.r} ${p.r} 0 ${large} ${sweep} ${x1.toFixed(2)} ${y1.toFixed(2)}`;
    }
    default:
      return '';
  }
}

/** Point the pen sits at while a primitive is drawn to fraction `pp` (0..1). */
export function primTip(p: Prim, pp: number): { x: number; y: number } {
  const t = Math.min(1, Math.max(0, pp));
  const lerp = (a: number, b: number) => a + (b - a) * t;
  switch (p.k) {
    case 'line':
      return { x: lerp(p.x1, p.x2), y: lerp(p.y1, p.y2) };
    case 'poly': {
      const segs = p.pts.length - 1 + (p.close ? 1 : 0);
      if (segs <= 0) return { x: p.pts[0][0], y: p.pts[0][1] };
      const pos = t * segs;
      const i = Math.min(segs - 1, Math.floor(pos));
      const f = pos - i;
      const a = p.pts[i];
      const b = p.pts[(i + 1) % p.pts.length];
      return { x: a[0] + (b[0] - a[0]) * f, y: a[1] + (b[1] - a[1]) * f };
    }
    case 'circle': {
      const a = -Math.PI / 2 + t * Math.PI * 2;
      return { x: p.cx + p.r * Math.cos(a), y: p.cy + p.r * Math.sin(a) };
    }
    case 'rect': {
      const per = 2 * (p.w + p.h);
      let d = t * per;
      if (d <= p.w) return { x: p.x + d, y: p.y };
      d -= p.w;
      if (d <= p.h) return { x: p.x + p.w, y: p.y + d };
      d -= p.h;
      if (d <= p.w) return { x: p.x + p.w - d, y: p.y + p.h };
      d -= p.w;
      return { x: p.x, y: p.y + p.h - d };
    }
    case 'arc': {
      const a = ((p.a0 + (p.a1 - p.a0) * t) * Math.PI) / 180;
      return { x: p.cx + p.r * Math.cos(a), y: p.cy + p.r * Math.sin(a) };
    }
    default:
      return { x: 50, y: 50 };
  }
}
