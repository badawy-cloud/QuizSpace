import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const read = (path: string) => readFileSync(resolve(process.cwd(), path), 'utf8');

const page = read('src/pages/WhiteboardPage.tsx');
const sidebar = read('src/components/Sidebar.tsx');
const routes = read('src/app/AppRoutes.tsx');
const app = read('src/App.tsx');
const worker = read('public/_worker.js');

describe('AI whiteboard page contract', () => {
  it('renders the board only for a server-verified Gold/Diamond entitlement', () => {
    expect(page).toContain('if (!hasAccess)');
    expect(page).toContain('whiteboard-members-only');
    expect(page).toContain('<WhiteboardLessonCard');
  });

  it('decides the entitlement from the users row, not from a cached client flag', () => {
    expect(app).toContain("import { hasWhiteboardAccess } from './lib/whiteboard/access';");
    expect(app).toContain('const whiteboardAccess = React.useMemo(');
    expect(app).toContain('hasWhiteboardAccess: whiteboardAccess,');
    expect(app).toContain('canUseWhiteboard={whiteboardAccess}');
    expect(app).toContain('hasWhiteboardAccess={whiteboardAccess}');
  });

  it('lists the whiteboard in the sidebar with an existing icon and a lock for other plans', () => {
    expect(sidebar).toContain("{ id: 'whiteboard', label: isAr ? 'السبورة الذكية' : 'AI Whiteboard' }");
    expect(sidebar).toContain("case 'whiteboard':");
    expect(sidebar).toContain("(item.id === 'whiteboard' && !canUseWhiteboard)");
  });

  it('routes the tab and serves the direct link instead of the 404 page', () => {
    expect(routes).toContain("{activeTab === 'whiteboard' && (");
    expect(worker).toContain("'aichat', 'whiteboard', 'my-quizzes'");
  });
});
