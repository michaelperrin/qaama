---
name: open-app
description: Build the Qaama app of the current worktree and open it, quitting that worktree's running instance first. Use when the maintainer types /open-app, or asks to open, launch, relaunch or try the app of this workspace.
---

# Open the app of this worktree

Each worktree builds its own app under `build/DerivedData/Build/Products/Debug/Qaama.app`. Run:

```sh
zsh "$(git rev-parse --show-toplevel)/.claude/skills/open-app/open-app.sh"
```

When the app is opened for a check of your own, not because the maintainer asked to see it, add
`--background`: it opens behind the other apps and takes no focus (`open -g`). Say that you opened
it. Its windows still show; what only needs the views goes through the view benchmark, whose
windows never do (`Benchmarks/README.md`).

The script, in order:

1. quits the Qaama built from this worktree if it is running (asked to quit by its path, terminated
   after 10 s): building under a running instance makes its Photos writes fail (error 46104);
2. regenerates the project (`xcodegen generate --use-cache`) and builds the Debug configuration;
3. opens the app with `open -n` (`open -g -n` with `--background`), only if the build succeeded;
4. names the Qaama instances of other worktrees still running, which it leaves alone.

Then tell the maintainer, in one or two lines, that the app is open (or why not) and which other
instances run, if any. After a rebuild the system asks for access to Photos again: that is
expected.

If the build fails, show the errors: run the `xcodebuild` line of the script again without
`--quiet` if they don't show, fix what this session changed, and run the script again. Don't
open an older build instead.

Logs of the running app:

```sh
/usr/bin/log show --last 5m --info --predicate 'subsystem == "fr.michaelperrin.qaama"' --style compact
```
