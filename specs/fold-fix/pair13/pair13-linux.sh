#!/bin/bash
# pair13-linux.sh — PAIR 13 = pair 12 + FIX4G + ROWF1 + PSORT (parent 2:25 / 2:31 / 2:36 AM, box 2026-11-16).
#   core.vs + analyzer.vs : 3d618aad0's 4 GiB fix carried in (fix4g-3d618aad0.patch: fr-u64 *256+byte, file-stamp-of-fd via
#              wasi/file-size, FileRange off/len int64, the ROW templates' __row-try on wasi/file-size) and ROWF1
#              (apply_rowf1.py: ROW + arm A consume F1's sites) — a SCOPED mint of those two files
#              (never core_vars; pair 12's recipe)
#   runtime  : PSORT (apply_psort_rt.py: psort's SEQ mark after its pushes), after the records check, then the SCAN
#              re-encode of program_runtime (pair 12's)
#   link     : pair 12's kernel 533eb891 + runtime 7173432c; linkstream, byform-link, byform-land (speed gate <= 1.034)
# Work dir w13 = a copy of w12's tree (w12 stays pair 12's). nice 10 by the caller.
set -uo pipefail
R=/workspace/jobs/vol/1brc; SRC=$R/w12; W=${PAIR7_W:-$R/w13}; D=$W/pair13-delta; T=$W/tree; V=$T/vs; K=$V/src/vs/kernel/wasm
H=$(cd "$(dirname "$0")" && pwd); GITD=$V
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
LEASH_CENSUS=3600; LEASH_REF_EMIT=1800; CENSUS_CHUNK=16
mkdir -p "$D/logs"; export TMPDIR="$D/tmp" PAIR7_BENCH="$W/bench" VS_PROCEDURE_STALE_OK=1 PATH="$HOME/.local/bin:$PATH"; mkdir -p "$TMPDIR"
say() { echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*" | tee -a "$D/logs/driver.log"; }
die() { say "FAIL $*"; echo "PAIR13-VERDICT: FAILED - $*"; exit 1; }
sha() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }
step() { local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s): $*"; timeout "$l" "$@" > "$D/logs/$n.log" 2>&1; local rc=$?; sed 's/^/['"$n"'] /' "$D/logs/$n.log" | tail -5; say "STEP $n rc=$rc"; return $rc; }
# 0. work dir
[ -d "$SRC/pair12-delta/pair7" ] || die "pair 12 not landed"
[ -d "$T/vs/.git" ] || { mkdir -p "$W"; cp -a "$SRC/tree" "$T" || die "copy tree"; }
for d in link pair6k; do [ -e "$W/$d" ] || ln -sfn "$(readlink -f "$SRC/$d")" "$W/$d"; done
if [ ! -s "$W/bench/m5.txt" ]; then mkdir -p "$W/bench/bin" "$W/bench/runs"; for f in v500k.txt m5.txt cfast; do ln "$R/w6k/bench6k/$f" "$W/bench/$f" 2>/dev/null || cp -p "$R/w6k/bench6k/$f" "$W/bench/$f"; done; fi
P11=$SRC/pair12-delta/pair7
for f in v500k.txt:384cedfe m5.txt:d28af308 cfast:6d35feb5; do [ "$(sha "$W/bench/${f%%:*}" | cut -c1-8)" = "${f##*:}" ] || die "bench ${f%%:*} not pinned"; done
grep -q 'BOOTINTERN (box 2026-11-16)' "$K/string.vs" || die "tree is not pair 11's"
grep -q 'PAIR12-STRN' "$V/src/vs/core.vs" || die "tree is not pair 12's"
P6B=$(sha "$W/pair6k/valuescript.wasm")
# 1. FIX4G (3d618aad0's core.vs + analyzer.vs hunks) and ROWF1 at the source
if ! grep -q 'sz (if (rt-nil? sz) (fr-u64 s 32) sz)' "$V/src/vs/core.vs"; then
  step apply-fix4g 60 git -C "$V" apply "$H/fix4g-3d618aad0.patch" || die apply-fix4g
fi
grep -q 'types \[4 4 5 5\]' "$V/src/vs/core.vs" || die "FIX4G core splice absent (FileRange types)"
grep -q '__row-tail fd (wasi/file-size fd) w0' "$V/src/vs/analyzer.vs" || die "FIX4G analyzer splice absent"
step apply-rowf1 60 python3 "$H/apply_rowf1.py" "$V" || die apply-rowf1
grep -q 'PAIR13-ROWF1' "$V/src/vs/analyzer.vs" || die "ROWF1 splice absent"
# VS_ROW_TRACE reaches the guest (vs-wasm-leg forwards only its GUEST_SWITCHES: the ROW decisions were never printable
# through `vs compile`); fixed where the switch list is produced
grep -q 'GUEST_SWITCHES=(VS_ROW_TRACE ' "$V/scripts/vs-wasm-leg" || sed -i 's/^GUEST_SWITCHES=(VS_F1 /GUEST_SWITCHES=(VS_ROW_TRACE VS_F1 /' "$V/scripts/vs-wasm-leg"
grep -q 'GUEST_SWITCHES=(VS_ROW_TRACE ' "$V/scripts/vs-wasm-leg" || die "vs-wasm-leg VS_ROW_TRACE forward absent"
# 2. lineage pair (6K) for the mint; core_vars at its pair-6 pin for the tree check
if [ ! -s "$D/records-installed" ]; then
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$W/pair6k/kernel.wasm" "$W/pair6k/runtime.wasm" "$K/"
[ "$(sha "$K/valuescript.wasm")" = "$P6B" ] || die "lineage builder is not pair 6K's"
cp -a "$V/src/vs/core_vars.vs" "$D/core_vars.w12.vs"
SRC_BASE=$(git -C "$GITD" log --format=%H --grep='^repro-pair6' -1); [ -n "$SRC_BASE" ] || die "no repro-pair6 commit"
git -C "$GITD" show "$SRC_BASE:src/vs/core_vars.vs" > "$V/src/vs/core_vars.vs" || die "core_vars pin"
restore_w12() { cp -a "$D/core_vars.w12.vs" "$V/src/vs/core_vars.vs"; }
# 3. scoped mint: core.vs alone
rm -rf "$D/records12" "$D/mint-work"; cp -a "$V/records" "$D/records12"; mkdir -p "$D/mint-work"
step mint-core 3600 bash -c 'cd "$1" && python3 toolchain/mint-records "$2" "$3" --into-existing --serial src/vs/core.vs=src/vs/core.vs src/vs/analyzer.vs=src/vs/analyzer.vs' _ "$V" "$D/mint-work" "$D/records12" || { restore_w12; grep -a '^E ' "$D"/mint-work/serial/*/ses.out | tail -5 | tee -a "$D/logs/driver.log"; die "scoped core+analyzer mint"; }
step records-check 300 python3 "$V/toolchain/records.py" check "$D/records12"
grep -aq "stale 0" "$D/logs/records-check.log" && grep -aq "doubled 0" "$D/logs/records-check.log" || { restore_w12; die "records check not clean"; }
rm -rf "$V/records"; cp -a "$D/records12" "$V/records"
restore_w12; grep -q 'fold-cache-arm!' "$V/src/vs/core_vars.vs" || die "W12 roster row not restored"
say "W12 roster row restored (core_vars never minted)"; echo ok > "$D/records-installed"
fi
# 4. PSORT runtime, after the check; then its re-encode (pair 10's SCAN re-encode, one port)
step apply-psort-rt 60 python3 "$H/apply_psort_rt.py" "$K/program_runtime.vs" || die apply-psort-rt
grep -q 'PAIR13-PSORT' "$K/program_runtime.vs" || die "PSORT runtime splice absent"
say "SCAN re-encode: program_runtime.vs only. Follow $D/logs/renc-census-program_runtime.log"
NS_PR=vs.kernel.wasm.program-runtime
# wabt: the toolchain's byte parity is against npm wabt 1.0.39 (bake-cut, kernel-encode-parity).
# A PATH wat2wasm of another version may reject --enable-exceptions (Mac run 2026-11-15:
# "wat2wasm: unknown option --enable-exceptions"). Probe each candidate for the version and
# for every flag the re-encode passes; install the pin into $D/wabt139 if none has it; as a
# last resort take any wat2wasm and pass only the flags it accepts (the parity step judges).
w2w_flags() { local b=$1 f out=""; for f in --enable-threads --enable-exceptions --enable-multi-memory; do
  "$b" --help 2>&1 | grep -q -- "$f" && out="$out $f"; done; echo "$out"; }
w2w_pin_ok() { [ -x "$1/wat2wasm" ] && [ "$("$1/wat2wasm" --version 2>/dev/null)" = 1.0.39 ] \
  && [ "$(w2w_flags "$1/wat2wasm")" = " --enable-threads --enable-exceptions --enable-multi-memory" ]; }
WABT_DIR=""
for c in "$(dirname "$(command -v wat2wasm 2>/dev/null || echo /nonexistent/x)")" "$W/link/tools" "$T/node_modules/.bin" "$V/node_modules/.bin" \
         "$D/wabt139/node_modules/.bin" "$HOME/ctime5-mac/wabt139/node_modules/.bin" "$HOME/.local/bin"; do
  w2w_pin_ok "$c" && { WABT_DIR=$c; break; }
done
if [ -z "$WABT_DIR" ] && command -v npm >/dev/null 2>&1; then
  say "wabt: no wat2wasm 1.0.39 with threads/exceptions/multi-memory found; installing wabt@1.0.39 into $D/wabt139"
  npm --prefix "$D/wabt139" install --no-audit --no-fund wabt@1.0.39 > "$D/logs/wabt-install.log" 2>&1 || say "wabt: npm install failed (logs/wabt-install.log)"
  w2w_pin_ok "$D/wabt139/node_modules/.bin" && WABT_DIR="$D/wabt139/node_modules/.bin"
fi
if [ -n "$WABT_DIR" ]; then export PATH="$WABT_DIR:$PATH"; W2W_FLAGS="--enable-threads --enable-exceptions --enable-multi-memory"
else command -v wat2wasm >/dev/null 2>&1 || die "wat2wasm not on PATH and wabt@1.0.39 could not be installed. The SCAN re-encode needs it."
  W2W_FLAGS=$(w2w_flags "$(command -v wat2wasm)"); say "wabt: WARNING no 1.0.39 pin; using $(command -v wat2wasm) $(wat2wasm --version) with flags:$W2W_FLAGS (parity step decides)"; fi
say "wabt: $(command -v wat2wasm) $(wat2wasm --version) flags: $W2W_FLAGS"
w=".work/pair-program_runtime"
rm -rf "$V/$w"; mkdir -p "$V/$w" "$D"
step renc-compile-encode 900 bash -c 'cd "$1" && vs/bin/vs compile vs/toolchain/kernel-encode.vs -o "$2"' _ "$T" "$D/kernel-encode.wasm"
cp "$D/kernel-encode.wasm" "$V/$w/kernel-encode.wasm"
step renc-census-program_runtime "$LEASH_CENSUS" bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=$2 bash toolchain/kernel-census "src/vs/kernel/wasm/program_runtime.vs" k1 "$3/kernel-encode.wasm" "$3/plan"' _ "$V" "$CENSUS_CHUNK" "$w"
grep -a -q "refused 0 · failed 0" "$D/logs/renc-census-program_runtime.log" || die "SCAN census did not read 'refused 0 · failed 0': $(tail -1 "$D/logs/renc-census-program_runtime.log")"
step renc-ref-emit-program_runtime "$LEASH_REF_EMIT" bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/program_runtime.vs" "$2/ref.wat" "$2/emitw"' _ "$V" "$w"
# dsl-emit guard. "windows 0 emitted, 0 of N defns" alone is the emit cache serving every
# fragment (dsl-emit's design: keys = driver · KS · context · defn text), not a failure. What
# must hold: dsl-emit's defn total is the census's defns (+1 for K1's synthesized ks_lowered),
# the stitched ref.wat is non-trivial, and it carries one func per defn.
ncen=$(wc -l < "$V/$w/plan/defns"); emitl=$(grep -a '^windows=' "$D/logs/renc-ref-emit-program_runtime.log" | tail -1)
nall=$(echo "$emitl" | sed -n 's|.*defns=[0-9]*/\([0-9]*\).*|\1|p'); nfunc=$(grep -ao '(func ' "$V/$w/ref.wat" 2>/dev/null | wc -l)
say "SCAN ref-emit: $emitl · census defns $ncen · ref.wat $(wc -c < "$V/$w/ref.wat" 2>/dev/null) B, $nfunc funcs"
[ -n "$nall" ] && [ "$nall" -ge 1 ] || die "SCAN ref-emit reported 0 defns in total ($emitl)"
[ "$nall" = "$ncen" ] || [ "$nall" = "$((ncen + 1))" ] || die "SCAN ref-emit defns $nall != census $ncen (+1 K1) — stale plan for program_runtime.vs; clear $V/.work/emit-cache/plan-last and re-run"
[ "$nfunc" -ge "$ncen" ] || die "SCAN ref-emit wrote $nfunc funcs for $ncen defns — fragments missing or stale"
step renc-ref-wasm-program_runtime 300 bash -c 'cd "$1" && wat2wasm $3 "$2/ref.wat" -o "$2/ref.wasm"' _ "$V" "$w" "$W2W_FLAGS"
step renc-parity-program_runtime 600 bash -c 'cd "$1" && python3 toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$V" "$w"
rm -rf "$D/renc-tmp"
step renc-records-program_runtime 600 python3 "$V/toolchain/kernel-records" "$K/program_runtime.vs" "$NS_PR" "$V/$w/plan" "$V/$w/plan/encode.out" "$P6B" "$D/renc-tmp"
[ -d "$D/renc-tmp/$NS_PR" ] || die "SCAN re-encode wrote no $NS_PR records"
rm -rf "$V/records/$NS_PR"; cp -a "$D/renc-tmp/$NS_PR" "$V/records/$NS_PR" || die "install re-encoded program_runtime records"
say "SCAN records installed: $NS_PR"
grep -aq 'rt-scatn' -r "$V/records/$NS_PR" || die "re-encoded records carry no rt-scatn"
# 5. the link's pair: lineage 6K pair files + pair 11's kernel and runtime
for f in $PAIR_FILES; do cp -a "$W/link/land/$f" "$K/"; done; cp -a "$P11/kernel.wasm" "$P11/runtime.wasm" "$K/"
[ "$(sha "$K/kernel.wasm" | cut -c1-8)" = 533eb891 ] || die "link kernel is not pair 12's"
# 6. source commit (local), link, land
cd "$GITD"; git add -A -- src test scripts; for f in $PAIR_FILES kernel.wasm runtime.wasm; do git reset -q -- "src/vs/kernel/wasm/$f" 2>/dev/null; done
git diff --cached --quiet || git -c user.name=pair7 -c user.email=pair7@local commit -q -m "pair13: FIX4G + ROWF1 + PSORT (local, not pushed)"; C=$(git rev-parse HEAD); say "source commit $C"
cd "$V"; rm -rf "$D/stream" "$D/link7"
step linkstream 300 bash -c 'cd "$1" && python3 toolchain/records.py linkstream "$1/records" "$2"' _ "$V" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 toolchain/byform-link "$2" "$3"' _ "$V" "$D/link7" "$D/stream" || die byform-link
lrc=0; step byform-land 3000 bash -c 'cd "$1" && toolchain/byform-land "$2" "$3"' _ "$V" "$D/link7" "$C" || lrc=$?
grep -aE 'SPEED-GATE: ' "$D/logs/byform-land.log" | tail -1 | tee "$D/land-speed-gate.txt"
[ $lrc = 0 ] || grep -aq "THE SPEED GATE rc=" "$D/logs/byform-land.log" || die "byform-land failed before its speed gate"
L=$D/link7/land; rm -rf "$D/pair7"; mkdir -p "$D/pair7"
for f in $PAIR_FILES; do [ -s "$L/$f" ] || die "landed $f missing"; cp -a "$L/$f" "$D/pair7/"; cp -a "$L/$f" "$K/"; done
cp -a "$K/kernel.wasm" "$K/runtime.wasm" "$D/pair7/"
say "PAIR 13 LANDED: builder $(sha $D/pair7/valuescript.wasm | cut -c1-16) core $(sha $D/pair7/valuescript-core.wasm | cut -c1-16) kernel $(sha $D/pair7/kernel.wasm | cut -c1-16) runtime $(sha $D/pair7/runtime.wasm | cut -c1-16)"
echo "PAIR13-VERDICT: $(sha $D/pair7/valuescript.wasm | cut -c1-16) / $(sha $D/pair7/valuescript-core.wasm | cut -c1-16) / $(sha $D/pair7/kernel.wasm | cut -c1-16) | $(cat $D/land-speed-gate.txt)"
