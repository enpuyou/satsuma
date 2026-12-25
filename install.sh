#!/bin/bash
# Installs the built app for this user, with the `satsuma` command and the Claude Code skill.
set -euo pipefail
cd "$(dirname "$0")"
[ -d Satsuma.app ] || ./build.sh
if pgrep -xq Satsuma; then echo "Quit Satsuma first, then run this again. Your apps keep running."; exit 1; fi

mkdir -p ~/Applications ~/.local/bin ~/.claude/skills/satsuma
ditto Satsuma.app ~/Applications/Satsuma.app
ln -sfn ~/Applications/Satsuma.app/Contents/MacOS/Satsuma ~/.local/bin/satsuma
cp skill/SKILL.md ~/.claude/skills/satsuma/SKILL.md
echo "Installed ~/Applications/Satsuma.app, the satsuma command and the Claude Code skill."
