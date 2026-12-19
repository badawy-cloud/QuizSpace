import React from 'react';
import { createRoot } from 'react-dom/client';
import './index.css';
import WhiteboardPlayer from './components/whiteboard/WhiteboardPlayer';
import { validateAiLesson } from './lib/whiteboard/lessonDrafts';
import { ensureBoardFonts } from './lib/whiteboard/textMetrics';
import type { WhiteboardLesson } from './lib/whiteboard/lessonSchema';

const raw = {
  schema_version: 1,
  id: 'harness',
  title: 'قانون أوم',
  lang: 'ar',
  steps: [
    {
      id: 's1',
      title: 'قانون أوم: العلاقة بين الكميات الثلاث',
      narration: 'قانون أوم يربط الجهد والتيار والمقاومة بمعادلة واحدة.',
      nodes: [
        { id: 'n1', type: 'text', x: 640, y: 100, text: 'خلاصة', fontSize: 60, color: 'primary', align: 'center' },
        { id: 'n2', type: 'text', x: 180, y: 250, text: 'مستمر: اتجاه واحد', fontSize: 60, color: 'success', align: 'start' },
        { id: 'n3', type: 'text', x: 180, y: 428, text: 'متردد: يتبدل', fontSize: 60, color: 'danger', align: 'start' },
        { id: 'n4', type: 'icon', x: 600, y: 130, w: 130, h: 130, name: 'cell', color: 'ink' },
        { id: 'n5', type: 'icon', x: 1090, y: 280, w: 130, h: 130, name: 'atom', color: 'ink' },
      ],
    },
  ],
  metadata: { source: 'ai', status: 'draft' },
};

function Harness({ lesson, report }: { lesson: WhiteboardLesson; report: unknown }) {
  return (
    <div style={{ padding: 16, background: '#fff' }}>
      <div id="report" style={{ fontFamily: 'monospace', fontSize: 11, whiteSpace: 'pre-wrap', direction: 'ltr', textAlign: 'left' }}>
        {JSON.stringify(report)}
      </div>
      <WhiteboardPlayer lesson={lesson} />
    </div>
  );
}

void (async () => {
  await ensureBoardFonts();
  const checked = validateAiLesson(raw);
  const root = createRoot(document.getElementById('root')!);
  if (!checked.lesson) {
    root.render(<pre id="report">{JSON.stringify(checked.errors)}</pre>);
    return;
  }
  root.render(
    <Harness
      lesson={checked.lesson}
      report={{ warnings: checked.warnings, nodes: checked.lesson.steps[0].nodes.map(n => ({ id: n.id, type: n.type, text: n.text, x: n.x, y: n.y, fontSize: n.fontSize, x2: n.x2, y2: n.y2 })) }}
    />,
  );
})();
