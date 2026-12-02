// Copy shared by the page. Source: docs/FEATURES.md, chosen for a visitor, not copied whole.

export const intro = {
  name: 'Qaama',
  slogan: 'Develop every light, from polar night to midnight sun.',
  lede: 'A quiet photo editor for the Mac: non-destructive editing, and a library that holds your Apple Photos and your folders alike.',
  status: 'In development. Not available yet.',
};

/** Where the name comes from: said once, under the hero's horizon. */
export const origin = {
  title: 'Qaama means light in Kalaallisut, the language of Greenland.',
  text: 'North of the Arctic Circle, light is never ordinary. Summer keeps the sun all night, winter waits for it for weeks, and in between the sky over the ice turns pale pink and gold. Qaama is made for whatever light you came back with.',
};

export interface Area {
  name: string;
  title: string;
  text: string;
}

export const areas: Area[] = [
  {
    name: 'Library',
    title: 'Apple Photos and folders, side by side',
    text: 'Your Photos library with its albums, and any folder on disk, in one sidebar. The grid lists 74,000 photos in under a second. Ratings, flags, keywords, filters you can save.',
  },
  {
    name: 'Import',
    title: 'From the card to the right folder',
    text: 'Plug in a card or a camera: Qaama brings in the new photos only, files them by date, checks every copy, and can keep a second copy on another disk.',
  },
  {
    name: 'Places',
    title: 'Every photo on one map',
    text: 'One map for all your libraries, wherever the photos are stored. Set or correct where a photo was taken by searching a place or dropping a pin.',
  },
  {
    name: 'Editing',
    title: 'Edits are recipes, never pixels',
    text: 'Originals are never modified. Light, color, curves, color mixer, denoise, dehaze, texture, clarity and LUTs, on RAW through Apple’s own engine. Save a look as a preset.',
  },
  {
    name: 'Masks and retouch',
    title: 'Adjust the sky, not the mountain',
    text: 'Subject, people, sky and sixteen kinds of scenery are found on your Mac, not on a server. Gradients and a brush for the rest. Paint over a wire and it is gone.',
  },
  {
    name: 'Export',
    title: 'Out the door, the same way each time',
    text: 'JPEG, HEIC, AVIF or PNG, resized, renamed in sequence, with a frame or a watermark. Keep the whole setup as an export preset.',
  },
];

export const principle = {
  title: 'Everything can be undone',
  text: 'A rating, a pasted edit on two hundred photos, a deleted album, an import: each one is a step in the Edit menu, named, and reversible.',
};

/** How the app is made, in three facts. */
export const foundations: Area[] = [
  {
    name: 'Native',
    title: 'A Mac app, all the way down',
    text: 'SwiftUI, Core Image on Metal, the system’s own panels and menus. For macOS 27.',
  },
  {
    name: 'Files',
    title: 'Your photos stay where they are',
    text: 'An edit is a small readable file next to the photo, or Photos’ own adjustment data. Nothing is locked in.',
  },
  {
    name: 'RAW',
    title: 'Developed by Apple’s RAW engine',
    text: 'The same colors as the rest of your Mac, and noise reduction that knows your camera.',
  },
];

export interface Question {
  question: string;
  answer: string;
}

export const questions: Question[] = [
  {
    question: 'When can I get it?',
    answer: 'Not yet. Qaama is in development and has no release date. Everything on this page already works; what is missing is listed too.',
  },
  {
    question: 'What does it run on?',
    answer: 'A Mac with macOS 27. There is no iPhone or iPad version for now.',
  },
  {
    question: 'What happens to my originals?',
    answer: 'Nothing. An edit is a list of settings kept next to the photo, or in the Photos library’s own adjustment data. Remove it and the photo is as it came out of the camera.',
  },
  {
    question: 'Do my photos leave my Mac?',
    answer: 'No. Editing, masks and retouching all happen on your Mac. Only the maps ask Apple’s services: the name of a place, or a place you search for.',
  },
  {
    question: 'Which RAW files does it open?',
    answer: 'Those of the cameras Apple’s RAW engine supports, the same ones Photos and Preview open.',
  },
  {
    question: 'Does it handle videos?',
    answer: 'No. Qaama can import the videos of a card along with the photos, but it doesn’t show or edit them.',
  },
];

/** true: has it. false: doesn't. A string: has it in part, said in a few words. */
export type Cell = boolean | string;

export interface Row {
  feature: string;
  qaama: Cell;
  photomator: Cell;
  darkroom: Cell;
  photos: Cell;
}

export interface Group {
  name: string;
  rows: Row[];
}

export const comparison: Group[] = [
  {
    name: 'Library',
    rows: [
      { feature: 'Apple Photos library', qaama: true, photomator: true, darkroom: true, photos: true },
      { feature: 'Folders on disk, left where they are', qaama: true, photomator: true, darkroom: false, photos: false },
      { feature: 'Import from a card or a camera', qaama: true, photomator: false, darkroom: false, photos: true },
      { feature: 'Map of the library', qaama: true, photomator: false, darkroom: false, photos: true },
      { feature: 'Set or correct a photo’s location', qaama: true, photomator: false, darkroom: true, photos: true },
      { feature: 'Albums a photo belongs to', qaama: true, photomator: false, darkroom: false, photos: false },
    ],
  },
  {
    name: 'Editing',
    rows: [
      { feature: 'Adjustment presets', qaama: true, photomator: true, darkroom: true, photos: false },
      { feature: 'Masks', qaama: true, photomator: true, darkroom: true, photos: false },
      { feature: 'LUTs', qaama: true, photomator: true, darkroom: false, photos: false },
      { feature: 'Dehaze', qaama: true, photomator: false, darkroom: false, photos: false },
      { feature: 'Automatic straightening', qaama: false, photomator: true, darkroom: false, photos: true },
    ],
  },
  {
    name: 'Export',
    rows: [
      { feature: 'Export presets', qaama: true, photomator: false, darkroom: false, photos: false },
      { feature: 'Rename files in sequence', qaama: true, photomator: 'Suffix', darkroom: false, photos: true },
      { feature: 'Frame and watermark', qaama: true, photomator: true, darkroom: true, photos: false },
    ],
  },
  {
    name: 'Beyond photos on the Mac',
    rows: [
      { feature: 'Videos', qaama: false, photomator: true, darkroom: true, photos: true },
      { feature: 'iPhone and iPad', qaama: false, photomator: true, darkroom: true, photos: true },
    ],
  },
];

export const comparisonNote =
  'Compared with Photomator 3.4, Darkroom and Photos 12 on macOS 27, November 2026. Photomator and Photos are trademarks of Apple Inc., Darkroom of Bergen Co.';
