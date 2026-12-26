'use client';

import { forwardRef, useEffect, useImperativeHandle, useRef } from 'react';
import type { ReactNode } from 'react';
import { createLiquid } from './fluid';
import type { Liquid } from './fluid';

export type TransitionEffect = 'liquid' | 'melt' | 'pixels' | 'ink' | 'slices';
export type TransitionFill = 'color' | 'image';

export interface TransitionOrigin {
  clientX: number;
  clientY: number;
}

export interface RunOptions {
  origin?: TransitionOrigin | Element | null;
  direction?: 'forward' | 'back';
  effect?: TransitionEffect;
}

export interface ShaderTransitionHandle {
  run: (update: () => void | Promise<void>, options?: RunOptions) => Promise<void>;
}

export interface ShaderTransitionProps {
  children?: ReactNode;
  effect?: TransitionEffect;
  colors?: [string, string];
  fill?: TransitionFill;
  image?: string;
  duration?: number;
  layerDelay?: number;
  softness?: number;
  depth?: number;
  className?: string;
}

const EFFECTS: Record<TransitionEffect, number> = { liquid: 0, melt: 1, pixels: 2, ink: 3, slices: 4 };

const VERTEX = `#version 300 es
const vec2 corners[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
void main() {
  gl_Position = vec4(corners[gl_VertexID], 0.0, 1.0);
}`;

const LOBE = 0.32;
const RUSH = 1.7;

const FRAGMENT = `#version 300 es
precision highp float;
const float LOBE = ${LOBE.toFixed(3)};
const float RUSH = ${RUSH.toFixed(3)};
out vec4 outColor;
uniform vec2 uRes;
uniform float uQ;
uniform float uT;
uniform float uPhase;
uniform vec2 uOrigin;
uniform float uDir;
uniform vec3 uA;
uniform vec3 uB;
uniform float uTime;
uniform int uEffect;
uniform float uLag;
uniform float uSoft;
uniform sampler2D uImage;
uniform int uFill;
uniform float uPixel;
uniform vec2 uImageScale;
uniform sampler2D uWarp;
uniform int uSim;

const float PI = 3.14159265;

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

float noise(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * (3.0 - 2.0 * f);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float soft(vec2 p) {
  vec2 i = floor(p);
  vec2 f = fract(p);
  f = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
  return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
}

float fbm(vec2 p) {
  float v = 0.0;
  float a = 0.5;
  for (int i = 0; i < 5; i++) {
    v += a * noise(p);
    p = p * 2.03 + vec2(3.1, 1.7);
    a *= 0.5;
  }
  return v;
}

float swell(vec2 p, float layer) {
  float t = uTime * 0.16;
  vec2 a = p * 1.7 + vec2(layer * 3.7 + 1.3, t);
  vec2 b = mat2(0.8, -0.6, 0.6, 0.8) * p * 3.1 + vec2(-t * 1.2, layer * 5.1 + 4.2);
  return soft(a) * 0.65 + soft(b) * 0.35;
}

float sdRoundBox(vec2 p, vec2 b, float r) {
  vec2 q = abs(p) - b + r;
  return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

vec2 carried(vec2 uv) {
  vec2 shift = texture(uWarp, vec2(uv.x, 1.0 - uv.y)).xy;
  float size = max(length(shift), 1e-5);
  shift *= LOBE * tanh(size / LOBE) / size;
  return vec2(shift.x, -shift.y);
}

float field(vec2 uv, float q, float reveal, float layer) {
  float aspect = uRes.x / uRes.y;
  vec2 o = uOrigin;
  vec2 rel = vec2((uv.x - o.x) * aspect, uv.y - o.y);
  float d = length(rel);
  float far = length(vec2(max(o.x, 1.0 - o.x) * aspect, max(o.y, 1.0 - o.y)));
  if (uEffect == 0) {
    float lobe = LOBE;
    float body;
    if (uSim == 1) {
      body = q * (far + lobe + 0.05) - length(rel - carried(uv)) - 0.004;
    } else {
      float n = swell(vec2(uv.x * aspect, uv.y), layer) * (1.0 - exp(-d / 0.09));
      body = q * (far + lobe + 0.05) - lobe * 0.75 * n - d - 0.004;
    }
    return reveal < 0.5 ? body : -body;
  }
  if (uEffect == 1) {
    float x = uv.x * aspect;
    float y = uDir > 0.0 ? uv.y : 1.0 - uv.y;
    float body = fbm(vec2(x * 1.6, 3.7));
    float strand = pow(fbm(vec2(x * 7.0, 11.0)), 2.2);
    float drip = body * 0.55 + strand * 0.9;
    float front = q * 1.7 - 0.62 + drip * 0.5;
    return reveal < 0.5 ? front - y : y - front;
  }
  if (uEffect == 2) {
    float rows = 22.0;
    vec2 gp = vec2(uv.x * aspect, uv.y) * rows;
    vec2 id = floor(gp);
    vec2 f = fract(gp) - 0.5;
    vec2 c = (id + 0.5) / rows;
    float dist = length(c - vec2(o.x * aspect, o.y)) / (far + 0.001);
    float delay = dist * 0.6 + (fbm(id * 0.21) - 0.5) * 0.3 + 0.08;
    float local = clamp((q - delay) / 0.3, 0.0, 1.0);
    local = local * local * (3.0 - 2.0 * local);
    float size = reveal < 0.5 ? local : 1.0 - local;
    float corner = 0.5 * size * (1.0 - smoothstep(0.7, 1.0, size));
    return -sdRoundBox(f, vec2(0.5 * size * 1.06), corner) / rows;
  }
  if (uEffect == 3) {
    vec2 p = vec2(uv.x * aspect, uv.y) * 1.9;
    vec2 w = vec2(fbm(p + vec2(1.3, 7.1)), fbm(p + vec2(5.2, 1.3)));
    vec2 w2 = vec2(fbm(p + 2.2 * w + vec2(8.3, 2.8)), fbm(p + 2.2 * w + vec2(1.7, 9.2)));
    float n = fbm(p + 2.6 * w2);
    float v = n * 0.7 + (d / (far + 0.001)) * 0.45;
    return reveal < 0.5 ? q * 1.36 - v : v - q * 1.36 + 0.02;
  }
  float count = 7.0;
  float shear = 0.22;
  float xs = (uv.x + (1.0 - uv.y) * shear) / (1.0 + shear);
  float idx = floor(xs * count);
  float order = uDir > 0.0 ? idx : count - 1.0 - idx;
  float delay = order / count * 0.42;
  float local = clamp((q - delay) / 0.58, 0.0, 1.0);
  local = 1.0 - pow(1.0 - local, 2.2);
  float y = uDir > 0.0 ? uv.y : 1.0 - uv.y;
  float front = local * 1.18 - 0.16;
  return reveal < 0.5 ? front - y : y - front;
}

float speedOf(float q) {
  return sin(PI * clamp(q, 0.0, 1.0));
}

float coverage(float f, float q, float stretch) {
  float feather = uEffect == 3 ? 0.016 : 0.0;
  float blur = speedOf(q) * uSoft * (uEffect == 2 ? 0.0 : uEffect == 0 ? 0.005 : 0.012);
  float w = max(fwidth(f), 1e-5) * 0.75 + (blur + feather) * stretch;
  return smoothstep(-w, w, f);
}

void main() {
  vec2 frag = gl_FragCoord.xy;
  vec2 uv = vec2(frag.x / uRes.x, 1.0 - frag.y / uRes.y);
  float aspect = uRes.x / uRes.y;
  float px = uRes.y * uPixel;
  float lag = uLag;
  float qa;
  float qb;
  if (uPhase < 0.5) {
    qa = clamp(uQ / (1.0 - lag * 0.4), 0.0, 1.0);
    qb = clamp((uQ - lag) / (1.0 - lag), 0.0, 1.0);
  } else {
    qb = clamp(uQ / (1.0 - lag), 0.0, 1.0);
    qa = clamp((uQ - lag * 0.6) / (1.0 - lag * 0.6), 0.0, 1.0);
    if (uEffect == 2) qa = qb;
  }
  if (uEffect == 0) {
    float ta = uPhase < 0.5 ? uT / (1.0 - lag * 0.4) : (uT - lag * 0.6) / (1.0 - lag * 0.6);
    float tb = uPhase < 0.5 ? (uT - lag) / (1.0 - lag) : uT / (1.0 - lag);
    qa = pow(clamp(ta, 0.0, 1.0), RUSH);
    qb = pow(clamp(tb, 0.0, 1.0), RUSH);
  }
  float fa = field(uv, qa, uPhase, 0.0);
  float fb = field(uv, qb, uPhase, 1.0);
  float sa = 1.0;
  float sb = 1.0;
  if (uSim == 1 && uEffect == 0) {
    sa = clamp(length(vec2(dFdx(fa), dFdy(fa))) * uRes.y, 0.25, 4.0);
    sb = clamp(length(vec2(dFdx(fb), dFdy(fb))) * uRes.y, 0.25, 4.0);
  }
  float ca = coverage(fa, qa, sa);
  float cb = coverage(fb, qb, sb);
  float da = fa / sa;
  float db = fb / sb;
  float moving = step(0.001, qa) * step(qa, 0.999);
  float shadeA = exp(-max(-da, 0.0) * px / 46.0) * 0.32 * moving * (uEffect == 2 ? 0.0 : 1.0);
  float shadeB = exp(-max(-db, 0.0) * px / 22.0) * 0.3 * step(0.001, qb);
  float rim = exp(-pow(da * px / 1.1, 2.0)) * 0.28 * moving;
  vec2 drift = uSim == 1 ? carried(uv) * vec2(1.0 / aspect, 1.0) : vec2(0.0);

  vec3 a = mix(uA * (1.0 - shadeB), vec3(1.0), rim);
  vec3 b = uB;
  if (uFill == 1) {
    float zoom = 1.1 - 0.06 * (uPhase < 0.5 ? uQ : 1.0 + uQ);
    vec2 iuv = (uv - drift * 0.4 - 0.5) * uImageScale * zoom + 0.5;
    b = texture(uImage, iuv).rgb * 0.9;
  }

  vec3 col = a * ca * (1.0 - cb) + b * cb;
  float alpha = ca * (1.0 - cb) + cb;
  alpha += shadeA * (1.0 - alpha);

  col = clamp(col, 0.0, 1.0);
  outColor = vec4(min(col, vec3(alpha)), alpha);
}`;

const toRgb = (hex: string): [number, number, number] => {
  const value = hex.replace('#', '');
  const full = value.length === 3 ? value.replace(/./g, c => c + c) : value;
  const n = parseInt(full.slice(0, 6), 16);
  return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
};

const ease = (t: number) => (t < 0.5 ? 8 * t * t * t * t : 1 - Math.pow(-2 * t + 2, 4) / 2);

const frame = () => new Promise<void>(resolve => requestAnimationFrame(() => resolve()));

const ShaderTransition = forwardRef<ShaderTransitionHandle, ShaderTransitionProps>(
  (
    {
      children,
      effect = 'liquid',
      colors = ['#a855f7', '#120f17'],
      fill,
      image,
      duration = 3,
      layerDelay = 0.3,
      softness = 1,
      depth = 1,
      className = ''
    },
    ref
  ) => {
    const hostRef = useRef<HTMLDivElement>(null);
    const canvasRef = useRef<HTMLCanvasElement>(null);
    const contentRef = useRef<HTMLDivElement>(null);
    const mode: TransitionFill = fill || (image ? 'image' : 'color');
    const live = useRef({ effect, colors, duration, layerDelay, softness, mode, depth });
    live.current = { effect, colors, duration, layerDelay, softness, mode, depth };
    const engine = useRef<ShaderTransitionHandle | null>(null);

    useImperativeHandle(ref, () => ({
      run: (update, options) =>
        engine.current ? engine.current.run(update, options) : Promise.resolve(update()).then(() => {})
    }));

    useEffect(() => {
      const host = hostRef.current;
      const canvas = canvasRef.current;
      if (!host || !canvas) return undefined;
      const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
      const gl = canvas.getContext('webgl2', { alpha: true, premultipliedAlpha: true, antialias: false });
      if (!gl) return undefined;
      const compile = (type: number, source: string) => {
        const shader = gl.createShader(type)!;
        gl.shaderSource(shader, source);
        gl.compileShader(shader);
        return shader;
      };
      const program = gl.createProgram()!;
      gl.attachShader(program, compile(gl.VERTEX_SHADER, VERTEX));
      gl.attachShader(program, compile(gl.FRAGMENT_SHADER, FRAGMENT));
      gl.linkProgram(program);
      if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return undefined;
      gl.useProgram(program);
      const vao = gl.createVertexArray();
      gl.bindVertexArray(vao);
      const names = [
        'uRes',
        'uQ',
        'uT',
        'uPhase',
        'uOrigin',
        'uDir',
        'uA',
        'uB',
        'uTime',
        'uEffect',
        'uLag',
        'uSoft',
        'uImage',
        'uFill',
        'uPixel',
        'uImageScale',
        'uWarp',
        'uSim'
      ];
      const u = Object.fromEntries(names.map(name => [name, gl.getUniformLocation(program, name)]));

      const texture = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, texture);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([0, 0, 0, 255]));
      let imageReady = false;
      let imageAspect = 1;
      let disposed = false;
      if (image) {
        const img = new Image();
        img.crossOrigin = 'anonymous';
        img.onload = () => {
          if (disposed) return;
          gl.bindTexture(gl.TEXTURE_2D, texture);
          gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
          gl.generateMipmap(gl.TEXTURE_2D);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.MIRRORED_REPEAT);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.MIRRORED_REPEAT);
          imageAspect = img.naturalWidth / img.naturalHeight;
          imageReady = true;
        };
        img.src = image;
      }

      let busy = false;
      let width = 1;
      let height = 1;
      const start = performance.now();
      const state = { origin: [0.5, 0.5], dir: 1, effect: 0, sim: false };
      let liquid: Liquid | null | undefined;

      const resize = () => {
        const rect = host.getBoundingClientRect();
        width = Math.max(1, rect.width);
        height = Math.max(1, rect.height);
        const ratio = Math.min(2, window.devicePixelRatio || 1);
        canvas.width = Math.round(width * ratio);
        canvas.height = Math.round(height * ratio);
      };

      const draw = (q: number, phase: number, t: number) => {
        const l = live.current;
        gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        gl.useProgram(program);
        gl.viewport(0, 0, canvas.width, canvas.height);
        gl.clearColor(0, 0, 0, 0);
        gl.clear(gl.COLOR_BUFFER_BIT);
        gl.uniform2f(u.uRes, canvas.width, canvas.height);
        gl.uniform1f(u.uQ, q);
        gl.uniform1f(u.uT, t);
        gl.uniform1f(u.uPhase, phase);
        gl.uniform2f(u.uOrigin, state.origin[0], state.origin[1]);
        gl.uniform1f(u.uDir, state.dir);
        gl.uniform3fv(u.uA, toRgb(l.colors[0]));
        gl.uniform3fv(u.uB, toRgb(l.colors[1]));
        gl.uniform1f(u.uTime, (performance.now() - start) / 1000);
        gl.uniform1i(u.uEffect, state.effect);
        gl.uniform1f(u.uLag, Math.min(0.6, Math.max(0, l.layerDelay)));
        gl.uniform1f(u.uSoft, Math.max(0, l.softness));
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D, texture);
        gl.uniform1i(u.uImage, 0);
        gl.uniform1f(u.uPixel, 1 / Math.min(2, window.devicePixelRatio || 1));
        gl.uniform1i(u.uFill, l.mode === 'image' && imageReady ? 1 : 0);
        const sim = state.sim && liquid ? liquid : null;
        gl.uniform1i(u.uSim, sim ? 1 : 0);
        if (sim) {
          gl.activeTexture(gl.TEXTURE1);
          gl.bindTexture(gl.TEXTURE_2D, sim.warp());
          gl.uniform1i(u.uWarp, 1);
        }
        const viewAspect = width / height;
        gl.uniform2f(
          u.uImageScale,
          imageAspect > viewAspect ? viewAspect / imageAspect : 1,
          imageAspect > viewAspect ? 1 : imageAspect / viewAspect
        );
        gl.drawArrays(gl.TRIANGLES, 0, 3);
      };

      const animate = (phase: number, seconds: number, each?: (t: number, q: number) => void) =>
        new Promise<void>(resolve => {
          const began = performance.now();
          const tick = (now: number) => {
            if (disposed) {
              resolve();
              return;
            }
            const t = Math.min(1, (now - began) / 1000 / seconds);
            each?.(t, ease(t));
            draw(ease(t), phase, t);
            if (t < 1) requestAnimationFrame(tick);
            else resolve();
          };
          requestAnimationFrame(tick);
        });

      const originOf = (origin: RunOptions['origin']) => {
        const box = host.getBoundingClientRect();
        if (!origin) return [0.5, 0.5];
        let x = 0;
        let y = 0;
        if (origin instanceof Element) {
          const r = origin.getBoundingClientRect();
          x = r.left + r.width / 2;
          y = r.top + r.height / 2;
        } else {
          x = origin.clientX;
          y = origin.clientY;
        }
        return [
          Math.min(1, Math.max(0, (x - box.left) / box.width)),
          Math.min(1, Math.max(0, (y - box.top) / box.height))
        ];
      };

      engine.current = {
        run: async (update, options = {}) => {
          if (busy) return;
          if (reduce) {
            await update();
            return;
          }
          busy = true;
          resize();
          state.origin = originOf(options.origin);
          state.dir = options.direction === 'back' ? -1 : 1;
          state.effect = EFFECTS[options.effect || live.current.effect] ?? 0;
          const total = Math.max(0.4, live.current.duration);
          const hold = Math.min(0.16, total * 0.08);
          const half = (total - hold) / 2;
          const content = contentRef.current;
          const depth = live.current.depth;
          state.sim = false;
          if (state.effect === 0) {
            if (liquid === undefined) liquid = createLiquid(gl);
            if (liquid) {
              liquid.begin([state.origin[0], state.origin[1]], width / height);
              state.sim = liquid.ready();
            }
          }
          const flowing = state.sim && liquid ? liquid : null;
          const lag = Math.min(0.6, Math.max(0, live.current.layerDelay));
          const [ox, oy] = state.origin;
          const reach = Math.hypot(Math.max(ox, 1 - ox) * (width / height), Math.max(oy, 1 - oy)) + LOBE + 0.05;
          const front = (t: number) => Math.pow(Math.min(1, Math.max(0, t)), RUSH) * reach;
          const pour = (phase: number) =>
            flowing
              ? (t: number) => {
                  const first = front(t / (1 - lag * (phase === 0 ? 0.4 : 1)));
                  const second = front(phase === 0 ? (t - lag) / (1 - lag) : (t - lag * 0.6) / (1 - lag * 0.6));
                  flowing.step(phase, t, first, second, reach);
                }
              : undefined;
          canvas.style.visibility = 'visible';
          if (content && depth > 0) {
            content.style.transition = `transform ${half}s cubic-bezier(0.6, 0, 0.4, 1), filter ${half}s cubic-bezier(0.6, 0, 0.4, 1)`;
            content.style.transform = `scale(${1 - 0.04 * depth})`;
            content.style.filter = `brightness(${1 - 0.25 * depth})`;
          }
          await animate(0, half, pour(0));
          if (content && depth > 0) {
            content.style.transition = 'none';
            content.style.transform = `scale(${1 + 0.04 * depth})`;
          }
          await update();
          const held = performance.now();
          await frame();
          await frame();
          const rest = hold - (performance.now() - held) / 1000;
          if (rest > 0) await new Promise(resolve => window.setTimeout(resolve, rest * 1000));
          if (content && depth > 0) {
            content.getBoundingClientRect();
            content.style.transition = `transform ${half * 1.1}s cubic-bezier(0.2, 0.7, 0.2, 1), filter ${half}s ease`;
            content.style.transform = 'scale(1)';
            content.style.filter = 'brightness(1)';
          }
          await animate(1, half, pour(1));
          canvas.style.visibility = 'hidden';
          state.sim = false;
          if (content) {
            content.style.transition = '';
            content.style.transform = '';
            content.style.filter = '';
          }
          busy = false;
        }
      };

      const observer = new ResizeObserver(resize);
      observer.observe(host);
      resize();

      return () => {
        disposed = true;
        liquid?.dispose();
        observer.disconnect();
        engine.current = null;
        gl.deleteTexture(texture);
        gl.deleteVertexArray(vao);
        gl.deleteProgram(program);
      };
    }, [image]);

    return (
      <div ref={hostRef} className={`relative isolate overflow-hidden ${className}`.trim()}>
        <div ref={contentRef} className="flex h-full min-h-0 w-full flex-1 origin-center flex-col">
          {children}
        </div>
        <canvas
          ref={canvasRef}
          className="pointer-events-none invisible absolute inset-0 z-50 block h-full w-full"
          aria-hidden="true"
        />
      </div>
    );
  }
);

ShaderTransition.displayName = 'ShaderTransition';

export default ShaderTransition;
