/** Art for the 10 level divisions: a poster, a looping clip and a whiteboard sticker that conveys the idea. */
export interface DivisionArt {
  division: number;
  sticker: string; // whiteboard sticker code (public/whiteboard/stickers)
  placeAr: string;
  placeEn: string;
  ideaAr: string;
  ideaEn: string;
}

export const DIVISION_ART: readonly DivisionArt[] = [
  { division: 1, sticker: '1F9ED', placeAr: 'شاطئ البداية', placeEn: 'Starting Beach', ideaAr: 'بوصلتك الأولى: اكتشف الاختبارات وابدأ الرحلة.', ideaEn: 'Your first compass: explore quizzes and start the journey.' },
  { division: 2, sticker: '1F4DA', placeAr: 'مكتبة الباحثين', placeEn: 'Scholars Library', ideaAr: 'كتب ودروس كتير: المذاكرة بقت عادة.', ideaEn: 'Books and lessons: studying becomes a habit.' },
  { division: 3, sticker: '1F6E1', placeAr: 'ساحة التحديات', placeEn: 'Challenge Arena', ideaAr: 'درع الشجاعة: اتحدى أصحابك وكمّل السلسلة.', ideaEn: 'Shield of courage: duel friends and keep your streak.' },
  { division: 4, sticker: '1F52D', placeAr: 'مرصد النجوم', placeEn: 'Star Observatory', ideaAr: 'تلسكوب بيشوف بعيد: تحليل أعمق لمستواك.', ideaEn: 'A telescope that sees far: deeper insight into your level.' },
  { division: 5, sticker: '1F989', placeAr: 'عش البومة الحكيمة', placeEn: 'Wise Owl Nest', ideaAr: 'الحكمة: فهم عميق مش حفظ وبس.', ideaEn: 'Wisdom: deep understanding, not only memorizing.' },
  { division: 6, sticker: '1F3DB', placeAr: 'صرح الأكاديمية', placeEn: 'Academy Hall', ideaAr: 'سيد الأكاديمية: مكانتك بين الكبار.', ideaEn: 'Academy master: your place among the greats.' },
  { division: 7, sticker: '2694', placeAr: 'قلعة القادة', placeEn: 'Commanders Keep', ideaAr: 'سيف القيادة: ابنِ فريقك وقُد الفصل.', ideaEn: 'Sword of command: build your team and lead the class.' },
  { division: 8, sticker: '1F9E0', placeAr: 'حديقة العقول', placeEn: 'Mind Garden', ideaAr: 'عقل بيحمي المعرفة ويشاركها مع غيره.', ideaEn: 'A mind that guards knowledge and shares it.' },
  { division: 9, sticker: '1FA90', placeAr: 'مدار الكواكب', placeEn: 'Planet Orbit', ideaAr: 'حاكم المجرة: كل مجال ليه كوكب عندك.', ideaEn: 'Galactic overlord: every subject is a planet of yours.' },
  { division: 10, sticker: '1F3C6', placeAr: 'قمة الأسطورة', placeEn: 'Legend Summit', ideaAr: 'الكأس الأخير: أسطورة المنصة.', ideaEn: 'The final trophy: legend of the platform.' },
];

import { ART_BG } from './artColors';
/** Flat background colour of a poster/clip (same colour as the video), keyed 'level-N' or a theme name. */
export const artBg = (key: string): string => ART_BG[key] ?? '#0a2c2c';

const base = () => (typeof import.meta !== 'undefined' ? import.meta.env.BASE_URL : '/');
export const levelPosterUrl = (division: number) => `${base()}levels/poster-${division}.svg`;
export const levelVideoUrl = (division: number) => `${base()}levels/video/level-${division}.mp4`;
export const levelStickerUrl = (code: string) => `${base()}whiteboard/stickers/${code}.svg`;

export type ThemeArt = 'arcade' | 'rewards' | 'create' | 'welcome';
export const themePosterUrl = (name: ThemeArt) => `${base()}art/${name}.svg`;
export const themeVideoUrl = (name: ThemeArt) => `${base()}art/video/${name}.mp4`;
