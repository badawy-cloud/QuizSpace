/**
 * Snow Globe — React Bits advent calendar, day 8 (8 December 2026).
 * Source: https://reactbits.dev/advent/8 — TypeScript + Tailwind variant, copied
 * as published (WebGL2 shader, no libraries). The shader, the snow physics and the
 * grab-and-shake interaction are upstream code and are kept byte for byte: the globe takes
 * the pointer itself, so a drag springs, tilts the scene inside the glass and kicks the snow
 * exactly as it does on the site. The `Local addition` lines are the only changes, and they
 * add the photo pan that this frame needs (spring, reach, commit) plus the uniform for it.
 */
'use client';


import { useEffect, useRef } from 'react';

export interface SnowGlobeProps {
  image?: string;
  size?: number;
  ior?: number;
  aberration?: number;
  glassThickness?: number;
  reflection?: number;
  snowCount?: number;
  flakeSize?: number;
  fallSpeed?: number;
  swirl?: number;
  shadow?: number;
  intro?: boolean;
  theme?: 'dark' | 'light';
  /** Local addition: pan of the photo inside the glass, in image UV units. */
  imageOffset?: { x: number; y: number };
  /** Local addition: magnification of the photo (1 = as published). */
  imageZoom?: number;
  /** Local addition: overall flake opacity, so snow can be an accent on a small globe. */
  flakeAlpha?: number;
  /** Local addition: how far the glass itself may travel under a drag, as a fraction of its radius. */
  dragReach?: number;
  /** Local addition: finger pixels per unit of image UV, so the photo keeps up with the hand. */
  panScale?: number;
  /** Local addition: how far the photo may pan, in image UV units. */
  panLimit?: number;
  /** Local addition: the pan a drag settled on, so the caller can save it. */
  onPanCommit?: (pan: { x: number; y: number }) => void;
  className?: string;
}

const PILE = 48;
const PILE_MAX = 0.4;
const PILE_VOLUME = 0.045;
const GLASS_IOR = 1.5;

const FULLSCREEN = `#version 300 es
const vec2 corners[3] = vec2[3](vec2(-1.0, -1.0), vec2(3.0, -1.0), vec2(-1.0, 3.0));
void main() {
  gl_Position = vec4(corners[gl_VertexID], 0.0, 1.0);
}`;

const INTERIOR = `#version 300 es
precision highp float;
out vec4 outColor;
uniform float uRatio;
uniform vec3 uCam;
uniform vec3 uCenter;
uniform float uR;
uniform float uRi;
uniform float uIor;
uniform float uAber;
uniform mat3 uTilt;
uniform sampler2D uImage;
uniform vec2 uImageScale;
uniform vec2 uImageOffset;
uniform float uImageZoom;
uniform float uImageOn;
uniform sampler2D uPile;
uniform vec3 uLight;
uniform float uDay;

const float PILE_MAX = ${PILE_MAX.toFixed(2)};

float hash(vec2 p) {
  p = fract(p * vec2(123.34, 456.21));
  p += dot(p, p + 45.32);
  return fract(p.x * p.y);
}

vec2 hitSphere(vec3 ro, vec3 rd, vec3 c, float r) {
  vec3 oc = ro - c;
  float b = dot(oc, rd);
  float h = b * b - (dot(oc, oc) - r * r);
  if (h < 0.0) return vec2(-1.0);
  h = sqrt(h);
  return vec2(-b - h, -b + h);
}

float floorY(vec2 xz) {
  return -sqrt(max(0.0, 1.0 - dot(xz, xz)));
}

float pileAt(vec2 xz) {
  return texture(uPile, xz * 0.5 + 0.5).r;
}

float above(vec3 p) {
  if (dot(p.xz, p.xz) > 0.62) return 1.0;
  float h = pileAt(p.xz);
  if (h < 0.014) return 1.0;
  return p.y - (floorY(p.xz) + h);
}

bool enter(vec2 w, float n, out vec3 E, out vec3 D) {
  vec3 rd = normalize(vec3(w, 0.0) - uCam);
  vec2 t = hitSphere(uCam, rd, uCenter, uR);
  if (t.x < 0.0) return false;
  vec3 p1 = uCam + rd * t.x;
  vec3 t1 = refract(rd, (p1 - uCenter) / uR, 1.0 / ${GLASS_IOR.toFixed(2)});
  vec2 s = hitSphere(p1, t1, uCenter, uRi);
  if (s.x < 0.0) return false;
  vec3 p2 = p1 + t1 * s.x;
  vec3 t2 = refract(t1, (p2 - uCenter) / uRi, ${GLASS_IOR.toFixed(2)} / n);
  if (dot(t2, t2) < 0.5) return false;
  E = (p2 - uCenter) / uRi;
  D = normalize(t2);
  return true;
}

vec3 backWall(vec3 h) {
  vec3 q = uTilt * h;
  vec3 c;
  if (uImageOn > 0.5) {
    vec2 uv = q.xy * (1.25 * uImageScale / uImageZoom) + vec2(0.5, 0.56) + uImageOffset;
    c = texture(uImage, uv).rgb;
    float over = smoothstep(0.84, 1.0, uv.y);
    float under = smoothstep(0.14, -0.02, uv.y);
    vec3 sky = textureLod(uImage, vec2(uv.x, 0.94), 6.0).rgb;
    vec3 ground = textureLod(uImage, vec2(uv.x, 0.03), 5.5).rgb;
    c = mix(c, sky, over);
    c = mix(c, ground, under) * 0.9;
  } else {
    c = mix(vec3(0.16, 0.18, 0.24), vec3(0.42, 0.5, 0.64), q.y * 0.5 + 0.5);
  }
  float curve = smoothstep(-0.15, 0.85, -h.z);
  return c * mix(0.62, 1.0, curve);
}

vec3 snowAt(vec3 p, vec3 dir) {
  float e = 0.025;
  float s0 = floorY(p.xz) + pileAt(p.xz);
  float fx = (floorY(p.xz + vec2(e, 0.0)) + pileAt(p.xz + vec2(e, 0.0)) - s0) / e;
  float fz = (floorY(p.xz + vec2(0.0, e)) + pileAt(p.xz + vec2(0.0, e)) - s0) / e;
  vec3 n = normalize(vec3(-fx, 1.0, -fz));
  vec3 L = normalize(uLight);
  float diff = clamp(dot(n, L) * 0.55 + 0.45, 0.0, 1.0);
  vec3 col = mix(vec3(0.74, 0.8, 0.9), vec3(1.06, 1.05, 1.03), diff);
  float grain = hash(floor(p.xz * 180.0));
  col *= 0.93 + 0.07 * grain;
  float glint = step(0.982, grain) * pow(max(dot(reflect(dir, n), L), 0.0), 6.0) * 1.6;
  return col * 0.94 + glint;
}

void main() {
  vec2 w = gl_FragCoord.xy / uRatio;
  vec3 E;
  vec3 D;
  if (!enter(w, uIor, E, D)) {
    outColor = vec4(0.0);
    return;
  }
  float tb = -2.0 * dot(E, D);
  vec3 H = E + D * tb;
  float topY = -1.0 + PILE_MAX + 0.03;
  bool snow = false;
  vec3 col = vec3(0.0);
  if (above(E) < 0.0) {
    col = snowAt(E, D);
    snow = true;
  } else if (min(E.y, H.y) < topY) {
    float prevT = 0.0;
    for (int i = 1; i <= 32; i++) {
      float t = tb * float(i) / 32.0;
      vec3 p = E + D * t;
      if (p.y < topY && above(p) < 0.0) {
        float a = prevT;
        float b = t;
        for (int k = 0; k < 6; k++) {
          float m = (a + b) * 0.5;
          if (above(E + D * m) < 0.0) b = m;
          else a = m;
        }
        col = snowAt(E + D * b, D);
        snow = true;
        break;
      }
      prevT = t;
    }
  }
  if (snow) {
    outColor = vec4(min(col, vec3(1.0)), 1.0);
    return;
  }
  {
    vec3 g = backWall(H);
    col = g;
    if (uAber > 0.0) {
      vec3 Er;
      vec3 Dr;
      vec3 Eb;
      vec3 Db;
      float spread = uAber * 0.018;
      if (enter(w, uIor - spread, Er, Dr)) col.r = backWall(Er + Dr * (-2.0 * dot(Er, Dr))).r;
      if (enter(w, uIor + spread, Eb, Db)) col.b = backWall(Eb + Db * (-2.0 * dot(Eb, Db))).b;
    }
  }
  col *= mix(1.0, 0.9, clamp(tb * 0.45, 0.0, 1.0));
  outColor = vec4(col, 1.0);
}`;

const FLAKE_VERT = `#version 300 es
in vec3 aLocal;
in vec3 aInfo;
uniform vec2 uView;
uniform float uRatio;
uniform vec3 uCam;
uniform vec3 uCenter;
uniform float uR;
uniform float uScale;
uniform float uIor;
out float vAlpha;
out float vSoft;
void main() {
  vec3 X = uCenter + aLocal * uScale;
  vec3 e = uCam - uCenter;
  float dist = length(e);
  vec3 e1 = e / dist;
  vec3 v = X - uCenter;
  float a = dot(v, e1);
  vec3 bv = v - e1 * a;
  float b = length(bv);
  vec3 e2 = b > 1e-5 ? bv / b : vec3(1.0, 0.0, 0.0);
  float lo = 0.0;
  float hi = acos(min(1.0, uR / dist)) - 1e-4;
  float eta = 1.0 / uIor;
  for (int it = 0; it < 18; it++) {
    float mid = 0.5 * (lo + hi);
    vec2 n = vec2(cos(mid), sin(mid));
    vec2 S = uR * n;
    vec2 i2 = normalize(S - vec2(dist, 0.0));
    float cosi = -dot(i2, n);
    float k = 1.0 - eta * eta * (1.0 - cosi * cosi);
    float g = 1.0;
    if (k >= 0.0) {
      vec2 t = eta * i2 + (eta * cosi - sqrt(k)) * n;
      g = t.x * (b - S.y) - t.y * (a - S.x);
    }
    if (g < 0.0) lo = mid;
    else hi = mid;
  }
  float phi = 0.5 * (lo + hi);
  vec3 P = uCenter + e1 * uR * cos(phi) + e2 * uR * sin(phi);
  float f = uCam.z / (uCam.z - P.z);
  vec2 screen = uCam.xy + (P.xy - uCam.xy) * f;
  gl_Position = vec4(screen / uView * 2.0 - 1.0, 0.0, 1.0);
  float px = aInfo.x * uRatio;
  gl_PointSize = max(1.0, px);
  vAlpha = aInfo.y * min(1.0, px * px);
  vSoft = aInfo.z;
}`;

const FLAKE_FRAG = `#version 300 es
precision highp float;
in float vAlpha;
in float vSoft;
uniform float uFlakeAlpha;
out vec4 outColor;
void main() {
  float d = length(gl_PointCoord - 0.5) * 2.0;
  float a = (1.0 - smoothstep(1.0 - vSoft, 1.0, d)) * vAlpha * uFlakeAlpha;
  outColor = vec4(vec3(0.97, 0.98, 1.0) * a, a);
}`;

const COMPOSITE = `#version 300 es
precision highp float;
out vec4 outColor;
uniform sampler2D uInterior;
uniform vec2 uView;
uniform float uRatio;
uniform vec3 uCam;
uniform vec3 uCenter;
uniform float uR;
uniform float uReflection;
uniform float uShadow;
uniform float uDay;
uniform float uFade;

vec3 studio(vec3 d) {
  vec2 a = vec2(atan(d.x, d.z), d.y);
  float dome = smoothstep(-0.2, 1.0, d.y) * 0.06 + smoothstep(0.0, 1.0, d.z) * 0.03;
  return vec3(dome) * mix(1.0, 4.0, uDay);
}

vec4 lightOf(vec3 c) {
  c = c / (1.0 + c * 0.25);
  float a = clamp(max(c.r, max(c.g, c.b)), 0.0, 1.0);
  return vec4(min(c, vec3(a)), a);
}

vec4 floorAt(vec2 w) {
  vec2 sc = uCenter.xy + vec2(uR * 0.1, -uR * 1.03);
  vec2 rr = vec2(uR * 0.92, uR * 0.15);
  float e = length((w - sc) / rr);
  float dark = (1.0 - smoothstep(0.15, 1.05, e)) * 0.5 + (1.0 - smoothstep(0.0, 0.45, e)) * 0.3;
  vec2 cc = sc + vec2(uR * 0.16, uR * 0.025);
  float ce = length((w - cc) / (rr * vec2(0.4, 0.45)));
  float caustic = exp(-ce * ce * 2.6);
  float alpha = dark * uShadow * mix(0.75, 0.32, uDay);
  vec3 glow = vec3(1.0, 0.97, 0.9) * caustic * uShadow * mix(0.32, 0.5, uDay);
  alpha = alpha * (1.0 - caustic * 0.8) + max(glow.r, max(glow.g, glow.b));
  return vec4(min(glow, vec3(alpha)), alpha);
}

void main() {
  vec2 w = gl_FragCoord.xy / uRatio;
  vec3 rd = normalize(vec3(w, 0.0) - uCam);
  vec3 oc = uCam - uCenter;
  float b = dot(oc, rd);
  float c2 = dot(oc, oc) - b * b;
  float miss = sqrt(max(c2, 0.0)) - uR;
  float px = length(oc) / uCam.z / uRatio;
  float cover = clamp(0.5 - miss / px, 0.0, 1.0);
  vec4 outside = floorAt(w);
  if (cover <= 0.0) {
    outColor = outside * uFade;
    return;
  }
  float t0 = -b - sqrt(max(uR * uR - c2, 0.0));
  vec3 P = uCam + rd * t0;
  vec3 n = normalize(P - uCenter);
  float cosi = clamp(-dot(rd, n), 0.0, 1.0);
  float fresnel = 0.04 + 0.96 * pow(1.0 - cosi, 5.0);
  vec4 inner = texture(uInterior, gl_FragCoord.xy / (uView * uRatio));

  vec4 glass = inner * (1.0 - fresnel);
  float shell = (1.0 - inner.a) * 0.18;
  glass += vec4(vec3(mix(0.02, 0.85, uDay)) * shell, shell) * (1.0 - glass.a);
  float edge = 1.0 - smoothstep(0.0, 0.22, cosi);
  vec3 edgeCol = mix(vec3(0.7, 0.75, 0.85), vec3(0.12, 0.13, 0.16), uDay);
  glass = mix(glass, vec4(edgeCol * 0.55, 0.55), edge * 0.5);

  vec4 refl = lightOf(studio(reflect(rd, n)) * uReflection * fresnel);
  glass = refl + glass * (1.0 - refl.a);
  vec2 facing = normalize(vec2(-0.42, 0.55));
  float rim = pow(1.0 - cosi, 3.0) * (0.25 + 0.75 * abs(dot(normalize(n.xy + 1e-5), facing))) * 0.5 * uReflection;
  rim *= smoothstep(0.0, 0.08, cosi);
  glass = vec4(vec3(rim), rim) + glass * (1.0 - rim);

  outColor = mix(outside, glass, cover) * uFade;
}`;

const compile = (gl: WebGL2RenderingContext, type: number, source: string) => {
  const shader = gl.createShader(type)!;
  gl.shaderSource(shader, source);
  gl.compileShader(shader);
  return shader;
};

const link = (gl: WebGL2RenderingContext, vertex: string, fragment: string, attributes: string[] = []) => {
  const program = gl.createProgram()!;
  gl.attachShader(program, compile(gl, gl.VERTEX_SHADER, vertex));
  gl.attachShader(program, compile(gl, gl.FRAGMENT_SHADER, fragment));
  attributes.forEach((name, i) => gl.bindAttribLocation(program, i, name));
  gl.linkProgram(program);
  return gl.getProgramParameter(program, gl.LINK_STATUS) ? program : null;
};

const SnowGlobe = ({
  image,
  size = 0.74,
  ior = 1.33,
  aberration = 0.25,
  glassThickness = 0.04,
  reflection = 1,
  snowCount = 12000,
  flakeSize = 1,
  fallSpeed = 1,
  swirl = 1,
  shadow = 0.6,
  intro = true,
  theme = 'dark',
  imageOffset = { x: 0, y: 0 },
  imageZoom = 1,
  flakeAlpha = 1,
  dragReach = 0.9,
  panScale = 0,
  panLimit = 0.12,
  onPanCommit,
  className = ''
}: SnowGlobeProps) => {
  const hostRef = useRef<HTMLDivElement>(null);
  const live = useRef({
    size,
    ior,
    aberration,
    glassThickness,
    reflection,
    flakeSize,
    fallSpeed,
    swirl,
    shadow,
    theme,
    imageOffset,
    imageZoom,
    flakeAlpha,
    dragReach,
    panScale,
    panLimit,
    onPanCommit
  });
  live.current = { size, ior, aberration, glassThickness, reflection, flakeSize, fallSpeed, swirl, shadow, theme, imageOffset, imageZoom, flakeAlpha, dragReach, panScale, panLimit, onPanCommit };

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return undefined;
    const reduce = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
    const canvas = document.createElement('canvas');
    canvas.className = 'absolute inset-0 block h-full w-full group-[.is-dragging]:cursor-grabbing';
    host.appendChild(canvas);
    const gl = canvas.getContext('webgl2', { alpha: true, premultipliedAlpha: true, antialias: false });
    if (!gl) {
      canvas.remove();
      return undefined;
    }
    const interiorProgram = link(gl, FULLSCREEN, INTERIOR);
    const compositeProgram = link(gl, FULLSCREEN, COMPOSITE);
    const flakeProgram = link(gl, FLAKE_VERT, FLAKE_FRAG, ['aLocal', 'aInfo']);
    if (!interiorProgram || !compositeProgram || !flakeProgram) {
      canvas.remove();
      return undefined;
    }
    const locs = new Map<string, WebGLUniformLocation | null>();
    const u = (program: WebGLProgram, name: string) => {
      const key = `${program === interiorProgram ? 'i' : program === compositeProgram ? 'c' : 'f'}:${name}`;
      if (!locs.has(key)) locs.set(key, gl.getUniformLocation(program, name));
      return locs.get(key)!;
    };

    const emptyVao = gl.createVertexArray();
    const flakeVao = gl.createVertexArray();
    const count = Math.max(0, Math.min(30000, Math.round(snowCount)));
    const flakeData = new Float32Array(Math.max(1, count) * 6);
    const flakeBuffer = gl.createBuffer();
    gl.bindVertexArray(flakeVao);
    gl.bindBuffer(gl.ARRAY_BUFFER, flakeBuffer);
    gl.bufferData(gl.ARRAY_BUFFER, flakeData.byteLength, gl.DYNAMIC_DRAW);
    gl.enableVertexAttribArray(0);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 24, 0);
    gl.enableVertexAttribArray(1);
    gl.vertexAttribPointer(1, 3, gl.FLOAT, false, 24, 12);
    gl.bindVertexArray(null);

    const imageTexture = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, imageTexture);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE, new Uint8Array([40, 44, 56, 255]));
    let imageOn = 0;
    const imageScale = [1, 1];

    const pileTexture = gl.createTexture()!;
    const pileHalf = new Uint16Array(PILE * PILE);
    const halfFloat = new Float32Array(1);
    const halfInt = new Uint32Array(halfFloat.buffer);
    const toHalf = (v: number) => {
      halfFloat[0] = v;
      const x = halfInt[0];
      const exp = ((x >> 23) & 0xff) - 112;
      if (exp <= 0) return 0;
      if (exp >= 31) return 0x7bff;
      return (exp << 10) | ((x >> 13) & 0x3ff);
    };
    gl.bindTexture(gl.TEXTURE_2D, pileTexture);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.R16F, PILE, PILE, 0, gl.RED, gl.HALF_FLOAT, pileHalf);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);

    const interiorTexture = gl.createTexture()!;
    gl.bindTexture(gl.TEXTURE_2D, interiorTexture);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
    gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
    const interiorFbo = gl.createFramebuffer();

    let disposed = false;
    if (image) {
      const img = new Image();
      img.crossOrigin = 'anonymous';
      img.onload = () => {
        if (disposed) return;
        gl.bindTexture(gl.TEXTURE_2D, imageTexture);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, img);
        gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, false);
        gl.generateMipmap(gl.TEXTURE_2D);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_S, gl.MIRRORED_REPEAT);
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        const aspect = img.naturalWidth / img.naturalHeight;
        imageScale[0] = aspect > 1 ? 1 / aspect : 1;
        imageScale[1] = aspect > 1 ? 1 : aspect;
        imageOn = 1;
        wake();
      };
      img.src = image;
    }

    let width = 1;
    let height = 1;
    let ratio = 1;
    let raf = 0;
    let last = 0;
    let clock = 0;
    let visible = true;
    let fade = intro && !reduce ? 0 : 1;

    const pos = new Float32Array(count * 3);
    const vel = new Float32Array(count * 3);
    const radius = new Float32Array(count);
    const phase = new Float32Array(count);
    const response = new Float32Array(count);
    const settled = new Uint8Array(count);
    const pile = new Float32Array(PILE * PILE);
    const smoothA = new Float32Array(PILE * PILE);
    const smoothB = new Float32Array(PILE * PILE);
    const dropVolume = PILE_VOLUME / (Math.max(1, count) * 1.1 * (2 / PILE) * (2 / PILE));
    let swirlAmp = 0;
    const current = [0, 0, 0];

    const globe = { x: 0, y: 0, vx: 0, vy: 0, tx: 0, ty: 0, tiltX: 0, tiltZ: 0 };
    const drag = { active: false, moved: false, id: -1, sx: 0, sy: 0, ox: 0, oy: 0, px: 0, py: 0 };
    // Local addition: the photo inside the glass. It springs with the same constants as the glass,
    // because in this frame the photo is the weight the hand is dragging.
    const panState = {
      x: live.current.imageOffset.x,
      y: live.current.imageOffset.y,
      tx: live.current.imageOffset.x,
      ty: live.current.imageOffset.y,
      vx: 0,
      vy: 0
    };
    let panProp = { x: live.current.imageOffset.x, y: live.current.imageOffset.y };
    let lastPointer: { x: number; y: number; t: number } | null = null;

    const random = (() => {
      let s = 1234567;
      return () => {
        s = (s * 16807) % 2147483647;
        return s / 2147483647;
      };
    })();

    const floorY = (x: number, z: number) => -Math.sqrt(Math.max(0, 1 - x * x - z * z));
    const pileIndex = (x: number, z: number) => {
      const gx = Math.min(PILE - 1, Math.max(0, Math.floor((x * 0.5 + 0.5) * PILE)));
      const gz = Math.min(PILE - 1, Math.max(0, Math.floor((z * 0.5 + 0.5) * PILE)));
      return gz * PILE + gx;
    };
    const pileAt = (x: number, z: number) => {
      const fx = (x * 0.5 + 0.5) * PILE - 0.5;
      const fz = (z * 0.5 + 0.5) * PILE - 0.5;
      const x0 = Math.max(0, Math.min(PILE - 1, Math.floor(fx)));
      const z0 = Math.max(0, Math.min(PILE - 1, Math.floor(fz)));
      const x1 = Math.min(PILE - 1, x0 + 1);
      const z1 = Math.min(PILE - 1, z0 + 1);
      const tx = Math.max(0, Math.min(1, fx - x0));
      const tz = Math.max(0, Math.min(1, fz - z0));
      const a = pile[z0 * PILE + x0] + (pile[z0 * PILE + x1] - pile[z0 * PILE + x0]) * tx;
      const b = pile[z1 * PILE + x0] + (pile[z1 * PILE + x1] - pile[z1 * PILE + x0]) * tx;
      return a + (b - a) * tz;
    };
    const surfaceAt = (x: number, z: number, lim = 0.97) =>
      -Math.sqrt(Math.max(0, lim * lim - x * x - z * z)) + pileAt(x, z);
    const deposit = (x: number, z: number, amount: number) => {
      const i = pileIndex(x, z);
      pile[i] = Math.max(0, Math.min(PILE_MAX, pile[i] + amount));
    };
    const cellSize = 2 / PILE;
    const insideFloor = new Uint8Array(PILE * PILE);
    for (let gz = 0; gz < PILE; gz++) {
      for (let gx = 0; gx < PILE; gx++) {
        const x = ((gx + 0.5) / PILE) * 2 - 1;
        const z = ((gz + 0.5) / PILE) * 2 - 1;
        insideFloor[gz * PILE + gx] = x * x + z * z < 0.86 ? 1 : 0;
      }
    }
    const relax = () => {
      const repose = cellSize * 0.42;
      for (let pass = 0; pass < 3; pass++) {
        for (let gz = 0; gz < PILE; gz++) {
          for (let gx = 0; gx < PILE; gx++) {
            const i = gz * PILE + gx;
            if (!insideFloor[i]) continue;
            const x = ((gx + 0.5) / PILE) * 2 - 1;
            const z = ((gz + 0.5) / PILE) * 2 - 1;
            const hi = floorY(x, z) + pile[i];
            const neighbours = [
              [gx + 1, gz],
              [gx, gz + 1]
            ];
            for (const [nx, nz] of neighbours) {
              if (nx >= PILE || nz >= PILE) continue;
              const j = nz * PILE + nx;
              if (!insideFloor[j]) continue;
              const xj = ((nx + 0.5) / PILE) * 2 - 1;
              const zj = ((nz + 0.5) / PILE) * 2 - 1;
              const hj = floorY(xj, zj) + pile[j];
              const diff = hi - hj;
              if (diff > repose && pile[i] > 0) {
                const move = Math.min(pile[i], (diff - repose) * 0.3);
                pile[i] -= move;
                pile[j] += move;
              } else if (-diff > repose && pile[j] > 0) {
                const move = Math.min(pile[j], (-diff - repose) * 0.3);
                pile[j] -= move;
                pile[i] += move;
              }
            }
          }
        }
      }
    };

    for (let i = 0; i < count; i++) {
      let x = 0;
      let y = 0;
      let z = 0;
      do {
        x = random() * 2 - 1;
        y = random() * 2 - 1;
        z = random() * 2 - 1;
      } while (x * x + y * y + z * z > 0.9);
      pos[i * 3] = x;
      pos[i * 3 + 1] = y;
      pos[i * 3 + 2] = z;
      const kind = random();
      radius[i] = kind < 0.68 ? 0.5 + random() * 0.5 : kind < 0.95 ? 1.0 + random() * 1.1 : 2.3 + random() * 2.4;
      phase[i] = random() * Math.PI * 2;
      response[i] = (1.6 + random() * 2.4) / (0.6 + radius[i] * 0.25);
    }

    const flow = (x: number, y: number, z: number, out: number[]) => {
      out[0] = current[0];
      out[1] = current[1];
      out[2] = current[2];
      if (swirlAmp < 0.002) return;
      const t = clock;
      const amp = swirlAmp * 0.5;
      const k1 = 2.4;
      const p1 = t * 0.7;
      const p2 = t * 0.9 + 1.1;
      const p3 = t * 0.6 + 2.3;
      out[0] += (Math.sin(k1 * z + p1) + 0.8 * Math.cos(k1 * y + p2)) * amp;
      out[1] += (0.65 * Math.sin(k1 * x + p3) + Math.cos(k1 * z + p1)) * amp;
      out[2] += (0.8 * Math.sin(k1 * y + p2) + 0.65 * Math.cos(k1 * x + p3)) * amp;
      const k2 = 5.6;
      const q1 = t * 1.3 + 4.0;
      const q2 = t * 1.1 + 0.4;
      const q3 = t * 1.5 + 5.2;
      const amp2 = amp * 0.5;
      out[0] += (Math.sin(k2 * y + q1) + 0.7 * Math.cos(k2 * z + q2)) * amp2;
      out[1] += (0.7 * Math.sin(k2 * z + q2) + Math.cos(k2 * x + q3)) * amp2;
      out[2] += (Math.sin(k2 * x + q3) + 0.7 * Math.cos(k2 * y + q1)) * amp2;
    };

    const shake = (strength: number, dx = random() - 0.5, dy = random() * 0.5) => {
      swirlAmp = Math.min(2.4, swirlAmp + strength * Math.max(0.2, live.current.swirl));
      current[0] += dx * strength * 0.8;
      current[1] += dy * strength * 0.8;
      current[2] += (random() - 0.5) * strength * 0.4;
    };

    const scratch = [0, 0, 0];
    let pileDirty = true;
    let freeCount = count;

    const simulate = (dt: number) => {
      const fall = 0.11 * Math.max(0.1, live.current.fallSpeed);
      swirlAmp *= Math.exp(-dt / 3.2);
      const decay = Math.exp(-dt * 0.9);
      current[0] *= decay;
      current[1] *= decay;
      current[2] *= decay;
      const agitation = swirlAmp + Math.hypot(current[0], current[1], current[2]) * 0.5;
      freeCount = 0;
      for (let i = 0; i < count; i++) {
        const k = i * 3;
        let x = pos[k];
        let y = pos[k + 1];
        let z = pos[k + 2];
        const r = radius[i] * 0.0035;
        if (settled[i]) {
          const depth = Math.max(0, surfaceAt(x, z) - y);
          const rate = Math.min(14, Math.max(0, agitation - 0.1) * 9) * Math.exp(-depth / 0.06);
          if (rate > 0 && random() < rate * dt) {
            settled[i] = 0;
            deposit(x, z, -dropVolume * radius[i]);
            pileDirty = true;
            flow(x, y, z, scratch);
            vel[k] = scratch[0] + (random() - 0.5) * 1.6 * agitation;
            vel[k + 1] = scratch[1] + 0.15 + (0.2 + random() * 0.9) * agitation;
            vel[k + 2] = scratch[2] + (random() - 0.5) * 1.6 * agitation;
          } else {
            continue;
          }
        }
        freeCount++;
        flow(x, y, z, scratch);
        const sink = fall * (0.32 + radius[i] * 0.22);
        const flutter = Math.sin(clock * 1.7 + phase[i]) * 0.018;
        const follow = Math.min(1, dt * response[i]);
        vel[k] += (scratch[0] + flutter - vel[k]) * follow;
        vel[k + 1] += (scratch[1] - sink - vel[k + 1]) * follow;
        vel[k + 2] += (scratch[2] + Math.cos(clock * 1.3 + phase[i]) * 0.014 - vel[k + 2]) * follow;
        if (agitation > 0.03) {
          const kick = agitation * 2.4 * Math.sqrt(dt);
          vel[k] += (random() - 0.5) * kick;
          vel[k + 1] += (random() - 0.5) * kick;
          vel[k + 2] += (random() - 0.5) * kick;
        }
        x += vel[k] * dt;
        y += vel[k + 1] * dt;
        z += vel[k + 2] * dt;
        const d = Math.hypot(x, y, z);
        const limit = 0.985 - r;
        if (d > limit) {
          const nx = x / d;
          const ny = y / d;
          const nz = z / d;
          x = nx * limit;
          y = ny * limit;
          z = nz * limit;
          const vn = vel[k] * nx + vel[k + 1] * ny + vel[k + 2] * nz;
          if (vn > 0) {
            vel[k] -= nx * vn * 1.4;
            vel[k + 1] -= ny * vn * 1.4;
            vel[k + 2] -= nz * vn * 1.4;
          }
        }
        const snowDepth = pileAt(x, z);
        const s = surfaceAt(x, z, limit);
        if (y < 0 && y < s + r * 0.5) {
          const flat = x * x + z * z < 0.42 || snowDepth > 0.03;
          if (flat && agitation < 0.5) {
            y = s + r * 0.4;
            settled[i] = 1;
            deposit(x, z, dropVolume * radius[i]);
            pileDirty = true;
          } else if (snowDepth > 0.01) {
            y = s;
            if (vel[k + 1] < 0) vel[k + 1] *= -0.3;
          }
        }
        pos[k] = x;
        pos[k + 1] = y;
        pos[k + 2] = z;
      }
      if (pileDirty) relax();
    };

    const uploadPile = () => {
      smoothA.set(pile);
      for (let pass = 0; pass < 2; pass++) {
        for (let gz = 0; gz < PILE; gz++) {
          for (let gx = 0; gx < PILE; gx++) {
            let sum = 0;
            let weight = 0;
            for (let oz = -1; oz <= 1; oz++) {
              for (let ox = -1; ox <= 1; ox++) {
                const nx = gx + ox;
                const nz = gz + oz;
                if (nx < 0 || nz < 0 || nx >= PILE || nz >= PILE) continue;
                const w = ox === 0 && oz === 0 ? 4 : ox === 0 || oz === 0 ? 2 : 1;
                sum += smoothA[nz * PILE + nx] * w;
                weight += w;
              }
            }
            smoothB[gz * PILE + gx] = sum / weight;
          }
        }
        smoothA.set(smoothB);
      }
      for (let i = 0; i < pile.length; i++) pileHalf[i] = toHalf(smoothA[i]);
      gl.bindTexture(gl.TEXTURE_2D, pileTexture);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 2);
      gl.texSubImage2D(gl.TEXTURE_2D, 0, 0, 0, PILE, PILE, gl.RED, gl.HALF_FLOAT, pileHalf);
      gl.pixelStorei(gl.UNPACK_ALIGNMENT, 4);
      pileDirty = false;
    };

    const geometry = () => {
      const l = live.current;
      const R = (Math.min(width, height) * Math.max(0.2, Math.min(0.95, l.size))) / 2;
      const focal = height / 2 / Math.tan((30 * Math.PI) / 360);
      const cam = [width / 2, height / 2, focal];
      const center = [width / 2 + globe.x, height / 2 + R * 0.09 + globe.y, 0];
      const Ri = R * (1 - Math.max(0.005, Math.min(0.2, l.glassThickness)));
      return { R, Ri, cam, center, focal };
    };

    const fillFlakes = (g: ReturnType<typeof geometry>) => {
      const l = live.current;
      const base = Math.max(0.2, l.flakeSize) * Math.max(0.8, g.R / 240);
      let drawn = 0;
      for (let i = 0; i < count; i++) {
        const k = i * 3;
        const x = pos[k];
        const y = pos[k + 1];
        const z = pos[k + 2];
        if (settled[i] && y < surfaceAt(x, z) - 0.006) continue;
        const big = radius[i] > 2.2;
        const near = Math.max(0, z);
        const twinkle = 0.85 + 0.15 * Math.sin(clock * 2.3 + phase[i] * 3.0);
        const o = drawn * 6;
        flakeData[o] = x;
        flakeData[o + 1] = y;
        flakeData[o + 2] = z;
        flakeData[o + 3] = base * radius[i] * (1 + near * 0.4);
        flakeData[o + 4] = (big ? 0.7 : settled[i] ? 0.8 : 0.95) * twinkle;
        flakeData[o + 5] = big ? 0.65 : 0.35;
        drawn++;
      }
      return drawn;
    };

    const render = () => {
      const l = live.current;
      const g = geometry();
      const day = l.theme === 'light' ? 1 : 0;
      const W = canvas.width;
      const H = canvas.height;
      if (pileDirty) uploadPile();

      gl.bindFramebuffer(gl.FRAMEBUFFER, interiorFbo);
      gl.viewport(0, 0, W, H);
      gl.clearColor(0, 0, 0, 0);
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.useProgram(interiorProgram);
      gl.bindVertexArray(emptyVao);
      gl.uniform1f(u(interiorProgram, 'uRatio'), ratio);
      gl.uniform3fv(u(interiorProgram, 'uCam'), g.cam);
      gl.uniform3fv(u(interiorProgram, 'uCenter'), g.center);
      gl.uniform1f(u(interiorProgram, 'uR'), g.R);
      gl.uniform1f(u(interiorProgram, 'uRi'), g.Ri);
      gl.uniform1f(u(interiorProgram, 'uIor'), Math.max(1.0, Math.min(2.2, l.ior)));
      gl.uniform1f(u(interiorProgram, 'uAber'), Math.max(0, l.aberration));
      const cx = Math.cos(globe.tiltX);
      const sx = Math.sin(globe.tiltX);
      const cz = Math.cos(globe.tiltZ);
      const sz = Math.sin(globe.tiltZ);
      gl.uniformMatrix3fv(u(interiorProgram, 'uTilt'), false, [
        cz,
        sz,
        0,
        -sz * cx,
        cz * cx,
        sx,
        sz * sx,
        -cz * sx,
        cx
      ]);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, imageTexture);
      gl.uniform1i(u(interiorProgram, 'uImage'), 0);
      gl.uniform2f(u(interiorProgram, 'uImageScale'), imageScale[0] * 0.92, imageScale[1] * 0.92);
      gl.uniform2f(u(interiorProgram, 'uImageOffset'), panState.x, panState.y);
      gl.uniform1f(u(interiorProgram, 'uImageZoom'), Math.max(1, l.imageZoom));
      gl.uniform1f(u(interiorProgram, 'uImageOn'), imageOn);
      gl.activeTexture(gl.TEXTURE1);
      gl.bindTexture(gl.TEXTURE_2D, pileTexture);
      gl.uniform1i(u(interiorProgram, 'uPile'), 1);
      gl.uniform3f(u(interiorProgram, 'uLight'), -0.45, 0.8, 0.4);
      gl.uniform1f(u(interiorProgram, 'uDay'), day);
      gl.drawArrays(gl.TRIANGLES, 0, 3);

      const drawn = fillFlakes(g);
      if (drawn) {
        gl.useProgram(flakeProgram);
        gl.bindVertexArray(flakeVao);
        gl.bindBuffer(gl.ARRAY_BUFFER, flakeBuffer);
        gl.bufferSubData(gl.ARRAY_BUFFER, 0, flakeData, 0, drawn * 6);
        gl.uniform2f(u(flakeProgram, 'uView'), width, height);
        gl.uniform1f(u(flakeProgram, 'uRatio'), ratio);
        gl.uniform3fv(u(flakeProgram, 'uCam'), g.cam);
        gl.uniform3fv(u(flakeProgram, 'uCenter'), g.center);
        gl.uniform1f(u(flakeProgram, 'uR'), g.R);
        gl.uniform1f(u(flakeProgram, 'uScale'), g.Ri * 0.985);
        gl.uniform1f(u(flakeProgram, 'uIor'), Math.max(1.0, Math.min(2.2, l.ior)));
        gl.uniform1f(u(flakeProgram, 'uFlakeAlpha'), Math.max(0, Math.min(1, l.flakeAlpha)));
        gl.enable(gl.BLEND);
        gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
        gl.drawArrays(gl.POINTS, 0, drawn);
        gl.disable(gl.BLEND);
      }

      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      gl.viewport(0, 0, W, H);
      gl.clearColor(0, 0, 0, 0);
      gl.clear(gl.COLOR_BUFFER_BIT);
      gl.useProgram(compositeProgram);
      gl.bindVertexArray(emptyVao);
      gl.activeTexture(gl.TEXTURE0);
      gl.bindTexture(gl.TEXTURE_2D, interiorTexture);
      gl.uniform1i(u(compositeProgram, 'uInterior'), 0);
      gl.uniform2f(u(compositeProgram, 'uView'), width, height);
      gl.uniform1f(u(compositeProgram, 'uRatio'), ratio);
      gl.uniform3fv(u(compositeProgram, 'uCam'), g.cam);
      gl.uniform3fv(u(compositeProgram, 'uCenter'), g.center);
      gl.uniform1f(u(compositeProgram, 'uR'), g.R);
      gl.uniform1f(u(compositeProgram, 'uReflection'), Math.max(0, l.reflection));
      gl.uniform1f(u(compositeProgram, 'uShadow'), Math.max(0, l.shadow));
      gl.uniform1f(u(compositeProgram, 'uDay'), day);
      gl.uniform1f(u(compositeProgram, 'uFade'), fade);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    };

    const resize = () => {
      const rect = host.getBoundingClientRect();
      width = Math.max(1, rect.width);
      height = Math.max(1, rect.height);
      ratio = Math.min(2, window.devicePixelRatio || 1);
      canvas.width = Math.round(width * ratio);
      canvas.height = Math.round(height * ratio);
      gl.bindTexture(gl.TEXTURE_2D, interiorTexture);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA8, canvas.width, canvas.height, 0, gl.RGBA, gl.UNSIGNED_BYTE, null);
      gl.bindFramebuffer(gl.FRAMEBUFFER, interiorFbo);
      gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, interiorTexture, 0);
      gl.bindFramebuffer(gl.FRAMEBUFFER, null);
      wake();
    };

    let idleFrames = 0;
    const loop = (now: number) => {
      raf = 0;
      if (!visible) return;
      const frame = last ? Math.min(1 / 30, (now - last) / 1000) : 1 / 60;
      last = now;
      clock += frame;
      fade = Math.min(1, fade + frame / 0.7);

      const prevVx = globe.vx;
      const prevVy = globe.vy;
      const prevPanVx = panState.vx;
      const prevPanVy = panState.vy;
      const k = drag.active ? 260 : 110;
      const c = drag.active ? 26 : 9;
      globe.vx += ((globe.tx - globe.x) * k - globe.vx * c) * frame;
      globe.vy += ((globe.ty - globe.y) * k - globe.vy * c) * frame;
      globe.x += globe.vx * frame;
      globe.y += globe.vy * frame;
      // Local addition: the photo springs toward the hand with the same constants as the glass, and
      // the tilt and the snow's kick come from whichever of the two is actually moving.
      const panK = drag.active ? 260 : 110;
      const panC = drag.active ? 26 : 9;
      panState.vx += ((panState.tx - panState.x) * panK - panState.vx * panC) * frame;
      panState.vy += ((panState.ty - panState.y) * panK - panState.vy * panC) * frame;
      panState.x += panState.vx * frame;
      panState.y += panState.vy * frame;
      const g = geometry();
      const panPx = live.current.panScale > 0 ? 1 / live.current.panScale : 0;
      const vx = globe.vx + panState.vx * panPx;
      const vy = globe.vy + panState.vy * panPx;
      const ax = (vx - (prevVx + prevPanVx * panPx)) / frame / g.R;
      const ay = (vy - (prevVy + prevPanVy * panPx)) / frame / g.R;
      const jolt = Math.hypot(ax, ay);
      if (jolt > 0.2) {
        const s = Math.max(0.2, live.current.swirl);
        current[0] -= ax * frame * 0.12 * s;
        current[1] -= ay * frame * 0.12 * s;
        swirlAmp = Math.min(2.8, swirlAmp + jolt * frame * 0.07 * s);
      }
      globe.tiltZ +=
        (Math.max(-0.35, Math.min(0.35, (-vx / g.R) * 0.12)) - globe.tiltZ) * Math.min(1, frame * 10);
      globe.tiltX += (Math.max(-0.35, Math.min(0.35, (vy / g.R) * 0.12)) - globe.tiltX) * Math.min(1, frame * 10);
      const rest = live.current.imageOffset;
      if (!drag.active && (Math.abs(rest.x - panProp.x) > 1e-6 || Math.abs(rest.y - panProp.y) > 1e-6)) {
        panProp = { x: rest.x, y: rest.y };
        panState.tx = rest.x;
        panState.ty = rest.y;
      }

      if (!reduce) {
        simulate(frame / 2);
        simulate(frame / 2);
      }
      render();
      const moving =
        Math.abs(globe.vx) + Math.abs(globe.vy) > 0.5 ||
        Math.abs(globe.tx - globe.x) + Math.abs(globe.ty - globe.y) > 0.5 ||
        (Math.abs(panState.vx) + Math.abs(panState.vy)) * panPx > 0.5 ||
        (Math.abs(panState.tx - panState.x) + Math.abs(panState.ty - panState.y)) * panPx > 0.5;
      const active = moving || drag.active || freeCount > 0 || swirlAmp > 0.01 || fade < 1;
      idleFrames = active ? 0 : idleFrames + 1;
      if (idleFrames < 20) raf = requestAnimationFrame(loop);
    };

    function wake() {
      idleFrames = 0;
      if (!raf && visible) {
        last = 0;
        raf = requestAnimationFrame(loop);
      }
    }

    if (intro && !reduce) {
      swirlAmp = 1.4 * Math.max(0.2, swirl);
      current[1] = 0.5;
    } else {
      for (let step = 0; step < 1400; step++) {
        clock += 1 / 30;
        simulate(1 / 30);
        if (freeCount === 0) break;
      }
    }

    const local = (event: PointerEvent) => {
      const rect = canvas.getBoundingClientRect();
      return { x: event.clientX - rect.left, y: rect.height - (event.clientY - rect.top) };
    };
    const insideGlobe = (p: { x: number; y: number }) => {
      const g = geometry();
      return Math.hypot(p.x - g.center[0], p.y - g.center[1]) < g.R * 1.02;
    };

    const onDown = (event: PointerEvent) => {
      const p = local(event);
      if (!insideGlobe(p)) return;
      drag.active = true;
      drag.moved = false;
      drag.id = event.pointerId;
      drag.sx = p.x;
      drag.sy = p.y;
      drag.ox = globe.x;
      drag.oy = globe.y;
      drag.px = panState.x;
      drag.py = panState.y;
      canvas.setPointerCapture(event.pointerId);
      host.classList.add('is-dragging');
      wake();
    };
    const onMove = (event: PointerEvent) => {
      const p = local(event);
      if (drag.active && drag.id === event.pointerId) {
        const dx = p.x - drag.sx;
        const dy = p.y - drag.sy;
        if (Math.hypot(dx, dy) > 4) drag.moved = true;
        const g = geometry();
        const reach = Math.max(0, Math.min(0.9, live.current.dragReach));
        const limit = g.R * reach;
        const len = Math.hypot(dx, dy);
        const k = len > limit ? (limit > 0 ? limit / len + (1 - limit / len) * 0.25 : 0) : 1;
        globe.tx = drag.ox + dx * k;
        globe.ty = drag.oy + dy * k;
        const scale = live.current.panScale;
        if (scale > 0) {
          const max = Math.max(0, live.current.panLimit);
          // The uniform samples the image, so the photo travels the other way from the sample.
          panState.tx = Math.max(-max, Math.min(max, drag.px - dx * scale));
          panState.ty = Math.max(-max, Math.min(max, drag.py - dy * scale));
        }
        wake();
        return;
      }
      const inside = insideGlobe(p);
      canvas.style.cursor = inside ? 'grab' : '';
      if (inside && lastPointer && event.pointerType === 'mouse') {
        const dt = Math.max(0.008, (event.timeStamp - lastPointer.t) / 1000);
        const speed = Math.hypot(p.x - lastPointer.x, p.y - lastPointer.y) / dt / geometry().R;
        if (speed > 0.5 && swirlAmp < 0.35) {
          swirlAmp = Math.min(0.35, swirlAmp + speed * 0.004 * Math.max(0.2, live.current.swirl));
          current[0] += ((p.x - lastPointer.x) / geometry().R) * 0.04;
          current[1] += ((p.y - lastPointer.y) / geometry().R) * 0.04;
          wake();
        }
      }
      lastPointer = { x: p.x, y: p.y, t: event.timeStamp };
    };
    const onUp = (event: PointerEvent) => {
      if (!drag.active || drag.id !== event.pointerId) return;
      drag.active = false;
      host.classList.remove('is-dragging');
      globe.tx = 0;
      globe.ty = 0;
      if (!drag.moved) {
        shake(1.1);
        globe.vy += geometry().R * 2.2;
      } else {
        live.current.onPanCommit?.({ x: panState.tx, y: panState.ty });
      }
      wake();
    };
    const onLeave = () => {
      lastPointer = null;
    };

    const observer = new ResizeObserver(resize);
    observer.observe(host);
    const io = new IntersectionObserver(entries => {
      visible = entries.some(entry => entry.isIntersecting);
      if (visible) wake();
    });
    io.observe(host);
    canvas.addEventListener('pointerdown', onDown);
    canvas.addEventListener('pointermove', onMove);
    canvas.addEventListener('pointerup', onUp);
    canvas.addEventListener('pointercancel', onUp);
    canvas.addEventListener('pointerleave', onLeave);
    (host as HTMLDivElement & { __wake?: () => void }).__wake = wake;
    resize();

    return () => {
      disposed = true;
      cancelAnimationFrame(raf);
      observer.disconnect();
      io.disconnect();
      canvas.removeEventListener('pointerdown', onDown);
      canvas.removeEventListener('pointermove', onMove);
      canvas.removeEventListener('pointerup', onUp);
      canvas.removeEventListener('pointercancel', onUp);
      canvas.removeEventListener('pointerleave', onLeave);
      delete (host as HTMLDivElement & { __wake?: () => void }).__wake;
      gl.deleteTexture(imageTexture);
      gl.deleteTexture(pileTexture);
      gl.deleteTexture(interiorTexture);
      gl.deleteFramebuffer(interiorFbo);
      gl.deleteBuffer(flakeBuffer);
      gl.deleteVertexArray(flakeVao);
      gl.deleteVertexArray(emptyVao);
      gl.deleteProgram(interiorProgram);
      gl.deleteProgram(compositeProgram);
      gl.deleteProgram(flakeProgram);
      canvas.remove();
    };
  }, [image, snowCount, intro]);

  useEffect(() => {
    (hostRef.current as (HTMLDivElement & { __wake?: () => void }) | null)?.__wake?.();
  }, [size, ior, aberration, glassThickness, reflection, flakeSize, fallSpeed, swirl, shadow, theme, imageOffset.x, imageOffset.y, imageZoom, flakeAlpha]);

  return (
    <div
      ref={hostRef}
      className={`group relative h-full w-full touch-none overflow-hidden select-none ${className}`.trim()}
    />
  );
};

export default SnowGlobe;

