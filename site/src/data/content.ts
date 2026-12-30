// Copy shared by the pages. Source: docs/FEATURES.md, chosen for a visitor, not copied whole.
import type { ShotName } from './shots';

export const intro = {
  name: 'Qaama',
  slogan: 'Develop every light, from polar night to midnight sun.',
  lede: 'A quiet photo editor for the Mac: non-destructive editing, and a library that holds your Apple Photos and your folders alike.',
  status: 'In development. Not available yet.',
};

/** Where the name comes from: said once, at the end of the home page. */
export const origin = {
  title: 'Qaama means light in Kalaallisut, the language of Greenland.',
  text: 'North of the Arctic Circle, light is never ordinary. Summer keeps the sun all night, winter waits for it for weeks, and in between the sky over the ice turns pale pink and gold. Qaama is made for whatever light you came back with.',
};

/** The features of the home page, in order: one idea and one screenshot each. */
export interface Showcase {
  shot: ShotName;
  title: string;
  text: string;
  /** The section of the features page that tells more. */
  more: { label: string; section: string };
}

export const showcases: Showcase[] = [
  {
    shot: 'library',
    title: 'Apple Photos and your folders, side by side',
    text: 'Your Photos library with its albums, and any folder on disk, in one sidebar. The grid lists 74,000 photos in under a second.',
    more: { label: 'More about the library', section: 'library' },
  },
  {
    shot: 'masks',
    title: 'Adjust the sky, not the mountain',
    text: 'Subject, people, sky and sixteen kinds of scenery are found on your Mac, not on a server. Gradients and a brush do the rest.',
    more: { label: 'More about masks', section: 'masks' },
  },
  {
    shot: 'history',
    title: 'Go back to an earlier version',
    text: 'Point at a step to see the photo as it was, click to go back to it. Your originals are never modified.',
    more: { label: 'More about history', section: 'history' },
  },
];

/** Two smaller ones, next to each other. */
export const pair: Showcase[] = [
  {
    shot: 'import',
    title: 'From the card to the right folder',
    text: 'Plug in a card: Qaama brings in the new photos only, files them by date and checks every copy.',
    more: { label: 'More about import', section: 'import' },
  },
  {
    shot: 'map',
    title: 'Every photo on one map',
    text: 'One map for all your libraries, wherever the photos are stored.',
    more: { label: 'More about places', section: 'places' },
  },
];

/** How the app is made, in three facts. */
export const foundations = [
  {
    title: 'A Mac app, all the way down',
    text: 'SwiftUI, Core Image on Metal, the system’s own panels and menus. For macOS 27.',
  },
  {
    title: 'Your photos stay where they are',
    text: 'An edit is a small readable file next to the photo, or Photos’ own adjustment data.',
  },
  {
    title: 'Developed by Apple’s RAW engine',
    text: 'The same colors as the rest of your Mac, and noise reduction that knows your camera.',
  },
];

export interface Point {
  name: string;
  text: string;
}

/** A tab of a window of the app, and the screenshot that shows it. */
export interface ShotTab {
  name: string;
  shot: ShotName;
}

/** A section of the features page. */
export interface Feature {
  id: string;
  /** Its name in the list of sections. */
  name: string;
  title: string;
  text: string;
  /** One screenshot, or several of the same window to go through by its tabs. */
  shots: ShotName | ShotTab[];
  points: Point[];
}

export const features: Feature[] = [
  {
    id: 'library',
    name: 'Library',
    title: 'One library for all your photos',
    text: 'Apple Photos and the folders on your disks share one sidebar and one grid. Nothing is copied or moved to get there.',
    shots: 'library',
    points: [
      { name: 'Apple Photos', text: 'The whole library and its albums in their folders, kept in sync both ways.' },
      { name: 'Folders on disk', text: 'Added once, watched live: a change made in the Finder shows within seconds.' },
      { name: 'By date', text: 'Years and months across every library, woven into one grid.' },
      { name: 'Keywords', text: 'Arranged in a hierarchy, and still plain keywords for other apps.' },
      { name: 'RAW and JPEG', text: 'A pair shot together shows as one photo.' },
      { name: 'Videos', text: 'Listed among the photos and played in place.' },
    ],
  },
  {
    id: 'filters',
    name: 'Filters',
    title: 'Find the ones you want',
    text: 'Check what you are looking for. Uncheck it, and its setting waits for the next time.',
    shots: 'filters',
    points: [
      { name: 'Rating, flag, edits', text: 'At least three stars, picked, not edited yet.' },
      { name: 'Camera and settings', text: 'Camera, lens, aperture, shutter speed and ISO, for the photos in folders.' },
      { name: 'Saved filters', text: 'Keep a set of filters under a name, one click away in the sidebar.' },
    ],
  },
  {
    id: 'places',
    name: 'Places',
    title: 'Every photo on one map',
    text: 'Photos from every library, together where they were taken. Open a group to browse, rate and edit it.',
    shots: 'map',
    points: [
      { name: 'Set a location', text: 'Search for a place or drop a pin, for one photo or a selection.' },
      { name: 'Copy and paste a place', text: 'From one photo to a hundred others.' },
      { name: 'Filter by distance', text: 'The photos taken within 50 m or 1,000 km of a place.' },
    ],
  },
  {
    id: 'import',
    name: 'Import',
    title: 'From the card to the right folder',
    text: 'A card or a camera opens in the same grid as your libraries, so you can choose before you copy.',
    shots: 'import',
    points: [
      { name: 'New photos only', text: 'What you already imported is dimmed and stays put.' },
      { name: 'Filed by date', text: 'Into dated folders, or into an album of Apple Photos.' },
      { name: 'Second copy', text: 'Every file also goes to another disk, as a backup.' },
    ],
  },
  {
    id: 'adjustments',
    name: 'Adjustments',
    title: 'Light and color, down to the detail',
    text: 'Every adjustment shows on the photo as you drag, and every group has a switch to compare with and without it.',
    shots: 'adjustments',
    points: [
      { name: 'Light', text: 'Exposure, brightness, highlights, shadows, whites, black point and contrast.' },
      { name: 'Color', text: 'White balance with a gray picker, tone curves, and a mixer with eight color ranges.' },
      { name: 'Detail', text: 'Texture, clarity, sharpness and dehaze.' },
      { name: 'Denoise', text: 'On RAW, by Apple’s engine, starting from what suits your camera.' },
      { name: 'LUTs', text: 'Move over the names to see each .cube look on the photo.' },
      { name: 'Presets', text: 'Save a look, sort your looks in folders, paste one on a whole selection.' },
    ],
  },
  {
    id: 'masks',
    name: 'Masks',
    title: 'Adjust the sky, not the mountain',
    text: 'Masks are computed on your Mac. Your photos aren’t sent anywhere.',
    shots: 'masks',
    points: [
      { name: 'Found for you', text: 'Subject, background, people, sky, and scenery from snow to rocks.' },
      { name: 'Drawn by you', text: 'Linear and radial gradients, and a brush with its eraser.' },
      { name: 'Combined', text: 'Add, subtract or intersect, with a range of light or color too.' },
    ],
  },
  {
    id: 'retouch',
    name: 'Retouch and crop',
    title: 'Paint over a wire and it is gone',
    text: 'The brush fills what you paint from what surrounds it. Like every edit, a stroke can be undone.',
    shots: 'retouch',
    points: [
      { name: 'Crop', text: 'Free, in the usual ratios, or in your own.' },
      { name: 'Straighten', text: 'Up to 45 degrees either way, empty corners trimmed for you.' },
      { name: 'Perspective', text: 'Bring the lines of a building back to parallel.' },
    ],
  },
  {
    id: 'history',
    name: 'History',
    title: 'Everything can be undone',
    text: 'An edit is a list of settings, never new pixels. The original is always there underneath.',
    shots: 'history',
    points: [
      { name: 'History', text: 'The last 200 steps of each photo, kept from one session to the next.' },
      { name: 'Snapshots', text: 'Give a version a name, and come back to it when you like.' },
      { name: 'Undo, everywhere', text: 'A rating, a pasted edit, a deleted album: each is a named step in the Edit menu.' },
    ],
  },
  {
    id: 'export',
    name: 'Export',
    title: 'Out the door, the same way each time',
    text: 'Set the format, size and names once, and keep them together as a preset.',
    shots: [
      { name: 'Format', shot: 'export-format' },
      { name: 'Frame', shot: 'export-frame' },
      { name: 'Watermark', shot: 'export-watermark' },
      { name: 'Files', shot: 'export-files' },
    ],
    points: [
      { name: 'Formats', text: 'JPEG, HEIC, AVIF or PNG, at the size you need.' },
      { name: 'Frame and watermark', text: 'An even border or a set ratio, your text or your logo.' },
      { name: 'Names and metadata', text: 'Number files in sequence, remove the location, add your copyright.' },
    ],
  },
];

export interface Question {
  question: string;
  answer: string;
}

export const questions: Question[] = [
  {
    question: 'When can I get it?',
    answer: 'Not yet. Qaama is in development and has no release date. Everything on this site already works, and the comparison says what is missing.',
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
    answer: 'It shows them, it doesn’t edit them. The videos of the Apple Photos library and of your folders appear among the photos and play in place; you can rate them, give them keywords, delete them and export them as they are. Qaama also imports the videos of a card along with the photos.',
  },
];

/**
 * One of the small things that make the app pleasant: a name of a few words, one short sentence
 * and a Lucide icon, named as its file in lucide-static/icons.
 */
export interface Detail {
  name: string;
  text: string;
  icon: string;
}

export interface DetailColumn {
  name: string;
  details: Detail[];
}

/** The grid of details, on the features page. */
export const details: DetailColumn[] = [
  {
    name: 'Getting around',
    details: [
      {
        name: 'Back and Forward',
        text: 'Retrace the albums and folders you went through, each where you left it.',
        icon: 'arrow-left-right',
      },
      {
        name: 'Go to a month',
        text: 'Every year and month at a glance; a click and the grid is there.',
        icon: 'calendar-days',
      },
      {
        name: 'Opens where you left it',
        text: 'The same album, the same photos on screen, the same folders open.',
        icon: 'history',
      },
      {
        name: 'Newest at the top or bottom',
        text: 'As you like it, for every library at once.',
        icon: 'arrow-down-up',
      },
      {
        name: 'Saved filters',
        text: 'Five stars from the last 30 days, one click away in the sidebar.',
        icon: 'funnel',
      },
      {
        name: 'Pinch the grid',
        text: 'The photo under your fingers stays under them.',
        icon: 'zoom-in',
      },
      {
        name: 'Light, dark or system',
        text: 'Menus, panels and maps follow.',
        icon: 'sun-moon',
      },
    ],
  },
  {
    name: 'Sorting a shoot',
    details: [
      {
        name: 'Stars and flags',
        text: 'Rate and pick from the keyboard, in the grid or the editor.',
        icon: 'star',
      },
      {
        name: 'Find the album',
        text: 'Type “2024 japan”, press Return: the photos are in.',
        icon: 'text-search',
      },
      {
        name: 'Same album again',
        text: 'Add to the album you used last, without looking for it.',
        icon: 'image-plus',
      },
      {
        name: 'Filter albums',
        text: 'Hundreds of albums cut down as you type, each in its folders.',
        icon: 'list-filter',
      },
      {
        name: 'Albums of a photo',
        text: 'Listed in the Info panel: open one, or take the photo out.',
        icon: 'layers',
      },
      {
        name: 'Copy a place',
        text: 'Paste it on a hundred photos, or paste a Maps link.',
        icon: 'map-pin',
      },
      {
        name: 'Fix the clock',
        text: 'Shift a whole shoot by the hours the camera was off.',
        icon: 'clock-alert',
      },
      {
        name: 'New photos only',
        text: 'What a card already gave you shows checked and stays put.',
        icon: 'square-check-big',
      },
    ],
  },
  {
    name: 'Editing',
    details: [
      {
        name: 'Previous and next',
        text: 'The next RAW is decoded ahead, so stepping is instant.',
        icon: 'step-forward',
      },
      {
        name: 'Copy and paste the edit',
        text: 'From the grid, to a whole selection, without opening a photo.',
        icon: 'copy',
      },
      {
        name: 'Clipped blacks and whites',
        text: 'Tinted blue and red on the photo while you edit.',
        icon: 'contrast',
      },
      {
        name: 'Hold for the original',
        text: 'Let go and your edit is back.',
        icon: 'columns-2',
      },
      {
        name: 'Your own crop ratios',
        text: '7:5, 2.39:1 or “A4”, in the menu for every photo.',
        icon: 'crop',
      },
      {
        name: 'Turn a selection',
        text: 'Rotate or flip many photos from the grid at once.',
        icon: 'rotate-ccw',
      },
      {
        name: 'No Save button',
        text: 'Every change keeps itself; Undo takes it back.',
        icon: 'cloud-check',
      },
      {
        name: 'Undo says what',
        text: 'Undo Exposure, Undo Paste Location: never a guess.',
        icon: 'undo-2',
      },
    ],
  },
  {
    name: 'Sending out',
    details: [
      {
        name: 'Export presets',
        text: 'Format, size, frame and names, kept under one name.',
        icon: 'sliders-horizontal',
      },
      {
        name: 'Frame',
        text: 'An even border, or one that makes the photo 4:5.',
        icon: 'frame',
      },
      {
        name: 'Watermark',
        text: 'Your text or your logo, in a corner or tiled.',
        icon: 'stamp',
      },
      {
        name: 'Your copyright',
        text: 'Written into every photo you export, drag or share.',
        icon: 'copyright',
      },
      {
        name: 'JPEG, HEIC, AVIF, PNG',
        text: 'At the size you need, enlargements flagged.',
        icon: 'file-image',
      },
      {
        name: 'Numbered names',
        text: 'A prefix and a sequence, in the grid’s order.',
        icon: 'list-ordered',
      },
      {
        name: 'Drag it out',
        text: 'Drop a photo in a mail: it arrives with its edit.',
        icon: 'hand-grab',
      },
      {
        name: 'Leave the place behind',
        text: 'Remove the location, or every metadata, on the way out.',
        icon: 'map-pin-off',
      },
    ],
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
      { feature: 'Videos', qaama: 'View only', photomator: false, darkroom: true, photos: true },
      { feature: 'iPhone and iPad', qaama: false, photomator: true, darkroom: true, photos: true },
    ],
  },
];

export const comparisonNote =
  'Compared with Photomator 3.4, Darkroom and Photos 12 on macOS 27, November 2026. Photomator and Photos are trademarks of Apple Inc., Darkroom of Bergen Co.';
