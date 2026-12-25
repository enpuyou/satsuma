# Satsuma

Satsuma is a small Mac app that keeps all of your local apps in one place. It lists them in a window and in the menu
bar, and lets you start, stop and open each one with a click, read its output, and find servers you forgot about. Claude
Code can add and change apps in the list for you, and starting or stopping them never uses AI.

## Install

You need macOS 15 or later and the Xcode command line tools.

```bash
./build.sh && ./install.sh
```

This puts the app in `~/Applications`, the `satsuma` command in `~/.local/bin`, and a Claude Code skill in
`~/.claude/skills/satsuma`. `./test.sh` checks the process handling, the list and the command line in temporary
folders. `./test.sh window` also clicks through the real window.

## Using it

Each app has a tile with its own icon, or a colour if it has none. The tile is faded while the app is closed. Click an app
to start it, and click it again to open it in your browser. Point at it to see what else you can do, or right-click it for
everything. Running apps come first, then the ones you used most recently.

Drag the window wider, or click its green button, to see two columns: your apps on the left, and on the right a page about
the one you select. There a click only selects, and a double click starts or opens. The page lists the app's versions, with
running ones above the line and the rest below it, and each shows its last commit message and how old that is. Click a
version to see more about it, or choose Output to read what the app printed. Dragging the window narrow again brings back
the plain list.

Satsuma finds the icon in the project's folder. To use another picture or a colour, choose Edit.

If the menu bar icon doesn't appear, the bar is probably full and the icon is behind the notch. Remove another icon to make
room for it.

| Action | Shortcut |
|---|---|
| Find an app | Start typing, or ⌘F |
| Start or open the chosen app | Return |
| Stop, restart | ⌘. and ⌘R |
| Info and output | ⌘I |
| Add, edit | ⌘N and ⌘E |
| Hide, remove | ⇧⌘H and ⌘⌫ |
| Stop all | ⇧⌘. |

## Knowing which version is running

For projects that use Git, Satsuma shows the branch next to an app's name whenever it isn't the usual one. If you have
several copies of a project running from different folders, such as Git worktrees, they are listed under the app by branch,
each with its own port. Info also shows the commit, any changes you haven't committed, and when that copy was started.

A version you stop stays in the list, so you can start it again; choose Hide to take it off. To run a version that isn't
listed, right-click the app, or open its Info, and choose it under Versions. In the wide window, double-click it on the
app's page. Each version runs the app's own command in its own folder, on a port that nothing else is using.

The menu lists the main branch, your releases (the project's Git tags), and every branch that has a folder of its own.
The first time you choose the main branch or a release, Satsuma makes a folder for it in `~/.satsuma/versions`,
sharing the packages your app already has installed. Your project folder stays on the branch it is on. A folder that
Satsuma made is removed once it hasn't run for a week, and made again the next time you choose that version. It stays
if anything in it isn't saved in Git, such as a change you made or a file the app wrote. Folders you made yourself are
never removed.

A version whose folder was removed waits under "cleaned up" at the foot of the list, where you can start it again or choose
Remove to take it off the list.

Other branches need a folder of their own first, which `git worktree add` makes.

A port followed by "older code" means the code has changed since that copy started. Point at the row and choose Restart
to use the new version. Servers that reload by themselves are left out of this.

## After a restart

Satsuma opens in the menu bar when you log in, without its window. If apps were running before the Mac restarted, it
offers to start them again, and nothing starts until you say so. To stop it from opening at login, turn it off in System
Settings under General, Login Items.

## When an app crashes

The menu bar icon turns into a warning sign, and changes back once you have looked at the panel or the window.

## Working with Claude Code

Mention Satsuma when you ask for something, for example "make these two tools one app and update Satsuma". The skill
tells Claude how to use the command line, and it is only read when you bring Satsuma up.

A new app, or one that now starts differently, is marked New or Changed. The first time you click it, Satsuma shows the
command it would run and asks you to allow it. This protects you from surprises. It is not a security barrier, because
any program running as you could change Satsuma's files.

When an app crashes, open its Info, or its page in the wide window, and choose Fix with Claude. Claude Code opens in the
app's folder with a request ready for you to check and send.

## The list

Apps are stored in `~/.satsuma/apps.json`:

```json
[
  { "name": "Portfolio", "dir": "~/code/portfolio", "command": "npm run dev", "port": 3000 },
  { "name": "Weekly report", "kind": "script", "dir": "~/code/report", "command": "./report.sh" },
  { "name": "Unit converter", "kind": "link", "url": "~/tools/converter.html" }
]
```

A `server` (the default) runs in the background, a `script` runs in a Terminal window, and a `link` opens a web address
or a file. Entries can also have `env`, `url`, `openWhenReady`, `color` (0 to 9), `icon` and `hidden`. Run `satsuma
help` for the commands that change the list, and `satsuma undo` to take back the last change.

## How it behaves

- Satsuma looks at what is running every two seconds while its window or panel is in view, and every ten seconds otherwise.
- Commands run with the same environment as your terminal, so nvm, Homebrew, uv and pyenv work.
- Apps keep running when you quit Satsuma, and it recognises them when you open it again.
- Stopping an app also stops every process it started. Anything that ignores the request is forced to quit after six seconds.
- Servers running from folders in your home directory that Satsuma didn't start are listed in grey, and stopping one asks first.
- The output of each app's latest run is in `~/.satsuma/logs`.
