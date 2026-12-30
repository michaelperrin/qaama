# Screenshots

One picture per name of `src/data/shots.ts` (`editor.webp`, `library.webp`…). A name without a file
shows a placeholder, and `npm run build` lists the ones still missing.

- Window of 1512 × 871 points (3024 × 1742 pixels) on a Retina display, light appearance, the same for all.
- ⇧⌘4, Space, then Option-click the window: Option leaves the system's shadow out, the site draws
  its own. Keep its transparent corners; the build makes the smaller sizes.
- Drop the PNG here under its name, then run `npm run shots` before committing: it becomes a
  lossless WebP, the same pixels for a fraction of the size.
- Only photos that may be published: no recognizable person without their agreement, and nothing
  private in the sidebar (album and folder names), on the map or in the Info panel.
- The `export-…` files are the same window on each of its tabs (`ShotTabs.astro`): only the tab bar
  and the settings may differ from one to the next, or the picture jumps when a tab is clicked.
