import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  root: '/tmp/qs',
  plugins: [react(), tailwindcss()],
  optimizeDeps: { entries: ['harness.html'] },
  resolve: {
    alias: {
      '@supabase/supabase-js': '/tmp/qs/src/harness-supabase-stub.ts',
    },
  },
  server: { port: 5199, strictPort: true, host: '127.0.0.1' },
});
