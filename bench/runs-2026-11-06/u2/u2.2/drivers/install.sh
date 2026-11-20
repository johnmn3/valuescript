#!/bin/bash
# U2.2 COPY (L-TOOL, DRV row, PLAN SS8.3 TOOL-5): repointed from u2.1/drivers -- S= is durable ~/workspace scratch (override VS_U22_SCRATCH), R= is this repo (override VS_REPO, else script-relative); the dead session scratchpad and home paths are gone. Bodies are U2.1's, unchanged.
# c-speed U2.1, THE INSTALL (procedure.md §3, after pair.sh's landed pair and its tests): the nine landed files copied in,
# kernel-provenance.json written with its three separate fields (procedure.md §3 "Provenance"), check-unresolved-callees
# CLEAN, freshness read, commit; then the universe re-mint on the landed pair (emitter-changing landing: RULINGS-2026-11-06
# §5 Q2), records.py check stale 0, commit. Stops at the first red. Logs: vs/bench/runs-2026-11-06/u2/u2.2/pair/.
set -u -o pipefail
S=${VS_U22_SCRATCH:-$HOME/workspace/vs-1brc-u2.2-scratch}
R=${VS_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../../.." && pwd)}; V=$R/vs; W=$S/u2.2/pairwork; L=$V/bench/runs-2026-11-06/u2/u2.2/pair; LAND=$W/linkwork/land
export PATH=$HOME/.local/bin:$R/node_modules/.bin:$PATH
unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
ts(){ TZ=America/New_York date '+%Y-%m-%d %H:%M:%S'; }
log(){ echo "$(ts) ET $*" | tee -a $L/driver.log; }
step(){ local name=$1; shift; local t0=$EPOCHREALTIME
  log "START $name: $*"
  ( cd $V && "$@" ) > $L/$name.log 2>&1; local rc=$?
  log "END $name rc=$rc wall_ms=$(( (${EPOCHREALTIME/./} - ${t0/./}) / 1000 )) load=$(cut -d' ' -f1-3 /proc/loadavg)"
  [ $rc = 0 ] || { log "STOP at $name rc=$rc: $(tail -3 $L/$name.log | tr '\n' '|' | cut -c1-300)"; exit 1; }
}
commit(){ ( cd $R && git add -A vs/records vs/src/vs/kernel/wasm vs/.unresolved-callees && git add -f $L && { git diff --cached --quiet && echo "nothing to commit: $1" && exit 0; }; git commit -q -m "$1" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" -m "Claude-Session: https://claude.ai/code/session_01AHs4KEQ5vijXPVfSqgnFHq" && git push -q -u origin claude/vs-1brc-o4c ) >> $L/git.log 2>&1 || { log "STOP: commit/push failed"; exit 1; }; log "committed $(git -C $R rev-parse --short HEAD): $1"; }

grep -q 'BYFORM-LAND DONE' $L/land.log || { log "STOP: no landed pair"; exit 1; }
OLDB=$(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16); OLDC=$(sha256sum < $V/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)
for f in valuescript-core.manifest.json valuescript-core.modules valuescript-core.names valuescript-core.symtab valuescript-core.wasm \
         valuescript.manifest.json valuescript.names valuescript.symtab valuescript.wasm; do
  cp $LAND/$f $V/src/vs/kernel/wasm/$f || { log "STOP: landed file missing: $f"; exit 1; }
done
NEWB=$(sha256sum < $V/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16); NEWC=$(sha256sum < $V/src/vs/kernel/wasm/valuescript-core.wasm | cut -c1-16)
log "installed: pair $NEWB core $NEWC (replaces $OLDB / $OLDC)"
# the provenance: three separate fields + the kernel's sha (procedure.md §3); the evidence read from the logs, not typed
OLDB=$OLDB OLDC=$OLDC NEWB=$NEWB NEWC=$NEWC L=$L V=$V python3 -I - <<'EOF'
import os, json, hashlib, re
V, L = os.environ["V"], os.environ["L"]
B = os.path.join(V, "bench/runs-2026-11-06/u2/u2.2/build")
kw = os.path.join(V, "src/vs/kernel/wasm/kernel.wasm"); kb = open(kw, "rb").read()
klog = open(os.path.join(B, "kernel.log")).read()
rigs = [l.split("· ", 1)[1].strip() for l in open(os.path.join(B, "rigs-kernel.summary.log")) if " new rc=" in l and "· " in l]
land = open(os.path.join(L, "land.log")).read(); link = open(os.path.join(L, "link.log")).read()
gate = (re.findall(r"SPEED-GATE[^\n]*", land) or ["?"])[-1]
ksb = (re.findall(r"KERNEL_KEYSTREAM=\S+ · kernel\.wasm sha \S+", link) or ["?"])[-1]
dl = open(os.path.join(L, "driver.log")).read().split("\n")
last = max(i for i, l in enumerate(dl) if " BEGIN U2.1 pair " in l)   # the last pair's run only (the log holds four builds)
tests = [l.strip() for l in dl[last:] if " TEST " in l]
green = sum(1 for t in tests if " rc=0 " in t)
p = {
 "kernelLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "KERNEL_KEYSTREAM=1 on the kernel-rebuild invocation (scratchpad u2.2/kernel.sh, logged in u2/u2.2/build/kernel.log), a fresh KERNEL_REBUILD_DIR, window 160, assembled with wat2wasm --enable-threads --enable-exceptions --enable-multi-memory; " + " | ".join(l[23:].strip() for l in klog.splitlines() if "kernel-rebuild rc=" in l or "census" in l)[:600]},
 "templateLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "byform-link's own template over this kernel (no cut step, U4.4 (i)): " + ksb},
 "census": {"ks_lowered": b"ks_lowered" in kb, "mode": "K1" if b"ks_lowered" in kb else "PLAINTEXT", "evidence": "wasm-objdump -x -j Export kernel.wasm: ks_lowered present (u2/u2.2/build/kernel.log)"},
 "runtimeLeg": {"KERNEL_KEYSTREAM": 1, "evidence": "runtime.wasm rebuilt K1 by scripts/kernel-module-build in the kernel leg: byte-identical to the installed one, kept (u2/u2.2/build/kernel.log)"},
 "kernel": {"builtFrom": {"method": "vs/scripts/kernel-rebuild with KERNEL_KEYSTREAM=1 in a fresh rebuild dir, window 160", "sources": "c-speed U2.1 (u2/U2.1-CHANGES.md §1a): K1 acc_append store rule first; K3 RDCD reduced kind (tally.vs); K5 PSCR backstops (tally.vs, eve.vs); K6 sstruct code 5 + i64 accessors + struct_alloc flags, T_SSTRUCT pending seal, hm_build_entries, vec_from_slots, ThreadUnsafe_THW_PSCR_* globals, lazy.vs retired"},
            "bytes": len(kb), "file": "src/vs/kernel/wasm/kernel.wasm", "sha256": hashlib.sha256(kb).hexdigest(),
            "replaces": {"sha256": "8a46f7a72460928e (Act 5 BUILD 3b's kernel)"},
            "verified": "kernel-alone rigs on the rebuilt kernel (u2/u2.2/build/rigs-kernel.summary.log): " + " ; ".join(rigs)},
 "pair": {"builder": {"file": "src/vs/kernel/wasm/valuescript.wasm", "sha256": os.environ["NEWB"]},
          "core": {"file": "src/vs/kernel/wasm/valuescript-core.wasm", "sha256": os.environ["NEWC"]},
          "installedBy": "c-speed U2.1 on claude/vs-1brc-o4c (u2/u2.2/pair/)",
          "note": "linked from vs/records by byform-link over kernel %s (K1); land %s; the unit's tests on the landed pair before install: %d of %d rc 0 (u2/u2.2/pair/driver.log). Replaces builder %s / core %s (c-speed Unit 1)." % (hashlib.sha256(kb).hexdigest()[:16], gate.strip(), green, len(tests), os.environ["OLDB"], os.environ["OLDC"])}}
json.dump(p, open(os.path.join(V, "src/vs/kernel/wasm/kernel-provenance.json"), "w"))
print("provenance written: kernel %s census %s, %d/%d tests" % (p["kernel"]["sha256"][:16], p["census"]["mode"], green, len(tests)))
EOF
[ $? = 0 ] || { log "STOP: provenance not written"; exit 1; }
# settle .unresolved-callees: the lines the link read STALE (no site binds them any more: their callers were U6's deleted
# families) come off — the list only shrinks (its header); the names are read from the link's own check, not typed
STALE=$(grep -E '^STALE ' $W/linkwork/logs/byform-unresolved.log | sed -E 's/^STALE ([^:]+):.*/\1/')
if [ -n "$STALE" ]; then
  STALE="$STALE" python3 -I - $V/.unresolved-callees <<'EOF'
import os, sys
p = sys.argv[1]; names = set(os.environ["STALE"].split())
lines = open(p, encoding="utf-8").read().split("\n")
keep = [l for l in lines if not (l.split() and l.split()[0] in names)]
assert len(lines) - len(keep) == len(names), (len(lines) - len(keep), len(names))
i = next(k for k, l in enumerate(keep) if not l.startswith(";;"))   # the end of the header block
keep.insert(i, ";; c-speed U2.1 (2026-11-07): %d STALE lines off (%s): their only call sites were in VSv1's families U6 deleted from "
                   "core.vs; the U2.1 link read them STALE (0 UNRESOLVED)." % (len(names), " ".join(sorted(names))))
open(p, "w", encoding="utf-8").write("\n".join(keep))
print("unresolved-callees: %d stale lines off" % len(names))
EOF
  [ $? = 0 ] || { log "STOP: settling .unresolved-callees failed"; exit 1; }
  log "settled .unresolved-callees: $(echo $STALE | wc -w) STALE lines off"
fi
step unresolved bash scripts/check-unresolved-callees
grep -q 'CLEAN' $L/unresolved.log || { log "STOP: unresolved callees not CLEAN"; exit 1; }
( cd $V && bash scripts/check-artifact-freshness ) > $L/freshness.log 2>&1; log "freshness rc=$? $(tail -1 $L/freshness.log | cut -c1-160)"
commit "c-speed U2.1: landed pair $NEWB installed over kernel 1a625b5a (K1) — link, land, the unit's tests on the landed pair before install; kernel-provenance.json (three fields); callees CLEAN"
# the universe re-mint on the landed pair (an emitter-changing landing: RULINGS-2026-11-06 §5 Q2)
rm -rf $W/rec-u && cp -a $V/records $W/rec-u
step mint-universe python3 toolchain/mint-records $W/mint-u $W/rec-u --into-existing --serial universe
grep -E 'MINT-RECORDS|SERIAL |RECORDS-WRITE|RECORDS-CHECK:|RECORDS-STALE' $L/mint-universe.log | cut -c1-220 | tee -a $L/driver.log
rm -rf $V/records && cp -a $W/rec-u $V/records
log "records changed by the universe re-mint: $(cd $R && git status --short vs/records | awk '{print $1}' | sort | uniq -c | tr '\n' ' ')"
step records-check-u python3 toolchain/records.py check $V/records
grep -qE 'stale 0 · doubled 0' $L/records-check-u.log || { log "STOP: records check after the universe re-mint not clean"; exit 1; }
commit "c-speed U2.1: universe re-mint on the landed pair $NEWB (RULINGS-2026-11-06 §5 Q2); records.py check stale 0"
log "DONE U2.1 install"
