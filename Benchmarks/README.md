# Benchmarks

Measures what Qaama costs, on generated data only (no photo of yours, no Photos library), so that
optimizations are decided on numbers and regressions show. Never linked into the app.

- `BenchKit`: timing, memory footprint, budgets, the report and its comparison with a baseline.
- `Core` (`qaama-bench`): the packages. Renders per slider position as the canvas draws them
  (24 MP and proxy, memory growth included), the editor's main-actor work, retouch fills, folder
  scans and catalog writes at 1,000 and 5,000 photos, the date timeline of 74,000, export.
- `Views` (`qaama-view-bench`): the app's real SwiftUI views, compiled through a symbolic link to
  `Qaama/`, in windows kept off screen that never take the focus (`BenchWindow`; the few
  scenarios that need the system's animations put theirs on the screen, at 1% opacity and letting
  clicks through). The editor inspector per slider
  tick, the library window with 74,000 photos (first display, sidebar, selection, ⌘A, updates,
  the order turned to the newest last and back while the Photos library would relist it, the window
  zoomed to the screen and back, the editor closed near the end of a library listed oldest first,
  with months of very different sizes: the turn that brings the grid back, and how many cells it
  makes for it; a photo left while its original is still awaited, which must leave nothing over the
  grid; Show in All Photos and the way back, in the whole window on a generated folder; the window
  opened on a place kept while the months are still being read, and the
  library listed again under a grid near its end: the grid must stay on its photos,
  and find a photo among all the others once the filters are lifted).

```sh
cd Benchmarks/Core && swift run -c release qaama-bench --root ../..
cd Benchmarks/Views && swift run qaama-view-bench --root ../.. --filter editor
```

Options: `--filter <text>` (scenarios whose name contains it), `--save-baseline` (this run becomes
the reference; a filtered run only replaces what it measured). Each result is printed against its
budget (16 ms for anything run per slider move) and the baseline in `baselines/`; the exit status
is 1 when something is over budget or more than 20% (and 1 ms) slower. Runs are written to
`results/`, not versioned.

Run both configurations: the app is developed in Debug, several times slower for our own loops,
while SwiftUI and Core Image cost the same in both. Compare runs on the same machine, with nothing
heavy running alongside (renders of a few milliseconds move by tens of percent under load).
