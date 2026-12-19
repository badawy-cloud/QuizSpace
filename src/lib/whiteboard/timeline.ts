import type { LessonStep, WhiteboardLesson, WhiteboardNode } from './lessonSchema';

export const MIN_STEP_MS = 2500;
const MS_PER_WORD = 420; // calm pace for Arabic narration at rate 1

export function estimateNarrationMs(text: string, rate = 1) {
  const words = text.trim().split(/\s+/).filter(Boolean).length;
  return Math.max(MIN_STEP_MS, Math.round((words * MS_PER_WORD) / Math.max(0.5, rate)));
}

export interface StepTiming {
  stepIndex: number;
  startMs: number;
  durationMs: number;
}

export interface Timeline {
  steps: StepTiming[];
  totalMs: number;
}

/** Pure drawing time a step needs so every node can be drawn without rushing. */
export function minDrawMs(step: LessonStep) {
  return 600 + step.nodes.reduce((sum, node) => sum + nodeWorkMs(node), 0);
}

/** How long a single node takes to draw on its own: text is written letter by letter, shapes in one stroke. */
export function nodeWorkMs(node: WhiteboardNode): number {
  if (node.type === 'text') return 300 + 45 * (node.text?.length ?? 0);
  if (node.type === 'sticker' || node.type === 'icon') return 900;
  return 620;
}

export function stepDurationMs(step: LessonStep, rate = 1) {
  return Math.max(estimateNarrationMs(step.narration, rate), minDrawMs(step));
}

export function buildTimeline(lesson: WhiteboardLesson, rate = 1): Timeline {
  let cursor = 0;
  const steps = lesson.steps.map((step, stepIndex) => {
    const durationMs = stepDurationMs(step, rate);
    const timing = { stepIndex, startMs: cursor, durationMs };
    cursor += durationMs;
    return timing;
  });
  return { steps, totalMs: cursor };
}

export function stepIndexAt(timeline: Timeline, tMs: number) {
  if (timeline.steps.length === 0) return 0;
  const t = Math.max(0, tMs);
  for (let i = timeline.steps.length - 1; i >= 0; i--) {
    if (t >= timeline.steps[i].startMs) return i;
  }
  return 0;
}

/** Nodes are drawn one after another across the first ~80% of the step. */
export function nodeProgress(step: LessonStep, nodeIndex: number, tInStepMs: number, durationMs: number) {
  const n = step.nodes.length;
  if (n === 0) return 0;
  const window = durationMs * 0.8;
  const slot = window / n;
  const start = slot * nodeIndex;
  const node = step.nodes[nodeIndex];
  // Long lines of text take longer than a short label, so every line is written at a readable pace.
  const drawMs = Math.min(3400, Math.max(520, Math.min(nodeWorkMs(node), slot * 1.9)));
  return Math.min(1, Math.max(0, (tInStepMs - start) / drawMs));
}

/**
 * What one node shows right now. A step the learner is looking at while paused - including the first
 * one on load, before any playback - is shown fully written: a blank board reads as a failure, not as
 * "press play". Try-mode is the one exception, where the step lands hidden on purpose.
 */
export function boardProgress(opts: {
  step: LessonStep;
  nodeIndex: number;
  index: number;
  stepIndex: number;
  tInStep: number;
  duration: number;
  reduced: boolean;
  playing: boolean;
  tryPending: number | null;
}): number {
  const { step, nodeIndex, index, stepIndex, tInStep, duration, reduced, playing, tryPending } = opts;
  if (index < stepIndex || reduced) return 1;
  if (!playing && tryPending !== index) return 1;
  return nodeProgress(step, nodeIndex, tInStep, duration);
}

export function visibleChars(node: WhiteboardNode, progress: number) {
  const len = node.text?.length ?? 0;
  return Math.ceil(len * Math.min(1, Math.max(0, progress)));
}
