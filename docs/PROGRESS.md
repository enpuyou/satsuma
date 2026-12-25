# Progress log: toolshed
<!-- plog:v1 -->

## Overview
Satsuma (called Toolshed until version 0.7) is a native Mac app that lists local tools, shows which are running and on which version, and starts and stops them from a window, the menu bar or the command line. Version 0.7 is installed and in use.

## Entries
<!-- Newest at the bottom. Format is read by the HTML view; see ~/.claude/rules/progress-log.md -->

### 2026-12-24 · Toolshed 0.6.2: continuous resizing and weekly cleanup
- **Asked:** Make the drag between the one and two column layouts continuous, and clean up copies of main and releases that go unused for a week.
- **Decision:** Toolshed removes only the folders it made itself, a week after they last ran, and keeps any that hold a change, a new file, saved output or a commit of their own.
  - Why: Those folders can be made again in seconds, while anything unsaved in them can't.
  - Rejected: Removing a copy as soon as its version is hidden, because hiding only tidies the list.
- **Problem:** Dragging again while the window was still moving left it stuck between the layouts, in 21 of 25 tries.
- **Fix:** The movement now ends by the clock instead of waiting for macOS to report it, and a new drag cancels it; 0 of 25 tries failed afterwards.
- **Result:** 87 core and 105 window checks pass, and 0.6.2 is installed.

### 2026-12-24 · Toolshed 0.6.3: a group for cleaned up versions
- **Asked:** Show the versions that the weekly cleanup removed in a tucked-away group like Hidden, from which they can be removed for good.
- **Decision:** They get their own line at the foot of the list, and when shown they sit under their app with Start and Remove.
  - Why: It works the way Hidden already does, and a name such as v1.10.0 means little away from its app.
  - Rejected: A separate section at the end of the list, because each version would need its app's name repeated.
- **Result:** 87 core and 114 window checks pass; 0.6.3 is installed.

### 2026-12-24 · Ready for GitHub, and a crash fixed in 0.6.4
- **Asked:** Clean up the project before it goes on GitHub.
- **Decision:** Design drafts stay on this Mac but out of Git, and the old copy of the source is deleted.
  - Why: They are 11 MB, the app doesn't use them, and their screenshots show other projects.
- **Problem:** Starting a version within seconds of its cleanup crashed Toolshed.
- **Fix:** A cleaned up version no longer uses the folder remembered from the last scan, and a test covers it.
- **Result:** 87 core and 114 window checks pass from a fresh clone; the installed version is 0.6.4.

### 2026-12-24 · Renamed to Satsuma, version 0.7
- **Asked:** A more fun name for the tool before it goes on GitHub, maybe a fruit.
- **Decision:** Satsuma, used for the app, the command, the Claude Code skill and the data folder.
  - Why: It is one small fruit made of many segments, as the app is one place holding many small tools, and no similar tool on GitHub uses the name.
  - Rejected: Keeping Toolshed, which other Claude Code projects already use; Pomegranate, Lychee and Pomelo, which belong to well-known projects.
- **Result:** All 201 checks pass, and the list, settings and running apps carried over unchanged.

## Known issues
- [ ] The first click of the window tests was ignored in one run from a fresh clone; the cause isn't proven, and the test now waits for the first scan.
- [ ] Dragging the window edge by hand hasn't been checked, only simulated.
- [ ] One core test run failed to start its test server and the cause wasn't found; the next five runs passed.
<!-- - [ ] open item   - [x] closed item -->

## Restart
```
./build.sh          # builds Satsuma.app
./install.sh        # installs it; quit Satsuma first, the apps it started keep running
./test.sh           # core and command line checks
./test.sh window    # also the window, out of sight
```
