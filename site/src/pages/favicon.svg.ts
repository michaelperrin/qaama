// The favicon is the app icon's layers, put together at build time: no copy to keep in sync.
import type { APIRoute } from 'astro';
import disc from '../../../Qaama/Resources/AppIcon.icon/Assets/Disc.svg?raw';
import blades from '../../../Qaama/Resources/AppIcon.icon/Assets/Blades.svg?raw';
import light from '../../../Qaama/Resources/AppIcon.icon/Assets/Light.svg?raw';

export const GET: APIRoute = () =>
  new Response(
    `<svg xmlns="http://www.w3.org/2000/svg" viewBox="98 98 828 828">${disc}${blades}${light}</svg>`,
    { headers: { 'Content-Type': 'image/svg+xml' } },
  );
