#!/usr/bin/env bash
# setup-wvs.sh — build the pair9v work dir ($W, default /workspace/jobs/vol/1brc/wvs) for the valuescript layout,
# from the atom.broker box run's pair-6K assets ($SRCW, default /workspace/jobs/vol/1brc/w6k). Read-only links for
# the landed pair 6 / 6K kernel / tools; a private copy of the pair-6 records (the mint seed).
#   tree/      a clone of johnmn3/valuescript at $BR, with `vs -> .` (git-excluded) and the repro run's
#              repriced toolchain/prices.tsv (link/land = 1500), as atom.broker's repro tree carries it
set -euo pipefail
W=${PAIR7_W:-/workspace/jobs/vol/1brc/wvs}; SRCW=${SRCW:-/workspace/jobs/vol/1brc/w6k}; BR=${PAIR7_BR:-grok/1brc-fold-fix}
REMOTE=${REMOTE:-https://github.com/johnmn3/valuescript}; LOCAL=${LOCAL:-/workspace/jobs/vol/1brc/valuescript}
mkdir -p "$W"
[ -d "$W/tree/.git" ] || git clone -q --reference "$LOCAL" --branch "$BR" "$REMOTE" "$W/tree"
ln -sfn . "$W/tree/vs"; grep -qx '/vs' "$W/tree/.git/info/exclude" || echo /vs >> "$W/tree/.git/info/exclude"
cp "$SRCW/tree/vs/toolchain/prices.tsv" "$W/tree/toolchain/prices.tsv"
[ -d "$W/records" ] || cp -a "$SRCW/records" "$W/records"
rm -rf "$W/tree/records"; cp -a "$SRCW/records" "$W/tree/records"
for d in link pair6k; do [ -e "$W/$d" ] || ln -s "$SRCW/$d" "$W/$d"; done
echo "wvs ready: tree $(git -C "$W/tree" rev-parse --short HEAD) at $W"
