// The screenshots of the site, by name: a file src/assets/screenshots/<name>.webp takes the place
// of its placeholder. How to take them: src/assets/screenshots/README.md.

export const shots = {
  editor: 'The editor: a frozen lake and its forest under a pink sky, masks and adjustments on the right',
  library: 'The library: Apple Photos and folders in the sidebar, a winter trip in the grid, the details of a photo on the right',
  filters: 'Neon signs of Houston by night in the grid, with the Filter panel open: rating, a place on a map, orientation, camera and aperture',
  map: 'The map of every library: groups of photos across the north of Scandinavia, on both sides of the Arctic Circle',
  import: 'A camera card open in the grid: photos of Venice, six of them selected to import, those already imported dimmed',
  adjustments: 'The editor on a red and blue neon sign, with a tone curve and the color mixer set on orange',
  masks: 'The editor with the sky mask in red over the photo, down to the ridge of a snowy mountain, and the list of masks',
  retouch: 'The editor on the Retouch tab: a brush stroke covers a power line across a dusk sky, next to a pine and a crescent moon',
  history: 'The editor on the History tab: a snapshot and the steps made on a photo of a tree seen from below, down to the original',
  'export-format': 'The export window on its Format tab: a snowy forest in a white frame, exported as a JPEG of 4000 pixels',
  'export-frame': 'The Frame tab: an even white border, its thickness, corner radius and color',
  'export-watermark': 'The Watermark tab: a name signed in the bottom right corner, its font, size and opacity',
  'export-files': 'The Files tab: names in sequence from sweden-001.jpg, and the location removed from the metadata',
} as const;

export type ShotName = keyof typeof shots;
