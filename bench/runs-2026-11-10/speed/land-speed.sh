#!/usr/bin/env bash
# land-speed.sh — the vanilla speed unit (CHANGE-LIST.md items A-D + D56/D60 + pins): <phase> = harvest | link | land |
# tests. Runs on coord/integration in /home/user/wt/integ after speed/u1 is fast-forwarded into it. Every heavy step is
# bounded at 2x its prices.tsv row; any red stops before the next phase (procedure §3: fix at the producer, relink).
#   harvest  static gates → mint core.vs, macros.vs, analyzer.vs serially into a records copy → copy-in → check → commit
#   link     linkstream → byform-link → the candidate gate (vanilla 500k CORRECT + fold below the old pair's, agg-fire /
#            agg-consts :all-pass, the new pins on the candidate, the D56 mesh pin) — stops before the land on any red
#   land     byform-land over the same link → the nine files → checks → commit → push
#   tests    G2's named tests and the mesh rows on the landed tree
set -u
PH=${1:?phase: harvest|link|land|tests}
S=/tmp/claude-0/-home-user/0194aa4f-6eb4-5759-8933-3c73db4afd78/scratchpad; L=$S/landing; LOCK=$S/build.lock; F=$L/speed/land
W=/home/user/wt/integ; V=$W/vs; BLD=$V/src/vs/kernel/wasm/valuescript.wasm; C=$L/speed/rec/records; LK=$L/speed/link; ST=$L/speed/stream
K=$L/speed/cand; D=$L/bench/data; WANT=f43829e4791bc3f2; P=$V/bench/runs-2026-11-06/u2/u2.2-plan/lanes/lagg-probes
MESH=$V/term/hosts/wasmtime/vs-mesh; G0=$L/speed/g0
export TMPDIR=$L/tmp; mkdir -p $TMPDIR $L/logs $F; unset VALUESCRIPT_PATH VALUESCRIPT_CORE_PATH ARTIFACT
WT=(timeout 600 wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)
# the tests the change names (CHANGE-LIST §8 G2) — NEW are this unit's pins, OLD the existing ones it must keep green
NEW_TESTS=(split_lines_contract_test partition_all_window_test subs_call_route_test agg_stage_splice_test swap_non_atom_pin_test)
OLD_TESTS=(clojure_string_test line_view_test line_range_seq_test bytewin_test pkt_a1_values_test numerics_strings_test
  pkt_a6a_string_test core_fn_arity_test nth_errors_test fold_fusion_test partition_all_slice_test pmap_release_test
  pscr_run_reuse_test pscr_log_growth_test pscr_large_key_test pscr_promote_pad_test collate_a4a3dsl_test
  hi_repl_vocab_current_test)
ROWS=(d56-unpinned-peek-race d54-var-intern-race l07-atom-swap-contention-converges u22-lv-concurrent-nth f5-mesh-pscr-flat)
ts(){ TZ=America/New_York date '+%H:%M:%S ET'; }
say(){ echo "RUN $* ($(ts))"; }
stop(){ say "STOP $*"; exit 1; }
G(){ git -C $W "$@"; }
push(){ local i d=2; for i in 1 2 3 4 5; do G push -q origin coord/integration && { say "pushed $(G rev-parse --short=13 HEAD)"; return 0; }; sleep $d; d=$((d*2)); done; stop "push failed"; }
foot(){ echo; echo "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"; echo "Claude-Session: https://claude.ai/code/session_01SZEb4EjX8PgYRKiYAmcvHp"; }
commit(){ local f=$L/msg-speed-$PH.txt; { echo "$1"; echo; echo "$2"; foot; } > $f; G commit -q -F $f || stop "commit"; say "committed $(G rev-parse --short=13 HEAD)"; push; }
el(){ awk -v a=$1 -v b=$2 'BEGIN{printf "%.3f", b-a}'; }
lk(){ flock -w 1500 $LOCK "$@"; }
hash(){ grep -E '^[{]|^stations=' $1 | sha256sum | cut -c1-16; }
vtest(){ # <vs-root> <test> <logtag>: one named test, judged by its own PASS/FAIL lines
  ( cd $1 && VS_COMPILE_CACHE=0 VS_TEST_TIMEOUT=300 timeout 900 bin/vs test -v $2 ) > $L/logs/speed-$3-$2.out 2>&1
  local r=$(grep -E '^[[:space:]]*(PASS|FAIL|WALLED)' $L/logs/speed-$3-$2.out | sed 's/^ *//' | cut -c1-110 | tr '\n' ' ')
  echo "TEST $2: ${r:-NO VERDICT LINE: $(tail -c 160 $L/logs/speed-$3-$2.out | tr '\n' ' ')}"
  grep -qE '^[[:space:]]*FAIL|WALLED' $L/logs/speed-$3-$2.out && return 1; [ -n "$r" ]; }

say "$PH START HEAD $(G rev-parse --short=13 HEAD) builder $(sha256sum < $BLD | cut -c1-16) load $(cut -d' ' -f1-3 /proc/loadavg)"
case $PH in
harvest)
  ( cd $W && bash vs/scripts/check-procedure-current ) 2>&1 | tail -1 | grep -q CURRENT || stop "check-procedure-current is not CURRENT"
  ( cd $W && python3 -I vs/scripts/check-member-arity vs/src/vs ) > $L/logs/speed-member-arity.log 2>&1 || stop "check-member-arity ($L/logs/speed-member-arity.log)"
  # the O8 gates exactly as scripts/pre-commit-gates:57-58 runs them (python, from the repository root)
  ( cd $W && timeout 600 python3 -I vs/scripts/check-lowering-surface ) > $L/logs/speed-check-lowering-surface.log 2>&1; rc=$?
  say "check-lowering-surface rc=$rc $(grep -E 'LOWERING-SURFACE RESULT' $L/logs/speed-check-lowering-surface.log | cut -c1-160)"; [ $rc = 0 ] || stop "check-lowering-surface"
  ( cd $W && timeout 600 python3 -I vs/scripts/check-compiler-lints --quiet-warn vs/src/vs vs/src/vs/jit vs/src/vs/wasm ) > $L/logs/speed-check-compiler-lints.log 2>&1; rc=$?
  say "check-compiler-lints rc=$rc $(tail -1 $L/logs/speed-check-compiler-lints.log | cut -c1-160)"; [ $rc = 0 ] || stop "check-compiler-lints"
  ( cd $V && python3 -I scripts/check-import-dag ) > $L/logs/speed-import-dag.log 2>&1 || stop "check-import-dag"
  rm -rf $L/speed/rec; mkdir -p $L/speed/rec; cp -a $V/records $C
  for f in ${MINT_FILES:-core macros analyzer}; do   # analyzer last: its log carries the copy's RECORDS-CHECK
    t0=$EPOCHREALTIME
    ( cd $W && lk timeout 469 python3 -I $V/toolchain/mint-records $L/mint/speed-$f $C --builder $BLD --serial --into-existing $V/src/vs/$f.vs=src/vs/$f.vs ) > $L/logs/mint-speed-$f.log 2>&1
    say "mint $f wall=$(el $t0 $EPOCHREALTIME)s"
    grep -E '^(SERIAL|RECORDS-WRITE|RECORDS-CHANGED|RECORDS-CHECK:)' $L/logs/mint-speed-$f.log | head -24 | cut -c1-160
    grep -q '^RECORDS-WRITE' $L/logs/mint-speed-$f.log || { grep -rhE '^E [0-9]' $L/mint/speed-$f 2>/dev/null | head -3; stop "mint $f wrote no records"; }
  done
  grep -qE '^RECORDS-CHECK: .*stale 0 · doubled 0' $L/logs/mint-speed-analyzer.log || stop "minted copy not stale 0"
  rm -rf $V/records.pre; mv $V/records $V/records.pre && cp -a $C $V/records || stop "copy-in"
  diff -rq $C $V/records > /dev/null || stop "copy-in differs"; rm -rf $V/records.pre
  ( cd $W && python3 -I vs/toolchain/records.py check vs/records ) > $L/logs/check-speed.log 2>&1
  grep -E '^RECORDS-CHECK' $L/logs/check-speed.log | cut -c1-200
  grep -qE '^RECORDS-CHECK: .*stale 0 · doubled 0' $L/logs/check-speed.log || stop "live tree not stale 0"
  G add -A -- vs/records
  commit "vs/records: core.vs, macros.vs, analyzer.vs minted for the vanilla speed unit (builder $(sha256sum < $BLD | cut -c1-8))" "$(grep -hE '^(SERIAL|RECORDS-WRITE|RECORDS-CHECK:)' $L/logs/mint-speed-core.log $L/logs/mint-speed-macros.log $L/logs/mint-speed-analyzer.log | cut -c1-160)"
  ;;
link)
  rm -rf $LK $ST; mkdir -p $LK $ST
  ( cd $W && python3 -I vs/toolchain/records.py linkstream vs/records $ST ) > $L/logs/speed-linkstream.log 2>&1 || stop "linkstream"
  t0=$EPOCHREALTIME; ( cd $W && lk timeout 996 bash vs/toolchain/byform-link $LK $ST ) > $L/logs/speed-link.log 2>&1; rc=$?
  grep -E 'UNRESOLVED-CALLEES|ARM-CHECK|byform VALID|FATAL' $L/logs/speed-link.log | head -6 | cut -c1-200
  say "byform-link rc=$rc wall=$(el $t0 $EPOCHREALTIME)s"; [ $rc = 0 ] && [ -s $LK/byform.wasm ] || stop "byform-link"
  rm -rf $K; mkdir -p $K/vs
  ( cd $V && cp -a bin scripts src toolchain term test wasm-threads bench package.json $K/vs/ ) || stop "candidate copy"
  for x in wasm symtab names; do cp $LK/byform.$x $K/vs/src/vs/kernel/wasm/valuescript.$x; done
  say "candidate builder $(sha256sum < $K/vs/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16)"
  cp $V/bench/1brc/vanilla_1brc.vs $F/van.vs; cp $P/agg-fire.vs $F/fire.vs; cp $P/agg-consts.vs $F/consts.vs
  t0=$EPOCHREALTIME; ( cd $F && VS_F5_TRACE=1 VS_COMPILE_CACHE=0 timeout 900 $K/vs/bin/vs compile van.vs -o van.wasm ) > $F/van.log 2>&1; rc=$?
  helper=$(awk '{print $NF}' $F/van.names 2>/dev/null | grep -cx 'vanilla-1brc/add-row__agg')
  say "vanilla compile rc=$rc wall=$(el $t0 $EPOCHREALTIME)s add-row__agg names=$helper"; [ $rc = 0 ] || stop "vanilla compile"
  oldfold=; newfold=; bad=0
  for i in 1 2; do  # old (G0, the installed pair's build) and new, interleaved
    "${WT[@]}" --dir $D::/ $G0/vanilla.wasm /v500k.txt 250000 phases > $F/old$i.out 2>/dev/null
    "${WT[@]}" --dir $D::/ $F/van.wasm /v500k.txt 250000 phases > $F/new$i.out 2> $F/new$i.err; rc=$?
    o=$(grep -o 'fold-ms [0-9]*' $F/old$i.out | awk '{print $2}'); n=$(grep -o 'fold-ms [0-9]*' $F/new$i.out | awk '{print $2}')
    say "pair $i: old $(hash $F/old$i.out) $(grep MAIN $F/old$i.out | cut -c1-90) | new rc=$rc $(hash $F/new$i.out) $(grep MAIN $F/new$i.out | cut -c1-90) err=[$(head -c 160 $F/new$i.err | tr '\n' ' ')]"
    [ "$(hash $F/new$i.out)" = $WANT ] || bad=1
    [ -n "$n" ] && [ -n "$o" ] && [ "$n" -lt "$o" ] || bad=1; done
  ( cd $F && VS_F5_TRACE=1 VS_COMPILE_CACHE=0 timeout 600 $K/vs/bin/vs compile fire.vs -o fire.wasm ) > $F/fire.log 2>&1; frc=$?
  "${WT[@]}" $F/fire.wasm > $F/fire.out 2> $F/fire.err; say "agg-fire compile rc=$frc run out=[$(head -c 160 $F/fire.out | tr '\n' ' ')]"
  ( cd $F && VS_F5_TRACE=1 VS_COMPILE_CACHE=0 timeout 600 $K/vs/bin/vs compile consts.vs -o consts.wasm ) > $F/consts.log 2>&1; crc=$?
  [ $crc = 0 ] && "${WT[@]}" $F/consts.wasm > $F/consts.out 2> $F/consts.err; say "agg-consts compile rc=$crc out=[$(head -c 120 $F/consts.out 2>/dev/null | tr '\n' ' ')]"
  nbad=0; for t in "${NEW_TESTS[@]}"; do vtest $K/vs $t cand || nbad=$((nbad+1)); done
  # O6.2's splice is off by default (macros.vs f5-splice-on?): the stage-splice pin again with VS_F5_SPLICE=1, so its
  # answer rows compare SPLICED sites with the no-fuse oracle too
  ( cd $K/vs && VS_F5_SPLICE=1 VS_COMPILE_CACHE=0 VS_TEST_TIMEOUT=300 timeout 900 bin/vs test -v agg_stage_splice_test ) > $L/logs/speed-cand-splice-on.out 2>&1
  r=$(grep -E '^[[:space:]]*(PASS|FAIL|WALLED)' $L/logs/speed-cand-splice-on.out | sed 's/^ *//' | cut -c1-110 | tr '\n' ' ')
  echo "TEST agg_stage_splice_test (VS_F5_SPLICE=1, recorded — the splice does not ship on): ${r:-NO VERDICT LINE}"
  # D's own delta, recorded (not a gate): vanilla compiled with the splice on, one run beside the gate's
  ( cd $F && VS_F5_SPLICE=1 VS_COMPILE_CACHE=0 timeout 900 $K/vs/bin/vs compile van.vs -o van-splice.wasm ) > $F/van-splice.log 2>&1 \
    && { "${WT[@]}" --dir $D::/ $F/van-splice.wasm /v500k.txt 250000 phases > $F/van-splice.out 2>/dev/null; say "vanilla VS_F5_SPLICE=1 (recorded): $(hash $F/van-splice.out) $(grep MAIN $F/van-splice.out | cut -c1-90)"; }
  ( cd $K/vs && timeout 1200 python3 wasm-threads/tests/run.py --host wasmtime --workdir $F/rows --only d56-unpinned-peek-race ) > $L/logs/speed-cand-d56.log 2>&1
  say "candidate d56 row: $(grep -E 'PASS|FAIL|XFAIL|XPASS|ERROR' $L/logs/speed-cand-d56.log | tail -2 | cut -c1-200 | tr '\n' ' ')"
  [ "$helper" -ge 1 ] || stop "add-row__agg not in vanilla's names"
  [ $bad = 0 ] || stop "vanilla: a WRONG hash or a fold not below the old pair's — not landing"
  grep -q ':all-pass' $F/fire.out || stop "agg-fire not :all-pass — not landing"
  [ $crc = 0 ] && grep -q ':all-pass' $F/consts.out || stop "agg-consts — not landing"
  [ $nbad = 0 ] || stop "$nbad new pin(s) red on the candidate — not landing"
  grep -qE 'PASS.*d56-unpinned-peek-race|d56-unpinned-peek-race.*PASS' $L/logs/speed-cand-d56.log || stop "the D56 mesh pin is not PASS on the candidate"
  say "CANDIDATE GATE PASS"
  ;;
land)
  [ -s $LK/byform.wasm ] || stop "no link work at $LK"
  SRC=$(G rev-parse HEAD)
  t0=$EPOCHREALTIME; ( cd $W && lk timeout 870 bash vs/toolchain/byform-land $LK $SRC ) > $L/logs/speed-land.log 2>&1; rc=$?
  grep -E 'SPEED-GATE' $L/logs/speed-land.log | head -2 | cut -c1-200; say "byform-land rc=$rc wall=$(el $t0 $EPOCHREALTIME)s"
  [ $rc = 0 ] && [ -s $LK/land/valuescript-core.wasm ] || stop "byform-land (logs/speed-land.log) — diagnose by the 2026-11-06 method before any re-run"
  for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules; do
    cp $LK/land/$f $V/src/vs/kernel/wasm/$f; echo "  $(sha256sum < $V/src/vs/kernel/wasm/$f | cut -c1-16) $f"; done
  ( cd $W && bash vs/scripts/check-unresolved-callees ) 2>&1 | grep -E '^UNRESOLVED-CALLEES' | head -2
  ( cd $V && python3 -I scripts/check-import-dag ) 2>&1 | grep -E 'IMPORT-DAG: the memory' | cut -c1-160
  ( cd $W && python3 -I vs/toolchain/records.py check vs/records ) 2>&1 | grep -E '^RECORDS-CHECK:' | cut -c1-120
  G add -u -- vs
  commit "the landed pair for the vanilla speed unit (split-lines kernel row, subs call route, O2.2 indexed chunks, O6.2 F5-site splice, D56/D60 pinned reads; byform-link + byform-land)" "$(grep -E 'SPEED-GATE' $L/logs/speed-land.log | head -1)
candidate: vanilla 500k CORRECT, fold below the previous pair's in both interleaved pairs; agg-fire and agg-consts :all-pass; new pins and the D56 mesh pin PASS"
  ;;
recheck)
  # the candidate after test/tooling-only fixes (no corpus change, so no re-mint or relink): its copies refreshed
  [ -s $K/vs/src/vs/kernel/wasm/valuescript.wasm ] || stop "no candidate at $K"
  cp $V/scripts/vs-wasm-leg $K/vs/scripts/vs-wasm-leg && cp $V/test/vs/agg_stage_splice_test.vs $K/vs/test/vs/ || stop "refresh"
  say "candidate builder $(sha256sum < $K/vs/src/vs/kernel/wasm/valuescript.wasm | cut -c1-16) (refreshed: vs-wasm-leg, agg_stage_splice_test)"
  nbad=0; for t in "${NEW_TESTS[@]}"; do vtest $K/vs $t recheck || nbad=$((nbad+1)); done
  ( cd $K/vs && VS_F5_SPLICE=1 VS_COMPILE_CACHE=0 VS_TEST_TIMEOUT=300 timeout 900 bin/vs test -v agg_stage_splice_test ) > $L/logs/speed-recheck-splice-on.out 2>&1
  echo "TEST agg_stage_splice_test (VS_F5_SPLICE=1, recorded): $(grep -E '^[[:space:]]*(PASS|FAIL|WALLED)' $L/logs/speed-recheck-splice-on.out | sed 's/^ *//' | cut -c1-110 | tr '\n' ' ')"
  # D's own delta, recorded: vanilla compiled with the splice on and off, interleaved, two pairs
  ( cd $F && VS_F5_SPLICE=1 VS_COMPILE_CACHE=0 timeout 900 $K/vs/bin/vs compile van.vs -o van-splice.wasm ) > $F/van-splice.log 2>&1
  say "splice-on vanilla compile rc=$? (VS_F5_SPLICE reaches the guest now: $(grep -c 'VS_F5_SPLICE' $K/vs/scripts/vs-wasm-leg) mentions in the leg)"
  for i in 1 2; do
    "${WT[@]}" --dir $D::/ $F/van.wasm /v500k.txt 250000 phases > $F/off$i.out 2>/dev/null
    "${WT[@]}" --dir $D::/ $F/van-splice.wasm /v500k.txt 250000 phases > $F/on$i.out 2>/dev/null
    say "D delta pair $i: off $(hash $F/off$i.out) $(grep -o 'fold-ms [0-9]*' $F/off$i.out) | on $(hash $F/on$i.out) $(grep -o 'fold-ms [0-9]*' $F/on$i.out)"; done
  [ $nbad = 0 ] || stop "$nbad new pin(s) red on the candidate — not landing"
  say "CANDIDATE RECHECK PASS"
  ;;
tests)
  nbad=0
  for t in "${NEW_TESTS[@]}" "${OLD_TESTS[@]}"; do vtest $V $t landed || nbad=$((nbad+1)); done
  say "named tests: $nbad red"
  # the REPL interprets the analyzer's output through vs.repl.vocab: B's two rows (A+B report; repl/README.md:99)
  ( cd $W && VS_TEST_DIR=vs/repl/test VS_COMPILE_CACHE=0 VS_TEST_TIMEOUT=300 timeout 1500 vs/bin/vs test -v session_test output_test ) > $L/logs/speed-repl-tests.out 2>&1
  say "REPL suite (session, output): $(grep -E '^[[:space:]]*(PASS|FAIL|WALLED)|VS-TEST:' $L/logs/speed-repl-tests.out | sed 's/^ *//' | cut -c1-110 | tr '\n' ' ')"
  ( cd $W && timeout 2400 python3 vs/wasm-threads/tests/run.py --host wasmtime --workdir $F/rows-landed --only "${ROWS[@]}" ) > $L/logs/speed-rows.log 2>&1
  say "run.py rows:"; grep -E 'PASS|FAIL|XFAIL|XPASS|ERROR' $L/logs/speed-rows.log | tail -12 | cut -c1-200
  ;;
*) stop "unknown phase $PH";;
esac
say "$PH DONE HEAD $(G rev-parse --short=13 HEAD) builder $(sha256sum < $BLD | cut -c1-16)"
