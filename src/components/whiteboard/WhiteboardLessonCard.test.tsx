// @vitest-environment jsdom
import React from 'react';
import { describe, expect, it, vi, beforeEach } from 'vitest';
import { render, screen, fireEvent, waitFor, cleanup } from '@testing-library/react';
import { SAMPLE_LESSONS } from '../../lib/whiteboard/sampleLessons';

const lessonOf = (title: string, steps: number) => ({
  schema_version: 1,
  id: `ai-${title}`,
  title,
  lang: 'ar',
  metadata: { source: 'ai', status: 'draft' },
  steps: Array.from({ length: steps }, (_, i) => ({
    id: `s${i + 1}`,
    title: `خطوة ${i + 1}`,
    narration: 'شرح.',
    nodes: [{ id: `n${i}`, type: 'text', x: 640, y: 100, text: `سطر ${i + 1}`, fontSize: 40, color: 'ink', align: 'center' }],
  })),
});

// What the writer returns for the next generation, in order.
const queue: Array<{ title: string; steps: number } | 'fail'> = [];
// A file generation that never answers, so the card stays in its "a part is being written" state.
let fileGeneration: Promise<never> | null = null;

vi.mock('../../services/aiWorkerClient', () => ({
  streamWhiteboardLesson: async (_topic: string, _lang: string, _steps: number, _file: unknown, handlers: any) => {
    const next = queue.shift();
    if (!next || next === 'fail') throw new Error('writer failed');
    const lesson = lessonOf(next.title, next.steps);
    handlers.onHeader(lesson.title.includes('بلا ترويسة') ? {} : { schema_version: 1, title: lesson.title, lang: 'ar', metadata: lesson.metadata });
    for (const st of lesson.steps) handlers.onStep(st);
    return { model: 'test' };
  },
  generateWhiteboardLesson: async () => {
    if (fileGeneration) return fileGeneration as never;
    throw new Error('one-shot must not be reached');
  },
  planLessonParts: async () => ({ partCount: 3, totalChars: 3000, parts: [{ index: 1, startChar: 0, coveredChars: 1000 }] }),
  askWhiteboardQuestion: async () => ({ step: {} }),
}));

vi.mock('../../lib/whiteboard/textMetrics', () => ({ ensureBoardFonts: async () => {} }));

vi.mock('../../services/whiteboardLibrary', () => ({
  currentAccountId: async () => 'u-test',
  deleteServerLesson: async () => {},
  syncLessonToServer: async () => {},
  syncLibraryFromServer: async () => null,
}));

vi.mock('../../lib/whiteboard/lessonDrafts', async () => {
  const actual = await vi.importActual<any>('../../lib/whiteboard/lessonDrafts');
  return {
    ...actual,
    loadSavedLessons: () => [],
    saveReviewedLesson: () => [],
    removeSavedLesson: () => [],
    setLessonLibraryAccount: () => {},
    // The writer's output is already trusted here; this test is about which lesson reaches the board.
    validateAiLesson: (raw: any) => ({ ok: true, lesson: { ...raw, metadata: raw.metadata ?? { source: 'ai', status: 'draft' } }, errors: [] }),
  };
});

vi.mock('../../lib/whiteboard/access', () => ({ canGenerateWhiteboardLesson: () => true }));

// The board itself measures a real canvas, so the player is stubbed to what the card hands it.
vi.mock('./WhiteboardPlayer', () => ({
  default: ({ lesson }: { lesson: any }) => (
    <div data-testid="board">{lesson.title}|{lesson.steps.length}</div>
  ),
}));

import { WhiteboardLessonCard } from './WhiteboardLessonCard';

const generate = async (topic: string) => {
  const input = screen.getByLabelText('موضوع الدرس');
  fireEvent.change(input, { target: { value: topic } });
  fireEvent.click(screen.getByText('ولّد درسًا بالذكاء الاصطناعي'));
};

describe('WhiteboardLessonCard board', () => {
  beforeEach(() => { queue.length = 0; cleanup(); });

  it('shows the lesson the user just generated, not the previous one', async () => {
    queue.push({ title: 'الدرس الأول', steps: 3 }, { title: 'الدرس الثاني', steps: 3 });
    render(<WhiteboardLessonCard lang="ar" isPremium defaultOpen />);

    await generate('موضوع أول');
    await waitFor(() => expect(screen.getByTestId('board').textContent).toBe('الدرس الأول|3'));

    await generate('موضوع ثان');
    await waitFor(() => expect(screen.getByTestId('board').textContent).toBe('الدرس الثاني|3'));
  });

  it('never leaves another lesson on the board when a generation produces too few steps', async () => {
    queue.push({ title: 'الدرس الأول', steps: 3 }, { title: 'درس ناقص', steps: 2 });
    render(<WhiteboardLessonCard lang="ar" isPremium defaultOpen />);

    await generate('موضوع أول');
    await waitFor(() => expect(screen.getByTestId('board').textContent).toBe('الدرس الأول|3'));

    await generate('موضوع ثان');
    await waitFor(() => expect(screen.getByTestId('whiteboard-generate-failed')).toBeTruthy());
    // The old code silently dropped the board back to the first sample lesson.
    expect(screen.queryByText(new RegExp(SAMPLE_LESSONS[0].title))).toBeNull();
    expect(screen.queryByTestId('board')).toBeNull();
  });

  it('keeps a lesson whose streamed header arrived empty', async () => {
    queue.push({ title: 'درس بلا ترويسة', steps: 3 });
    render(<WhiteboardLessonCard lang="ar" isPremium defaultOpen />);
    await generate('موضوع ثالث');
    // With no header the first step's title stands in for the lesson title; what matters is that the
    // lesson is kept instead of every step failing on a missing title.
    await waitFor(() => expect(screen.getByTestId('board').textContent).toBe('خطوة 1|3'));
  });

  it('says a sample lesson is an example, not the lesson that was asked for', async () => {
    render(<WhiteboardLessonCard lang="ar" isPremium defaultOpen />);
    expect(screen.getByTestId('whiteboard-sample-label').textContent).toContain('مثال');
  });

  it('shows only the skeleton while a file part is being written, with no sample title or label', async () => {
    fileGeneration = new Promise<never>(() => {});
    render(<WhiteboardLessonCard lang="ar" isPremium defaultOpen />);
    // Before the file is picked, the sample is on the board and says so.
    expect(screen.getByTestId('whiteboard-sample-label')).toBeTruthy();

    const input = document.querySelector('input[type=file]') as HTMLInputElement;
    fireEvent.change(input, { target: { files: [new File(['حقيقة أولى عن مصر'], 'egypt.txt', { type: 'text/plain' })] } });
    await waitFor(() => expect(screen.getByTestId('lesson-file-chip')).toBeTruthy());

    fireEvent.click(screen.getByText('ولّد درسًا بالذكاء الاصطناعي'));
    await waitFor(() => expect(screen.getByTestId('whiteboard-generating-skeleton')).toBeTruthy());
    // No other subject's heading sits where the answer will appear: no picker row, no sample label.
    expect(screen.queryByTestId('whiteboard-sample-label')).toBeNull();
    expect(screen.queryByRole('combobox')).toBeNull();
    expect(screen.queryByText(new RegExp(SAMPLE_LESSONS[0].title))).toBeNull();
    fileGeneration = null;
  });
});
