#!/usr/bin/env bash
# snap.sh <name> — copy the Eve working tree (tracked + untracked, no .git) to a frozen directory a run can read
# while the working tree keeps changing. Prints the snapshot path.
set -euo pipefail
S=/tmp/claude-0/-home-user/ea8fc796-f5aa-5712-9a6c-5cecab4dd24f/scratchpad/eve-flat
dst="$S/snap-$1"
rm -rf "$dst"; mkdir -p "$dst"
cd /home/user/eve-0932
tar -c --exclude=./.git --exclude=./target --exclude=./.cpcache --exclude=./node_modules --exclude=./.shadow-cljs . | tar -x -C "$dst"
echo "$(git rev-parse HEAD) + working-tree diff sha256 $(git diff HEAD | sha256sum | cut -c1-16) ($(git status --porcelain | wc -l) paths dirty), snapshot '$1' taken $(TZ=America/New_York date '+%Y-%m-%d %H:%M:%S ET')" > "$dst/.EXPORTED-FROM"
echo "$dst"
