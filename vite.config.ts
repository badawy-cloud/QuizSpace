import tailwindcss from '@tailwindcss/vite';
import react from '@vitejs/plugin-react';
import fs from 'fs';
import path from 'path';
import { defineConfig, type Plugin } from 'vite';

import { cloudflare } from '@cloudflare/vite-plugin';
import viteCompression from 'vite-plugin-compression';

const isCloudflarePagesBuild = process.env.DEPLOY_TARGET === 'cloudflare-pages';

// The id of the build this bundle is. version.json publishes it so a running tab can tell that the
// server has moved on, and reload into the new build before a route asks for a chunk that is gone.
const buildId = (
  process.env.APP_BUILD_ID ||
  process.env.CF_PAGES_COMMIT_SHA ||
  process.env.GITHUB_SHA ||
  `local-${Date.now()}`
).slice(0, 12);

function emitBuildVersion(): Plugin {
  return {
    name: 'quizspace-build-version',
    apply: 'build',
    writeBundle(options) {
      const outDir = options.dir || 'dist';
      fs.mkdirSync(outDir, { recursive: true });
      fs.writeFileSync(
        path.join(outDir, 'version.json'),
        `${JSON.stringify({ buildId, builtAt: new Date().toISOString() })}\n`,
      );
    },
  };
}

export default defineConfig(({ command }) => ({
    base: command === 'serve' || isCloudflarePagesBuild ? '/' : '/quiz-space/',
    define: {
      __APP_BUILD_ID__: JSON.stringify(buildId),
    },
    plugins: [
      react(),
      tailwindcss(),
      cloudflare(),
      viteCompression({ algorithm: 'gzip', ext: '.gz' }),
      viteCompression({ algorithm: 'brotliCompress', ext: '.br' }),
      emitBuildVersion(),
    ],
    resolve: {
      alias: {
        '@': path.resolve(__dirname, '.'),
      },
    },
    build: {
      sourcemap: false,
      rollupOptions: {
        output: {
          // A function, not a fixed object. With the object form Rollup gives each listed package its
          // chunk and also pulls that package's dependencies into it, so when React (a dependency of
          // three, @react-three/fiber and recharts) was not yet claimed it was absorbed into the three
          // chunk, no react chunk was emitted, and the entry had to import the 1 MB three chunk (and
          // charts, and pdf) on every page just to start React. Here each module is assigned by its own
          // id and nothing is pulled in with it.
          //
          // Pinned: React and what React needs, and the three packages the entry itself imports
          // (lucide-react, supabase, gsap) so they keep stable hashes across deploys.
          // Left to Rollup's default splitting: three, @react-three, recharts, jspdf, pdfjs-dist, unpdf,
          // pdf-lib, mammoth, jszip, openai. Only lazy routes import them, so the default puts them in
          // chunks that only those routes load, and nothing can drag them into the entry.
          manualChunks(id: string) {
            if (!id.includes('node_modules')) return undefined;
            if (/[\\/]node_modules[\\/](react|react-dom|scheduler|use-sync-external-store)[\\/]/.test(id)) return 'react';
            if (/[\\/]node_modules[\\/]lucide-react[\\/]/.test(id)) return 'icons';
            if (/[\\/]node_modules[\\/]@supabase[\\/]/.test(id)) return 'supabase';
            if (/[\\/]node_modules[\\/](gsap|@gsap[\\/]react)[\\/]/.test(id)) return 'motion';
            return undefined;
          },
        },
      },
    },
    server: {
      hmr: process.env.DISABLE_HMR !== 'true',
      watch: process.env.DISABLE_HMR === 'true' ? null : {},
      allowedHosts: ['.monkeycode-ai.live', '.manus.computer'],
      headers: {
        'Cache-Control': 'public, max-age=604800, immutable',
        'X-Content-Type-Options': 'nosniff',
        'X-Frame-Options': 'SAMEORIGIN',
        'Referrer-Policy': 'strict-origin-when-cross-origin',
        'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
      },
      proxy: {
        '/api': {
          target: 'http://localhost:8787',
          changeOrigin: true,
        },
      },
    },
}));
