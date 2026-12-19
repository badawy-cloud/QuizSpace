import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

// Frames of the daily box: the widget over a stand-in profile page, with the
// daily-box RPCs answered by a stub. Not part of the app build.
export default defineConfig({
  root: '/tmp/qs',
  plugins: [react(), tailwindcss()],
  optimizeDeps: { entries: ['box-harness.html'] },
  resolve: {
    alias: {
      '@supabase/supabase-js': '/tmp/qs/src/box-harness-supabase-stub.ts',
    },
  },
  server: { port: 5199, strictPort: true, host: '127.0.0.1' },
});
