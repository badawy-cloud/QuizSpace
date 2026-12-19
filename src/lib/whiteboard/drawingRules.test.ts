import { describe, expect, it } from 'vitest';
import { asTextStep, drawingsOutsideBox, dropClosedBorders, hasArrowhead, isSummaryStep, needsArrow, openStrokes, repeatsEarlierDrawing, stripOrphanArrows, summaryAsText, isLocationStep, missingMapElements, stripUnjustifiedDrawings } from './drawingRules';

const mapPath = { type: 'path', d: 'M 60 148 L 432 148 M 245 615 C 255 520 230 430 248 350 M 245 235 C 210 215 175 195 150 182' };
const seaName = { type: 'text', text: 'البحر المتوسط' };
const riverOnly = { type: 'path', d: 'M 70 300 C 140 290 200 310 260 300 C 320 290 380 310 430 300' };

describe('a location step is checked for the elements that make it a map', () => {
  it('knows a location step from a step that merely mentions the Nile', () => {
    expect(isLocationStep({ title: 'موقع مصر القديمة', narration: 'مصر تقع على ضفاف النيل.' })).toBe(true);
    expect(isLocationStep({ title: 'أهمية النيل', narration: 'النيل مصدر مياه الشرب وطريق تجارة.' })).toBe(false);
    expect(isLocationStep({ title: 'Where is Egypt?', narration: 'Egypt is on the Nile.' })).toBe(true);
  });

  it('names what a map is missing, element by element', () => {
    expect(missingMapElements({ nodes: [mapPath, seaName] })).toEqual([]);
    expect(missingMapElements({ nodes: [mapPath] })).toEqual(['the sea named in a text on the board']);
    expect(missingMapElements({ nodes: [{ type: 'ellipse', w: 160, h: 160 }, seaName] })).toEqual([
      'the Nile running from south to north',
      'the sea as its own straight line above the coast',
    ]);
  });

  it('turns a map that cannot carry its elements into a text step', () => {
    const step = { title: 'موقع مصر القديمة', nodes: [{ type: 'text', text: 'موقع مصر القديمة' }, { type: 'ellipse', w: 200, h: 200 }] };
    expect(asTextStep(step).nodes).toEqual([{ type: 'text', text: 'موقع مصر القديمة' }]);
  });
});

describe('a drawing that carries nothing is removed', () => {
  it('drops a single bare shape with nothing named on it', () => {
    const step = { title: 'الأرض السوداء', nodes: [{ type: 'text', text: 'الأرض السوداء' }, { type: 'ellipse', w: 160, h: 160 }] };
    const out = stripUnjustifiedDrawings(step);
    expect(out.removed).toHaveLength(1);
    expect(out.removed[0]).toContain('single ellipse');
    expect(out.step.nodes).toEqual([{ type: 'text', text: 'الأرض السوداء' }]);
  });

  it('drops a drawing an earlier step already showed', () => {
    const earlier = [{ title: 'فيضان النيل', nodes: [riverOnly] }];
    const step = { title: 'أهمية النيل', nodes: [{ type: 'text', text: 'أهمية النيل' }, { ...riverOnly }] };
    const out = stripUnjustifiedDrawings(step, earlier);
    expect(out.removed[0]).toContain('already showed');
    expect(out.step.nodes).toEqual([{ type: 'text', text: 'أهمية النيل' }]);
  });

  it('keeps a drawing that is new and not a bare shape', () => {
    const step = { title: 'أهمية النيل', nodes: [{ type: 'text', text: 'أهمية النيل' }, { type: 'path', d: 'M 100 260 C 160 240 200 300 260 280' }] };
    const out = stripUnjustifiedDrawings(step, [{ nodes: [riverOnly] }]);
    expect(out.removed).toEqual([]);
    expect(out.step.nodes).toHaveLength(2);
  });

  it('drops the same shape minus a line, which is how a summary repeats a map', () => {
    const map = { type: 'path', d: 'M 60 190 L 432 190 M 70 220 C 160 212 330 212 420 220 C 412 350 370 520 340 620 C 260 632 170 632 150 620 C 110 490 76 350 70 220 Z M 245 618 C 255 530 230 450 248 380' };
    const landOnly = { type: 'path', d: 'M 70 220 C 160 212 330 212 420 220 C 412 350 370 520 340 620 C 260 632 170 632 150 620 C 110 490 76 350 70 220 Z' };
    const out = stripUnjustifiedDrawings({ title: 'خلاصة', nodes: [{ type: 'text', text: 'خلاصة' }, landOnly] }, [{ title: 'موقع مصر القديمة', nodes: [map] }]);
    expect(out.removed).toHaveLength(1);
    expect(out.removed[0]).toContain('already showed');
    expect(out.step.nodes).toEqual([{ type: 'text', text: 'خلاصة' }]);
  });

  it('keeps the sea and the river when a closed border shares their path', () => {
    const onePath = { type: 'path', d: 'M 60 190 L 432 190 M 245 618 C 255 530 230 450 248 380 M 70 220 C 160 212 330 212 420 220 C 412 350 370 520 340 620 Z' };
    const out = dropClosedBorders({ title: 'موقع مصر القديمة', nodes: [onePath, seaName] });
    expect(out.removed).toHaveLength(1);
    expect(out.removed[0]).toContain('invented border');
    expect(out.step.nodes).toHaveLength(2);
    expect(out.step.nodes[0].d).not.toMatch(/z/i);
    expect(out.step.nodes[0].d).toContain('M 60 190 L 432 190');
    expect(out.step.nodes[0].d).toContain('M 245 618');
    expect(openStrokes('M 1 1 L 2 2 Z')).toBe('');
  });

  it('drops a path that is nothing but a closed border', () => {
    const border = { type: 'path', d: 'M 70 220 C 160 212 330 212 420 220 C 412 350 370 520 340 620 Z' };
    const out = dropClosedBorders({ title: 'موقع مصر القديمة', nodes: [border, mapPath] });
    expect(out.step.nodes).toEqual([mapPath]);
  });
  
  it('catches the same river and delta drawn again at another scale and place', () => {
    const first = { type: 'path', d: 'M 245 618 C 255 530 230 450 248 380 C 258 330 236 300 245 275 M 245 275 C 210 255 175 235 150 222 M 245 275 L 245 220 M 245 275 C 285 255 315 235 340 222' };
    const again = { type: 'path', d: 'M 245 480 C 253 400 236 330 245 280 M 245 280 C 214 262 186 246 160 232 M 245 280 L 245 230 M 245 280 C 276 262 304 246 330 232' };
    expect(repeatsEarlierDrawing(again, [{ nodes: [first] }])).toBe(true);
  });

  it('leaves a different drawing alone', () => {
    const river = { type: 'path', d: 'M 245 618 C 255 530 230 450 248 380 C 258 330 236 300 245 275 M 245 275 C 210 255 175 235 150 222 M 245 275 L 245 220 M 245 275 C 285 255 315 235 340 222' };
    const temple = { type: 'path', d: 'M 130 300 L 130 560 M 190 300 L 190 560 M 250 300 L 250 560 M 310 300 L 310 560 M 100 300 L 340 300 M 85 275 L 355 275' };
    expect(repeatsEarlierDrawing(temple, [{ nodes: [river] }])).toBe(false);
  });
  
  it('turns a summary into a text step and keeps a map summary drawn', () => {
    const colonnade = { type: 'path', d: 'M 150 300 L 150 560 M 210 300 L 210 560 M 270 300 L 270 560 M 120 300 L 340 300' };
    const summary = { intent: 'summary', title: 'خلاصة: النيل يمنح الحياة', nodes: [{ type: 'text', text: 'خلاصة' }, { type: 'text', text: 'الفيضان يجلب الطمي' }, colonnade] };
    expect(isSummaryStep(summary)).toBe(true);
    const out = summaryAsText(summary);
    expect(out.removed).toHaveLength(1);
    expect(out.removed[0]).toContain('names nothing');
    expect(out.step.nodes).toEqual([{ type: 'text', text: 'خلاصة' }, { type: 'text', text: 'الفيضان يجلب الطمي' }]);

    const mapSummary = { intent: 'summary', title: 'خلاصة: موقع مصر', narration: 'أين تقع مصر على الخريطة', nodes: [{ type: 'text', text: 'موقع مصر' }, mapPath] };
    expect(summaryAsText(mapSummary).removed).toHaveLength(0);
  });
  
  it('finds an arrowhead and asks a process board for one', () => {
    const chain = { type: 'path', d: 'M 250 210 L 250 300 M 228 272 L 250 300 M 272 272 L 250 300 M 250 380 L 250 470 M 228 442 L 250 470 M 272 442 L 250 470' };
    const labels = [
      { type: 'text', text: 'الشمس تسخن الماء', align: 'start' },
      { type: 'text', text: 'يتحول إلى بخار', align: 'start' },
    ];
    expect(hasArrowhead([chain])).toBe(true);
    const plain = { type: 'path', d: 'M 150 300 L 150 560 M 210 300 L 210 560 M 270 300 L 270 560' };
    expect(hasArrowhead([plain])).toBe(false);
    const process = { title: 'يتحول الماء إلى بخار', narration: 'الشمس تسخن الماء ثم يتحول إلى بخار', nodes: [...labels, plain] };
    expect(needsArrow(process)).toBe(true);
    // An arrow has to join two things: on its own it is decoration, so the board still goes back.
    expect(needsArrow({ ...process, nodes: [...labels, chain] })).toBe(true);
    const cloud = { type: 'rectangle', x: 226, y: 190, w: 48, h: 28 };
    const sea = { type: 'rectangle', x: 226, y: 296, w: 48, h: 20 };
    expect(needsArrow({ ...process, nodes: [...labels, cloud, sea, chain] })).toBe(false);
    expect(stripOrphanArrows({ ...process, nodes: [...labels, chain] }).removed).toHaveLength(1);
  });

  it('flags a drawing that leaves its rectangle', () => {
    const inside = { type: 'path', d: 'M 100 200 L 300 200 L 300 500' };
    const outside = { type: 'path', d: 'M 100 200 L 640 200' };
    expect(drawingsOutsideBox({ nodes: [inside] })).toBe(false);
    expect(drawingsOutsideBox({ nodes: [outside] })).toBe(true);
  });
  
  it('reads an arrow drawn with line primitives as an arrow', () => {
    const shaft = { type: 'line', x: 250, y: 200, x2: 250, y2: 400 };
    const headA = { type: 'line', x: 250, y: 400, x2: 220, y2: 350 };
    const headB = { type: 'line', x: 250, y: 400, x2: 280, y2: 350 };
    expect(hasArrowhead([shaft, headA, headB])).toBe(true);
    expect(hasArrowhead([shaft])).toBe(false);
  });
  });
