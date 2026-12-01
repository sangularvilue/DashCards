import { defineConfig } from 'vite';

// The download page: index (with the demo), privacy and support.
export default defineConfig({
  base: './',
  build: { rollupOptions: { input: { main: 'index.html', privacy: 'privacy.html', support: 'support.html', modules: 'modules.html' } } },
  test: { environment: 'node', include: ['test/**/*.test.ts'] },
});
