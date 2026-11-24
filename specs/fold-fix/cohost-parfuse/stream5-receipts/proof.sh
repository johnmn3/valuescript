#!/usr/bin/env bash
# proof.sh <image> <records-root> <out-dir> [n-files] — stream 5's byte-identity proof of the sliced emit (rebuilt from
# the LOG's 2026-11-23 stream 5 handover; the old box's proofT.sh did not survive): eve-closure's first N files minted
# three ways on one image — serial (--groups 1), sliced (--slices 4), split by require graph (--groups 4) — each into
# its own copy of a base tree (the records tree less every record whose source is one of the N files), then each tree
# diffed against the serial one. Bar: 0 files differ. Position files OFF unless PROOF_POS=1.
set -uo pipefail
IMG="$1" ROOT="$2" O="$3" N="${4:-75}"
VS=/home/user/valuescript
export VS_CLI_SESSION_IMAGE="$IMG" RECORDS_FORMS_POS=${PROOF_POS:-0}
mkdir -p "$O"; head -n "$N" "$VS/toolchain/eve-closure.txt" > "$O/list"
ts() { TZ=America/New_York date '+%I:%M:%S %p ET'; }
echo "PROOF start $(ts) · image $(sha256sum < "$IMG" | cut -c1-16) · $N files · load $(cut -d' ' -f1-3 /proc/loadavg)"
rm -rf "$O/base"; cp -a "$ROOT" "$O/base"
python3 - "$O/base" "$O/list" <<'PY'
import os, sys, shutil
root, lst = sys.argv[1:]
srcs = {l.strip() for l in open(lst) if l.strip()}
n = 0
for ns in os.listdir(root):
    p = os.path.join(root, ns)
    if not os.path.isdir(p): continue
    for d in os.listdir(p):
        r = os.path.join(p, d, 'record')
        if not os.path.isfile(r): continue
        src = next((l.split(' ', 1)[1].strip() for l in open(r, encoding='latin1') if l.startswith('source ')), None)
        if src in srcs:
            shutil.rmtree(os.path.join(p, d)); n += 1
print(f'PROOF base: {n} records removed')
PY
for mode in serial sliced split; do
  case $mode in serial) a=(--groups 1 --jobs 1);; sliced) a=(--slices 4 --jobs 4);; split) a=(--groups 4 --jobs 4);; esac
  rm -rf "$O/$mode" "$O/$mode.w"; cp -a "$O/base" "$O/$mode"
  t0=$(date +%s)
  python3 "$VS/toolchain/eve-mint-par" "$O/list" "$O/$mode" "$O/$mode.w" "${a[@]}" > "$O/$mode.log" 2>&1; rc=$?
  echo "PROOF $mode: rc $rc · $(( $(date +%s)-t0 )) s · $(grep -E 'EVE-PAR (g[0-9]+: session|XCHECK|: wall)' "$O/$mode.log" | tr '\n' ' ') · load $(cut -d' ' -f1-3 /proc/loadavg) · $(ts)"
done
for mode in sliced split; do
  diff -rq "$O/serial" "$O/$mode" > "$O/$mode.verify" 2>&1
  echo "PROOF VERIFY $mode vs serial: $(wc -l < "$O/$mode.verify") files differ"
done
echo "PROOF end $(ts)"
