#!/usr/bin/env bash
# stage2: install the minted records into the staged tree, linkstream, the :redef link (the DEV IMAGE), the C embedder.
# usage: stage2-link-embed.sh <records-dir> <work-dir>      (mirrors specs/impl-tests/run-j.sh)
set -uo pipefail
R=/home/user/wt-specs; V=$R/vs; REC=${1:-/home/user/build/impl/records}; W=${2:-/home/user/build/impl}
export PATH=/usr/local/bin:$PATH
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
# The link's 2x price guard reads the STAGED tree's ledger; its `link` row (533 s) was measured on another box.
# This box's calibration receipt: the five-file mint wall in $W/stage1.log. The campaign's own drivers reprice the
# staged clone the same way (specs/jobs/land-agates.sh, BYFORM_LEASH). Never committed.
if ! grep -q "REPRICED-STAGED" "$V/toolchain/prices.tsv"; then
  python3 - "$V/toolchain/prices.tsv" <<'PY'
import sys
p = sys.argv[1]; out = []
for line in open(p):
    f = line.rstrip("\n").split("\t")
    if f[0] in ("link", "land"):
        f[1] = "1500"; f[-1] = f[-1] + " REPRICED-STAGED (this box; scratch worktree only)"
    out.append("\t".join(f))
open(p, "w").write("\n".join(out) + "\n")
PY
fi
if [ ! -d "$V/records.orig" ]; then mv "$V/records" "$V/records.orig"; else rm -rf "$V/records"; fi
cp -r "$REC" "$V/records"
say "linkstream"
(cd "$V" && python3 toolchain/records.py linkstream "$V/records" "$W/stream") > "$W/linkstream.log" 2>&1 || { say "LINKSTREAM FAILED"; tail -5 "$W/linkstream.log"; exit 1; }
say "byform-link (:redef) start"
t0=$(date +%s)
(cd "$V" && VS_PROCEDURE_STALE_OK=1 BYFORM_LINK_POLICY=redef toolchain/byform-link "$W/link" "$W/stream") > "$W/link.log" 2>&1; rc=$?
say "byform-link rc=$rc wall=$(( $(date +%s) - t0 ))s"
[ $rc = 0 ] || { tail -12 "$W/link.log"; exit 1; }
IMG="$W/link/byform.wasm"
[ -s "$IMG" ] && [ -s "$W/link/byform.symtab" ] || { say "LINK OUTPUT MISSING"; ls "$W/link"; exit 1; }
say "dev image: sha256 $(sha256sum < "$IMG" | cut -c1-16) ($(stat -c%s "$IMG") bytes)"
if [ ! -x "$V/term/hosts/c/vs-embed" ]; then
  say "embedder build"
  bash "$V/term/hosts/c/build" > "$W/embed-build.log" 2>&1 || { say "EMBED BUILD FAILED"; tail -8 "$W/embed-build.log"; exit 1; }
fi
say "STAGE2 DONE"
