/**
 * Rasterise a live DOM node with the browser's own renderer.
 *
 * html2canvas cannot read this app's colours: Tailwind v4 emits oklch(), which its parser rejects,
 * so it either throws or paints nothing. Cloning the node into an SVG foreignObject hands the
 * rendering back to the browser, which knows oklch, the glass backgrounds and Arabic shaping.
 *
 * Two things a detached SVG image cannot do: load external stylesheets or load font files. So the
 * page's CSS is collected (font families the node actually uses only, with their files inlined as
 * data URLs) and carried inside the foreignObject.
 */

const fontCache = new Map<string, string>();
let cssCache: Promise<string> | null = null;

function walk(rules: CSSRuleList, visit: (rule: CSSRule) => void) {
  for (const rule of Array.from(rules)) {
    visit(rule);
    const nested = (rule as CSSGroupingRule).cssRules;
    if (nested) walk(nested, visit);
  }
}

function usedFamilies(node: HTMLElement): Set<string> {
  const families = new Set<string>();
  const read = (el: Element) => {
    const family = getComputedStyle(el).fontFamily || '';
    for (const part of family.split(',')) {
      const name = part.trim().replace(/^["']|["']$/g, '').toLowerCase();
      if (name) families.add(name);
    }
  };
  read(node);
  node.querySelectorAll('*').forEach(read);
  return families;
}

async function toDataUrl(url: string): Promise<string> {
  const cached = fontCache.get(url);
  if (cached) return cached;
  const response = await fetch(url);
  const blob = await response.blob();
  const data = await new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result));
    reader.onerror = () => reject(new Error('read failed'));
    reader.readAsDataURL(blob);
  });
  fontCache.set(url, data);
  return data;
}

async function collectCss(node: HTMLElement): Promise<string> {
  if (!cssCache) {
    cssCache = (async () => {
      const families = usedFamilies(node);
      const kept: string[] = [];
      const fontRules: CSSFontFaceRule[] = [];
      for (const sheet of Array.from(document.styleSheets)) {
        let rules: CSSRuleList;
        try {
          rules = sheet.cssRules;
        } catch {
          continue;
        }
        walk(rules, rule => {
          if (rule.type === CSSRule.FONT_FACE_RULE) fontRules.push(rule as CSSFontFaceRule);
          else if (rule.type === CSSRule.STYLE_RULE || rule.type === CSSRule.KEYFRAMES_RULE) kept.push(rule.cssText);
        });
      }
      const faces: string[] = [];
      for (const face of fontRules) {
        const family = (face.style.getPropertyValue('font-family') || '').replace(/^["']|["']$/g, '').toLowerCase();
        if (family && !families.has(family)) continue;
        let text = face.cssText;
        const urls = text.match(/url\((['"]?)([^'")]+)\1\)/g) || [];
        for (const token of urls) {
          const raw = token.replace(/^url\((['"]?)/, '').replace(/(['"]?)\)$/, '');
          if (raw.startsWith('data:')) continue;
          try {
            const data = await toDataUrl(new URL(raw, document.baseURI).toString());
            text = text.split(token).join(`url("${data}")`);
          } catch {
            /* a face that cannot be inlined is dropped below if it has no usable source */
          }
        }
        faces.push(text);
      }
      return [...faces, ...kept].join('\n');
    })();
  }
  return cssCache;
}

/** The background colours behind a node, outermost first, so the snapshot is not transparent. */
function backgroundStack(node: HTMLElement): string[] {
  const stack: string[] = [];
  let element: HTMLElement | null = node;
  while (element) {
    const colour = getComputedStyle(element).backgroundColor;
    if (colour && colour !== 'transparent' && !/^rgba\(0, 0, 0, 0\)$/.test(colour)) stack.unshift(colour);
    element = element.parentElement;
  }
  if (!stack.length) stack.push('#ffffff');
  return stack;
}

export async function captureNodePng(node: HTMLElement, scale = 1): Promise<string> {
  const rect = node.getBoundingClientRect();
  const width = Math.max(1, Math.round(rect.width));
  const height = Math.max(1, Math.round(rect.height));
  const css = await collectCss(node);
  const clone = node.cloneNode(true) as HTMLElement;
  clone.setAttribute('xmlns', 'http://www.w3.org/1999/xhtml');
  clone.style.width = `${width}px`;
  clone.style.height = `${height}px`;
  clone.style.margin = '0';
  const body = new XMLSerializer().serializeToString(clone);
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}"><foreignObject x="0" y="0" width="${width}" height="${height}"><style>${`<![CDATA[${css}]]>`}</style>${body}</foreignObject></svg>`;
  const url = `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`;
  const image = new Image();
  await new Promise<void>((resolve, reject) => {
    image.onload = () => resolve();
    image.onerror = () => reject(new Error('node render failed'));
    image.src = url;
  });
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(width * scale);
  canvas.height = Math.round(height * scale);
  const ctx = canvas.getContext('2d');
  if (!ctx) throw new Error('no 2d context');
  ctx.scale(scale, scale);
  // A transparent snapshot reads as black under the ice, so the card's real background stack is
  // painted in first: every ancestor's background colour, outermost to innermost.
  for (const colour of backgroundStack(node)) {
    ctx.fillStyle = colour;
    ctx.fillRect(0, 0, width, height);
  }
  ctx.drawImage(image, 0, 0);
  return canvas.toDataURL('image/png');
}
