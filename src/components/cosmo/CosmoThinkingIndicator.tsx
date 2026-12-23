import React from 'react';
import { AlertCircle, Check, Loader2 } from 'lucide-react';
import type { OrbState } from 'thinking-orbs';
import { CosmoMascot } from '../mascot/CosmoMascot';
import ThoughtLine from '../reactbits/ThoughtLine';
import { CosmoPalette } from './CosmoPalette';
import { AssistantAvatar } from './CosmoAvatar';
import { CosmoTypewriter } from './CosmoTypewriter';
import { toolRunningLabel } from './cosmoToolLabels';
import type { CosmoToolChip } from './CosmoToolChips';

const ASSISTANT_NAME_AR = 'كوزمو AI';
const ACCENT = '#007472';
const ACCENT_CYAN = '#2AC3BB';

/* ─── Streaming response row ───────── */
export function StreamingRow({ text, theme, onReveal }: { text: string; theme: CosmoPalette; onReveal?: (length: number) => void }) {
  return (
    <div className="flex items-start gap-4 max-w-3xl">
      <AssistantAvatar state="thinking" />
      <div className="flex-1 min-w-0">
        <p className="text-sm font-semibold mb-2 flex items-center gap-2" style={{ color: theme.FG }}>
          <span>{ASSISTANT_NAME_AR}</span>
          <span className="text-xs px-2 py-0.5 rounded-full font-semibold bg-[#007472]/15 text-[#007472] dark:bg-[#2AC3BB]/15 dark:text-[#2AC3BB] border border-[#2AC3BB]/30 motion-safe:animate-pulse">
            جاري الكتابة...
          </span>
        </p>
        <div className="min-w-0 px-0.5 sm:px-1" style={{ background: 'transparent' }}>
          <CosmoTypewriter fullText={text} theme={theme} isStreaming={true} onReveal={onReveal} />
        </div>
      </div>
    </div>
  );
}

/* ─── Waiting row ────────────────────────────────────────
   What a member sees while Cosmo works: the ball, the live thought line, and one row per step
   that has actually run. No card, no border, no background - the ball and the words only.
   Every task here comes from a real event (an attachment being read, a tool call), never from a
   plan written before the request started. */

export interface WaitingTask {
  key: string;
  label: string;
  status: 'running' | 'done' | 'error';
}

/** The steps a request has actually taken so far, in order, newest last. */
export function waitingTasks({
  chips = [],
  attachmentName,
  isAr,
}: {
  chips?: CosmoToolChip[];
  attachmentName?: string | null;
  isAr: boolean;
}): WaitingTask[] {
  const tasks: WaitingTask[] = [];
  const readTheFile = chips.some(chip => chip.name === 'ocr' || chip.name === 'read_file');
  if (attachmentName && !readTheFile) {
    tasks.push({
      key: 'attachment',
      label: isAr ? `بقرأ الملف: ${attachmentName}` : `Reading the file: ${attachmentName}`,
      status: 'running',
    });
  }
  chips.forEach((chip, i) => {
    tasks.push({
      key: `${chip.name}-${i}`,
      label: chip.status === 'running' ? toolRunningLabel(chip.name, isAr) : chip.label || chip.name,
      status: chip.status,
    });
  });
  return tasks;
}

export function ThinkingRow({
  isAr,
  theme,
  state = 'working',
  chips = [],
  attachmentName,
}: {
  isAr: boolean;
  theme: CosmoPalette;
  state?: OrbState;
  chips?: CosmoToolChip[];
  attachmentName?: string | null;
}) {
  // One line, in Cosmo's voice. The wait is a thought, not a system status: what it is doing
  // right now, and nothing it would have to take back when the answer lands.
  const labels: Record<OrbState, { ar: string; en: string }> = {
    working: { ar: 'كوزمو بيفكر…', en: 'Cosmo is thinking…' },
    searching: { ar: 'كوزمو بيدوّر على مصادر…', en: 'Cosmo is searching…' },
    solving: { ar: 'كوزمو بيحلل السؤال…', en: 'Cosmo is analyzing…' },
    listening: { ar: 'كوزمو بيسمع سؤالك…', en: 'Cosmo is listening…' },
    connecting: { ar: 'كوزمو بيربط الأفكار…', en: 'Cosmo is connecting ideas…' },
    weaving: { ar: 'كوزمو بيصيغ الشرح…', en: 'Cosmo is shaping the answer…' },
    composing: { ar: 'كوزمو بيكتب الرد…', en: 'Cosmo is writing…' },
    breathing: { ar: 'كوزمو بيراجع الرد…', en: 'Cosmo is checking…' },
    shaping: { ar: 'كوزمو بينسّق الإجابة…', en: 'Cosmo is laying it out…' },
  };
  const tasks = waitingTasks({ chips, attachmentName, isAr });
  const accent = theme.IS_DARK ? ACCENT_CYAN : ACCENT;

  return (
    <div className="flex items-start gap-4 max-w-3xl">
      <AssistantAvatar state="thinking" />
      <div className="flex-1 min-w-0">
        <p className="text-sm font-semibold mb-2" style={{ color: theme.FG }}>
          {ASSISTANT_NAME_AR}
        </p>
        <div className="flex items-start gap-2.5">
          <CosmoMascot state="thinking" size={76} />
          <div className="min-w-0 flex-1 pt-1.5">
            <ThoughtLine
              label={isAr ? labels[state].ar : labels[state].en}
              glyph="none"
              // A real colour, not `currentColor`: the shimmer paints the text with a gradient
              // built from --tl-color, and currentColor there resolves to the transparent the
              // shimmer itself sets, which leaves the line invisible.
              color={accent}
              collapsible={false}
              fontSize={14}
              working
            />
            {tasks.length > 0 && (
              <ul className="mt-2 flex flex-col gap-1.5" aria-live="polite" aria-label={isAr ? 'خطوات كوزمو' : 'Cosmo steps'}>
                {tasks.map(task => (
                  <li key={task.key} className="flex items-center gap-2 text-xs leading-5" style={{ color: task.status === 'running' ? theme.FG : theme.SUBTLE_TEXT }}>
                    {task.status === 'running' ? (
                      <Loader2 className="h-3 w-3 flex-none motion-safe:animate-spin" style={{ color: accent }} aria-hidden="true" />
                    ) : task.status === 'error' ? (
                      <AlertCircle className="h-3 w-3 flex-none text-rose-400" aria-hidden="true" />
                    ) : (
                      <Check className="h-3 w-3 flex-none" style={{ color: accent }} aria-hidden="true" />
                    )}
                    <span className="min-w-0">{task.label}</span>
                  </li>
                ))}
              </ul>
            )}
          </div>
        </div>
      </div>
    </div>
  );
}
