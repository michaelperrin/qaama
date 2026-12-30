# Qaama features

What the app does today, by area. Kept current with every change (see AGENTS.md); written so it
can feed a website one day. Dates are when the feature landed.

## Library

### Sources
- Apple Photos library: the whole library, the Favorites smart album, and every user album in
  its folder hierarchy, kept in sync with Photos (2026-10-29, albums 2026-10-30).
- Videos of the Apple Photos library, its albums and folders on disk (2026-12-21): they show among the photos, at
  their date, under a badge that tells how long they play, and the window's subtitle counts them
  apart ("1204 photos · 37 videos"). A double click opens one where a photo opens; it plays with
  the player's controls or the space bar, streamed from iCloud when it isn't on the Mac (a
  folder's plays from its file), and the
  arrow keys go on to the photos and videos next to it. A video is looked at, not edited: it
  takes a favorite, a rating, keywords, a date and a place, is deleted, duplicated and exported
  as its original, and adjustments pasted to a selection leave it out. The Info panel tells its
  size, how long it plays, its format (kind of file and codec), frame rate and bit rate, when and
  where it was shot, and the camera and lens when the file names them; for a video of the Photos
  library still in iCloud, those that need the file come once it is asked for. Dragged or shared
  out of Qaama, a video is handed over as a movie. The export sheet, which renders photos, says
  how many videos of the selection it leaves out. In a folder, the formats
  macOS plays are listed (QuickTime, MPEG-4 and the like); a video is moved, copied, deleted
  with its sidecar and dropped in like a photo.
- A folder of albums of the Apple Photos library, clicked in the sidebar, shows the photos of
  every album under it, at any depth, each photo once, kept in sync as photos are added to its
  albums or albums moved in or out (2026-12-16). Its photos are browsed, filtered and edited
  there; rating, favorites, keywords, deleting, copying, importing or dropping photos are done in
  the library or in an album, where it is clear which album they belong to.
- Folders on disk, added with the system picker and remembered across launches; subfolders
  appear as a tree in the sidebar (2026-10-29, subfolders 2026-10-30).
- All Files (2026-12-03), the first row of the sidebar's Folders section once a folder is added:
  every photo of every folder, in one grid by date, to rate, edit, delete or show in the Finder as
  in their own folder.
- Filter Folders (2026-12-03), a search field at the top of the sidebar's Folders section once
  there is more than one folder to pick from: cuts the folders and subfolders down to the ones
  whose name, or the name of a folder they are in, holds what is typed (without case or accents,
  every word counting), each in its folders, which open for the time of the search; Return opens
  the first one found. Clearing the field puts the folders back as they were.
- Add Folder…, the last row of the sidebar's Folders section and a command of the File menu,
  adds a folder of photos where the folders are listed (2026-12-02).
- Live folder watching: changes made in the Finder or by an import show up within seconds
  (2026-10-30).
- The app opens where it was left: on the same album, folder, subfolder, saved filter, import or
  map, with the grid scrolled to the same photos. When the photo that was at the top is gone,
  the grid shows the photos taken around its date. When that album or folder is gone by then,
  the app opens on the Photos library; a card or a camera, and Recently Deleted, are not come
  back to (2026-11-30).
- Each library keeps its place while the window is open: going from an album to a folder and
  back, or between subfolders, finds the grid scrolled where it was left (2026-11-30).
- The sidebar opens as it was left: the folders of albums, the folders on disk and their
  subfolders that were open are open again, and it scrolls to the library the app opens on
  (2026-11-30).
- Every section of the sidebar (Last Imports, Devices, Apple Photos, Folders, Saved Filters)
  collapses from its header, as in the Finder, and stays collapsed across launches. A library
  selected from elsewhere opens its section again: the one the app opens on, an import just done,
  a card plugged in (2026-12-02).
- Back and Forward, as in the Finder: two buttons at the leading edge of the toolbar, before the
  window's title (2026-12-16; after it before), and View › Back (⌘[) and Forward (⌘]), go
  through the libraries the window showed one after the other, each with its grid where it was
  left, a card or a camera included. An album deleted or a card unplugged since is stepped over
  (2026-11-30).
- Show in All Photos (2026-12-23), in the thumbnails' context menu and the View menu, wherever the
  grid shows a part of a library: filters or a search, an album, a subfolder, a saved filter, an
  import, a period, a keyword, a group of the map. The whole library shows, with the photo selected
  in the middle of the grid, among those taken around it. The command names where it leads: Show
  in “Travels” for a folder, Show in Its Library where the photos come from several. The
  library's filters are switched off, not lost: the Filter panel's switch turns them back on.
  - Back returns to what was left, filters, search, selection and place in the grid included, even
    within one library; Forward shows all the photos again.
- Map, at the top of the sidebar: the photos of the Photos library and of every folder on one
  map, whichever library holds them. A double click on a group lists its photos in a grid,
  woven by date whatever library they come from, where they can be rated, tagged, re-dated and
  edited; each change goes to the library the photo belongs to, and is undoable. Search and the
  filters both kinds of library know (rating, RAW, JPEG twins) narrow the map (2026-11-13).
- Dates, under Map in the sidebar: the years photos were taken in, each opening onto its
  months, newest first, for the Photos library and every folder together. A year or a month
  shows only the photos taken in it, from every library, in one grid woven by date, where they
  can be rated, tagged, re-dated and edited like anywhere else (each change goes to the library
  the photo belongs to, and is undoable) or seen on a map. The Filter panel applies on top of
  the period, its dates kept inside it. Photos deleted in Qaama, missing files and JPEG twins
  are left out; the years are read from Qaama's own index, never from Photos (2026-12-02).
- Keywords, under Dates in the sidebar: every keyword given to a photo, in the Photos library or
  in a folder, as a hierarchy, each keyword under its parent. A keyword shows only the photos
  given it, or a keyword under it, from every library, in one grid woven by date, where they can
  be rated, tagged, re-dated and edited like anywhere else. The hierarchy is Qaama's own: photos
  keep plain keywords, which Photos and other apps read as they are. The keywords are read from
  Qaama's own index, never from Photos (2026-12-02).
  - A keyword dragged onto another goes under it, and onto Keywords back to the top (or Move to
    Top Level from its menu); a closed keyword opens while one is held over it. Every photo
    given the keyword, or one under it, in any library, then holds its new parents and loses the
    old ones, so Photos' search and other apps find it under them too; undoable as one change
    (2026-12-02).
  - Keywords in the Info panel (grid and editor) are tokens, as at import: typing offers the
    keywords in use, a keyword inside another showing its path (Animals › Birds › Tit). Each token
    has a menu, from the arrow it shows under the pointer, to remove the keyword, with its path
    when it sits inside another. Only the innermost keywords show: giving Tit gives Birds and
    Animals with it, and taking it away takes them along unless another keyword of the photo sits
    under them. The tag button opens every keyword as their hierarchy, each with a box to tick
    (those that come with a keyword below show ticked and dimmed), a field to narrow them down, and
    a way to add a new keyword inside the one selected (2026-12-02).
- Devices, at the top of the sidebar while one is plugged in: an SD card in a reader, a camera
  or an iPhone shows there, and its photos in the same grid as a library, by month, newest
  first. While the device is read, the grid already shows as many empty thumbnails as it holds
  photos, with a progress bar, and they fill with the photos as they are found; the photos then
  take their places by date. A small thumbnail read from each file's header shows at once, then
  the sharp one. A RAW and the JPEG shot with it show as one photo; videos are counted, not
  shown (2026-11-19).
- A double click, or the space bar, shows a photo of the device as large as the window, with its
  name, its date and its place among the others; the arrow keys go from photo to photo, the
  next one being read in advance, and Escape goes back to the grid (2026-11-19).
- Import: the selected photos of a device, or all of them, go to the Apple Photos library,
  with an album found by typing part of its name or made on the spot, in a folder of albums
  or not, or are copied into one of the folders of the
  sidebar, filed by date in one of five ways (2026/2026-11-19, 2026/11/19, 2026/11, 2026, 2026-11-19) or
  as they are. Each copy is checked against
  the size the device announced before it takes its place; photos already there are left alone;
  a RAW comes with its JPEG. A bar shows how far the import is, which goes on while the window
  shows something else and can be stopped. Undo moves what was imported to the Trash, or deletes
  it from Photos, which asks first. The device
  can be ejected when done, or from its context menu in the sidebar (2026-11-19).
- An eject button at the end of a memory card's row in the sidebar, as in the Finder. It waits for
  an import in progress to end, and a card that can't be ejected says why (2026-12-30).
- New photos only: the photos of a device that were imported before show dimmed, with a check
  mark, and the title says how many are new. With nothing selected, Import brings the new ones
  only; selected photos are imported whatever they are. Undoing an import makes its photos new
  again (2026-11-19).
- The import sheet lists the day folders the photos will go to, with how many photos each
  (2026-11-19).
- Last Imports, a section of the sidebar once photos were imported: the last ten imports, each
  under its date and time, or a name given from its context menu, kept across launches. An entry
  shows the photos that import brought, alone, in the library they went to, to rate them, file
  them in albums or edit them (2026-11-19).
- Hide Already Imported, an eye button of a device's toolbar and a command of the View menu:
  only the photos left to import show, and the title says so (2026-11-19).
- Videos of a device are listed among its photos, under a Video badge, and can be selected,
  imported and deleted like them. An import of the new photos can bring the new videos too,
  filed like the photos in a folder (second copy included) or as videos in the Photos library,
  and never twice. Once imported, they show among the photos (2026-11-20, listed once imported
  2026-12-21).
- Keywords at import: a field of the import sheet gives keywords to every photo imported, as
  tokens, picked among the keywords already in use while typing, or new ones (2026-11-20).
- Import presets: the settings of the import sheet (destination and album, filing, keywords,
  videos, second copy, ejecting) saved under a name and brought back from a menu next to the
  sheet's title, kept across launches. A preset changed after it was chosen shows as edited
  and can be updated in one item (2026-11-20).
- Select All, next to Import in a device's toolbar: what is selected is what is imported
  (2026-11-20).
- Second copy: an import can copy every file to another folder as well, on another disk for
  instance, filed by day, as a backup. A second copy that fails is told, and its photo is then
  never deleted from the device (2026-11-19).
- An import can delete from the device what it copied, once it is over: only the photos that
  made it, for good; asked each time (2026-11-19).
- Photos can be deleted from a card or a camera, from the context menu or Image › Delete, after
  a confirmation: for good, a card has no Trash. A RAW goes with its JPEG; a locked card offers
  no deletion (2026-11-19).

### Browsing
- Thumbnail grid that stays fast on very large libraries (74,000 photos listed in well under a
  second, rows built only when shown) (2026-10-29).
- Sorting by capture date, modification date, rating or file name, ascending or descending
  (2026-10-30).
- Filters: rating, flag, edited only, RAW only, favorites only (2026-10-30).
- Filter panel, from the toolbar's Filter button (2026-11-19):
  - One row per filter with a checkbox, in groups parted by a line (2026-12-22): Rating, Flag,
    Favorites and Edits; Date and Location; Media, File Type, Orientation and Size; and in
    folders Camera, Lens, Aperture, Shutter Speed and ISO. A checked row shows what it asks;
    unchecking it keeps the value for the next time.
  - File Type: RAW, JPEG, HEIF, PNG, TIFF or other images, any number of them; the variants of a
    format count as one (JPG and JPEG, HEIC and HEIF), and a RAW + JPEG pair shown as one photo
    is both. Replaces the RAW row (2026-12-03).
  - Camera and Lens, in folders: the cameras and lenses the folder's photos were taken with, any
    number of them. Aperture, Shutter Speed and ISO, in folders: a range between two values
    (f/1.4 to f/8, 1/8000 s to 1/125 s), the ends of the scale reaching beyond. Photos whose
    header doesn't tell are left out. Not in the Apple Photos library, which only gives these
    from originals stored on the Mac (2026-12-03).
  - Media: the photos alone or the videos alone (2026-12-21).
  - Edits: the edited photos or the ones not edited yet (2026-11-19). In folders an edit is
    Qaama's; in the Apple Photos library and its albums it is any app's, as the badge on
    thumbnails tells.
  - Rating compared either way: at least, at most or exactly a number of stars, or unrated photos.
  - Date: the photos taken between two days, both included, or in the last days, weeks, months
    or years counted back from today ("In the Last 30 Days"), which moves on with the days
    (relative dates 2026-11-19).
  - Location: the photos taken within a radius of a place, from 50 m to 1,000 km (or feet and miles, where
    roads are measured in them). The place is searched by name or clicked on the panel's map,
    which draws the disc; the radius is set with a slider or typed.
  - Size: the photos whose long edge or short edge is at least or at most a number of pixels,
    or whose pixel count is at least or at most a number of megapixels (in the Apple Photos
    library since 2026-12-21). The size
    is the original's: a crop doesn't change it. In folders, a photo is filtered once its header
    has been read (2026-12-20).
  - Orientation: the portrait photos (taller than wide), the landscape ones (wider than tall) or
    the square ones, as the original is shown: a crop doesn't change it. In folders, a photo is
    filtered once its header has been read; in the Apple Photos library, once Qaama has indexed
    it, and as edited in Photos (2026-12-21).
  - A switch turns every filter off without losing them, and an arrow unchecks them all. The
    panel of each library comes back as it was left; the toolbar button is filled while filters
    apply.
  - While filters take a moment to apply, a spinner shows next to the panel's title and the
    window's subtitle says "Filtering…" instead of counts that are still the earlier ones; a
    search or a sort says "Updating…" (2026-12-03).
  - Works in folders, in the Apple Photos library and its albums (flag aside, which Photos
    doesn't know), and narrows the map of every library.
- Saved filters (2026-11-19): Save as Preset…, at the bottom of the Filter panel, keeps the
  filters that apply under a name. Each preset is an entry of the sidebar's Saved Filters
  section: a click shows the library it was saved in (the Photos library, an album, a folder or
  one of its subfolders) filtered that way, under the preset's name, and leaves that library's
  own entry as it was. A right click renames or deletes the preset. Saving, renaming and
  deleting are each undoable, and the presets are remembered across launches.
  - In a preset, once its filters are changed, the panel's button becomes Update Preset, which
    replaces what the preset filters by (undoable); the arrow next to it holds Save as New
    Preset….
  - A preset saved with dates "in the last…" always shows the latest photos: a smart album of
    the last month, of this year's five-star photos, and so on.
- Browsing by month, in the Apple Photos library, its albums and folders alike, whenever photos
  are sorted by capture date (2026-11-10):
  - Month headers in the grid: each month starts under its name and its number of photos.
    Photos without a date come under "No Date".
  - The window's subtitle tells the dates of the photos on screen ("Oct 10 – Nov 2, 2021"),
    following the scroll; the tooltip of Go to Month tells the month at the top of the grid.
  - Month picker, from Go to Month, a calendar after Back and Forward in the toolbar, in their
    capsule before the title since 2026-12-16 (dimmed next to the map; 2026-12-02), or View › Go
    to Month… (⇧⌘T): the years with photos in a column and the twelve months of the chosen year,
    those without photos dimmed and the month on screen highlighted; a click on a year or a month
    scrolls the grid there, and the picker stays open to try the month next to it. The number of
    photos of the month under the pointer shows below. It follows the filters, the search and the
    album shown.
- Search on file names and keywords, in folders (2026-10-30) and in the Apple Photos library and
  its albums (2026-11-06): any part of a name ("1234" finds DSCF1234.RAF), several words at
  once, whatever the case and accents; combines with every filter and follows keywords as they
  are edited.
- RAW only in the Apple Photos library and in its albums too, complete from the first second
  and combinable with the favorites and rating filters; stepping through photos in the editor
  follows it (2026-11-05). The other file types there come from the local index (2026-12-03).
- RAW + JPEG pairs shot together show as one photo with a RAW+JPG badge; the JPEG twin can be
  shown on demand (2026-10-30), with View › Show JPEG Twins of RAW Files (2026-12-22). In Photos this also covers pairs imported as two separate
  photos (2026-11-05).
- Local index of the Photos library for what Photos itself can't filter on, built in the
  background without slowing the grid, resumed where it stopped, and kept current with every
  change made in Photos, even while Qaama was closed; the grid says so while the index is
  still being built (2026-11-05).
- Badges on thumbnails: rating, picked or rejected flag, edited, RAW (2026-10-29/30); the
  favorite's heart in the bottom leading corner, as in Photos (2026-12-03).
- Thumbnail size: a slider in the toolbar, View › Zoom In (⌘+) and Zoom Out (⌘−), or a pinch on
  the trackpad over the grid, from 80 to 400 points; the photo under the pointer stays under it
  while pinching, the one at the center of the view stays put with the slider or the menu, and
  thumbnails are fetched at the size they are shown, so zooming in keeps them sharp. Remembered
  across launches (2026-11-07, pinch 2026-11-08).
- The grid keeps its photos in place when its width changes: hiding or showing the sidebar or the
  inspector, or resizing the window, makes other rows of the same photos, with the first one
  where it was. While the sidebar or the inspector slides, the grid stays still, so the animation
  stays smooth in a large library: a column that leaves uncovers photos already in place, one
  that comes covers them, and the rows are made anew once (2026-11-17).
- Thumbnail shape, with a toolbar button and in the View menu: Square Thumbnails (the photo
  cropped to a square) or Whole Photos (the whole photo inside the square, with its own
  proportions; the place is reserved at the photo's shape before it loads); the thumbnails
  animate from one shape to the other. Remembered across launches (2026-11-07, button and
  animation 2026-11-08).
- Thumbnails of edited photos show the real edit, from a cached preview (2026-10-29).
- Multiple selection in the grid: click, ⌘-click, ⇧-click, ⌘A, Escape; double-click opens the
  editor; the context menu acts on the whole selection (2026-10-30).
- Keyboard selection in the grid: once a photo is clicked, the arrow keys move the selection
  through rows and months (up and down keep the column, into the month above or below), ⇧ with
  them extends or shrinks it, and the grid scrolls to keep the photo in view; back from the
  editor, the arrows go on from the photo just edited (2026-11-18).
- Rectangle selection in every grid, a device's included: a drag that starts beside the photos
  selects every thumbnail it touches (⇧ adds to the selection, ⌘ toggles), scrolling when it
  goes past the top or the bottom; a click beside the photos selects none. In the grid of a
  device, where photos can't be dragged, it can start on a photo too (2026-11-20; folders since
  2026-11-30, when their photos became draggable).
- Favorite from the grid and the editor (2026-12-03): Image › Favorite (period key, as in
  Photos), Favorite at the top of the context menus of the thumbnails (acting on the selection
  when the photo is part of it) and of the photo open in the editor, and a heart button in the
  toolbar between Share and Rotate Left, for the selection or the photo open. It reads Unfavorite
  once every photo is a favorite; a mixed selection becomes favorites. Hovering a thumbnail shows
  an empty heart in its corner, and a click on it, or on a favorite's heart, marks or unmarks
  that photo alone, without selecting it. Undoable.
- Rating and flag from the context menus of the grid's thumbnails (acting on the selection when
  the photo is part of it) and of the photo open in the editor: a Rating submenu, as in the Image
  menu, with the five ratings drawn as stars (★ to ★★★★★, filled stars only since 2026-12-16,
  the current one checked) and Remove Rating (2026-12-03, a row of stars before); below a
  separator, Pick and Reject, checked at the current flag, then Remove Flag. Choosing the
  current flag again clears it. Remove Flag is offered only when a photo has one, Pick and Reject
  only for folder photos (Photos has no flags). Undoable (2026-11-19).
- Rating from the toolbar (2026-12-16): a star button next to Favorite, in the grid (for the
  selection, disabled without one) and in the editor (for the photo open), opens the five ratings
  drawn as stars, the current one checked, and Remove Rating. The star is filled when the photos
  share a rating. Shown only where the library stores ratings. Undoable.
- Image › Rating and Image › Flag: rate (items drawn as stars, ★ to ★★★★★, keys 1–5, Remove
  Rating with 0) and pick,
  reject or unflag (P, X, U) the photos selected in the grid or the photo open in the editor; the
  menu checks the current value. Undoable (2026-11-06, Remove Rating 2026-11-19).
- Rating, flag and keywords in the Info panel next to the grid, to read and to change without
  opening a photo. With several photos
  selected (up to 50), the panel shows what they share (rating, flag, keywords, camera, lens,
  exposure, size, the span of their dates) and says "Mixed" where they differ; a rating or a
  flag set there goes to every photo, a keyword added or removed is added to or removed from
  every photo, and the keywords only some have are left alone. Undoable (2026-11-06). The same
  section in the editor's Info tab, for the photo open (2026-12-02).
- Info panel next to the grid: selecting a photo shows its histogram, camera, lens, exposure,
  size, capture date and file name in the right column, without opening it; the same panel as
  the editor's Info tab, shown or hidden with the same toolbar button and View › Hide Inspector
  (⌥⌘I), and it stays in place when a photo is opened. For Photos originals kept in iCloud it
  shows what Photos knows (name, size, date) and offers a Download Original button to get the
  camera details: selecting a photo never downloads anything by itself (2026-11-06).
- Map of where a geotagged photo was taken, under the Info panel, next to the grid and in the
  editor's Info tab: drag to move, pinch, scroll or use the zoom buttons, and a button brings
  the map back onto the photo. The name of the place ("Étretat, France") shows under the map,
  from Apple's geocoding service (2026-11-13). In Photos it uses the location Photos stores, so it shows even
  when the original is in iCloud (2026-11-06).
- Map of a library: the toolbar's Grid / Map switch (View › as Grid, as Map) replaces the
  thumbnails with a map of where the photos were taken, in the Photos library or one of its
  albums, and in a folder or one of its subfolders. Neighboring photos are grouped under one
  thumbnail (the most recent photo) with their number; zooming in splits the groups, zooming
  out merges them. The map follows the search and the filters, and the window's subtitle says
  how many of the listed photos have a location. A click selects the photos of a group (the
  Info panel and the Image menu then act on them), a double click lists them in the grid, with
  a Back button to the map where it was left. View › Zoom In and Zoom Out (⌘+, ⌘-) zoom
  the map as they zoom the grid. A toolbar button and View › Satellite switch the
  map to satellite imagery, with the names of places and the roads over it (2026-11-13). In Photos, locations come from Photos' database,
  so photos whose original is in iCloud are on the map too; in folders, from the files'
  headers, read in the background (2026-11-13).
- Show in Finder for photos of a folder: File › Show in Finder (⇧⌘R) for the grid's selection or
  the photo open in the editor, the thumbnails' context menu (the whole selection, selected in
  its Finder window), and the ellipsis button next to the file name in the Info panel, next to
  the grid and in the editor's Info tab (2026-11-12). Also for a folder or a subfolder, in its
  context menu in the sidebar (2026-12-30).

### Organizing
- Favorites, native in Photos (its Favorites album follows) and in the sidecar for folders,
  which the Favorites filter now covers too (2026-12-03).
- Star ratings 0–5, stored natively in Photos and in a sidecar file for folders (2026-10-29/30).
- Pick / reject flags for folder photos, with P, X and U shortcuts (2026-10-30).
- Keywords, native in Photos and in the sidecar for folders (2026-10-30).
- Adjust Date & Time: correct when photos were taken, for one photo or a whole selection, from
  the Image menu (for the grid's selection or the photo open in the editor), the thumbnails'
  context menu or by clicking the date in the Info panel. Either give a date, or
  shift each photo from its own date by years, months, days, hours and minutes, later or
  earlier (a camera clock that was wrong or reset, another time zone). The dialog shows the
  before and after of each selected photo, one at a time, next to its thumbnail; entering the
  real date of one photo there derives the shift for all of them. Originals are never
  rewritten: the correction is stored in Photos' database or in the sidecar for folders, the
  library sorts by it, and exports carry it in their EXIF. The JPEG twin of a RAW follows.
- Assign Location: set or correct where photos were taken, from the Location section of the
  Info panel, next to the grid (one photo or a selection) and in the editor's Info tab. The
  pin button (or Assign… for photos without a location) turns editing on, shown pressed in
  until clicked again, and opens a search field: places are found by name
  through Apple's search service, nearest to the photo first, and picked with a click or with
  the arrow keys and Return; a click on the map puts the pin there, and the pin can be dragged
  elsewhere. Every change is one undoable step. Originals are never rewritten: the location is
  stored in Photos' database or in the sidecar for folders, the library's map follows, and
  exports carry it in their GPS metadata. The JPEG twin of a RAW follows (2026-11-18).
- Remove Location, and for folder photos Revert to Original Location (back to what the file
  says), from the menu next to the Location section's pin button, from Image › Location (with
  Assign Location…, which opens the Info panel ready to search) and from the thumbnails'
  context menu, for one photo or a whole selection, each one undoable step (2026-11-18).
- Copy Location and Paste Location: copy where a photo was taken (or the place a selection
  shares) and give it to other photos, any number at once, as one undoable step; photos already
  there are left alone and the JPEG twin of a RAW follows. From Image › Location, the
  thumbnails' context menu (copied from the photo clicked, pasted to the selection) and the menu
  next to the Location section's pin button, in the grid and in the editor (2026-12-02).
  Through the system clipboard: a copied location pastes into any app as decimal coordinates
  ("48.858400, 2.294500"), and Paste Location takes coordinates copied elsewhere, in decimal
  degrees (with or without N/S/E/W) or degrees, minutes and seconds, as well as links of Apple
  Maps and Google Maps and `geo:` links (2026-12-02).
- The Location submenu (assign, remove, revert, copy, paste) is also in the context menu of the
  photo open in the editor (2026-12-02).
  Undoable (2026-11-06).

- Albums of the Apple Photos library, managed without leaving Qaama (2026-11-06):
  - New albums and album folders, at the top level (File › New Album…, New Album Folder…, or
    the context menu of the sidebar's Albums row) or inside a folder (its context menu); a new
    album opens right away.
  - Delete Album… in an album's context menu, after confirmation; the photos stay in the library.
  - Delete Folder… in the context menu of a folder of albums, after confirmation: the albums and
    folders in it go with it, the photos stay in the library. Undo brings everything back, albums
    with their photos, where the folder was. A folder holding a smart album made in Photos is
    left alone, since an undo couldn't make it again: it is deleted in Photos (2026-12-16).
  - Rename Album and Rename Folder in the context menu of an album or a folder of albums: the
    name becomes a field in its row, as in the Finder; Return or a click elsewhere keeps it, Escape
    gives it up. Undoable (2026-12-16).
  - Albums and folders of albums dragged in the sidebar: up or down among their neighbors, onto a
    folder to put them in it, onto the Albums row or between rows of another folder to take them
    out. A folder moves with everything in it. The sidebar lists albums in the order Photos keeps
    for them, the order they are moved into (2026-12-02). A closed folder held
    over opens after a moment, as in the Finder, to reach the folders inside it; the wait is the
    system's spring-loading setting, and nothing opens when that is off.
  - Sort, in the context menu of the sidebar's Albums row and of a folder of albums: By Name, By
    Date Modified (the latest first) or By Custom Order, the order Photos keeps and albums are
    dragged into. Each folder has its own, remembered between sessions, and the Add to Album menus
    and search follow it. Nothing changes in Photos. In a folder sorted by name or date, albums are
    dropped into the folder, not at a place among its rows (2026-12-25).
  - Filter Albums, a search field at the top of the sidebar's open Albums row, cuts the albums
    down to the ones whose name, or the name of a folder they are in, holds what is typed
    (without case or accents, every word counting), each in its folders, which open for the
    time of the search; Return opens the first one found. Clearing the field puts the folders
    back as they were, with the album chosen in its place (2026-12-02). While the albums are
    filtered, an album is moved by dropping it onto a folder, not between two rows.
  - Add photos to an album by dragging them from the grid onto the album in the sidebar, or with
    Add to Album in the thumbnails' context menu and in the Image menu, which lists the albums
    in their folders and starts with New Album… to make one from the selection. Photos held over
    a closed folder open it after the same moment as an album does, to reach the albums inside it
    (2026-12-23).
  - Add to Album › Search… (⌥⌘A in the Image menu) finds an album by typing part of its name, or
    of the name of a folder it is in: every folder is searched at once, without case or accents,
    and several words narrow the results ("2024 japan"). The best match comes first; Return adds
    the photos to it, the arrow keys or a click choose another (2026-11-12). The search sheet
    can be resized to show long names in full, and opens again at the size it was given
    (2026-11-13).
    Its list shows the albums in their folders, which open and close as in the sidebar (their
    chevron, Return, or the left and right arrows while nothing is typed); a click highlights an
    album and Add files the photos in it, a double click adds at once; typing cuts it down to the
    albums found, their folders open, and clearing the field puts the folders back as they were
    (2026-12-02).
  - Add to “<album>” (⌃⌘A) sends photos to the album last used, remembered between sessions.
  - Remove from Album, in an album, for the selected photos; they stay in the library. Also for
    the photo open in the editor, from the Image menu or a secondary click on it: the editor
    moves on to the next photo. The Delete key does it, as in
    Photos (2026-11-17).
  - The Image menu items act on the grid's selection or on the photo open in the editor.
  - The albums a photo is in, listed in the Info panel next to the grid and in the editor's Info
    tab, each with the folders it is in; with several photos selected, the albums they are all
    in. A click on one shows that album (from the editor too). The
    list follows photos added to or removed from an album (2026-11-17).
    A secondary click on one of these albums takes the photo, or the selected photos, out of
    it (2026-12-02), as does the cross shown at the end of its line under the pointer
    (2026-12-21).
  - Back from an album opened that way: the toolbar's Back button and View › Back (⌘[) return to
    where the album was opened from, as it was left: the grid scrolled to the same photos, the
    same selection, the same photo open in the editor. Albums opened one from the other are
    retraced one by one (2026-11-17).
  - Every one of these is undoable, deleting an album included: it comes back with its name,
    its folder and its photos; a moved album or folder goes back between the same neighbors.

- A secondary click on a photo outside the selection selects it, as in Photos and the Finder:
  the context menu, the selection ring and the Info panel are about the same photo. On a
  selected photo, the selection stays and the menu acts on all of it (2026-11-17).
- Delete photos (2026-11-17): Image › Delete Photo, or Delete 3 Photos for a selection, in the
  thumbnails' context menu and in the one of the photo open in the editor, which then shows the
  next photo. The Delete key does it; in an album, where that key takes photos out of the album,
  deleting is ⌘⌫.
  - In a folder, the file goes to the Trash with its sidecar, after confirmation, and Undo puts
    both back: the photo returns with its rating, flag, keywords and edit.
  - In the Apple Photos library, the photo goes to Qaama's own Recently Deleted, without a
    question, and Undo brings it back (2026-11-22).
  - A RAW + JPEG pair shown as one photo is deleted as one.
  - Also from the map of every library, each photo being deleted in the library that holds it.
- Recently Deleted (2026-11-22), in the sidebar under Apple Photos while it holds photos, with
  their count: the photos of the Photos library deleted in Qaama. They no longer show anywhere
  else in Qaama (library, albums, map, saved filters), but stay in the Photos library, where
  Photos and the other devices still show them.
  - Restore Photo, in the context menu and the Image menu, puts the selected photos back where
    they were, albums included. Undoable.
  - Delete Photo there deletes them from the Photos library: Photos asks for confirmation
    itself and keeps them in its own Recently Deleted for 30 days. Not undoable.
  - Delete All, above the photos, deletes every photo listed there the same way.
  - Nothing is deleted after a delay: the photos stay until they are restored or deleted.
  - A RAW + JPEG pair deleted as one photo shows, and is restored or deleted, as one.
- Convert RAW photos to JPEG (2026-12-23): Image › Convert to JPEG, and in the thumbnails' context
  menu, replaces a RAW not worth keeping by a full-size JPEG of what it shows, edits included,
  after confirmation. The JPEG keeps the favorite, rating, flag, keywords, date and place; the
  edits are part of it and can't be changed afterwards. Undo brings the RAW back with its edit.
  - Works on a selection: its RAW photos are converted, the others left as they are, with
    progress. Stop changes nothing.
  - For RAW + JPEG pairs the command is Keep Only JPEG: without edits, the camera's own JPEG stays,
    untouched; an edited pair gets a JPEG of the edit, which replaces the camera's. In a selection
    of pairs and RAW files alone, Convert to JPEG does the same for its pairs.
  - Keep Only RAW, for pairs too, deletes the JPEG and keeps the RAW with its edit and decisions.
    Undoable. In the Apple Photos library, a pair held as one photo becomes a new photo of the
    RAW, in the same albums; not when it is edited, as the edit was made on the JPEG.
  - In a folder, the RAW goes to the Trash with its sidecar.
  - In the Apple Photos library, the JPEG is a new photo, in the same albums, and the RAW goes to
    Qaama's Recently Deleted: it takes up space until it is deleted from there.
- Duplicate photos (2026-11-17): Image › Duplicate Photo (⌘D), in the thumbnails' context menu
  and in the one of the photo open in the editor. The copy keeps the rating, flag, keywords,
  corrected date and saved edit, which stays editable and revertible on the copy. Undoable.
  - In a folder, the copy is a file next to the original, named as the Finder names one
    ("IMG_1 copy.jpg"), with a sidecar of its own; the two halves of a RAW + JPEG pair are copied
    together and stay a pair.
  - In the Apple Photos library, the copy is a new photo made from the original files (downloaded
    from iCloud if needed), with the date, place, favorite, rating and keywords, added to the
    album being shown. Undo deletes it, which Photos asks to confirm.
- New Folder with Selection (2026-12-03): Image › New Folder with Selection… (⌃⌘N, as in the
  Finder) and the thumbnails' context menu, in a folder's grid: asks a name, makes the folder in
  the one shown and moves the photos into it. They stay in the grid, which shows the folders inside
  the one it lists, and the new folder shows in the sidebar. Undo moves them back and removes the
  folder when nothing else was put in it.
- Rename Folder (2026-12-16) in the context menu of a subfolder in the sidebar: the name becomes a
  field in its row, as for albums. The folder is renamed on disk, its photos stay the same photos
  (rating, flag, keywords, edit and preview follow), and the folder shown, or the rows open below
  it, follow the new name. A name taken or not allowed for a folder is refused. Undoable. The folder
  added itself is renamed in the Finder.
- Move photos to another folder (2026-12-03) by dragging them from the grid onto a folder of the
  same library in the sidebar, or onto one of its subfolders; a closed folder held over opens after
  a moment, as in the Finder. Undoable.
  - Each image goes with its sidecar, and is the same photo there: rating, flag, keywords, edit and
    preview follow it. A RAW + JPEG pair moves together, whichever half was chosen.
  - Nothing is overwritten: a photo whose name is taken in the folder stays where it is, and the
    others move.
- Add images from the Finder or another app (2026-12-03) by dropping them onto a folder or a
  subfolder in the sidebar, or onto the grid of the folder shown, which a line of the accent
  color marks while they are over it: they are copied in, as from a card, a file of the same name and size
  already there being left out and a name taken giving "IMG_1 2.jpg". Undo moves the copies to
  the Trash.
- Copy photos between the Apple Photos library and the folders (2026-12-03) by dragging them from
  the grid or the editor onto the sidebar; the pointer shows a "+" where they are copied.
  - Onto a folder or a subfolder: the photo's original files (both of a RAW + JPEG pair,
    downloaded from iCloud if needed), with a sidecar of its own carrying its favorite, rating,
    keywords, corrected date and place, and Qaama's edit, which stays editable. Photos of that
    folder still move; those of another folder are copied too.
  - Onto Photos, Favorites or an album: a folder photo becomes a photo of the library (a RAW +
    JPEG pair as one), with its favorite, rating, keywords, date and place, in the album or as a
    favorite; Qaama's edit doesn't follow. Photos of the library dropped onto an album join it, as
    before.
  - Undo moves the copies to the Trash, or deletes the photos made, which Photos asks to confirm.
- Add images from the Finder or another app to the Apple Photos library (2026-12-03) by dropping
  them onto Photos, Favorites or an album in the sidebar, or onto their grid: they become photos
  of the library, added to the album (or made favorites in Favorites), a RAW and the JPEG of the
  same name as one photo; the files dropped stay where they are. Undo deletes the photos made,
  which Photos asks to confirm.

### Data
- Non-destructive: originals are never modified. Edits live in Photos adjustment data or in a
  `.qaama` sidecar next to the file, in readable JSON (2026-10-29).
- Folder photos keep their identity through renames and moves; a sidecar left behind by a
  rename is reattached automatically (2026-10-29).
- Local SQLite catalog, rebuildable at any time (2026-10-29).

## Editor

### Workflow
- Opens the original (RAW through Apple's RAW engine) with the saved edit; Export writes a
  full-size JPEG (2026-10-29).
- No Save button: every change applies to the photo by itself, a moment after it is made, in the
  sidecar or in the Photos library, and at the latest when you move to another photo or go back
  to the grid, or when the app quits. Undo, Reset Adjustments and Revert to Original take it
  back. Escape goes back to the grid (2026-11-30).
- A photo opened from the grid grows out of its thumbnail into the editor, and shows softened
  in its place until the original is decoded (2026-12-01).
- Going back to the grid, the photo shrinks from the editor into its thumbnail (2026-12-02).
- Both flights keep moving smoothly while the window swaps the grid and the editor (2026-12-02).
- The editor opens on the inspector tab last chosen; the Info tab shows at once, with the
  histogram the grid's Info panel already had (2026-12-02).
- Undo and redo per gesture, through the Edit menu and its shortcuts (2026-10-30).
- Image › Revert to Original takes every edit away, crop and retouches included, and
  Image › Adjustments › Reset Adjustments takes away the adjustments and the masks but keeps the
  crop and the retouches. Both are in the photo's context menu too, and each is one undoable
  step. Undo and Redo are in the Edit menu only, no longer at the bottom of the adjustments
  (2026-12-16).
- The Edit menu names what Undo and Redo take back: the setting moved (Undo Exposure, Undo
  Vignette Amount, Undo Red Hue), the switch flipped (Undo Turn Off Light) or the action
  (Undo Rotate Right, Undo Add Sky Mask, Undo Brush Stroke, Undo Apply Preset) (2026-11-18).
- History tab in the inspector: every step made on the photo, newest first and day by day, with
  its name and time, down to the original. Pointing at a step shows it on the canvas; clicking
  it brings the photo back to it as a new step ("Revert to Exposure"), so the steps made since
  stay in the list, and Undo takes the photo back to where it was (2026-12-17).
  - The history is kept from one session to the next, the newest 200 steps of each photo, on
    this Mac (it doesn't travel with the photo). A step undone is not kept.
  - A step that moved one slider says from where to where ("+0.35 → +0.80"), and the same slider
    moved several times in a row is one line, from its first amount to its last.
  - Adjustments pasted and photos turned or mirrored from the grid are steps of the history too;
    undoing them in the grid takes them back out.
- Snapshots, at the top of the History tab: + keeps the photo as it is now under a name, typed in
  place. Pointing at a snapshot shows it, masks and retouches included, and clicking it brings
  the photo back to it as a new step. Any step of the history can be made a snapshot from its
  context menu. Creating, renaming and deleting are undoable (2026-12-22).
  - Snapshots are kept until deleted, Revert to Original included. Those of a folder photo are
    in its sidecar, so they follow the photo to another disk or Mac; those of a photo of the
    Photos library stay on this Mac.
  - Duplicate Photo from This Version, in the context menu of a snapshot or a step, makes a copy
    of the photo in the library with that version as its edit. Undoable (2026-12-22).
- Hold Compare, in the toolbar, to see the original (2026-10-30; in the toolbar since 2026-12-02).
  The button shows only once the photo has an edit (2026-12-02).
- View › Show Original: hold M to see the original, as in Photos; chosen from the menu, the
  original stays until chosen again (2026-12-02).
- The photo takes the whole height of the window: no bar below it (2026-12-02).
- A change that couldn't be saved or applied shows a warning sign in the toolbar, without
  stopping the work; a click on it tells what went wrong, and Dismiss removes it. A photo that
  couldn't be opened says why in its place (2026-12-02).
- Presets: save the current adjustments under a name and apply them from a menu; stored as
  readable JSON files (2026-10-30).
  - Preset folders (2026-12-16): the Apply Preset menu opens each folder as a submenu. Manage
    Presets…, in that menu and in Image › Adjustments, lists the folders and the presets: New
    Folder, rename in place (double click, Return or the context menu), drag a preset onto a
    folder or use Move To, delete a preset or a folder with its presets. Every change is
    undoable. Save Preset asks for the folder too. Folders are subfolders on disk, readable and
    sortable in the Finder.
- Copy and paste adjustments between photos (Image › Adjustments menu, ⇧⌘C, ⇧⌘V, and the
  thumbnails' context menu without opening the editor, to one photo or the whole selection);
  the crop stays with each photo; undoable (2026-10-30).
- Zoom with a pinch, pan by dragging, double-click to fit (2026-10-29). The pinch works while
  editing a mask too (2026-12-30).
- Pan a zoomed photo with two fingers on the trackpad, or a mouse's wheel (2026-11-30), also while
  retouching, editing a mask or picking a neutral gray (2026-12-30).
- Panning stops at the photo's edges, so the view never shows black past them (2026-11-30).
- Zoom slider in the toolbar, from Fit (the whole photo, never smaller) up to 16 times that, with
  a detent at 100% (one pixel of the photo per pixel of the screen) and the zoom shown as a
  percentage of the photo's real size; zooming back out to Fit recenters the photo; View › Zoom In
  (⌘+), Zoom Out (⌘−), Zoom to Fit (⌘0) and Actual Size (⌘1) (2026-11-09).
- Round Back button at the top left of the toolbar returns to the photo grid (2026-11-05), which
  is found where it was left; when the editor stepped to another photo, the grid shows that one.
  View › Back (⌘[) does the same, and leaves a group opened from the map (2026-11-17).
- Inspector in three icon tabs in the toolbar: Info (histogram, rating, flag, keywords and file
  metadata, as the grid's Info panel since 2026-12-02), Crop & Straighten (the crop
  tool: opening the tab frames the image, leaving it or pressing Done applies the crop; C toggles
  it from anywhere) and Adjustments; the tab is remembered from one photo to the next
  (2026-11-05).
- Show or hide the inspector to give the whole window to the photo: toolbar button, or View ›
  Hide Inspector (⌥⌘I); remembered between sessions (2026-11-05).
- Step to the previous or next photo of the library with the left and right arrow keys, in the
  grid's order and within its filters; the photo left keeps its edits. The photo
  shows first, the inspector follows once you stop on a photo (2026-11-05).
- Fast RAW browsing: a RAW first appears as a half-size decode by the same RAW engine (same
  colors); the photos before and after the one on screen are read and decoded ahead, so stepping
  to them is immediate (2026-11-05, 2026-11-25).
- Light on memory: while the photo fits the window, the editor works on a half-size copy of it,
  and on the photo's own pixels once you zoom in beyond what that copy holds; sliders respond
  faster and a 26 MP RAW takes about a third of the memory. Exports and saved edits are always
  made from the full photo (2026-11-25).

### Adjustments
- A switch on every group (white balance, light, curves, color, color mixer, detail, denoise,
  black and white, effects, vignette): off, the group no longer applies but keeps its values, so
  a photo can be compared with and without it; undoable, saved with the edit, per mask layer
  (2026-11-11). A switch that is on is filled with the app's colors, lavender to pink to peach
  like a rising sun, and the title of a group that is off is dimmed, so what applies is read at a
  glance down the column (2026-12-16).
- A card that holds something shows a reset arrow next to its switch: a click brings the whole
  card back to how a photo starts, on the whole photo or the mask being edited, as one undoable
  step. Down the column, the arrows also tell which cards were touched (2026-12-16).
- Compact sliders: the color ones show on their track what each end does (cooler to warmer,
  green to magenta, gray to vivid, the hues a color range can turn to, darker to lighter); a
  value that was changed stands out; double-click a slider or its name to reset it (2026-11-11).
- White balance: temperature, tint (2026-10-30).
- Neutral gray picker: click the pipette of the White Balance card, then a spot of the photo that
  should be gray (a gray card, a white wall, a road), and the temperature and the tint are set so
  that it is. The spot is read as the average of a small square, drawn at the tip of the pipette
  on the photo, so the grain of one pixel doesn't decide; zoom in to aim at a detail. One undoable
  step, on the whole photo or on the mask layer being edited; where the sliders can't go far
  enough, they stop at their end. Escape, or the pipette again, puts it down (2026-12-09).
- Auto white balance: the Auto button of the White Balance card sets the temperature and the tint
  from the color of the light, estimated over the whole photo. Large colored areas (a lawn, a
  red wall) and blown highlights are left out of the estimate, so it rests on what is neutral in
  the scene. One undoable step, on the whole photo or on the mask layer being edited, where only
  what the mask holds counts; the sliders stay free to adjust it (2026-12-16).
- Light: exposure, highlights, shadows, black point, contrast (2026-10-29/30).
- Brightness: brightens or darkens the midtones while black stays black and white stays white,
  unlike exposure, which moves every tone. Colors keep their hue and saturation, and a color
  already at its brightest isn't washed out to white (2026-12-17).
- Whites: the counterpart of the black point. Raised, the brightest tones turn white; lowered,
  white turns into a light gray, for a softer, matte look. The shadows barely move (2026-12-17).
- Color: vibrance, saturation (2026-10-29/30).
- Tone curves: RGB and per-channel, monotone interpolation (no overshoot), points added by
  clicking, removed by double-clicking, applied in display values (2026-10-30).
- Detail: sharpness (softening on the negative side) (2026-10-30).
- Denoise: luminance and color noise reduction, applied to the original before every other
  adjustment. A RAW is denoised by Apple's RAW engine, which knows the camera and the
  sensitivity of the shot, and its sliders start where that engine sets them for the photo;
  other photos (JPEG, HEIC) are smoothed in their colors, in their grain, or both. Copied,
  pasted and saved in presets with the other adjustments (2026-11-19).
- Color mixer: hue, saturation and luminance per color range (red, orange, yellow, green,
  aqua, blue, purple, magenta) with smooth blends between ranges (2026-10-30). Pick the range
  with its swatch; a small histogram above the swatches shows which hues the photo holds, each
  range's hues above its swatch, even when the photo is shown in black and white; a dot in a
  swatch marks a range already adjusted (2026-11-12).
- Black and white with a channel mixer (red, green, blue contributions) (2026-10-30).
- Effects: film-like grain (2026-10-30).
- Vignette with its own switch, which keeps the settings when off: amount (darker or brighter
  edges, down to black corners), midpoint (how far from the center it starts), feather, roundness
  (from a rounded rectangle that follows the frame to the fitted oval to a circle) and highlights
  (bright areas resist the darkening). It follows the crop: the shape is fitted to the final
  frame (2026-11-11).
- LUT: looks from `.cube` files (3D LUTs, the format of DaVinci Resolve and Adobe), with their
  own switch and an intensity slider. Open the menu and move over the names, with the pointer or
  the arrow keys: the photo shows each look at full size before one is chosen. Imported files
  are copied into the app's library and stay available for every photo; they can be deleted
  from the same place, or added by hand to the folder the library shows in the Finder. Works
  inside masks, comes after black and white (a LUT can tone it) and before grain and vignette;
  a photo whose LUT was deleted says so and shows without it (2026-11-16).
- Texture: makes fine details (pores, bark, fabric) crisper, or smoother with negative values,
  without touching the larger shapes or the colors (2026-11-24).
- Clarity: adds contrast to the larger shapes, mostly in the midtones, or softens them into a
  glow with negative values; it follows the edges between bright and dark areas, to keep halos
  short. Both work inside masks like every adjustment (2026-11-24).
- Selective Clarity: texture and clarity set apart for the shadows, the midtones and the
  highlights, in a card with its own switch. Pick a tonal range, then set its two sliders: each
  range keeps its amounts, tones between two ranges take a blend of both, and the same amount in
  the three ranges is that amount on the whole photo. It adds to the Texture and Clarity sliders
  of the whole photo and works inside masks like every adjustment (2026-12-09).
- Dehaze: removes atmospheric haze estimated from the photo itself (dark channel prior), or adds
  some with negative values; works inside masks like every adjustment (2026-10-30).

### Crop and straighten
- Crop frame with corner and edge handles, thirds grid, free or locked aspect ratio (original,
  square, 3:2, 4:3, 16:9, 5:4) (2026-10-30).
- Aspect ratios of your own: New Ratio… in the Aspect menu takes a width and a height (7:5,
  2.39:1, 2:3 for an upright frame) and, if you like, a name ("A4"), locks the crop to it and
  keeps it in the menu for every photo; Remove Ratio takes one out of the menu without changing any photo (2026-11-22).
- Straighten from -45° to +45° with automatic trimming of empty corners; rotate by quarter
  turns; flip horizontally (2026-10-30).
- Image › Rotate Left (⌘L), Rotate Right (⌘R), Flip Horizontal and Flip Vertical: on the photo
  open in the editor, or on every selected photo of the grid without opening them. The photo
  turns or mirrors as it is seen, its crop frame, its straightening and a locked aspect ratio
  with it; adjustments are kept; undoable. The crop tool has a Flip Vertical button too
  (2026-11-22).
- Rotate Left button in the toolbar, in the editor and above the grid, where it turns every
  selected photo (2026-11-22).
- Perspective correction in the crop tool: Vertical and Horizontal sliders, from -100 % to
  100 %, tilt the photo's plane as if the camera had been held straight, so converging lines of
  a building become parallel while it keeps its proportions; the empty areas are trimmed
  automatically, keeping the largest frame with the photo's own aspect. Masks and retouches stay
  on what they cover, rotating or flipping the photo keeps the correction, and every change is
  undoable (2026-12-16).

### Retouch
- Retouch tool (R, or the bandage tab of the inspector): paint over an object, a wire or a spot
  and it is filled in from its surroundings when the mouse goes up, on device and without a
  machine learning model; brush size from the inspector or the [ and ] keys; pinch to zoom and
  Option-drag to move around while painting; each stroke is one undo step, Remove All brings
  everything back; retouches are stored as strokes in the edit, stay on what they removed when
  the photo is cropped, turned or straightened, and are carried into saves, exports and
  thumbnails (2026-11-10).

### Masks
- The list of masks at the top of the adjustments, above the presets: the whole photo, then each
  mask with its icon, its name and a checkbox that turns it on or off (filled with the app's
  colors when on), and under a mask made of several components one line per component (marked
  when it subtracts or intersects), each with a checkbox of its own that leaves it out of the
  mask while keeping its settings. At the end of the Masks title, the + button adds a mask and
  the eye button shows the selected one on the canvas (O). The selected mask keeps a small card
  for what the canvas can't set: a luminance or color range, the brush (paint or erase, size,
  hardness), feather (except for gradients, softened by their handles) and opacity. Adding to a
  mask, subtracting from it or intersecting it is in the mask's menu (the … button or a right
  click), with invert, rename, duplicate and delete; a component's menu changes how it combines
  or removes it. A new mask is shown on the canvas at once, with its handles (2026-12-16).
- Each mask of the list shows a thumbnail of what it selects, white on black, in the photo's
  cropped frame, kept current as the mask is edited; its components keep the icon of their
  kind (2026-12-16).
- Pointing at a mask in the list shows it tinted on the canvas for as long, without selecting
  it; pointing at one of its components shows what that component selects by itself
  (2026-12-16).
- A mask is renamed in its line of the list, from its menu or by a double click: Return or a
  click elsewhere keeps the name, Escape gives it up (2026-12-16).
- A radial gradient's softness is a handle on the canvas, with the ellipse where the fade starts
  drawn inside the gradient's own (2026-12-16).
- Presets and Copy/Paste Adjustments in the editor go to what is being edited: the whole photo,
  or the selected mask (2026-12-16).
- Masked adjustment layers: linear gradient, radial gradient, luminance range and color range
  masks, combined by adding, subtracting or intersecting components; feather, density, invert;
  rename, duplicate (optionally inverted), delete; the sliders edit the selected layer; red
  overlay on the canvas (O) (2026-10-30).
- Subject, background and people masks computed on device by Vision, in the background, scaled
  from a 1024 px analysis (2026-10-30).
- Mask editing on the canvas: draggable handles for linear and radial gradients, brush painting
  with size, hardness and eraser ([ ] E keys), live red overlay (2026-10-30).
- Gradients and brush strokes stay on what they were drawn over: turning, flipping,
  straightening the photo or correcting its perspective takes them along, and on the canvas
  their outline and handles follow it, an ellipse bending with the photo under a perspective
  correction. A new gradient still starts in the middle of what is shown, running down the
  screen (2026-12-17).
- Sky and scene masks (grass, trees, mountains, sea, river, water, sand, snow, rocks, ground,
  road, pavement, buildings, houses, walls, floor) from a bundled segmentation model (Apple's
  DETR, Apache 2.0), with edges refined on device by Vision (2026-10-30).

### Information
- Histogram of the current edit with clipping indicators (2026-10-30).
- Clipping triangles in the editor's histogram's top corners, shown only when the photo holds
  pure black (left) or pure white (right); pointing at one tints those areas on the photo,
  blue for blacks and red for whites, and a click keeps them tinted while editing and from
  photo to photo; View › Show Clipping (J) switches both at once (2026-11-30).
- Camera, lens, exposure settings, size and capture date from the file's EXIF (2026-10-30).
- The file name with its extension, as in the grid's Info panel, and a RAW badge next to it
  for a RAW file, in both panels (2026-12-02).
- The author and the copyright the file credits (EXIF, else IPTC or XMP), in both panels; with
  several photos selected, what they share or "Mixed" (2026-12-02).

## Export

### Single photo
- Export the open photo with its current edit from the editor, through File › Export… (⇧⌘E)
  (2026-10-30; the editor's own Export button gave way to the menu on 2026-11-30).
- Formats: JPEG and HEIC and AVIF with a quality slider, PNG lossless (2026-10-30).
- Size: original, or a pixel width, height or long edge (the photo fits in a square); the output
  dimensions are shown, enlargements flagged (2026-10-30).
- Preview of the exported photo in the export window (2026-10-30).
- EXIF, TIFF, GPS and IPTC metadata of the original file carried over, orientation reset
  (2026-10-30).
- Settings remembered between exports (2026-10-30).
- File › Export… (⇧⌘E) exports the open photo, or the grid selection (2026-10-30).

### Unmodified originals
- File › Export Unmodified Original… (⌥⇧⌘E), in the grid's context menu and from the editor: the
  files the selected photos were taken as, untouched and without their edits, written into a
  chosen folder; both files of a RAW + JPEG pair. Originals in iCloud are downloaded first. A
  name already in the folder is numbered, alike for both files of a pair; progress, Stop, and the
  photos that couldn't be written listed at the end (2026-11-30).

### Drag and drop
- Drag photos from the grid out of Qaama, to the Finder, a message, a mail or any app that takes
  images, as Photos does: a photo without an edit arrives as its original file, untouched; an
  edited one, and any RAW, as a JPEG of its edit at full size (92 % quality, metadata and the
  library's date and place corrections kept), under its original name; either way with the
  credits of Settings added (an original in JPEG or HEIC only, its image untouched). A drag from a selected
  photo takes the whole selection. The file is written only when the app it is dropped on asks
  for it (2026-11-30).
- Drag the open photo out of the editor while it fits the window, the same way, with its edit as
  it is on screen, saved or not; zoomed in, a drag still pans (2026-11-30).

### Sharing
- The system's Share button in the toolbar, above the grid and in the editor, and File › Share:
  AirDrop, Mail, Messages, Notes and every sharing service of the Mac, for the selected photos or
  the open photo. The photos go as a drag sends them (original without an edit, JPEG of the edit
  otherwise and for any RAW); from the editor, with the edit on screen, saved or not
  (2026-11-30).

### Frame and watermark
- Solid color frame: thickness as a share of the photo, even border or a target aspect ratio
  (1:1, 4:5, 3:2, 16:9…), rounded photo corners, any color; shown in the preview (2026-10-30).
- Watermark: text (font, color) or a picture imported into the app, size as a share of the
  photo's width, opacity, drop shadow, nine positions or tiled over the whole photo; shown in the
  preview (2026-10-30).
- With the frame or the watermark off, its options are grayed, labels included (2026-12-02).

### Batch
- Export the selected photos from the grid (context menu or File › Export…) into a chosen folder,
  with their saved edits, the same format and size settings, a progress bar and Stop; files keep
  their original names with the new extension, a numeric suffix avoids overwriting; failures are
  listed at the end (2026-10-30).
- Photos are exported in the order the grid shows them, so numbered file names follow the grid
  (2026-11-10).

### Files
- Naming: original names, or a sequence with a prefix, a start number and a digit count
  (2026-10-30).
- Existing files: keep both and number the new one, or overwrite (2026-10-30).
- Metadata: keep all, remove the location, or remove all (2026-10-30).
- Credits: an author and a copyright notice written into every exported file, in its EXIF and
  IPTC (JPEG) or XMP (PNG, HEIC, AVIF) tags, even with all other metadata removed. Left empty,
  the default author and copyright of Settings apply, shown in the empty fields, or else the
  original's own stay. Remembered with the other settings and saved in export presets
  (2026-12-02). A switch, as for the frame and the watermark, turns them off for an export that
  must carry no author or copyright, not even the defaults; off, the fields are hidden
  (2026-12-02).

### Presets
- Export presets saving format, size, frame, watermark and file options together; chosen from a
  menu in the export window, which shows which preset the current settings match (2026-10-30).
  - Once the settings of a chosen preset are changed, the menu shows Custom and offers
    Update "[preset name]", which replaces what the preset holds; still offered in the next
    export (2026-12-30).

## Settings
- A Settings window (Qaama › Settings…), with a first option: show a card or a camera in the
  window as soon as it is plugged in, on by default; a phone is never opened by itself
  (2026-11-20).
- Appearance: System, Light or Dark for the whole app, menus, panels, alerts and maps included,
  whatever macOS uses (2026-11-20).
- Newest photos at the top or at the bottom of every library sorted by date, for every library
  and device at once; at the bottom, as in Photos, a library opens on its latest photos and stays
  there as photos arrive, until scrolled. A library's Sort menu still turns its own order around
  (2026-12-02). A filter, a search or another sort shows its photos from where a library opens,
  the start of the list or its end, whatever the grid showed before (2026-12-10).
- Export tab, Credits: a default author and copyright, written into the metadata of every photo
  exported, dragged or shared; the export window can set others. A JPEG or HEIC original that
  leaves without an edit gets them around its untouched image data, not encoded again; other
  originals leave unchanged, and Export Unmodified Original never touches a file (2026-12-02).
- Use the Apple Photos library, on or off (2026-12-30). Off, for those who only keep folders: the
  Apple Photos section leaves the sidebar, with the saved filters and the imports of that library;
  Map, Dates, Keywords and imports only know the folders; the library is no longer followed nor
  indexed, and access to it is never asked for. Nothing is deleted: turned on again, all is back.
- Welcome screen on the first launch (2026-12-30): Use Apple Photos or Add a Folder…. Access to the
  Photos library is only asked for once Apple Photos is chosen; a folder leaves it off.

## Platform
- Native macOS app (macOS 27), SwiftUI, Core Image on Metal, sandboxed (2026-10-29).
- English interface, ready for localization (2026-10-29).
- A neutral gray accent instead of the system's blue, so the interface stays quiet next to the
  photos; an accent color chosen in System Settings still wins (2026-11-16).
- The sidebar and the inspector are the system's floating panels on either side of the content;
  their toolbar toggles show whether each is there (2026-11-16).
- App icon: the blades of a diaphragm in the colors of the sky over Greenland's ice, deep blue of
  the polar night at the top, pastel pink of the low sun at the bottom, light in the opening.
  Dark, clear and tinted variants follow the system's icon style (2026-11-30).
