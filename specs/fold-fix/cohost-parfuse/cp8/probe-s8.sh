#!/bin/bash
# probe-s8.sh <work> <phase> — stream 8's ONE probe pair (rule 22), from the branch tip, carrying every source edit the
# installed CP18 records lack. CHANGE LIST (frozen before the first heavy step; LOG.md "stream 8 probe pair P8"):
#   kernel  — kernel-rebuild K1 (fresh dir, window 160) · wat2wasm · census ks_lowered + F2's exports · the runtime leg.
#             Inputs moved since CP17's kernel ad3b0e7f: tally/alloc/header-map/eve_core (F2), hamt (D3), thread_word.
#   reenc   — the boot and program_runtime ports re-encoded whole (tools/reenc.sh). Stream 8: breadcrumb + boot
#             snapshot (boot.vs), redef scan + exact long door (program_runtime.vs); also W3-D's boot, F2/D2/D3's port.
#   harvest — the stale corpus files through THE SESSION on the shipped builder (a1e26109): analyzer, analyzer_scope
#             (stream 8), core, macros, wasm/backend, jit_wasm, jit/runtime_abi (F2, A2, D3, W3-D — the tip's state).
#   check   — records.py check: stale 0 · doubled 0.
#   link    — linkstream · byform-link (K1), over the probe tree's records on disk (nothing committed).
#   land    — byform-land (the core + seals; the nine files stay in <work>/link/land — NOT installed in the repo).
#   tests   — over the probe pair: --self-test, the four named stream-8 tests, pscr_agg, pkt_a2_numbers.
# The tree is a throwaway worktree <work>/tree at the tip; the repo checkout is never touched. A failure writes DIE.
# P9 (2026-11-23, rule 22 — frozen): P8_BASE=<commit> P8_SEED=<P8 tree> P8_HARVEST="analyzer.vs", phases seed reenc harvest
# check link land tests: P8's records + kernel.wasm/runtime.wasm (no kernel input moved), both ports re-encoded, the
# analyzer harvested. Carries a25f879ab (println's newline), 3dd756f47 (mesh image/TCB), 2be1d6747 (literal :tag),
# 111c9431c (hash rows). Named checks: self-test (eval def / nil, test summary drift), door_tuple 42/42,
# pkt_a2_numbers (long bound), check-mesh-link (image_globals, tcb_size; answers rows of burndown / thread_smoke).
set -uo pipefail
D=$(mkdir -p "${1:?work}" && cd "$1" && pwd); PH=${2:?phase}
VS=/home/user/valuescript; T=$D/tree; R=$T/.work/dev-image; K=$T/src/vs/kernel/wasm
export TMPDIR=$D/tmp; mkdir -p $D/tmp $D/logs
W2W="--enable-threads --enable-exceptions --enable-multi-memory"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; exit 1; }
sha(){ sha256sum "$1" | cut -c1-16; }
step(){ local n=$1 l=$2; shift 2; local s=$(date +%s); say "STEP $n (leash ${l}s; load $(cut -d' ' -f1 /proc/loadavg))"
  timeout -k 30 "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?
  tail -4 $D/logs/$n.log | cut -c1-260 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc wall $(( $(date +%s) - s ))s"; return $rc; }
if [ ! -d $T ]; then git -C $VS worktree add --detach $T ${P8_BASE:-db433ce18} >/dev/null 2>&1 || die "worktree"; fi
[ -L $R/vs ] || { mkdir -p $R && ln -sfn ../.. $R/vs; }
B=$K/valuescript.wasm
say "P8 phase $PH · tree $(git -C $T rev-parse --short=10 HEAD) · builder $(sha $B) · kernel $(sha $K/kernel.wasm) · runtime $(sha $K/runtime.wasm)"
case $PH in
kernel)
  rm -rf $D/krb; mkdir -p $D/krb
  step kernel-rebuild 2472 env ARTIFACT=$B KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krb bash $T/scripts/kernel-rebuild $D/kernel.wat 160 || die kernel-rebuild
  step wat2wasm 600 wat2wasm $W2W $D/kernel.wat -o $D/kernel.wasm || die wat2wasm
  wasm-objdump -x -j Export $D/kernel.wasm > $D/kernel.exports 2>/dev/null
  grep -q '"ks_lowered"' $D/kernel.exports || die "census: the rebuilt kernel.wasm is not K1"
  for e in tally_floor_mark tally_floor_reset tally_store_rel; do grep -q "\"$e\"" $D/kernel.exports || die "rebuilt kernel lacks F2's export $e"; done
  cmp -s $D/kernel.wasm $K/kernel.wasm && die "rebuilt kernel byte-identical to the installed one"
  say "CENSUS ks_lowered (K1): kernel.wasm $(sha $D/kernel.wasm) $(stat -c %s $D/kernel.wasm) B (was $(sha $K/kernel.wasm))"
  cp -a $K/kernel.wasm $D/kernel.cp18.wasm; cp -a $K/runtime.wasm $D/runtime.cp18.wasm; cp -a $D/kernel.wasm $K/kernel.wasm
  step runtime-leg 1200 env KERNEL_KEYSTREAM=1 bash $T/scripts/kernel-module-build runtime || die runtime-leg
  wasm-objdump -x -j Export $K/runtime.wasm > $D/runtime.exports 2>/dev/null; grep -q '"ks_lowered"' $D/runtime.exports || die "census: runtime.wasm not K1"
  say "runtime.wasm $(sha $K/runtime.wasm) (CP18 $(sha $D/runtime.cp18.wasm))"
  say "KERNEL-PHASE-END" ;;
reenc)
  mkdir -p $D/renc
  [ -s $D/renc/kernel-encode.wasm ] || cp "$(cd $T && bash scripts/vs-wasm-leg --tool kernel-encode | tail -1)" $D/renc/kernel-encode.wasm || die "kernel-encode tool"
  for p in boot:vs.kernel.wasm.boot program_runtime:vs.kernel.wasm.program-runtime; do P=${p%%:*}; NS=${p#*:}
    step reenc-$P 2476 bash $VS/specs/fold-fix/cohost-parfuse/tools/reenc.sh $P $NS $T $D/renc || die "reenc $P: $(grep -a DIE $D/renc/reenc-$P.log | tail -1)"
    grep -aq "REENC-DONE $P" $D/renc/reenc-$P.log || die "reenc $P not done"
    N=$T/records/$NS
    say "port $P: tree $(ls $N | wc -l) records · re-encoded $(ls $D/renc/renc-$P/$NS | wc -l)"
    rm -rf $N; cp -a $D/renc/renc-$P/$NS $T/records/ || die "copy port records $P"
  done
  say "REENC-PHASE-END" ;;
harvest)
  F="${P8_HARVEST:-analyzer.vs analyzer_scope.vs core.vs macros.vs wasm/backend.vs jit_wasm.vs jit/runtime_abi.vs}"; A=()
  for f in $F; do A+=("$R/vs/src/vs/$f=src/vs/$f"); done
  step harvest 3600 bash -c 'cd "$1" && shift && python3 vs/toolchain/session-start.py harvest "$@"' _ "$R" "${A[@]}" || die "harvest: $(grep -a '^HARVEST\|^E ' $D/logs/harvest.log | tail -3)"
  grep -a '^HARVEST' $D/logs/harvest.log | cut -c1-300
  say "HARVEST-PHASE-END" ;;
seed)
  S=${P8_SEED:?P8_SEED=<a probe tree>}; [ -d $S/records ] || die "no seed records"
  rm -rf $T/records && cp -a $S/records $T/records || die "seed records"
  cp -a $S/src/vs/kernel/wasm/kernel.wasm $S/src/vs/kernel/wasm/runtime.wasm $K/ || die "seed kernel"
  say "seeded from $S: records $(ls $T/records | wc -l) dirs · kernel $(sha $K/kernel.wasm) · runtime $(sha $K/runtime.wasm)"
  say "SEED-PHASE-END" ;;
check)
  step records-check 600 python3 $T/toolchain/records.py check $T/records
  grep -a '^RECORDS-CHECK:' $D/logs/records-check.log | cut -c1-300
  grep -aq 'stale 0 · doubled 0' $D/logs/records-check.log || { grep -aE 'RECORDS-(STALE|DOUBLED|UNVERIFIED)' $D/logs/records-check.log | cut -c1-200 | head -12; die "records not clean"; }
  say "CHECK-PHASE-END" ;;
link)
  # no commit: the :direct link reads the records tree from disk, and land reads only SOURCES at its source commit,
  # which are the tip's (db433ce18) unchanged — the probe's differences are records and the kernel/runtime binaries
  rm -rf $D/stream $D/link
  step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$R" "$D/stream" || die linkstream
  step byform-link 3100 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$R" "$D/link" "$D/stream" || die byform-link
  grep -aE 'VALID|ARM-CHECK|unresolved' $D/logs/byform-link.log | tail -4 | cut -c1-240 | sed 's/^/  [link] /'
  say "LINK-PHASE-END" ;;
land)
  step byform-land 1740 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$R" "$D/link" "$(git -C $T rev-parse HEAD)" || die byform-land
  grep -aE 'SPEED-GATE|SYMTAB' $D/logs/byform-land.log | tail -3
  say "probe pair: builder $(sha $D/link/land/valuescript.wasm) core $(sha $D/link/land/valuescript-core.wasm)"
  say "LAND-PHASE-END" ;;
tests)
  P=$D/link/land; export VALUESCRIPT_PATH=$P/valuescript.wasm VALUESCRIPT_CORE_PATH=$P/valuescript-core.wasm
  step self-test 1200 bash -c 'cd "$1" && scripts/vs-wasm-leg --self-test' _ "$T"
  grep -aE 'core link|breadcrumb|SELF-TEST' $D/logs/self-test.log | tail -6 | cut -c1-240
  for t in ${P8_TESTS:-door_tuple with_redefs_reaches_callers analyzer_nonascii_name qualified_macro_heads pscr_agg pkt_a2_numbers}; do
    step test-$t 1800 bash -c 'cd "$1" && bin/vs test "test/vs/$2_test.vs"' _ "$T" "$t"
    grep -aE 'VS-TEST|FAIL|ERROR' $D/logs/test-$t.log | tail -6 | cut -c1-240 | sed "s/^/  [$t] /"
  done
  say "TESTS-PHASE-END" ;;
chain)
  for p in ${P8_PHASES:-kernel reenc harvest check link land tests}; do bash "$0" "$D" $p || die "chain stopped at phase $p"; done
  say "CHAIN-END" ;;
*) die "unknown phase $PH" ;;
esac
