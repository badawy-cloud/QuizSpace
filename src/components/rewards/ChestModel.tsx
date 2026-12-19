import React, { useEffect, useRef, useState } from 'react';

/**
 * The mystery box, as a real model.
 *
 * Kenney's Survival Kit chest (CC0), repainted to the site palette: one 512px
 * colormap, 322 triangles, lid as its own node, with Kenney's own `open` clip.
 * The clip plays on `opened`, never on mount, so the lid movement is the reward
 * for the tap rather than something that already happened.
 *
 * three.js is imported lazily the first time a chest mounts, and the model is
 * fetched after that. Until both are ready the caller keeps showing its own
 * still, so the room never waits on a download and the first paint never moves.
 */
export interface ChestModelProps {
  /** Flip to true to play the lid open. */
  opened: boolean;
  /** Called once the open clip has finished, for the coin burst to start. */
  onOpened?: () => void;
  /** Called if three.js or the model cannot load, so the caller can keep its own chest. */
  onError?: () => void;
  className?: string;
}

export const ChestModel: React.FC<ChestModelProps> = ({ opened, onOpened, onError, className = '' }) => {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const [ready, setReady] = useState(false);
  const [failed, setFailed] = useState(false);
  const api = useRef<{ setOpened: (v: boolean) => void } | null>(null);
  const openedRef = useRef(opened);
  openedRef.current = opened;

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
        const width = host.clientWidth || 260;
        const height = host.clientHeight || 220;

        const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
        renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
        renderer.setSize(width, height);
        renderer.domElement.style.width = '100%';
        renderer.domElement.style.height = '100%';
        host.appendChild(renderer.domElement);

        const scene = new THREE.Scene();
        const camera = new THREE.PerspectiveCamera(34, width / height, 0.1, 50);
        camera.position.set(0.98, 0.8, 1.3);
        camera.lookAt(0, 0.32, 0);

        scene.add(new THREE.HemisphereLight('#FCF6EE', '#007472', 1.15));
        const key = new THREE.DirectionalLight('#FFF4E6', 2.1);
        key.position.set(4, 6, 5);
        scene.add(key);
        const rim = new THREE.DirectionalLight('#2AC3BB', 1.6);
        rim.position.set(-5, 2, -4);
        scene.add(rim);

        const gltf = await new GLTFLoader().loadAsync('/box/chest.glb');
        if (disposed) {
          renderer.dispose();
          return;
        }
        const root = gltf.scene;
        root.scale.setScalar(1.6);
        root.position.y = 0.16;
        scene.add(root);

        const mixer = new THREE.AnimationMixer(root);
        const openClip = gltf.animations.find((clip) => clip.name === 'open');
        const action = openClip ? mixer.clipAction(openClip) : null;
        if (action) {
          action.play();
          action.paused = true;
          action.time = 0;
        }
        const reduceMotion = window.matchMedia?.('(prefers-reduced-motion: reduce)').matches ?? false;
        if (reduceMotion && action && openedRef.current) {
          action.time = openClip!.duration;
        }

        const draw = () => renderer.render(scene, camera);
        draw();

        let raf = 0;
        const tick = () => {
          mixer.update(1 / 60);
          draw();
          raf = requestAnimationFrame(tick);
        };

        api.current = {
          setOpened: (value: boolean) => {
            if (!action || !openClip) return;
            if (value) {
              if (reduceMotion) {
                action.time = openClip.duration;
                mixer.update(0);
                draw();
                onOpened?.();
                return;
              }
              action.reset();
              action.paused = false;
              action.setLoop(THREE.LoopOnce, 1);
              action.clampWhenFinished = true;
              cancelAnimationFrame(raf);
              raf = requestAnimationFrame(tick);
              const done = () => {
                cancelAnimationFrame(raf);
                draw();
                onOpened?.();
              };
              action.getMixer().addEventListener('finished', done, { once: true });
            } else {
              action.reset();
              action.paused = true;
              action.time = 0;
              mixer.update(0);
              draw();
            }
          },
        };

        const onResize = () => {
          const w = host.clientWidth || width;
          const h = host.clientHeight || height;
          renderer.setSize(w, h);
          camera.aspect = w / h;
          camera.updateProjectionMatrix();
          draw();
        };
        window.addEventListener('resize', onResize);

        setReady(true);
        if (openedRef.current) api.current.setOpened(true);

        cleanup = () => {
          cancelAnimationFrame(raf);
          window.removeEventListener('resize', onResize);
          renderer.dispose();
          host.removeChild(renderer.domElement);
        };
      } catch {
        if (!disposed) {
          setFailed(true);
          onError?.();
        }
      }
    })();

    return () => {
      disposed = true;
      cleanup();
    };
    // The model is loaded once; `opened` is handled through the api ref.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  useEffect(() => {
    if (ready) api.current?.setOpened(opened);
  }, [opened, ready]);

  if (failed) return null;

  return (
    <div
      ref={hostRef}
      data-testid="chest-model"
      className={`relative h-48 w-48 sm:h-56 sm:w-56 ${className}`}
      aria-hidden
    />
  );
};

export default ChestModel;
