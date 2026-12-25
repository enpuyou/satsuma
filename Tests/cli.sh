#!/bin/bash
# Checks the command line in a temporary home. Run by ./test.sh with the program to test and an empty folder.
set -uo pipefail
bin=$1 work=$2 failed=0
export SATSUMA_HOME="$work/home"
mkdir -p "$work/alpha" "$work/beta" "$work/p/.claude/worktrees/x"
echo 'print("hi")' > "$work/alpha/app.py"
has() { if grep -qF -- "$2" <<<"$3"; then echo "ok    $1"; else echo "FAIL  $1: $3"; failed=1; fi; }
t() { "$bin" "$@" 2>&1; }
has "add works out the command" "python3 app.py" "$(t add "$work/alpha")"
has "a new app waits for approval" "waiting for approval" "$(t list)"
has "a new app can't be started" "approve it first" "$(t start alpha)"
has "add takes a command" "added beta-app" "$(t add "$work/beta" "Beta app" --command "sleep 60" --port 18441)"
has "a second app with the name is refused" "already an app called" "$(t add "$work/beta" "Beta app" --command x)"
has "a shared port is pointed out" "also uses port 18441" "$(t set alpha --port 18441)"
has "a bad port is refused" "1 to 65535" "$(t set alpha --port 99999)"
has "an unknown option is refused" "no option --colour" "$(t set alpha --colour 3)"
has "a missing folder is refused" "doesn't exist" "$(t set alpha --dir "$work/nope")"
has "a worktree is refused" "temporary worktree" "$(t add "$work/p/.claude/worktrees/x" X --command y)"
has "check lists problems" "share port 18441" "$(t check)"
has "a link needs no folder" "added docs" "$(t add --name Docs --kind link --url https://example.com)"
has "rename" "changed alpha" "$(t set alpha --name "Alpha two")"
has "remove" "Its files are untouched" "$(t remove "Alpha two")"
has "removed" "no app called alpha" "$(t logs alpha)"
has "undo" "Put the list back" "$(t undo)"
has "undo brought it back" "Alpha two" "$(t list)"
# Merging two into one: remove both, add one.
t remove alpha >/dev/null; t remove beta-app >/dev/null
has "two become one" "added both" "$(t add "$work/alpha" Both --command "python3 app.py" --port 18441)"
has "help" "Usage: satsuma" "$(t help)"
# Starting says how it went. A list from before approvals existed counts as approved.
export SATSUMA_HOME="$work/ready"; mkdir -p "$SATSUMA_HOME"
cat > "$SATSUMA_HOME/apps.json" <<JSON
[{"name":"Good","dir":"$work/alpha","command":"python3 -u -m http.server 18443 --bind 127.0.0.1","port":18443},
 {"name":"Bad","dir":"$work/alpha","command":"echo the reason; exit 4","port":18444}]
JSON
has "start waits until it is ready" "ready at http://localhost:18443" "$(t start good)"
has "and it answers" "app.py" "$(curl -s http://127.0.0.1:18443/)"
has "stop" "stopped good" "$(t stop good)"
bad=$(t start bad); code=$?
has "a failed start says so" "stopped with code 4" "$(tr '[:upper:]' '[:lower:]' <<<"$bad")"
has "with the output" "the reason" "$bad"
has "and fails" "1" "$code"
exit $failed
