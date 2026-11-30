import { defineConfig } from 'astro/config';

// The logo is built from the app icon's own layers (../Qaama/Resources/AppIcon.icon),
// so the dev server must be allowed to read one level above the site.
export default defineConfig({
  vite: { server: { fs: { allow: ['..'] } } },
});
