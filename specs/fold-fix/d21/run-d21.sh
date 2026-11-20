#!/usr/bin/env bash
# run-d21.sh — D21 probe job (kind-hypatia DISPATCH #10): does par-xf-apply
# fail on vector/range sources at the pair-6 pin? Three vehicles, in order:
# a control (no par-xf-apply), the compiled route (vs run, pair 6 installed),
# and the session route (vs-embed session on the pair-6 image).
# Writes results/ beside this script in the clone and prints a SUMMARY.
set -uo pipefail
BR=claude/upbeat-fermi-4xc6x4
REPO=https://github.com/johnmn3/atom.broker.git
W=$HOME/d21-work
mkdir -p "$W"
say() { echo "[$(date '+%H:%M:%S')] $*"; }
cd "$W"
if [ ! -d tree/.git ]; then git clone --depth 1 --branch "$BR" "$REPO" tree || { say "CLONE FAILED"; exit 1; }; fi
V=$W/tree/vs
P6=$W/tree/specs/fold-fix/pair6
D21=$W/tree/specs/fold-fix/d21
OUT=$D21/results; mkdir -p "$OUT"
say "versions: $(python3 --version 2>&1) / node $(node --version 2>&1) / $(wasmtime --version 2>/dev/null || echo 'wasmtime: not on PATH (embed build provides its own lib; the vs CLI needs it — install 45.0.1 if missing)')"
# install pair 6 into the clone's tree
K=$V/src/vs/kernel/wasm
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules kernel.wasm runtime.wasm; do
  cp "$P6/pair/$f" "$K/$f" || { say "INSTALL FAILED $f"; exit 1; }
done
say "installed: builder $(sha256sum < $K/valuescript.wasm | cut -c1-16) core $(sha256sum < $K/valuescript-core.wasm | cut -c1-16) (want fff078ba7b1509d4 / 6f665968a89eb965)"
# build the embedder (fetches the wasmtime c-api once if uncached)
if [ ! -x "$V/term/hosts/c/vs-embed" ]; then
  (cd "$V" && bash term/hosts/c/build) > "$OUT/embed-build.log" 2>&1 || { say "EMBED BUILD FAILED (see embed-build.log)"; }
fi
[ -x "$V/term/hosts/c/vs-embed" ] && say "embedder: built" || say "embedder: MISSING"
mkdir -p "$W/ses"
export PATH="$HOME/.local/bin:/home/hatch/.local/bin:$PATH"
# (a) control: no par-xf-apply — is the vs run route itself healthy here?
timeout 240 node "$V/bin/vs" run "$D21/ctl0.vs" > "$OUT/ctl0.log" 2>&1; echo "ctl0 rc=$?" >> "$OUT/ctl0.log"
say "ctl0 done rc recorded"
# (b) compiled route: probe1.vs CASE lines on pair 6
(cd /tmp && timeout 900 node "$V/bin/vs" run "$D21/probe1.vs") > "$OUT/probe1.log" 2>&1; echo "probe1 rc=$?" >> "$OUT/probe1.log"
say "probe1 done rc recorded"
# (c) session route: 12 cases on the pair-6 image via the embedder
if [ -x "$V/term/hosts/c/vs-embed" ]; then
  timeout 900 python3 "$D21/probe.py" "$V/term/hosts/c/vs-embed" "$P6/pair/valuescript.wasm" "$W/ses" > "$OUT/probe-session.log" 2>&1; echo "probe-session rc=$?" >> "$OUT/probe-session.log"
  say "probe-session done rc recorded"
  if grep -q "fails=[1-9]" "$OUT/probe-session.log"; then
    timeout 900 python3 "$D21/probe2.py" "$V/term/hosts/c/vs-embed" "$P6/pair/valuescript.wasm" "$W/ses" > "$OUT/probe2.log" 2>&1; echo "probe2 rc=$?" >> "$OUT/probe2.log"
    say "probe2 done rc recorded"
  fi
fi
# summary
{
  echo "D21 SUMMARY ($(hostname) $(date))"
  echo "== ctl0 (control, vs run)"; grep -a "CTL0\|rc=" "$OUT/ctl0.log" | head -6
  echo "== probe1 (compiled, vs run)"; grep -a "^CASE\|PROBE1-DONE\|rc=" "$OUT/probe1.log" | head -25
  echo "== probe-session (embed session)"; grep -a "^CASE\|PROBE-DONE\|rc=" "$OUT/probe-session.log" 2>/dev/null | head -16
  [ -f "$OUT/probe2.log" ] && { echo "== probe2 (drill-down)"; cat "$OUT/probe2.log"; }
} > "$OUT/SUMMARY.txt"
cat "$OUT/SUMMARY.txt"
# bank the results on the branch
cd "$W/tree" && git add specs/fold-fix/d21/results && \
  git -c user.name=d21-hypatia -c user.email=d21@local commit -q -m "d21: probe results (hypatia dispatch #10)" && \
  git push origin HEAD:$BR && say "results pushed" || say "RESULTS PUSH FAILED — report the SUMMARY in the mailbox RESULT instead"
say "D21-JOB DONE"
