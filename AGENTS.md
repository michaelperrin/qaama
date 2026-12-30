# Working on Qaama

Qaama is a native macOS photo editor with non-destructive editing and library management
(Apple Photos library and folders on disk), inspired by Photomator. These are the rules for
anyone, human or agent, contributing code. The roadmap lives in `docs/PLAN.md`.

## Ground rules

- **Legal: observe, never extract.** Photomator is studied as a black box only: running it,
  reading its plain-text resources, examining files it produces on our own photos, Apple's
  documentation. No decompilation, and never reuse its code, shaders, Core ML models, assets,
  UI strings or file formats. Third-party models or code need a permissive license (Apache 2.0,
  MIT, BSD) recorded next to where they are used.
- **Language.** App UI, code, comments, commit messages, README and this file are in English.
  Conversations with the maintainer and the planning documents (`docs/PLAN.md`,
  `docs/inventaire-photomator.md`) are in French.
- **Platform.** macOS 27 minimum, latest APIs welcome. Packages must stay portable to iPadOS:
  no AppKit in their public API, `#if canImport(AppKit)` where the implementation needs it.
- **Pace.** Plan, proof of concept, MVP, then more. Keep `docs/PLAN.md` checklists current
  (French) when a step is done or a lesson is learned.
- **Feature list.** Every user-visible feature goes into `docs/FEATURES.md` (English, by area and
  sub-area, dated) in the same change that ships it. It is the source for a future website.
- **Changelog.** `CHANGELOG.md` (English) tells what changed for the user, by day for now (by
  version once there are releases), newest first, under areas (Library, Editor, Export, Import,
  App, Fixes). It is functional, not technical: one entry may gather several commits or one
  commit give several entries, and what doesn't change the app (refactoring, tests, plans, the
  website) stays out, while a speed-up or a fix is told as what the user notices. Update it in
  the same change that ships what it tells.
- **Commits.** Only when the maintainer asks. English, imperative subject, body with bullet
  points, attribution trailers as configured.

## Architecture

```
Qaama/            SwiftUI app: views, glue between packages, AppKit where unavoidable
Packages/
  EditModel/      EditRecipe: the versioned JSON edit description, pure Swift
  EditorKit/      EditorModel: editing workflow (open, preview, undo, save, export), testable without views
  ImageIOKit/     ImageIO and Quick Look: headers (EXIF), thumbnails, full-size decoding
  RenderEngine/   Core Image on Metal: decoding (CIRAWFilter for RAW) and its noise reduction,
                  pipeline, canvas, export,
                  the retouch fill and the reading of LUT files (targets HealingFill and CubeLUT,
                  always optimized), and the LUT library
  LibraryKit/     Sources of photos (Photos library, folders), SQLite catalog (GRDB), sidecars, caches
Experiments/      Throwaway feasibility prototypes, never linked into the app
Benchmarks/       Performance benchmark on generated data (packages, and the app's views off screen)
site/             The website: a standalone Astro project (its own package.json), static, in English
```

- Dependency direction: app → everything; EditorKit → LibraryKit + RenderEngine + EditModel;
  RenderEngine → EditModel and ImageIOKit; LibraryKit → ImageIOKit and GRDB. LibraryKit never depends on RenderEngine: when it needs rendering (preview
  rebuilds), the app injects a closure (`PreviewRenderer`).
- The catalog (`docs/catalogue.md`) is an index of the folders and sidecars, rebuildable at any
  time; the sidecar next to the image is the portable truth and wins on conflict. Scans run in
  two phases: `FolderLister` + `FolderIndexer` (fast, system attributes, identity), then
  `MetadataIndexer` (headers in batches, in the background).
- `LibrarySource` is the protocol every photo source implements; views only see
  `any LibrarySource` and `LibraryAsset`. Keep PhotoKit and file-system types inside LibraryKit.
- The map of every library (`CombinedLibrarySource`, "Map" in the sidebar) holds no photo and
  lists none until a group is opened from the map: it then weaves by date the members' listings
  of that group, and sends everything asked about a photo to the member holding it. Its members
  are its own instances of the sources (it sets their query, so it can't share the ones the
  sidebar shows); identifiers are the members' own. Anything a source must tell for that goes
  into `LibrarySource` (`listingDates()`), never into a cast to a concrete source. One grid of
  every photo of every library was tried and dropped: see `docs/PLAN.md` before bringing it back.
- Dates in the sidebar (`LibraryCatalog.byDate`) is the same mechanism with a period instead of a
  group: `LibraryQuery.capturePeriod` is a scope, never a filter (the Filter panel rewrites
  `filters`), which `CombinedLibrarySource` turns into its members' dates, crossed with the
  panel's. The years and months come from the catalog and the Photos index (`CaptureYearList`),
  never from PhotoKit.
- A card or a camera plugged in (`CameraLibrarySource`, "Devices" in the sidebar) is a
  `LibrarySource` without any capability, so the grid browses it as it does a library; nothing is
  stored about its photos. What talks to the device is behind `CameraConnection` and
  `CameraBrowser` (ImageCaptureCore is one implementation, `ImageCaptureBrowser`), so everything
  above is tested with a fake one. A device answers one request at a time and reads the whole file
  for a thumbnail: every request goes through `CameraRequestQueue`, and the grid shows
  `quickThumbnail` (the one embedded in the file's header) first.
- Going from one library to another by a link (an album of the Info panel, Show in All Photos) goes
  through `LibraryVisits.show`, with a `LibraryPlace` for each side: how the library led to is shown,
  and how this one is left (filters, selection, place in the grid) for Back. Both may be the same
  library, whose view then puts itself back (`LibraryContentView.putBack`). A place given to the grid
  waits for the query to be applied, so `LibrarySource.isApplyingQuery` must stay true until `assets`
  are those of the query.
- The app can do without the Photos library (`LibraryCatalog.usesPhotos`, from `PhotosUse` in the
  preferences; undecided on the first launch, which `WelcomeView` asks about). Nothing may then ask
  for access to it, list it or name it: a new Photos source made by the catalog goes into
  `photosSources`, for `unload()`, a new entry of the sidebar into `isOfPhotos(_:)`, and what falls back on
  Photos asks `home()` instead.
- Filters: `LibraryQuery.filters` (`LibraryFilters`) says what applies and is all a source reads;
  what the Filter panel shows (checkboxes, values kept while unchecked, its switch) is
  `LibraryFilterSettings`, kept per library by `LibraryFilterPanels`, which writes the query (and
  writes it again when the day changes, for dates like "the last 30 days": `LibraryFilters` only
  holds absolute dates). A new
  filter goes into both, with its `QueryCapability`, the catalog's SQL and the PhotoKit predicate
  (or the Photos index when PhotoKit can't query it, as for places and edits).
- A filter preset (`FilterPreset`, kept by `FilterPresetStore` in a JSON file of Application
  Support: user data, unlike the catalog) is panel settings plus the library they were saved in.
  It shows through a source of its own (`LibraryCatalog.library(for:)`), as the map does, so its
  filters never touch the source the library's own sidebar entry shows.
- Edits are recipes, never pixels: sidecar `<file>.qaama` next to folder images,
  `PHAdjustmentData` plus a rendered JPEG for Photos. Reset means removing the recipe.
- A LUT is named in the recipe, never copied into it: the `.cube` files live in the app's
  library (`LUTLibrary`, Application Support), which every render reads by name. A recipe whose
  table is gone renders without it.
- A command on the selection writes through `LibrarySource.write(_:)` (`AssetChange`: rating, flag,
  keywords, capture date, location), never through the per-photo setters in a loop: Photos takes one
  transaction for many photos and a folder one catalog write, where one per photo took seconds for
  a few hundred (see `docs/PLAN.md`). A source with nothing to gain keeps the default, which loops.
- Deleting and duplicating belong to the source (`LibrarySource.delete`, `duplicate`): a folder
  moves the image and its sidecar to the Trash (through `FileTrash`, a folder in tests) and
  copies them under the Finder's name for a copy, the sidecar under a new identifier; Photos
  copies the original's resources into a new photo.
  A RAW + JPEG pair shown as one photo is deleted or copied as one.
- Convert to JPEG and, for RAW + JPEG pairs, Keep Only JPEG (`JPEGConversionModel`, `LibrarySource.convertToJPEG`) renders every photo first,
  then has the source replace them in one undoable step. A folder exchanges files with the Trash,
  all of a photo's or none (`FileExchange`); Photos gets a new photo, and its undo swaps the RAW and
  the JPEG in `PhotosTrash`. That JPEG has the RAW's name and date, hence passes for its twin in the
  Photos index: a pair one half of which was deleted is no pair (`PhotosIndexSnapshot.parted(by:)`).
  Which of the commands a menu offers is `RAWFileChoice`: Photos tells a pair held as one photo only
  once asked for its files, so the menu says Convert to JPEG until the thumbnail has.
- A photo of the Photos library deleted in Qaama stays in the Photos library: PhotoKit can neither
  list Photos' Recently Deleted nor take a photo back out of it. Its identifier goes into
  `PhotosTrash` (a JSON file of Application Support: user data), every `PhotosLibrarySource`
  leaves it out of its listing, and the one made with `listsTrash` (`LibraryCatalog.recentlyDeleted`,
  "Recently Deleted" in the sidebar) lists those photos alone, to restore them or to delete them
  from the Photos library, which the system asks about. Any new Photos source takes the catalog's
  trash, or it shows the deleted photos.
- Noise reduction belongs to the decoding, not to the pipeline: `AdjustmentSet.denoise` is read on
  the global layer only (`EditRecipe.sourceDenoise`) and `SourceImage.image(denoise:)` gives the
  image the pipeline takes, a RAW decoded again by its engine (`RAWDecoder`, which keeps the
  photo's `CIRAWFilter`), other images filtered (`DenoiseFilter`). Render through
  `EditRenderer.render(source:recipe:)`, which does it; `SourceImage.image` alone is the original.
  Never mark an image made per slider position as a cached intermediate (see `docs/PLAN.md`).
- A picker that reads a color of the photo for an adjustment (the neutral gray of the white
  balance) reads it from what that adjustment receives, never from the screen, which shows the
  color after everything else: `RenderPipeline.whiteBalanceUpstream` for the white balance, which
  comes first in a layer. The setting is found by asking the filter itself
  (`WhiteBalance.neutralizing`), not by a formula of ours for what Core Image does.
- The editor works on a reduced copy of the photo (`SourceImage.proxy`, half its size) for as long
  as the screen asks for no more pixels than it holds and the recipe has neither retouches nor
  noise reduction of its own (`EditorModel.proxyServes`), and tells the pipeline its `scale`. The
  pipeline must give what the photo would, reduced: size a filter as a share of the image, or
  multiply what is in pixels of the photo by `scale` (see `RenderPipelineScaleTests`). The canvas
  fits whatever image it is given and knows its `imageScale`; exports always take the photo.
  While the zoom moves below actual size the canvas keeps the proxy, and the photo's own pixels
  come once it stops.
- An image reduced inside a filter is held at its borders first (`clampedToExtent()`, then the
  scale, then the crop): Core Image merges that scale with the one that fits the photo in the
  view, and the merged one reads beyond the image (a light band along the borders with texture,
  at some sizes of the view only). Check such a filter as the canvas draws it, on a grainy image.
- A video (`LibraryAsset.isVideo`) is listed among the photos and
  looked at, never edited: there is no recipe for it. The editor's session steps onto it like a
  photo, with a model that never opens (`EditorModel.isVideo`), and `VideoViewer` plays it over
  the canvas, which stays in place, from `LibrarySource.playerItem(for:)`. Whatever writes a
  recipe or renders (batch edits, the export, an outgoing file) leaves the videos of a selection
  out; what the library stores about a photo (favorite, rating, keywords, date, place) is a
  video's too. Its player never takes the keyboard: the arrow keys stay the editor's. A folder
  lists the movies AVFoundation plays (`ListedFile.isVideo`), reads them with
  `VideoMetadataReader` where a photo's header is read with `ImageMetadataReader`, and never pairs
  one with an image of the same name.
- Retouches are strokes in the recipe, in the original's coordinates. What fills them is computed
  by `RetouchRenderer` once per stroke, off the main actor, and only composited by the pipeline;
  each fill depends on the retouches before it, and on the noise reduction of the original it
  was computed on.
- Thumbnails of edited folder photos come from `PreviewCache` (2048 px JPEG of the real
  render, keyed by asset id, the original's date and a digest of the recipe, so a rating leaves
  it be), never from re-applying the recipe on a small image.

## Swift and concurrency

- Swift 6, strict concurrency, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` in the app and
  `.defaultIsolation(MainActor.self)` in packages (except EditModel, which is pure data).
- Value types, protocols and helpers that must be usable off the main actor are marked
  `nonisolated`. Blocking work (file enumeration, ImageIO header reads, full renders) runs in
  `Task.detached` or a `nonisolated` static function, never on the main actor.
- Framework callbacks that run on their own queue (PhotoKit `performChanges`, image request
  handlers, Quick Look, Metal completion handlers) must be `@Sendable` closures. Hop back with
  `Task { @MainActor in … }`.
- `UncheckedSendable` and `nonisolated(unsafe)` are for documented single hand-overs of
  non-Sendable framework objects only; say why in a comment.
- `@Observable` classes for state shown by SwiftUI. Property observers (`didSet`) are fine.
  Views stay thin: behavior goes into an observable model in a package (see `EditorModel`).
- The app's accent is a neutral gray (`AccentColor` in `Qaama/Resources/Assets.xcassets`): next to
  photos the interface stays quiet. Color what must stand out with `Color.accentColor` or `.tint`,
  never with a fixed blue, and keep color for what informs (a gradient on a slider's track). A
  selected photo is marked with `SelectionRing`, not with the accent, which a photo swallows.
  A switch is the exception: gray on gray, on read like off, so the editor inspector's switches
  are the app's own (`.toggleStyle(.sunriseSwitch)`, `SunriseSwitchStyle`), filled when on with
  the gradient of the icon and the website (`SunriseGradient`), and the title of a card that is
  off is dimmed (`SectionSwitch`). In a list, where a line takes a checkbox (the masks), it is
  the app's own too, with the same fill (`.toggleStyle(.sunriseCheckbox)`). They are the two
  controls drawn by us instead of the system: what each must keep doing by itself is listed on
  its type.
- The grid stays in place under the editor (`LibraryContentView`): the editor's canvas is an
  overlay on it, and the window has one inspector and one toolbar, whose content is the grid's or
  the editor's (`EditorPane`, `EditorInspectorPane`, `EditorToolbar`). A grid made anew at each
  return held the main thread 1.3 to 1.8 s with 74,000 photos of the Photos library (see
  `docs/PLAN.md`). What belongs to the grid alone goes where it leaves with the grid's turn: its
  toolbar items in the `else` of the toolbar, its search field on a view of its own, and what the
  grid itself must not do while covered behind `AssetGridView.isCovered` (keys, focus, menu bar
  commands, updates for menus) and `SettledWidth.isHeld` (its size). It is transparent while
  covered (`HiddenUnderEditor`), as the toolbar would show it blurred, until the photo flies back. Never give the content a
  modifier that changes with the editor, nor the grid a parameter that turns one of its modifiers
  on or off (an optional action feeding an `if let` in a `ViewModifier`): the grid would be made
  anew, and SwiftUI builds a new grid whole looking for the row it was scrolled to.
- A SwiftUI animation advances on the main thread: it stands still while a long turn runs, such as
  putting the editor over the grid or taking it away (100 to 400 ms). What must move through such a change (the photo
  flying between grid and editor) is drawn by Core Animation in an overlay window and committed
  before the change (`PhotoFlightOverlay`).
- Prefer SwiftUI; AppKit only in the app target and only when SwiftUI has no equivalent.
  A Metal layer shows nothing inside a SwiftUI `.sheet` on macOS 27: keep canvases in windows
  or columns.
- In the editor inspector (a `Form`), never place a control whose natural width exceeds the
  column (segmented pickers with long labels, wide buttons): the List renegotiates its insets on
  every frame while a slider is dragged and the whole column wobbles. Keep segmented labels
  short and `.controlSize(.small)`; prefer menus for long choices.
- A grouped `Form` dims a disabled control but not its label. Rows turned off by a switch get
  `.dimmedWhenDisabled()` inside their `.disabled(…)`: the tertiary label color, which the HIG
  keeps for unavailable items.
- SwiftUI skips a view's `body` by itself when its inputs are plain values; it can't when they
  include closures or existentials (`any LibrarySource`). A view that is repeated (grid cells,
  list rows) or that holds a context menu with a submenu (SwiftUI replaces an open menu's items
  on every update of the view holding it, which closes the submenu) gets `Equatable` with
  `.equatable()`, its closures moved to one stable object (see `AssetGridCell` and
  `AssetGridActions`). Everything the view shows must then be one of its inputs or an observed
  value, or the display goes stale. Elsewhere, measure before adding it.
- In the editor inspector, what moves during a gesture (a slider's value, the histogram) is read
  by a leaf that takes no part in layout (an overlay, an offset), observed through
  `EditorModel.inspector` (`InspectorState`), never passed as a value to a card: once a card of the
  `Form` is evaluated again, SwiftUI lays out the whole `Form`, up to three times per tick.
- While a key is held, SwiftUI calls the `onKeyPress` handler of the first press again for every
  repeat, and a `@Binding` it reads keeps the value of that first press (`@State` reads are
  current). Have the handler call through an object the view repoints at each update, as the
  grid does with `AssetGridActions.move`.
- Inside the grid's `ForEach`, read nothing observed from the source but `assets[index]`: a cell
  that depends on other state of the source (its items, a per-photo lookup) is refreshed alone
  when it changes, with a row that may no longer exist, and crashes when the listing shrinks.
  Ask the source once per grid update instead (as `hasFileURLs` does). And check the row still
  exists before reading it: even a cell that only reads `assets` can be asked again before the
  months above it are, when a listing spread over several months shrinks.
- A cell of the grid is identified by its row and its section (`GridRowID`), never by its row
  alone: when a section is inserted above (a newer month), its rows are rows another section held,
  and the lazy grid then keeps the old cells on screen without ever installing the new ones (seen
  with a probe: the rows are built, neither `==` nor `body` of their cells is called). Scroll to a
  row through `DateTimeline.rowID(_:)`.
- The sidebar's `List` crashes (an assertion in `ViewListTree.visitItem`) when one update closes
  about ten of its disclosure rows or more. Rows that only show for a while, such as the albums
  found by the sidebar's filter, take identifiers of their own (`SidebarItem.filteredID`): they
  are then removed and inserted, never closed.
- Whatever photos can be dragged over must announce their type (`UTType.qaamaPhotos`) among those it
  takes, even to refuse them (`SidebarItemDrop`, `PhotoDrop`): over a target without any type of the
  drag, SwiftUI reads the URL of the dragged file, a promise written on the main actor, which is
  waiting for it, and the app hangs. So no `dropDestination(for:)` on a row of the sidebar, and
  `hasItemsConforming` is never asked for another type than the photos' first.
- Every row of a `ForEach` in a lazy container is exactly one view. A row made of an `if` without
  `else` is zero or one view: the container can't tell where a row is without building every row
  above it, and does so at each update (measured with 74,000 photos: 3.6 s to toggle the sidebar,
  against 0.2 s). Put the condition inside a container (`ZStack`), as the grid does.
- The lazy grid can make every cell of a library in one layout, which holds the main thread until
  the app is killed: seen when `ScrollPosition` holds a row its section no longer has, and once
  back from the editor for a reason not found yet (see `docs/PLAN.md`). `GridBuildMeter` counts
  the cells each turn makes and tells the log while a grid walks; the view benchmark's
  `editor-return` holds a return from the editor to a budget in cells, and `arrival` a grid near
  the end whose library lists again. Read them after changing how the grid is positioned.
- Never replace the sections under a grid in place by one huge section: a source that reads its
  months again for the listing in place keeps the ones it has until the new ones are whole
  (`rebuildTimeline(showingFirstRows: false)`), and the grid does the same with what it is given
  (`GridViewport.months`). The months of the first rows with the rest pending are for a listing
  that is new. A grid opened before its months are read goes back to its place once they are
  (`alignWithMonths`): the months' names come in above, and the same offset shows other photos.
- Between the window and a scroll view that runs under the toolbar, only frames (`frame(width:)`,
  `frame(maxWidth:)`): inside a `Layout` of our own, a `GeometryReader`, an `overlay`, or a frame
  with both a minimum and a maximum, the scroll view loses the toolbar's soft edge and photos show
  sharp under the window's title (seen with a probe; see `SettledWidth`).
- A window that animates its own frame (zoomed from its title bar or its green button, tiled) is
  announced by AppKit as a resize by hand is (`willStartLiveResizeNotification`), and runs inside
  one turn of the run loop, a step per frame of the display. Nothing costly may follow those steps:
  the lazy grid that did made thousands of cells per zoom (2 to 3 s for a dozen frames). The grid is
  held whole meanwhile and laid out once at the end (`GridWidthSettler`, which tells the two apart
  by the mouse button); measure such a change with the view benchmark's `window-zoom`.

## Code quality

- **Everything is undoable.** Any operation that changes a photo or its metadata (adjustments,
  pasted adjustments from the grid, rating, flag, keywords, crop, batch actions) registers with
  the window's `UndoManager` under an action name, so the Edit menu can undo and redo it. For
  asynchronous work, capture the previous state before writing, register on a target that lives
  as long as the window (the library source), and have the undo register its own inverse. Changes
  whose inverse is only known once made (a new album's identifier, where the Trash put a file) go
  through `UndoableSteps`. Two exceptions: a photo deleted from the app's Recently Deleted leaves
  the Photos library, and can't be taken back out of Photos' own (PhotoKit), and a photo deleted
  from a card or a camera is gone (no Trash there); neither registers an undo, and the second
  always asks first.
- Small, single-purpose types with a doc comment that says what they are for and any
  non-obvious constraint. Comments explain why, not what.
- No duplication across sources: shared behavior goes into the protocol, a helper enum or an
  extension.
- Errors are typed (`LibrarySourceError`, `LoadError`…) with `LocalizedError` descriptions
  the UI can show as is.
- Logging through OSLog, subsystem `fr.michaelperrin.qaama`, one category per type.
  Use `.notice` for events worth keeping (access, listing times, saves, rebuilds), `.error`
  for failures, `.debug` for per-frame noise. Mark non-sensitive interpolations
  `privacy: .public` or they show as `<private>`.
- Measure before optimizing: log durations with `ContinuousClock` and report them in the plan.
  `Benchmarks/` measures the packages and the app's views against budgets and a baseline: run it
  before and after a change to something it covers, and add a scenario for what it doesn't.
- Anything that runs per slider move must stay well under a frame (16 ms): no per-pixel or
  per-entry allocations, dictionaries or generic helpers in hot loops (precompute into arrays,
  as `HSL.Evaluator` does), cache derived data keyed by the setting that produced it (as
  `ColorCube.data(for:)` does), and remember the app is tested in Debug builds, which are
  several times slower than Release. Measure with a temporary test before and after.
- Pure Swift loops over pixels are hundreds of times slower without optimization (measured:
  38 s against 59 ms for one retouch fill). Code of that kind goes into a small target of its
  own compiled with `-O` in Debug too, as `HealingFill` and `CubeLUT` are in the RenderEngine
  package.

## Tests

- Swift Testing (`@Test`, `#expect`, `#require`) in each package's `Tests/` folder. Add tests
  for any pure logic: models, scanners, caches, pipelines, renderers.
- Tests are hermetic: generate images with CoreGraphics into a temporary folder, remove it in
  `defer`; never read the maintainer's photos or Photos library.
- What can't be unit-tested (PhotoKit, windows, Metal views) gets OSLog instrumentation and is
  verified by running the app. Off-screen rendering into an `MTLTexture` is testable: use it.
- A window opened by a test, a probe or the benchmark never shows nor takes the focus: the
  maintainer works meanwhile. An origin off screen and `orderBack` are not enough, the system
  brings the window back onto the screen, opaque (see `BenchWindow`, to make it as it does, and
  check where the window is once ordered in). Open the app yourself only when nothing else
  answers, with `open-app.sh --background`, and say so.
- Run `swift test` in every touched package and build the app before reporting a change done.

## Build and tools

```sh
xcodegen generate                      # after editing project.yml; Qaama.xcodeproj is not versioned
xcodebuild -project Qaama.xcodeproj -scheme Qaama -configuration Debug \
  -derivedDataPath build/DerivedData build | xcbeautify --quiet
(cd Packages/LibraryKit && swift test)  # same for EditModel and RenderEngine
swiftformat Packages Qaama              # config in .swiftformat; keeps explicit self for OSLog
open -n build/DerivedData/Build/Products/Debug/Qaama.app
/usr/bin/log show --last 5m --info --predicate 'subsystem == "fr.michaelperrin.qaama"' --style compact
```

- Use `/usr/bin/log`: in zsh, `log` is shadowed by a builtin and prints nothing.
- `/open-app` (`.claude/skills/open-app`) quits the app of the current worktree if it runs, builds
  it and opens it; instances of other worktrees are left alone.
- The website builds on its own: `cd site && npm install && npm run dev` (or `npm run build`).
  Its copy and the comparison table are in `site/src/data/content.ts`, fed from
  `docs/FEATURES.md`; its logo is drawn from the layers of `AppIcon.icon`, never a copy.
- Ad hoc signing with a free developer account; the app is sandboxed with the Photos and
  user-selected-files entitlements. Folder access persists through security-scoped bookmarks.
- Large downloads (Core ML models) stay out of the repository; document where to get them.
