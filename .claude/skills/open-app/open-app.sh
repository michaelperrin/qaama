#!/bin/zsh
# Builds the app of the current worktree and opens it, after quitting the instance of that same
# worktree if one runs: building under a running instance makes its Photos writes fail (46104).
# Instances built from other worktrees are left alone, and named at the end.
set -uo pipefail

root=$(git rev-parse --show-toplevel) || { echo "Not inside the Qaama repository." >&2; exit 1; }
app="$root/build/DerivedData/Build/Products/Debug/Qaama.app"
executable="$app/Contents/MacOS/Qaama"
cd "$root"

running() {
    pgrep -f "^${executable}( |\$)"
}

if running >/dev/null; then
    echo "Quitting the Qaama of this worktree…"
    # Addressed by path, so an instance of another worktree isn't the one asked.
    osascript -e "tell application \"$app\" to quit" >/dev/null 2>&1
    for _ in {1..50}; do
        running >/dev/null || break
        sleep 0.2
    done
    if pids=$(running); then
        echo "It didn't quit within 10 s; terminating it."
        kill -TERM ${(f)pids}
        sleep 1
    fi
fi

echo "Building…"
xcodegen generate --use-cache >/dev/null || { echo "xcodegen failed." >&2; exit 1; }
xcodebuild -project Qaama.xcodeproj -scheme Qaama -configuration Debug -derivedDataPath build/DerivedData build \
    | xcbeautify --quiet
if [[ ${pipestatus[1]} -ne 0 ]]; then
    echo "The build failed: the app was not opened." >&2
    exit 1
fi

open -n "$app"
echo "Opened $app"

others=$(pgrep -fl "/Qaama.app/Contents/MacOS/Qaama" | grep -v -F "$executable")
if [[ -n $others ]]; then
    echo "Other Qaama instances are running (other worktrees):"
    echo "$others"
fi
