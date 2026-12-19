// Paper Confetti, from React Bits: https://reactbits.dev/advent/10 (advent day 10).
// Copied as published: WebGL2, no libraries, one file. Only the header below is ours.
//
// It is deliberately NOT exported from ./index.ts. The barrel is what the app's components
// import from, so a default export there would pull this file into whichever bundle first
// touches reactbits (the quiz route, Explore). QuizResultConfetti imports this module
// dynamically instead, so it lands in its own chunk and loads when a result screen appears.
'use client';

import { forwardRef, useEffect, useImperativeHandle, useRef } from 'react';

export type ConfettiShape = 'rect' | 'square' | 'circle' | 'strip';
export type ConfettiFinish = 'paper' | 'metallic' | 'mixed';

export interface ConfettiBurst {
  x?: number;
  y?: number;
  angle?: number;
  spread?: number;
  power?: number;
  count?: number;
}

export interface PaperConfettiHandle {
  fire: (burst?: ConfettiBurst) => void;
  fireFrom: (element: Element, burst?: ConfettiBurst) => void;
  cannons: () => void;
  rain: (seconds?: number) => void;
  clear: () => void;
}

export interface PaperConfettiProps {
  colors?: string[];
  shapes?: ConfettiShape[];
  finish?: ConfettiFinish;
  count?: number;
  size?: number;
  power?: number;
  spread?: number;
  gravity?: number;
  flutter?: number;
  wind?: number;
  shadow?: number;
  fireOnClick?: boolean;
  intro?: boolean;
  className?: string;
}

const MAX = 4000;
const STRIDE = 19;
const STEP = 1 / 120;
const SEG_X = 6;
const SEG_Y = 2;
const FRONT_Z = 45;
const LIGHT: [number, number, number] = [-0.38, -0.62, 0.68];

const PIECE_VERT = `#version 300 es
in vec2 aCorner;
in vec3 aPos;
in vec4 aQuat;
in vec2 aSize;
in vec3 aFront;
in vec3 aBack;
in vec4 aMisc;
uniform vec2 uView;
uniform float uFocal;
uniform float uShadowPass;
uniform vec3 uLight;
uniform float uPage;
out vec3 vNormal;
out vec3 vFront;
out vec3 vBack;
out vec2 vUv;
out float vShape;
out float vMetal;
out vec3 vWorld;

vec3 rotate(vec4 q, vec3 v) {
  return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
}

void main() {
  float curl = aMisc.y;
  vec2 lp = aCorner * aSize;
  float xn = aCorner.x;
  float z = curl * aSize.x * 0.14 * (4.0 * xn * xn - 1.0);
  float slope = curl * 1.12 * xn;
  vec3 local = vec3(lp, z);
  vec3 world = aPos + rotate(aQuat, local);
  vec3 n = rotate(aQuat, normalize(vec3(-slope, 0.0, 1.0)));
  if (uShadowPass > 0.5) {
    float t = (world.z - uPage) / max(uLight.z, 0.2);
    world = world - uLight * t;
  }
  float k = uFocal / max(uFocal - world.z, 1.0);
  vec2 center = uView * 0.5;
  vec2 screen = center + (world.xy - center) * k;
  gl_Position = vec4(screen.x / uView.x * 2.0 - 1.0, 1.0 - screen.y / uView.y * 2.0, clamp(-world.z / 4000.0, -1.0, 1.0), 1.0);
  vNormal = n;
  vFront = aFront;
  vBack = aBack;
  vUv = aCorner + 0.5;
  vShape = aMisc.x;
  vMetal = aMisc.w;
  vWorld = world;
}`;

const PIECE_FRAG = `#version 300 es
precision highp float;
in vec3 vNormal;
in vec3 vFront;
in vec3 vBack;
in vec2 vUv;
in float vShape;
in float vMetal;
in vec3 vWorld;
uniform vec3 uLight;
uniform float uShadowPass;
uniform float uDay;
out vec4 outColor;

void main() {
  if (vShape > 1.5 && vShape < 2.5) {
    vec2 c = vUv - 0.5;
    if (dot(c, c) > 0.25) discard;
  }
  if (uShadowPass > 0.5) {
    outColor = vec4(1.0);
    return;
  }
  vec3 N = normalize(vNormal);
  vec3 base = vFront;
  if (!gl_FrontFacing) {
    N = -N;
    base = vBack;
  }
  vec3 L = normalize(uLight);
  vec3 V = vec3(0.0, 0.0, 1.0);
  float ndl = dot(N, L);
  vec3 col;
  if (vMetal > 0.5) {
    vec3 R = reflect(-V, N);
    float spec = pow(max(dot(R, L), 0.0), 18.0);
    float broad = pow(max(dot(R, L), 0.0), 3.0);
    float fres = pow(1.0 - abs(N.z), 2.0);
    float env = smoothstep(-0.6, 0.8, R.y * -1.0) * 0.5 + 0.25;
    col = base * (0.5 + 0.5 * env + 0.75 * broad) + mix(base, vec3(1.0), 0.6) * spec * 1.5 + base * fres * 0.3;
  } else {
    float diffuse = max(ndl, 0.0);
    float back = max(-ndl, 0.0);
    col = base * (0.66 + 0.5 * diffuse) + base * back * 0.24;
    vec3 H = normalize(L + V);
    col += vec3(pow(max(dot(N, H), 0.0), 24.0) * 0.08);
    float grain = fract(sin(dot(floor(vUv * vec2(18.0, 10.0)), vec2(12.9898, 78.233))) * 43758.5453);
    col *= 0.97 + grain * 0.05;
  }
  outColor = vec4(min(col, vec3(1.0)), 1.0);
}`;

const QUAD_VERT = `#version 300 es
const vec2 corners[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
void main() {
  gl_Position = vec4(corners[gl_VertexID], 0.0, 1.0);
}`;

const BLUR_FRAG = `#version 300 es
precision highp float;
uniform sampler2D uTex;
uniform vec2 uDir;
uniform vec2 uSize;
out vec4 outColor;
void main() {
  vec2 uv = gl_FragCoord.xy / uSize;
  float w[5] = float[5](0.227, 0.194, 0.122, 0.054, 0.016);
  float a = texture(uTex, uv).r * w[0];
  for (int i = 1; i < 5; i++) {
    a += texture(uTex, uv + uDir * float(i) / uSize).r * w[i];
    a += texture(uTex, uv - uDir * float(i) / uSize).r * w[i];
  }
  outColor = vec4(a);
}`;

const SHADOW_FRAG = `#version 300 es
precision highp float;
uniform sampler2D uTex;
uniform vec2 uSize;
uniform float uStrength;
out vec4 outColor;
void main() {
  float a = texture(uTex, gl_FragCoord.xy / uSize).r * uStrength;
  outColor = vec4(0.0, 0.0, 0.0, a);
}`;

const toRgb = (hex: string): [number, number, number] => {
  const value = hex.replace('#', '');
  const full = value.length === 3 ? value.replace(/./g, c => c + c) : value;
  const n = parseInt(full.slice(0, 6), 16);
  return [((n >> 16) & 255) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
};

const SHAPE_ID: Record<ConfettiShape, number> = { rect: 0, square: 1, circle: 2, strip: 3 };

const PaperConfetti = forwardRef<PaperConfettiHandle, PaperConfettiProps>(
  (
    {
      colors = ['#b066ff', '#d4a6ff', '#ffffff', '#8b5cf6', '#f0dcff'],
      shapes = ['rect', 'square', 'circle', 'strip'],
      finish = 'mixed',
      count = 180,
      size = 1,
      power = 1,
      spread = 70,
      gravity = 1,
      flutter = 1,
      wind = 0,
      shadow = 0.5,
      fireOnClick = true,
      intro = true,
      className = ''
    },
    ref
  ) => {
    const hostRef = useRef<HTMLDivElement>(null);
    const api = useRef<PaperConfettiHandle | null>(null);
    const live = useRef({
      colors,
      shapes,
      finish,
      count,
      size,
      power,
      spread,
      gravity,
      flutter,
      wind,
      shadow,
      fireOnClick
    });
    live.current = { colors, shapes, finish, count, size, power, spread, gravity, flutter, wind, shadow, fireOnClick };

    useImperativeHandle(ref, () => ({
      fire: burst => api.current?.fire(burst),
      fireFrom: (element, burst) => api.current?.fireFrom(element, burst),
      cannons: () => api.current?.cannons(),
      rain: seconds => api.current?.rain(seconds),
      clear: () => api.current?.clear()
    }));

    useEffect(() => {
      const host = hostRef.current;
      if (!host) return undefined;
      const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;

      const createLayer = (layerClass: string, withShadow: boolean) => {
        const canvas = document.createElement('canvas');
        canvas.className = `pointer-events-none absolute inset-0 block h-full w-full ${layerClass}`;
        host.appendChild(canvas);
        const gl = canvas.getContext('webgl2', { alpha: true, premultipliedAlpha: true, antialias: true, depth: true });
        if (!gl) {
          canvas.remove();
          return null;
        }
        const compile = (type: number, source: string) => {
          const shader = gl.createShader(type)!;
          gl.shaderSource(shader, source);
          gl.compileShader(shader);
          return shader;
        };
        const link = (vertex: string, fragment: string, attributes: string[] = []) => {
          const program = gl.createProgram()!;
          gl.attachShader(program, compile(gl.VERTEX_SHADER, vertex));
          gl.attachShader(program, compile(gl.FRAGMENT_SHADER, fragment));
          attributes.forEach((name, i) => gl.bindAttribLocation(program, i, name));
          gl.linkProgram(program);
          return gl.getProgramParameter(program, gl.LINK_STATUS) ? program : null;
        };
        const pieceProgram = link(PIECE_VERT, PIECE_FRAG, [
          'aCorner',
          'aPos',
          'aQuat',
          'aSize',
          'aFront',
          'aBack',
          'aMisc'
        ]);
        const blurProgram = withShadow ? link(QUAD_VERT, BLUR_FRAG) : null;
        const shadowProgram = withShadow ? link(QUAD_VERT, SHADOW_FRAG) : null;
        if (!pieceProgram || (withShadow && (!blurProgram || !shadowProgram))) {
          canvas.remove();
          return null;
        }
        const uniform = (program: WebGLProgram, name: string) => gl.getUniformLocation(program, name);
        const pu = {
          view: uniform(pieceProgram, 'uView'),
          focal: uniform(pieceProgram, 'uFocal'),
          shadowPass: uniform(pieceProgram, 'uShadowPass'),
          light: uniform(pieceProgram, 'uLight'),
          page: uniform(pieceProgram, 'uPage')
        };
        const corners: number[] = [];
        const indices: number[] = [];
        for (let j = 0; j <= SEG_Y; j++) {
          for (let i = 0; i <= SEG_X; i++) corners.push(i / SEG_X - 0.5, j / SEG_Y - 0.5);
        }
        for (let j = 0; j < SEG_Y; j++) {
          for (let i = 0; i < SEG_X; i++) {
            const a0 = j * (SEG_X + 1) + i;
            indices.push(a0, a0 + 1, a0 + SEG_X + 1, a0 + 1, a0 + SEG_X + 2, a0 + SEG_X + 1);
          }
        }
        const vao = gl.createVertexArray();
        gl.bindVertexArray(vao);
        const cornerBuffer = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, cornerBuffer);
        gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(corners), gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 0, 0);
        const indexBuffer = gl.createBuffer();
        gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, indexBuffer);
        gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(indices), gl.STATIC_DRAW);
        const instanceBuffer = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER, instanceBuffer);
        gl.bufferData(gl.ARRAY_BUFFER, MAX * STRIDE * 4, gl.DYNAMIC_DRAW);
        const layout: [number, number, number][] = [
          [1, 3, 0],
          [2, 4, 3],
          [3, 2, 7],
          [4, 3, 9],
          [5, 3, 12],
          [6, 4, 15]
        ];
        layout.forEach(([location, components, offset]) => {
          gl.enableVertexAttribArray(location);
          gl.vertexAttribPointer(location, components, gl.FLOAT, false, STRIDE * 4, offset * 4);
          gl.vertexAttribDivisor(location, 1);
        });
        gl.bindVertexArray(null);
        const emptyVao = gl.createVertexArray();
        const makeTarget = () => {
          const texture = gl.createTexture()!;
          gl.bindTexture(gl.TEXTURE_2D, texture);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
          gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
          return { texture, fbo: gl.createFramebuffer()!, w: 1, h: 1 };
        };
        const shadowA = makeTarget();
        const shadowB = makeTarget();

        const resizeLayer = (w: number, h: number) => {
          canvas.width = w;
          canvas.height = h;
          [shadowA, shadowB].forEach(t => {
            t.w = Math.max(1, Math.round(w / 2));
            t.h = Math.max(1, Math.round(h / 2));
            gl.bindTexture(gl.TEXTURE_2D, t.texture);
            gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, t.w, t.h, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
            gl.bindFramebuffer(gl.FRAMEBUFFER, t.fbo);
            gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t.texture, 0);
          });
          gl.bindFramebuffer(gl.FRAMEBUFFER, null);
        };

        const drawPieces = (count: number, shadowPass: boolean, view: [number, number], focalLength: number) => {
          gl.useProgram(pieceProgram);
          gl.bindVertexArray(vao);
          gl.uniform2f(pu.view, view[0], view[1]);
          gl.uniform1f(pu.focal, focalLength);
          gl.uniform1f(pu.shadowPass, shadowPass ? 1 : 0);
          gl.uniform3fv(pu.light, LIGHT);
          gl.uniform1f(pu.page, -140);
          gl.drawElementsInstanced(gl.TRIANGLES, indices.length, gl.UNSIGNED_SHORT, 0, count);
        };

        const renderLayer = (
          pieces: Float32Array,
          count: number,
          shadowData: Float32Array | null,
          shadowCount: number,
          shadowStrength: number,
          view: [number, number],
          focalLength: number
        ) => {
          gl.bindFramebuffer(gl.FRAMEBUFFER, null);
          gl.viewport(0, 0, canvas.width, canvas.height);
          gl.clearColor(0, 0, 0, 0);
          gl.clearDepth(1);
          gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
          if (withShadow && shadowData && shadowCount > 0 && shadowStrength > 0 && blurProgram && shadowProgram) {
            gl.bindBuffer(gl.ARRAY_BUFFER, instanceBuffer);
            gl.bufferSubData(gl.ARRAY_BUFFER, 0, shadowData, 0, shadowCount * STRIDE);
            gl.disable(gl.DEPTH_TEST);
            gl.bindFramebuffer(gl.FRAMEBUFFER, shadowA.fbo);
            gl.viewport(0, 0, shadowA.w, shadowA.h);
            gl.clear(gl.COLOR_BUFFER_BIT);
            drawPieces(shadowCount, true, view, focalLength);
            gl.useProgram(blurProgram);
            gl.bindVertexArray(emptyVao);
            gl.activeTexture(gl.TEXTURE0);
            gl.uniform1i(uniform(blurProgram, 'uTex'), 0);
            gl.uniform2f(uniform(blurProgram, 'uSize'), shadowA.w, shadowA.h);
            gl.bindFramebuffer(gl.FRAMEBUFFER, shadowB.fbo);
            gl.bindTexture(gl.TEXTURE_2D, shadowA.texture);
            gl.uniform2f(uniform(blurProgram, 'uDir'), 1.6, 0);
            gl.drawArrays(gl.TRIANGLES, 0, 3);
            gl.bindFramebuffer(gl.FRAMEBUFFER, shadowA.fbo);
            gl.bindTexture(gl.TEXTURE_2D, shadowB.texture);
            gl.uniform2f(uniform(blurProgram, 'uDir'), 0, 1.6);
            gl.drawArrays(gl.TRIANGLES, 0, 3);
            gl.bindFramebuffer(gl.FRAMEBUFFER, null);
            gl.viewport(0, 0, canvas.width, canvas.height);
            gl.useProgram(shadowProgram);
            gl.bindTexture(gl.TEXTURE_2D, shadowA.texture);
            gl.uniform1i(uniform(shadowProgram, 'uTex'), 0);
            gl.uniform2f(uniform(shadowProgram, 'uSize'), canvas.width, canvas.height);
            gl.uniform1f(uniform(shadowProgram, 'uStrength'), Math.min(1, shadowStrength) * 0.4);
            gl.enable(gl.BLEND);
            gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
            gl.drawArrays(gl.TRIANGLES, 0, 3);
            gl.disable(gl.BLEND);
          }
          if (count > 0) {
            gl.bindBuffer(gl.ARRAY_BUFFER, instanceBuffer);
            gl.bufferSubData(gl.ARRAY_BUFFER, 0, pieces, 0, count * STRIDE);
            gl.enable(gl.DEPTH_TEST);
            gl.depthFunc(gl.LEQUAL);
            drawPieces(count, false, view, focalLength);
            gl.disable(gl.DEPTH_TEST);
          }
        };

        const dispose = () => {
          gl.deleteBuffer(cornerBuffer);
          gl.deleteBuffer(indexBuffer);
          gl.deleteBuffer(instanceBuffer);
          gl.deleteVertexArray(vao);
          gl.deleteVertexArray(emptyVao);
          [shadowA, shadowB].forEach(t => {
            gl.deleteTexture(t.texture);
            gl.deleteFramebuffer(t.fbo);
          });
          gl.deleteProgram(pieceProgram);
          if (blurProgram) gl.deleteProgram(blurProgram);
          if (shadowProgram) gl.deleteProgram(shadowProgram);
          canvas.remove();
        };

        return { resizeLayer, renderLayer, dispose };
      };

      const backLayer = createLayer('z-auto', true);
      const frontLayer = createLayer('z-10', false);
      if (!backLayer || !frontLayer) {
        backLayer?.dispose();
        frontLayer?.dispose();
        return undefined;
      }
      const backData = new Float32Array(MAX * STRIDE);
      const frontData = new Float32Array(MAX * STRIDE);
      const allData = new Float32Array(MAX * STRIDE);

      const pos = new Float32Array(MAX * 3);
      const vel = new Float32Array(MAX * 3);
      const quat = new Float32Array(MAX * 4);
      const spin = new Float32Array(MAX * 3);
      const dims = new Float32Array(MAX * 2);
      const front = new Float32Array(MAX * 3);
      const back = new Float32Array(MAX * 3);
      const misc = new Float32Array(MAX * 4);
      const drag = new Float32Array(MAX);
      const age = new Float32Array(MAX);
      const life = new Float32Array(MAX);
      let alive = 0;

      let width = 1;
      let height = 1;
      let ratio = 1;
      let focal = 1;
      let raf = 0;
      let last = 0;
      let acc = 0;
      let visible = true;
      let rainLeft = 0;

      const resize = () => {
        const rect = host.getBoundingClientRect();
        width = Math.max(1, rect.width);
        height = Math.max(1, rect.height);
        ratio = Math.min(2, window.devicePixelRatio || 1);
        focal = height / 2 / Math.tan((35 * Math.PI) / 360);
        backLayer.resizeLayer(Math.round(width * ratio), Math.round(height * ratio));
        frontLayer.resizeLayer(Math.round(width * ratio), Math.round(height * ratio));
      };

      const spawn = (
        x: number,
        y: number,
        angle: number,
        spreadDeg: number,
        strength: number,
        n: number,
        speedJitter = 1
      ) => {
        const s = live.current;
        const palette = (s.colors && s.colors.length ? s.colors : ['#ffffff']).map(toRgb);
        const shapeList = (s.shapes && s.shapes.length ? s.shapes : ['rect']).map(name => SHAPE_ID[name] ?? 0);
        const base = Math.max(0.2, s.size) * 11;
        const a0 = (angle * Math.PI) / 180;
        const cone = (spreadDeg * Math.PI) / 180;
        for (let k = 0; k < n; k++) {
          let i = alive;
          if (alive < MAX) alive++;
          else i = Math.floor(Math.random() * MAX);
          const dir = a0 + (Math.random() - 0.5) * cone;
          const speed = strength * (0.45 + Math.random() * 0.75) * speedJitter;
          const lift = (Math.random() - 0.5) * 0.9;
          pos[i * 3] = x + (Math.random() - 0.5) * 6;
          pos[i * 3 + 1] = y + (Math.random() - 0.5) * 6;
          pos[i * 3 + 2] = (Math.random() - 0.5) * 120;
          vel[i * 3] = Math.cos(dir) * speed;
          vel[i * 3 + 1] = Math.sin(dir) * speed;
          vel[i * 3 + 2] = lift * speed * 0.35;
          const ax = Math.random() * 2 - 1;
          const ay = Math.random() * 2 - 1;
          const az = Math.random() * 2 - 1;
          const al = Math.hypot(ax, ay, az) || 1;
          const th = Math.random() * Math.PI;
          quat[i * 4] = (ax / al) * Math.sin(th);
          quat[i * 4 + 1] = (ay / al) * Math.sin(th);
          quat[i * 4 + 2] = (az / al) * Math.sin(th);
          quat[i * 4 + 3] = Math.cos(th);
          spin[i * 3] = (Math.random() - 0.5) * 26;
          spin[i * 3 + 1] = (Math.random() - 0.5) * 26;
          spin[i * 3 + 2] = (Math.random() - 0.5) * 12;
          const shape = shapeList[Math.floor(Math.random() * shapeList.length)];
          const scale = base * (0.75 + Math.random() * 0.5);
          if (shape === 3) {
            dims[i * 2] = scale * 3.4;
            dims[i * 2 + 1] = scale * 0.38;
          } else if (shape === 1 || shape === 2) {
            dims[i * 2] = scale * 0.95;
            dims[i * 2 + 1] = scale * 0.95;
          } else {
            dims[i * 2] = scale * 1.35;
            dims[i * 2 + 1] = scale * 0.7;
          }
          const c = palette[Math.floor(Math.random() * palette.length)];
          const metal = s.finish === 'metallic' ? 1 : s.finish === 'mixed' ? (Math.random() < 0.28 ? 1 : 0) : 0;
          front[i * 3] = c[0];
          front[i * 3 + 1] = c[1];
          front[i * 3 + 2] = c[2];
          const shade = metal ? 0.86 : 0.93;
          back[i * 3] = c[0] * shade;
          back[i * 3 + 1] = c[1] * shade;
          back[i * 3 + 2] = c[2] * shade;
          misc[i * 4] = shape === 3 ? 0 : shape;
          misc[i * 4 + 1] = shape === 3 ? 0.55 + Math.random() * 0.5 : (Math.random() - 0.5) * 0.5;
          misc[i * 4 + 2] = 1;
          misc[i * 4 + 3] = metal;
          drag[i] = 0.85 + Math.random() * 0.3;
          age[i] = 0;
          life[i] = 7 + Math.random() * 4;
        }
        start();
      };

      const step = (dt: number) => {
        const s = live.current;
        const g = 980 * Math.max(0, s.gravity);
        const flutterK = Math.max(0, s.flutter);
        const kn = 0.15 * flutterK + 0.01;
        const kt = 0.014;
        const windX = s.wind * 60;
        for (let i = 0; i < alive; i++) {
          const p = i * 3;
          const q = i * 4;
          age[i] += dt;
          const qx = quat[q];
          const qy = quat[q + 1];
          const qz = quat[q + 2];
          const qw = quat[q + 3];
          const nx = 2 * (qx * qz + qw * qy);
          const ny = 2 * (qy * qz - qw * qx);
          const nz = 1 - 2 * (qx * qx + qy * qy);
          const vx = vel[p] - windX;
          const vy = vel[p + 1];
          const vz = vel[p + 2];
          const vn = vx * nx + vy * ny + vz * nz;
          const tx = vx - vn * nx;
          const ty = vy - vn * ny;
          const tz = vz - vn * nz;
          const tl = Math.hypot(tx, ty, tz);
          const rt = Math.min(1, Math.max(0, (age[i] - 0.25) / 0.85));
          const carry = rt * rt * (3 - 2 * rt);
          const d = drag[i] * (0.012 + 0.988 * carry);
          const fn = -kn * d * vn * Math.abs(vn);
          vel[p] += (fn * nx - kt * d * tl * tx) * dt;
          vel[p + 1] += (fn * ny - kt * d * tl * ty + g * (0.12 + 0.88 * carry)) * dt;
          vel[p + 2] += (fn * nz - kt * d * tl * tz) * dt;
          const torque = 0.0009 * flutterK * vn;
          const cx = ny * vz - nz * vy;
          const cy = nz * vx - nx * vz;
          const cz = nx * vy - ny * vx;
          spin[p] += (cx * torque + (Math.random() - 0.5) * 6 * flutterK) * dt;
          spin[p + 1] += (cy * torque + (Math.random() - 0.5) * 6 * flutterK) * dt;
          spin[p + 2] += (cz * torque + (Math.random() - 0.5) * 3 * flutterK) * dt;
          const damp = Math.exp(-dt * 0.9);
          spin[p] *= damp;
          spin[p + 1] *= damp;
          spin[p + 2] *= damp;
          pos[p] += vel[p] * dt;
          pos[p + 1] += vel[p + 1] * dt;
          pos[p + 2] += vel[p + 2] * dt;
          if (pos[p + 2] > focal * 0.6) {
            pos[p + 2] = focal * 0.6;
            vel[p + 2] *= -0.3;
          }
          const wx = spin[p] * 0.5 * dt;
          const wy = spin[p + 1] * 0.5 * dt;
          const wz = spin[p + 2] * 0.5 * dt;
          const nqx = qx + wx * qw + wy * qz - wz * qy;
          const nqy = qy + wy * qw + wz * qx - wx * qz;
          const nqz = qz + wz * qw + wx * qy - wy * qx;
          const nqw = qw - wx * qx - wy * qy - wz * qz;
          const ql = Math.hypot(nqx, nqy, nqz, nqw) || 1;
          quat[q] = nqx / ql;
          quat[q + 1] = nqy / ql;
          quat[q + 2] = nqz / ql;
          quat[q + 3] = nqw / ql;
          const remaining = life[i] - age[i];
          misc[i * 4 + 2] = Math.max(0, Math.min(1, remaining / 0.8));
        }
        let i = 0;
        while (i < alive) {
          const off = pos[i * 3 + 1] > height + 80 || misc[i * 4 + 2] <= 0;
          if (off) {
            const j = alive - 1;
            if (i !== j) {
              pos.copyWithin(i * 3, j * 3, j * 3 + 3);
              vel.copyWithin(i * 3, j * 3, j * 3 + 3);
              quat.copyWithin(i * 4, j * 4, j * 4 + 4);
              spin.copyWithin(i * 3, j * 3, j * 3 + 3);
              dims.copyWithin(i * 2, j * 2, j * 2 + 2);
              front.copyWithin(i * 3, j * 3, j * 3 + 3);
              back.copyWithin(i * 3, j * 3, j * 3 + 3);
              misc.copyWithin(i * 4, j * 4, j * 4 + 4);
              drag[i] = drag[j];
              age[i] = age[j];
              life[i] = life[j];
            }
            alive--;
          } else {
            i++;
          }
        }
      };

      const write = (target: Float32Array, slot: number, i: number) => {
        const o = slot * STRIDE;
        const fade = misc[i * 4 + 2];
        target[o] = pos[i * 3];
        target[o + 1] = pos[i * 3 + 1];
        target[o + 2] = pos[i * 3 + 2];
        target[o + 3] = quat[i * 4];
        target[o + 4] = quat[i * 4 + 1];
        target[o + 5] = quat[i * 4 + 2];
        target[o + 6] = quat[i * 4 + 3];
        target[o + 7] = dims[i * 2] * fade;
        target[o + 8] = dims[i * 2 + 1] * fade;
        target[o + 9] = front[i * 3];
        target[o + 10] = front[i * 3 + 1];
        target[o + 11] = front[i * 3 + 2];
        target[o + 12] = back[i * 3];
        target[o + 13] = back[i * 3 + 1];
        target[o + 14] = back[i * 3 + 2];
        target[o + 15] = misc[i * 4];
        target[o + 16] = misc[i * 4 + 1];
        target[o + 17] = misc[i * 4 + 2];
        target[o + 18] = misc[i * 4 + 3];
      };

      const render = () => {
        const s = live.current;
        let nb = 0;
        let nf = 0;
        for (let i = 0; i < alive; i++) {
          write(allData, i, i);
          if (pos[i * 3 + 2] > FRONT_Z) write(frontData, nf++, i);
          else write(backData, nb++, i);
        }
        const view: [number, number] = [width, height];
        backLayer.renderLayer(backData, nb, allData, alive, s.shadow, view, focal);
        frontLayer.renderLayer(frontData, nf, null, 0, 0, view, focal);
      };

      const loop = (now: number) => {
        raf = 0;
        if (!visible) return;
        const frame = last ? Math.min(0.05, (now - last) / 1000) : 1 / 60;
        last = now;
        if (rainLeft > 0) {
          rainLeft -= frame;
          const n = Math.max(1, Math.round(frame * 90));
          for (let k = 0; k < n; k++) spawn(Math.random() * width, -20, 90, 30, 120, 1, 1);
        }
        acc += frame;
        let steps = 0;
        while (acc >= STEP && steps < 8) {
          step(STEP);
          acc -= STEP;
          steps++;
        }
        if (steps === 8) acc = 0;
        render();
        if (alive > 0 || rainLeft > 0) raf = requestAnimationFrame(loop);
      };

      function start() {
        if (!raf && visible) {
          last = 0;
          raf = requestAnimationFrame(loop);
        }
      }

      const burst = (b: ConfettiBurst = {}) => {
        const s = live.current;
        if (reduce) return;
        spawn(
          b.x ?? width / 2,
          b.y ?? height / 2,
          b.angle ?? -90,
          b.spread ?? s.spread,
          (b.power ?? 1) * Math.max(0.1, s.power) * Math.min(2600, 900 + height * 2.05),
          Math.round(b.count ?? s.count)
        );
      };

      api.current = {
        fire: burst,
        fireFrom: (element, b = {}) => {
          const rect = element.getBoundingClientRect();
          const box = host.getBoundingClientRect();
          burst({ x: rect.left + rect.width / 2 - box.left, y: rect.top + rect.height / 2 - box.top, ...b });
        },
        cannons: () => {
          const s = live.current;
          burst({ x: -10, y: height + 10, angle: -62, spread: 34, power: 1.1, count: s.count * 0.8 });
          burst({ x: width + 10, y: height + 10, angle: -118, spread: 34, power: 1.1, count: s.count * 0.8 });
        },
        rain: (seconds = 3) => {
          if (reduce) return;
          rainLeft = seconds;
          start();
        },
        clear: () => {
          alive = 0;
          render();
        }
      };

      const target = host.parentElement || host;
      const onPointer = (event: PointerEvent) => {
        if (!live.current.fireOnClick || event.button !== 0) return;
        const t = event.target as HTMLElement | null;
        if (t && t.closest('button, a, input, textarea, select, [data-confetti-ignore]')) return;
        const box = host.getBoundingClientRect();
        burst({
          x: event.clientX - box.left,
          y: event.clientY - box.top,
          spread: 360,
          power: 0.32,
          count: live.current.count * 0.6
        });
      };

      const observer = new ResizeObserver(resize);
      observer.observe(host);
      const io = new IntersectionObserver(entries => {
        visible = entries.some(entry => entry.isIntersecting);
        if (visible && alive) start();
      });
      io.observe(host);
      target.addEventListener('pointerdown', onPointer);
      resize();
      const introTimer = intro && !reduce ? window.setTimeout(() => api.current?.cannons(), 350) : 0;

      return () => {
        window.clearTimeout(introTimer);
        cancelAnimationFrame(raf);
        observer.disconnect();
        io.disconnect();
        target.removeEventListener('pointerdown', onPointer);
        api.current = null;
        backLayer.dispose();
        frontLayer.dispose();
      };
    }, [intro]);

    return <div ref={hostRef} className={`pointer-events-none absolute inset-0 ${className}`.trim()} />;
  }
);

PaperConfetti.displayName = 'PaperConfetti';

export default PaperConfetti;

