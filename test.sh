#!/bin/bash
# Checks process handling, the list and the command line against temporary folders.
# `./test.sh window` also clicks through the real window, out of sight. `./test.sh panel` opens the menu bar panel for a second.
set -euo pipefail
cd "$(dirname "$0")"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
target="$(uname -m)-apple-macosx15.0"
swiftc -swift-version 5 -target "$target" Sources/Core.swift Sources/Versions.swift Tests/main.swift -o "$work/tests" &
first=$!
swiftc -Onone -swift-version 5 -target "$target" Sources/*.swift -o "$work/satsuma"
wait $first
SATSUMA_HOME="$work/home" "$work/tests" & first=$!
mkdir "$work/cli"; bash Tests/cli.sh "$work/satsuma" "$work/cli"
wait $first

if [ "${1:-}" = window ]; then
  mkdir "$work/stand-ins"
  files=(); for f in Sources/*.swift; do [ "$f" = Sources/main.swift ] || files+=("$f"); done
  swiftc -Onone -swift-version 5 -target "$target" "${files[@]}" Tests/window/main.swift -o "$work/window"
  SATSUMA_HOME="$work/window-home" "$work/window" "$work/stand-ins"
fi

# The menu bar panel can't be opened out of sight, so it has its own run, which waits for a quiet moment.
if [ "${1:-}" = panel ]; then
  files=(); for f in Sources/*.swift; do [ "$f" = Sources/main.swift ] || files+=("$f"); done
  swiftc -Onone -swift-version 5 -target "$target" "${files[@]}" Tests/menu/main.swift -o "$work/menu"
  SATSUMA_HOME="$work/menu-home" "$work/menu"
fi
