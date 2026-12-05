// @ts-check
import { defineConfig } from 'astro/config';

// https://astro.build/config
export default defineConfig({
  site: 'https://routefm.com',
  // privacy.html: Cloudflare Pages serves it at /privacy (no trailing-slash redirect).
  trailingSlash: 'never',
  build: { format: 'file' },
});
