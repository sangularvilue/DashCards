import { defineConfig } from 'vite';
import preact from '@preact/preset-vite';

// base './' so the built app works from any folder or GitHub Pages sub-path.
export default defineConfig({
  base: './',
  plugins: [preact()],
  worker: { format: 'es' },
  test: { environment: 'node', include: ['test/**/*.test.ts', 'study/**/*.test.ts', 'e2e/**/*.test.ts'] },
});
