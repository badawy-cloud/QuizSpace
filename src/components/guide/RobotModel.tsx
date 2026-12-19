import React, { useEffect, useRef, useState } from 'react';

/**
 * The app's one guide character: Quaternius' "Animated Robot" (CC0), unchanged, with its own baked clips.
 * Used by the tab guide and by the games hub card, so there is a single guide across the app.
 *
 * three.js and the model load lazily on first mount. Until they are ready, or if WebGL is not
 * available, the caller's children are shown instead (a flat fallback), so nothing waits on a download.
 */
export type RobotPose = 'idle' | 'wave' | 'yes' | 'thumbs' | 'dance' | 'no';

const CLIP: Record<RobotPose, string> = {
  idle: 'RobotArmature|Robot_Idle',
  wave: 'RobotArmature|Robot_Wave',
  yes: 'RobotArmature|Robot_Yes',
  thumbs: 'RobotArmature|Robot_ThumbsUp',
  dance: 'RobotArmature|Robot_Dance',
  no: 'RobotArmature|Robot_No',
};

export const GUIDE_ROBOT_URL = '/models/guide-robot.glb';

/**
 * The model ships in orange and grey. The app's guide is teal and sand, so the three source
 * materials are repainted at load time: Main -> body teal, Grey -> trim, hands and feet in sand,
 * Black -> the dark visor, eyes and joints, with the head bars lifted a shade so they read as
 * separate parts. Nothing in the file itself is changed.
 */
const PAINT = {
  body: '#2AC3BB',
  trim: '#FBDFC7',
  dark: '#072424',
  bars: '#0F3B3A',
};

function paintRobot(THREE: typeof import('three'), root: import('three').Object3D): void {
  const dark = new THREE.Color(PAINT.dark);
  const bars = new THREE.Color(PAINT.bars);
  root.traverse((obj) => {
    const mesh = obj as import('three').Mesh;
    if (!mesh.isMesh) return;
    const mats = Array.isArray(mesh.material) ? mesh.material : [mesh.material];
    const painted = mats.map((m) => {
      const std = m as import('three').MeshStandardMaterial;
      const next = std.clone();
      if (std.name === 'Main') {
        next.color.set(PAINT.body);
      } else if (std.name === 'Grey') {
        next.color.set(PAINT.trim);
      } else if (std.name === 'Black') {
        // Eyes and bars share this material; per-vertex colour tells them apart.
        next.color.set('#FFFFFF');
        next.vertexColors = true;
        next.metalness = 0.6;
        next.roughness = 0.24;
        const geo = mesh.geometry;
        const pos = geo.getAttribute('position');
        const colors = new Float32Array(pos.count * 3);
        let minY = Infinity;
        let maxY = -Infinity;
        for (let i = 0; i < pos.count; i += 1) {
          minY = Math.min(minY, pos.getY(i));
          maxY = Math.max(maxY, pos.getY(i));
        }
        const cut = minY + (maxY - minY) * BAR_CUT;
        for (let i = 0; i < pos.count; i += 1) {
          const c = pos.getY(i) > cut ? bars : dark;
          colors[i * 3] = c.r;
          colors[i * 3 + 1] = c.g;
          colors[i * 3 + 2] = c.b;
        }
        geo.setAttribute('color', new THREE.BufferAttribute(colors, 3));
      }
      next.needsUpdate = true;
      return next;
    });
    mesh.material = Array.isArray(mesh.material) ? painted : painted[0];
  });
}

/** Share of the head's dark-part height above which a vertex belongs to the head bars. */
const BAR_CUT = 0.7;

interface RobotModelProps {
  pose?: RobotPose;
  className?: string;
  /** Shown while loading and if the model cannot be shown. */
  fallback?: React.ReactNode;
}

export const RobotModel: React.FC<RobotModelProps> = ({ pose = 'idle', className = '', fallback = null }) => {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const [paintedFrame, setPaintedFrame] = useState(false);
  const [failed, setFailed] = useState(false);
  const setPoseRef = useRef<((p: RobotPose) => void) | null>(null);
  const poseRef = useRef(pose);
  poseRef.current = pose;

  useEffect(() => {
    let disposed = false;
    let cleanup = () => {};

    (async () => {
      try {
        const [THREE, { GLTFLoader }] = await Promise.all([
          import('three'),
          import('three/examples/jsm/loaders/GLTFLoader.js'),
        ]);
        if (disposed || !hostRef.current) return;
        const host = hostRef.current;
        const width = host.clientWidth || 160;
        const height = host.clientHeight || 160;

        const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
        renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
        renderer.setSize(width, height);
        renderer.domElement.style.width = '100%';
        renderer.domElement.style.height = '100%';
        renderer.domElement.setAttribute('aria-hidden', 'true');
        // The canvas stays invisible until the first frame is actually drawn, so a slow
        // import, a slow .glb or a dead GPU never leaves a bare box where the robot goes.
        renderer.domElement.style.opacity = '0';
        renderer.domElement.style.transition = 'opacity 200ms ease-out';
        const onContextLost = (event: Event) => {
          event.preventDefault();
          renderer.domElement.style.opacity = '0';
          if (!disposed) {
            setPaintedFrame(false);
            setFailed(true);
          }
        };
        renderer.domElement.addEventListener('webglcontextlost', onContextLost);
        host.appendChild(renderer.domElement);

        const scene = new THREE.Scene();
        const camera = new THREE.PerspectiveCamera(30, width / height, 0.1, 100);
        scene.add(new THREE.HemisphereLight('#FCF6EE', '#007472', 1.1));
        // A light from above so the dark head bars catch a highlight and read as antennae.
        const top = new THREE.DirectionalLight('#FFFFFF', 1.6);
        top.position.set(0, 8, 1);
        scene.add(top);
        const key = new THREE.DirectionalLight('#FFF4E6', 1.9);
        key.position.set(3, 5, 6);
        scene.add(key);
        const rim = new THREE.DirectionalLight('#2AC3BB', 1.8);
        rim.position.set(-5, 2, -4);
        scene.add(rim);

        const gltf = await new GLTFLoader().loadAsync(GUIDE_ROBOT_URL);
        if (disposed) {
          renderer.dispose();
          return;
        }
        const root = gltf.scene;
        paintRobot(THREE, root);
        scene.add(root);

        // Frame the whole figure whatever the model's units are.
        // One camera for every pose: union the bounds over a few frames of every clip, so the robot
        // is the same size whichever step it is on.
        const box = new THREE.Box3();
        const sampler = new THREE.AnimationMixer(root);
        for (const clip of gltf.animations) {
          const act = sampler.clipAction(clip);
          act.play();
          for (const f of [0, 0.25, 0.5, 0.75, 1]) {
            sampler.setTime(clip.duration * f);
            root.updateMatrixWorld(true);
            box.union(new THREE.Box3().setFromObject(root));
          }
          act.stop();
        }
        sampler.stopAllAction();
        sampler.uncacheRoot(root);
        root.updateMatrixWorld(true);
        const size = box.getSize(new THREE.Vector3());
        const center = box.getCenter(new THREE.Vector3());
        const fit = Math.max(size.y, size.x * (height / width)) * 1.1;
        const dist = fit / 2 / Math.tan((camera.fov * Math.PI) / 360);
        camera.position.set(center.x, center.y + size.y * 0.02, center.z + dist + size.z / 2);
        camera.lookAt(center);

        const mixer = new THREE.AnimationMixer(root);
        const clips = new Map(gltf.animations.map((c) => [c.name, c]));
        let current: import('three').AnimationAction | null = null;
        const reduceMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;

        const play = (p: RobotPose) => {
          const clip = clips.get(CLIP[p]) ?? clips.get(CLIP.idle);
          if (!clip) return;
          const next = mixer.clipAction(clip);
          const oneShot = p !== 'idle' && p !== 'dance';
          next.reset();
          next.setLoop(oneShot ? THREE.LoopOnce : THREE.LoopRepeat, oneShot ? 1 : Infinity);
          next.clampWhenFinished = oneShot;
          if (current && current !== next) next.crossFadeFrom(current, 0.25, false);
          next.play();
          current = next;
          if (oneShot) {
            const back = (e: { action: import('three').AnimationAction }) => {
              if (e.action !== next) return;
              mixer.removeEventListener('finished', back as never);
              if (!disposed) play('idle');
            };
            mixer.addEventListener('finished', back as never);
          }
        };

        // The tile must never read as an empty box. The canvas is only revealed once it has
        // actually drawn pixels, so a dead or software GPU (which paints nothing, or a blank
        // white buffer) keeps the flat stand-in instead of showing an empty rectangle.
        let paintedOnce = false;
        let probeAttempts = 0;
        const drewPixels = () => {
          const gl = renderer.getContext();
          const w = renderer.domElement.width;
          const h = renderer.domElement.height;
          const bw = Math.max(4, Math.floor(w / 4));
          const bh = Math.max(4, Math.floor(h / 4));
          const buf = new Uint8Array(bw * bh * 4);
          gl.readPixels(Math.floor((w - bw) / 2), Math.floor((h - bh) / 2), bw, bh, gl.RGBA, gl.UNSIGNED_BYTE, buf);
          for (let i = 3; i < buf.length; i += 4) if (buf[i] > 8) return true;
          return false;
        };
        const draw = () => {
          renderer.render(scene, camera);
          if (paintedOnce) return;
          probeAttempts += 1;
          if (drewPixels()) {
            paintedOnce = true;
            renderer.domElement.style.opacity = '1';
            if (!disposed) setPaintedFrame(true);
          } else if (probeAttempts > 90) {
            paintedOnce = true;
            if (!disposed) setFailed(true);
          }
        };
        const clock = new THREE.Clock();
        let raf = 0;
        let visible = true;
        const tick = () => {
          mixer.update(Math.min(clock.getDelta(), 0.05));
          draw();
          raf = visible && !document.hidden ? requestAnimationFrame(tick) : 0;
        };
        const start = () => {
          if (!raf && !reduceMotion) {
            clock.getDelta();
            raf = requestAnimationFrame(tick);
          }
        };

        play(poseRef.current);
        setPoseRef.current = (p) => {
          play(p);
          if (reduceMotion) {
            mixer.update(0.4);
            draw();
          }
        };
        if (reduceMotion) {
          mixer.update(0.4);
          draw();
        } else {
          start();
        }

        const io = typeof IntersectionObserver !== 'undefined'
          ? new IntersectionObserver((entries) => {
              visible = entries.some((e) => e.isIntersecting);
              if (visible) start();
            })
          : null;
        io?.observe(host);
        const onVisibility = () => { if (!document.hidden) start(); };
        document.addEventListener('visibilitychange', onVisibility);
        const onResize = () => {
          const w = host.clientWidth || width;
          const h = host.clientHeight || height;
          renderer.setSize(w, h);
          camera.aspect = w / h;
          camera.updateProjectionMatrix();
          draw();
        };
        window.addEventListener('resize', onResize);

        cleanup = () => {
          cancelAnimationFrame(raf);
          io?.disconnect();
          renderer.domElement.removeEventListener('webglcontextlost', onContextLost);
          document.removeEventListener('visibilitychange', onVisibility);
          window.removeEventListener('resize', onResize);
          mixer.stopAllAction();
          root.traverse((obj) => {
            const mesh = obj as import('three').Mesh;
            mesh.geometry?.dispose?.();
            const mat = mesh.material as import('three').Material | import('three').Material[] | undefined;
            (Array.isArray(mat) ? mat : mat ? [mat] : []).forEach((m) => m.dispose());
          });
          renderer.dispose();
          renderer.forceContextLoss();
          renderer.domElement.remove();
        };
      } catch (error) {
        console.warn('[QuizSpace] guide robot unavailable', error);
        if (!disposed) setFailed(true);
      }
    })();

    return () => {
      disposed = true;
      setPoseRef.current = null;
      cleanup();
    };
  }, []);

  useEffect(() => {
    setPoseRef.current?.(pose);
  }, [pose]);

  return (
    <div className={`relative ${className}`}>
      <div ref={hostRef} className="absolute inset-0" />
      {(!paintedFrame || failed) && (
        <div className="pointer-events-none absolute inset-0 flex items-center justify-center">{fallback}</div>
      )}
    </div>
  );
};

export default RobotModel;
