# Changelog

What changed in Qaama for its users, day by day. Newest first. Each feature is described in more
detail in `docs/FEATURES.md`.

## 2026-12-30

### Library
- Eject a memory card with the button at the end of its row in the sidebar. If the card can't be
  ejected, Qaama now tells you why.
- Show in Finder, in the context menu of the folders and subfolders of the sidebar.
- Only keep your photos in folders? Turn off Use the Apple Photos library in Settings: Photos and its
  albums leave the sidebar, the map, Dates and Keywords. Nothing is deleted, and turning it on again
  brings everything back.

### App
- The first launch asks where your photos are, in Apple Photos or in a folder. Access to your Photos
  library is only asked for if you choose Apple Photos.

### Export
- Change a setting after choosing an export preset, and the preset menu offers to update that preset
  with the new settings.

### Fixes
- Scrolling with two fingers moves the zoomed photo while retouching, editing a mask or picking a
  neutral gray too.
- Pinching zooms the photo while editing a mask too.
- The export window no longer shows the names of the Pixels and Start at fields twice, nor says that
  photos of the Photos library lose their metadata: they keep it.

## 2026-12-25

### Library
- Sort albums by name, by date modified or in your own order: right-click Albums, or a folder of
  albums, in the sidebar and choose Sort. Each folder keeps its own order, and the Add to Album
  menus follow it.

## 2026-12-23

### Library
- Image › Convert to JPEG, also in the context menu of the thumbnails, replaces the RAW photos you
  don't need to keep by JPEGs, edits, rating, keywords, date and place included. The RAW files go to the Trash (to Recently Deleted
  for Apple Photos), and Undo brings them back.
- For photos shot as RAW + JPEG, Keep Only JPEG and Keep Only RAW, in the same menus, keep one of
  the two files. Undoable too.
- Show in All Photos, in the context menu of the thumbnails and in the View menu: from a filtered
  library, an album, a subfolder or a saved filter, see a photo among all the others taken around
  it. Back returns to where you were, filters included.
- A closed folder of albums opens when photos are held over it, so that they can be dropped on an
  album inside it.

### Fixes
- Going back to the grid while a photo is still opening (a RAW coming from iCloud on a slow
  connection) no longer leaves "Opening original…" over the window until the app is quit: the photo
  returns to its place.
- With a photo open, the thumbnails of the grid no longer show through the window's toolbar.
- In the Apple Photos library, a JPEG whose RAW was deleted alone no longer disappears with it.
- Dragging photos over a folder of albums or a keyword of the sidebar no longer freezes the app, with
  the photos stuck over the whole screen.

## 2026-12-22

### Library
- The rows of the Filter panel are in a new order, in groups: your own sorting (rating, flag,
  favorites, edits), when and where, the file, then the camera and its settings. The panel is
  narrower, and the map of the Location row takes its whole width.
- Show JPEG Twins of RAW Files, which isn't a filter, moved from the Filter panel to the View menu.

### Editor
- A History tab in the inspector lists what you did to the photo, day by day, with the time of
  each step and, for a slider, where it went from and to. Point at a step to see the photo as
  it was then, click it to go back to it: the steps made since stay in the list, and Undo
  brings you back. The history is kept when you close the photo or quit, and includes what you
  paste or rotate from the grid.
- Snapshots: at the top of the History tab, + keeps the photo as it is now under a name of your
  choice. Point at a snapshot to see it, click it to go back to it. They stay until you delete
  them, even if you revert the photo to its original, and those of a photo in a folder follow it
  to another disk or Mac.
- From a snapshot or a step of the history, a secondary click duplicates the photo as it was at
  that version, next to the one you are editing.

## 2026-12-21

### Library
- The videos of the Apple Photos library and of folders show among the photos, with how long they play on
  their thumbnail. A double click plays one where a photo opens (the space bar plays and
  pauses), and the arrow keys go from photos to videos and back. Videos can be rated, given
  keywords, deleted and exported as they are; they can't be edited. The Filter panel has a
  Media row to list the photos alone or the videos alone, and the window's subtitle counts
  both ("1204 photos · 37 videos"). Videos imported from a card now show in their folder. The
  Info panel tells a video's duration, format, frame rate and bit rate, and its camera and lens
  when the file names them. The Delete, Duplicate and Restore commands name videos as videos,
  and the export sheet says how many videos of a selection it leaves out.
- The Filter panel has an Orientation row: the portrait, landscape or square photos, in
  folders and in the Apple Photos library.
- In the Apple Photos library, the Size row can now count megapixels too, as in folders.
- The first opening after this update indexes the Apple Photos library again, in the background.
- In the list of albums a photo is in (Info panel, and the editor's Info tab), a cross shows at
  the end of an album's line under the pointer: a click takes the photo, or the selected
  photos, out of that album. A secondary click still does it too.

## 2026-12-20

### Library
- The Filter panel has a Size row: the photos whose long or short edge is at least or at most a
  number of pixels, in folders and in the Apple Photos library, or, in folders, a number of
  megapixels.

### Fixes
- Plugging in an Android phone (or another device that talks PTP) no longer makes Qaama quit
  a moment after its photos are listed.

## 2026-12-17

### Editor
- Two new sliders in the Light card. Brightness lightens or darkens the midtones without
  graying the blacks or blowing out the whites, as exposure would, and without washing out
  colors. Whites, the counterpart of Black Point, sets where white begins: raise it to make the
  brightest tones white, lower it to soften them into a light gray. Both work on masks too.

### Fixes
- A mask's gradients and brush strokes stay on what they were drawn over when the photo is
  turned, flipped, straightened or corrected for perspective, as retouches do: they used to stay
  in place on the screen while the photo moved under them. A mask drawn before on a photo that
  was already turned or straightened may need to be placed again.

## 2026-12-16

### Editor
- The crop tool corrects the perspective: Vertical and Horizontal sliders straighten the
  converging lines of a building or a document photographed at an angle, keep its proportions,
  and trim the empty edges by themselves.
- Masks are easier to read and to build. Their list sits at the top of the adjustments, above
  the presets: the whole photo, each mask with a checkbox to turn it on or off, and the parts
  a combined mask is made of, each of which can be turned off too. Next to the Masks title, the
  + button adds a mask and the eye button shows the selected one on the photo. What is left of
  a mask's settings is a small card (opacity, formerly density, and feather or a range where
  they apply): inverting, adding to a mask or subtracting from it moved to the mask's menu (the
  … button or a right click), and a radial gradient's softness is a handle on the photo. A new
  mask shows on the photo at once, where its gradient is placed by its handles.
- Each mask of the list shows a thumbnail of what it selects, and pointing at a mask, or at one
  of its parts, shows it on the photo without selecting it.
- A mask is renamed right in the list, from its menu or by a double click on its name, instead
  of in a dialog.
- The red tint of a shown mask fades as the mask does on a white sky too, where the soft edge
  of a gradient didn't show; the photo stays visible under it, and the handles keep a dark
  edge that tells them from a bright photo.
- A preset, and Copy and Paste Adjustments, apply to the selected mask when one is selected,
  instead of always to the whole photo.
- Adjustment presets can be sorted into folders. The Apply Preset menu shows each folder as a
  submenu, and Manage Presets…, at the bottom of that menu and in Image › Adjustments, creates
  and renames folders, moves presets into them by dragging or from a menu, and deletes presets
  and folders, all undoable. Saving a preset asks which folder it goes in.
- The Copy Adjustments and Paste Adjustments buttons under the presets are gone: the commands
  stay in Image › Adjustments, with ⇧⌘C and ⇧⌘V, and in the thumbnails' context menu.
- The switches of the adjustments and of the masks take the app's colors when on, lavender to
  pink to peach, and the title of a group that is off is dimmed: what applies to the photo is
  read at a glance, where on and off were both gray.
- Each adjustment card that was changed shows a reset arrow next to its switch, which brings that
  card alone back to its start.
- Auto in White Balance sets the temperature and the tint in one click, from the color of the
  light the photo was taken under, without being thrown off by a large colored area or a blown
  sky. On a mask, it balances what the mask covers.
- Revert to Original, in the Image menu and the photo's context menu, takes every edit away, the
  crop and the retouches included. Reset Adjustments, next to it, takes away the adjustments and
  the masks and keeps the crop and the retouches. They replace the Undo, Redo and Reset buttons
  at the bottom of the adjustments: Undo and Redo stay in the Edit menu, and the old Reset took
  away the crop too, which its place didn't tell.

### Library
- Albums and folders of albums of the Apple Photos library are renamed from their context menu
  in the sidebar, right in their row, and so are the subfolders of a folder on disk, whose photos
  keep their ratings, keywords and edits. Undoable.
- A folder of albums of the Apple Photos library can be deleted from its context menu in the
  sidebar, with the albums in it; the photos stay in the library, and Undo brings the folder
  back with its albums.
- Back, Forward and Go to Month sit at the left of the toolbar, before the window's title, as in
  the Finder, instead of after it in the middle of the toolbar.
- A star button in the toolbar, next to Favorite, rates the selected photos, or the photo open in
  the editor, from a menu of the five ratings; it is filled when they have one.
- The ratings of the menus show their filled stars alone (★★★ rather than ★★★☆☆), easier to
  tell apart at a glance.
- The Filter Folders field sits at the top of the Folders section, above All Files, as Filter
  Albums sits at the top of Albums.
- A folder of albums of the Apple Photos library opens on a click: its grid shows the photos of
  every album under it, those of its folders included, each photo once. They are looked at and
  edited there; rating, deleting or filing them is done in the library or in one of the albums.

## 2026-12-10

### Library
- A filter, a search or another sort shows its photos from the start of the list (from its end
  when the newest photos are at the bottom), instead of leaving the grid wherever it was scrolled.

### Fixes
- Going back from a photo to the grid is much quicker in a large library: the grid is there at
  once, where it was, and the photo shrinks back into its thumbnail instead of waiting over a
  black screen for the grid to show.
- The grid opens again on the photos it showed when the app was quit: it used to open several
  hundred photos away in a large Photos library.
- The app could stop responding, then quit, while looking at photos near the end of a large
  Photos library as the library was being updated; it no longer does.
- The Info panel keeps what it shows of a photo when the photo is opened and when it is closed,
  instead of emptying and filling again.
- Changing the order of the photos (newest at the top or at the bottom) right after a window
  opened could leave the app not responding until it quit; it no longer does.

## 2026-12-09

### Editor
- Neutral Gray in White Balance: click the pipette, then a spot of the photo that should be gray,
  and the temperature and the tint are set so that it is. Escape puts the pipette down.
- Selective Clarity: set texture and clarity apart for the shadows, the midtones and the
  highlights of a photo, in a card of its own under Effects. Crisper detail in the shadows and
  softer highlights, for instance, on top of the Texture and Clarity of the whole photo.

## 2026-12-04

### Fixes
- Zooming the window (a double click in its title bar, the green button, Window › Zoom) no longer
  stutters on a large library: the photos stay as they are while the window grows or shrinks, and
  fill it once it has its size.

## 2026-12-03

### Library
- See every photo of every folder together from All Files, at the top of the sidebar's Folders.
- Filter the sidebar's folders and subfolders by name.
- Drop images from the Finder or another app onto a folder of the sidebar, or onto the grid of the
  folder shown, to copy them in.
- Drop images from the Finder or another app onto Photos, Favorites or an album, in the sidebar or
  on their grid, to add them to the Apple Photos library.
- Copy photos of the Apple Photos library into a folder, or photos of a folder into Photos or an
  album, by dragging them onto the sidebar: they keep their rating, keywords, date and place, and,
  into a folder, their Qaama edit.
- Move a folder's photos into a new folder with Image › New Folder with Selection… (⌃⌘N), as in
  the Finder, or into another folder by dragging them onto it in the sidebar. Each photo keeps its
  edit and decisions, a RAW + JPEG pair moves together, and Undo puts everything back.
- Mark photos as favorites, or no longer, from Image › Favorite (period key), the context menu,
  the heart in the toolbar, or the heart that shows on a thumbnail under the pointer. Photos'
  own favorites in the Photos library; in folders, kept in the sidecar.
- Filter a folder's photos to its favorites.
- A favorite's heart now sits in the bottom left corner of its thumbnail, as in Photos.
- The context menu rates photos from a Rating submenu, with the five ratings as stars and
  Remove Rating, as in the Image menu.
- Filter photos by file type (RAW, JPEG, HEIF, PNG, TIFF, other), several at once, in folders and
  in the Photos library. It replaces the RAW filter; saved filters that used it keep working. A
  RAW + JPEG pair shown as one photo counts as both.
- Filter a folder's photos by camera, lens, aperture, shutter speed and ISO.
- While a filter, a search or a sort takes a moment to apply, the Filter panel shows a spinner and
  the window's subtitle says so.

### Editor
- Mark the open photo as a favorite from the toolbar, the Image menu or its context menu.

### Fixes
- The folders you added stay in the sidebar even when the catalog has to be rebuilt.
- Dropping photos on an album of the sidebar no longer freezes the app, and a quick drop is no
  longer lost.
- The row of an album or a keyword something is dragged over is highlighted as the selection is.
- The sidebar no longer shows two selections after the app reopens on a subfolder.

## 2026-12-02

### Library
- Browse every library by year and month from the sidebar.
- Move albums and folders by dragging them in the sidebar.
- Filter the sidebar's albums by name.
- Add to Album › Search… lists the albums in their folders, which open and close as in the sidebar; a click selects an album, Add confirms.
- Remove a photo from an album by secondary-clicking the album in the Info panel.
- Collapse the sidebar's sections from their headers.
- Add a folder from the sidebar's Folders section.
- The library toolbar is regrouped: Go to Month next to Back, Sort next to Filter.
- Copy a photo's location and paste it onto other photos.
- See a photo's author and copyright in the Info panel.
- Choose in Settings whether the newest photos show at the top or at the bottom of the grid, as in
  Photos; at the bottom, libraries open on the latest photos.
- Browse the photos of every library by keyword from Keywords in the sidebar, the keywords shown
  as a hierarchy; a keyword lists the photos given it or a keyword inside it.
- File a keyword inside another by dragging it in the sidebar, or back to the top level: the
  photos given it take its new parents as plain keywords, which Photos and other apps see too.
- Give keywords as tokens in the Info panel and the editor's Info tab: completions show where each
  keyword sits, each token has a menu to remove it, and giving a keyword gives its parents.
- Tick keywords in their hierarchy from the tag button next to the field, and add a new keyword
  inside the one selected.
- A keyword typed in Qaama can no longer hold “|”, kept for the hierarchy.

### Editor
- Photos fly between the grid and the editor when one is opened or closed.
- The editor's bottom bar is gone: its controls moved to the Info tab and the toolbar.
- Sliders move more smoothly in the adjustments inspector.

### Export
- Write an author and a copyright into exported and shared photos, with a switch to turn them off.
- Labels of export options that are turned off are grayed out.

### Import
- Keywords given at import bring their parents in the hierarchy.

### Fixes
- Selecting photos with a rectangle no longer misses photos after the grid scrolled.

## 2026-12-01

### Library
- Rating, flagging, tagging, redating or relocating hundreds of photos at once takes a fraction of
  a second instead of several seconds, in Photos libraries and folders alike.
- Rating or flagging an edited photo no longer renders its thumbnail again.
- The library window stays responsive in large libraries and while a folder is being scanned.

### Editor
- Sliders follow the pointer more closely; the color mixer and color masks react instantly.
- Retouches fill several times faster.
- Dehaze renders faster and uses far less memory.

### Fixes
- A rating, flag or edit saved while a folder is being scanned is no longer lost, nor are two
  changes made close together.
- A rating, flag or keyword set in the editor can still be undone after moving to another photo.
- Changes made with VoiceOver or the keyboard on a slider are saved and undoable.
- A step that failed or was refused (a deletion declined in Photos' alert) no longer leaves an
  inert Redo behind.
- Masks always match the photo after straightening, rotating or flipping it.
- Pasting adjustments or rotating from the grid skips a photo that can't be read instead of
  failing the whole batch.
- The export preview always shows the photo and the look that were asked for.
- Moving a noise reduction slider no longer fills memory.

## 2026-11-30

### App
- A new app icon.
- Qaama opens on the library it was left on, with the grid scrolled where it was and the sidebar
  as it was left.
- Each library keeps its place in the grid while the window is open.
- Go back and forward among the libraries the window showed, devices included.

### Library
- Drag photos from the grid to other apps and to the Finder.
- Share photos.

### Editor
- Edits apply as they are made, without Save or Close, and the last ones are saved on quit.
- Drag the open photo out of the editor.
- Pan a zoomed photo with two fingers, within its edges.
- Show clipped blacks and whites from the histogram, or from View › Show Clipping.
- No more timings shown on screen.

### Export
- Export unmodified originals.

## 2026-11-26

### Editor
- The editor responds faster on large photos: it works on a half-size copy while the screen
  doesn't need more pixels.

## 2026-11-25

### Editor
- Texture and clarity adjustments.

## 2026-11-22

### Editor
- Crop ratio presets.
- Rotate and flip commands.

### Library
- Photos deleted from the Photos library go to a Recently Deleted of Qaama's own, from which they
  can be restored or deleted for good.

## 2026-11-20

### Import
- Import the videos of a card or a camera along with its photos.
- Copy imports to a second folder as a backup.
- File imports by date in more ways.
- Add keywords to photos as they are imported.
- Save the import sheet's settings as presets.
- Open a card in Qaama when it is plugged in.
- Select All in a device's toolbar, and the filter of already imported photos shown as an eye.

### Library
- Select photos in the grid by dragging a rectangle.

### App
- Choose the app's appearance (light, dark or system) in Settings; maps follow it.

## 2026-11-19

### Import
- Import photos from a card or a camera.
- See the last imports by date, and hide the photos already imported.

### Library
- Filter photos from a panel of checkboxes, and save filters as presets.
- Rate and flag photos from their context menus.

### Editor
- Noise reduction on luminance and color, applied as the photo is decoded.

## 2026-11-18

### Library
- Assign, remove and revert the place where photos were taken, with a pin to turn location editing
  on and off.
- Move the grid's selection with the arrow keys, holding a key to keep moving.

### App
- Each step in Edit › Undo and Redo is named after what it changed.

## 2026-11-17

### Library
- Delete and duplicate photos.
- Remove a photo from an album, from the editor too.
- See a photo's albums in the Info panel.
- A secondary click selects the photo it lands on.

## 2026-11-16

### Editor
- Apply LUTs, previewed from the menu before one is chosen.

### App
- The inspector is the system's, with toggles that show their state.
- A neutral gray accent, and a ring around selected photos.

## 2026-11-13

### Library
- See the photos of a Photos library or a folder on a map, with satellite imagery.
- See the photos of every library on one map.
- The Info panel's map names the place.
- Search albums by name when adding photos to one.

### Fixes
- The grid no longer crashes when a listing spread over several months shrinks.

## 2026-11-12

### Editor
- A tighter adjustments inspector: sliders, group switches and color mixer.

### Library
- Show folder photos in the Finder.

## 2026-11-11

### Editor
- The vignette gets a switch and five settings.

## 2026-11-10

### Editor
- A retouch tool that paints objects out of a photo.

### Library
- Browse the grid by month.

### Export
- Selected photos are exported in the order of the grid.

## 2026-11-09

### Editor
- A zoom slider, and View menu commands for the canvas.

## 2026-11-08

### Library
- Zoom the grid in and out.
- Show thumbnails square or whole, from a toolbar button.

## 2026-11-07

### Library
- Manage Photos albums: create and delete them, drag photos to them, add and remove photos.

## 2026-11-06

### Library
- Show only RAW photos, or JPEG twins, in the Photos library; search it by name and keyword.
- An Info panel next to the grid, with a map of geotagged photos.
- Rate, flag and tag photos from the grid's Info panel and the Image menu.
- Adjust Date & Time to correct capture dates, carried into exports.

## 2026-11-05

### Editor
- Inspector tabs, and moving from one photo to the next in the editor.
- RAW photos show a draft first, and the next photos are read ahead.
- A Back button in the editor's toolbar.

## 2026-11-01

### Editor
- Brush painting follows the mouse.

## 2026-10-30

### Library
- Sort, filter and search the grid.
- Photos albums and their folders, and the subfolders of a folder, in the sidebar.
- RAW and JPEG twins in a folder shown as one photo; RAW badges on thumbnails.
- Folders update by themselves when their files change.
- Select several photos in the grid.
- Thumbnails of the Photos library load ahead of scrolling.

### Editor
- A histogram and an EXIF info panel.
- White balance, highlights, shadows, vibrance and black point.
- Compare with the original.
- Crop and straighten.
- Sharpness, noise reduction and vignette.
- Tone curves with a graphical editor.
- Black and white conversion and film grain.
- A color mixer: hue, saturation and luminance per color range.
- Dehaze.
- Adjustment presets.
- Copy and paste adjustments, from the editor and the grid (Image › Adjustments).
- Every change is undoable.
- Masked adjustment layers: subject, background, people, sky and scene masks found automatically,
  brush masks, and gradient masks edited on the canvas.

### Export
- Export one photo or the grid's selection (File › Export…), from a window with tabs, a large
  preview and a filmstrip.
- A solid color frame.
- Text and picture watermarks.
- Naming, overwrite and metadata options.
- Export presets.

## 2026-10-29

### First version
- Browse the Photos library, with its star ratings.
- Add folders as libraries, kept across launches.
- An editor that never touches the original: edits are saved beside the photo.
- Thumbnails show the edits.
- Rate, flag and tag photos, in the grid and the editor.
