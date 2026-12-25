---
name: satsuma
description: Add, change, remove or troubleshoot apps in Satsuma, the user's Mac app that lists and starts their local tools. Use only when the user mentions Satsuma.
---

# Satsuma

Satsuma lists the user's local apps and starts, stops and opens them. Change its list with the command line at
`~/.local/bin/satsuma`, never by editing `~/.satsuma/apps.json`. Changes appear in the window within two seconds.

```bash
~/.local/bin/satsuma list
~/.local/bin/satsuma add <folder> "Name" --command "<how it starts>" --port <number>
~/.local/bin/satsuma set <app> --command "..." --port ... --name "..." --dir ...
~/.local/bin/satsuma remove <app>
~/.local/bin/satsuma undo
~/.local/bin/satsuma logs <app>
~/.local/bin/satsuma check
```

`help` lists every option, including scripts that run in Terminal (`--kind script`) and web addresses or files
(`--kind link --url ...`).

## How to use it

- Run `list` first to see the current names, folders and ports.
- Give the command that starts the app in the foreground from its folder, without opening a browser, because Satsuma
  opens the page itself. Use the project's own environment, such as `.venv/bin/python app.py`.
- Choose a port that no other app in the list uses.
- Use the main project folder. Temporary worktrees are refused.
- When two apps become one, `remove` both old entries and `add` the new one. An app has to be stopped before it can be
  removed. Ask before stopping one that is running, since it may hold unsaved work.
- If only the code changed, the list needs no change. Tell the user to restart the app if it is running.
- `list` ends each line with the Git branch. Lines that start with `(other)` are servers Satsuma didn't start, and "another
  copy of" means a different version of an app in the list. Don't add those copies to the list.
- An id with an `@`, such as `site@feature`, is another version of an app that was run from Satsuma. It takes `start`, `stop`,
  `restart` and `logs`, but not `set` or `remove`.
- Satsuma finds an app's icon in its folder. Use `--icon <file>` only when it picks the wrong one or none.
- Finish with `check`.

## Approval

A new app, or one whose command, folder, environment or address changed, waits until the user clicks it in Satsuma and
allows it. `start` refuses until then. Tell the user it is waiting. Don't approve it for them, and don't edit
`~/.satsuma/memory.json`.

## Fixing an app that crashed

Read `logs <app>`, fix the cause, then run `start <app>`. It waits until the app answers and prints its address, or says why it
didn't stay up and shows the end of its output, so allow it about 30 seconds.
