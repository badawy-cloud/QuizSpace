import { describe, expect, it } from 'vitest';
import { buildIndex, pickStickers, type LibraryRow } from './stickerPicker';
import type { WhiteboardLesson } from './lessonSchema';

const rows: LibraryRow[] = [
  ['apple.svg', 'apple', 'تفاحة فاكهة'],
  ['pear.svg', 'pear', 'كمثرى فاكهة'],
  ['rocket.svg', 'rocket', 'صاروخ فضاء'],
];
const mk = (id: string, text: string, narration = ''): WhiteboardLesson['steps'][number] => ({
  id, title: id, narration,
  nodes: [
    { id: 't', type: 'text', x: 600, y: 200, text, fontSize: 32, color: 'ink' },
    { id: 's', type: 'sticker', name: 'x', x: 600, y: 260, w: 100, h: 100, color: 'ink' },
  ],
} as never);

describe('pickStickers', () => {
  it('matches the sentence and never repeats a picture', () => {
    const lesson = { steps: [mk('a', 'التفاحة تسقط'), mk('b', 'التفاحة الحمراء مرة أخرى'), mk('c', 'ينطلق الصاروخ إلى الفضاء')] } as unknown as WhiteboardLesson;
    const picks = pickStickers(lesson, buildIndex([...rows, ...Array.from({ length: 400 }, (_, i): LibraryRow => [`f${i}.svg`, 'x', `كلمه${i} شائع`])]));
    expect(picks.get('a:s')).toBe('apple.svg');
    expect(picks.get('b:s')).not.toBe('apple.svg');
    expect(picks.get('c:s')).toBe('rocket.svg');
  });
  it('uses the English keyword from the model', () => {
    const lesson = { steps: [mk('a', 'سحب النموذج')] } as unknown as WhiteboardLesson;
    (lesson.steps[0].nodes[1] as { keyword?: string }).keyword = 'rocket';
    const idx = buildIndex([...rows, ...Array.from({ length: 400 }, (_, i): LibraryRow => [`f${i}.svg`, 'x', `كلمه${i} شائع`])]);
    expect(pickStickers(lesson, idx).get('a:s')).toBe('rocket.svg');
  });
});
