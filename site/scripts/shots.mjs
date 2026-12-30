// Turns the PNG screenshots of src/assets/screenshots into lossless WebP, a fraction of the size
// in the repository for the same pixels. A PNG is removed only once its WebP reads back the same.
import { readdir, rename, rm, stat } from 'node:fs/promises';
import sharp from 'sharp';

const folder = new URL('../src/assets/screenshots/', import.meta.url).pathname;
// As the build reads them, colors converted to sRGB; what is fully transparent has no color to keep.
const pixels = async (file) => {
  const data = await sharp(file).ensureAlpha().raw().toBuffer();
  for (let i = 0; i < data.length; i += 4) if (data[i + 3] === 0) data.fill(0, i, i + 3);
  return data;
};

await Promise.all(
  (await readdir(folder))
    .filter((name) => name.endsWith('.png'))
    .map(async (name) => {
      const png = folder + name;
      const webp = png.replace(/png$/, 'webp');
      const partial = `${webp}.partial`;
      await sharp(png).keepIccProfile().webp({ lossless: true, effort: 6 }).toFile(partial);
      const [before, after] = await Promise.all([pixels(png), pixels(partial)]);
      if (!before.equals(after)) {
        await rm(partial);
        throw new Error(`${name}: the WebP differs, the PNG is kept`);
      }
      const sizes = [(await stat(png)).size, (await stat(partial)).size].map((size) => (size / 1e6).toFixed(1));
      await rename(partial, webp);
      await rm(png);
      console.log(`${name}: ${sizes[0]} MB, now ${sizes[1]} MB`);
    }),
);
