#!/bin/bash
# k1-guard.sh — c-speed U2.0 product 4 (brief §4 U2.0 item 4: "u2/k1-guard.sh"): K1's guard as one script, run on a pair.
# Tooling (bash + inline python3), not product code. Written 2026-11-06 3:12 PM ET at 39cf8f9a2 on claude/vs-1brc-o4c.
#
# WHAT IT GUARDS. docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md:713-728 (§3 K1, "The guard"): K1's producer
# fix (i) must not reopen the 2026-10-28 lazy-carrier custody use-after-free — vs/src/vs/kernel/wasm/tally.vs:1569-1578, the
# WIDENED arm of tally_store ("an uncounted, unlogged container's store holds what it names, logged or not"). That defect's
# death point "wandered run to run" (tally.vs:1573-1574), so one passing run proves nothing: EVERY ITEM RUNS 3 TIMES AND ALL
# 3 MUST AGREE (the same verdict and the same key: the ok lines, the fragment bytes, the summary line). The brief's list
# (:719-728), each an item below:
#   l06-mesh         python3 vs/wasm-threads/tests/run.py --only l06-c1-par-equals-serial-mesh  (the U4 reproducer named at
#                    tally.vs:1563-1564: l06-c1 `cat` at 10,000 elements on the mesh; run.py:1488-1522 compares the serial run
#                    with --workers 2 and 4 line by line, with timeouts 600 s each, run.py:1496-1498)
#   l06-serial       the same program on one thread — `bash scripts/vs-wasm-leg --cli run <prog>` — at 1,025 and at 10,000
#                    elements AS THE PROGRAM TAKES THEM: progs/l06_par_equals_serial.vs:17 `(def sizes [1 2 1023 1024 1025 10000])`
#                    and :29 the `cat` case; the artifact binds no *command-line-args* (vs-wasm-leg --help: "An extra program
#                    argument would be read AS THE PATH"), so the one run covers both sizes and this item prints three GUARD
#                    lines from the same 3 runs: cat@1025, cat@10000, and every case line. (Under plain wasmtime the serial
#                    future runs as a unit — tally.vs:1563-1564's second reproducer.)
#   ab-lazy-collect-locals   the eager-realisation A/B the tally comment cites (tally.vs:1569-1574) — see A/B below.
#   tally-t1-t9      python3 vs/wasm-threads/tests/kernel_direct_tally.py --kernel K --pr P t1 t2 … t9  (tests selected by
#                    function-name prefix, kernel_direct_tally.py:920; T1-T9 are t1_zero_copy … t9_exact, :195-451)
#   refused-hold     python3 vs/wasm-threads/tests/kernel_direct_refused_hold.py <kernel.wasm>  (:24-25 usage, :190 summary)
#   carry-custody    vs test carry_custody_test     (vs/test/vs/carry_custody_test.vs; pattern = ERE over the path, vs-wasm-leg:219)
#   swap-escape      vs test swap_escape_test       (vs/test/vs/swap_escape_test.vs)
#   lazy-carrier-custody-long   vs test lazy_carrier_custody_long_test — THE PLACEHOLDER: the deftest U2.1 adds (brief :722-724,
#                    :1058); PENDING until a file of that name is under vs/test, then run 3 of 3 like the others.
#   kernel-rebuild   "the kernel-rebuild itself completing" (brief :728): read from --rebuild-dir, or run with --rebuild.
#
# USAGE
#   bash vs/bench/runs-2026-11-06/u2/k1-guard.sh <pair-dir> [options]
#     <pair-dir>         the pair under test: valuescript.wasm (+ valuescript-core.wasm and the other landed files —
#                        vs/docs/procedure.md:108 "the nine landed files": valuescript{,-core}.{wasm,manifest.json,names,symtab}
#                        + valuescript-core.modules). Exported as VALUESCRIPT_PATH / VALUESCRIPT_CORE_PATH (vs-wasm-leg:413-415;
#                        run.py:56 reads VALUESCRIPT_PATH for its compiles). Without the core + its manifest the compiles do
#                        not link over the core (vs-wasm-leg core_usable, :418-424) and run slower.
#     --rebuild-dir <W>  the KERNEL_REBUILD_DIR of the unit's own kernel-rebuild (procedure.md §3 names it; brief §0.2: the lane
#                        runs kernel-rebuild where a kernel source changed). The A/B runs its fragments in it (it needs the linked
#                        driver W/vs-to-wat.wasm, kernel-rebuild:72-74) and the kernel-rebuild item reads its completion.
#     --rebuild          run `KERNEL_KEYSTREAM=1 scripts/kernel-rebuild <out>/kernel.wat` here first, in <out>/krb (prices.tsv:14,
#                        kernel-rebuild 1,236 s; killed at 2x = 2,472 s, the two-times stop), assemble it with wat2wasm (the line of
#                        kernel-provenance.json kernel.builtFrom.method), and use that kernel for the rigs unless --kernel says.
#     --rebuild-out <wat>   with --rebuild-dir: the wat that rebuild wrote, validated by wat2wasm as part of the item.
#     --kernel <K>       the kernel.wasm for the kernel-direct rigs.  Precedence without it: <pair-dir>/kernel.wasm, then the
#                        --rebuild output, then vs/src/vs/kernel/wasm/kernel.wasm (the installed kernel).
#     --pr <P>           the program-runtime module for tally-t1-t9 (the rig drives program_runtime.vs's rows, kernel_direct_tally.py
#                        :5-9). Precedence without it: <pair-dir>/program-runtime.wasm, then <pair-dir>/program-runtime.wat
#                        assembled (the rigs' line: wat2wasm --enable-threads --enable-exceptions --enable-multi-memory,
#                        kernel_direct_pin_retire_threads.py:481-482), then vs/.work/bake-cut/wat/program-runtime.wasm — the
#                        port module THE LAST byform-link ON THIS BOX assembled (bake-cut:9-14; its mtime is printed: it is the
#                        unit's own only right after the unit's probe-pair link), else tally-t1-t9 FAILs "no program-runtime".
#                        NOTE kernel_direct_tally.py reads runtime.wasm from the tree's kernel dir, not from an argument
#                        (kernel_direct_tally.py:919 `spike.RUNTIME = KDIR/runtime.wasm`); its sha is printed on the line.
#     --only <a,b,…>     run only these items (the names above)
#     --allow-pending    exit 0 although an item is PENDING (default: the guard is complete only whole, so PENDING fails it)
#     --out <dir>        logs and scratch (default ${TMPDIR:-/tmp}/k1-guard-<pair id>-<stamp>); every run's log is <out>/<item>-<i>.log
#     --dry-run          print every command (DRY lines) and run nothing
#   Environment: WASMTIME_DIR (prepended to PATH when `wasmtime` is not on it — the box's CLI is wasmtime 45.0.1, the one
#   vs-wasm-leg and run.py:207 invoke by name; vs-mesh and the rigs use the python `wasmtime` package, 50.0.1 here);
#   K1_GUARD_AB_BODY (the A/B body's name; default below); K1_GUARD_MAX_LOAD (forwarded to run.py as --max-load when set:
#   run.py:1773-1774 — it only makes a TIMING test refuse to judge, run.py:553-566; l06-c1 is a C-category correctness test,
#   so by default nothing is passed and the load is only printed).
#
# THE A/B (ab-lazy-collect-locals). The comment (tally.vs:1569-1574): "the kernel rebuild dies at eval_ir — emit:fn's dedup
# loop lazily realizes collect-locals (~10,250 visits, 669 locals) and partway through, a force-store into an uncounted,
# unlogged LZSQ carrier (program_runtime.vs cv_lzhead) stored a realized value no arm held; the next realization step read it
# freed … (scope-chunk-diagnosis-2026-10-28.md; the eager-realization A/B completes 3/3)". The site is
# vs/src/vs/wasm/transpile.vs:3819 `all-locals (collect-locals body)` (emit :fn, the dedup loop :3820-3830) over
# collect-locals :4540-4575, a lazy concat/mapcat walk. docs/build-system/08-lineage-and-compatibility.md:74-79 records the
# A/B as "eager 3/3, lazy 6/6 die" on claude/scope-chunk-diagnosis @ 98d39e86676 — NOT IN THIS REPOSITORY (`git cat-file -t
# 98d39e86676` fails here, 2026-11-06), and the diagnosis document is not in the tree (brief :725-726). So the command below is
# RECONSTRUCTED from the comment and from scripts/kernel-rebuild's own steps, not copied from the diagnosis:
#   the A arm (lazy, the shipped transpile.vs) = the kernel rebuild's transpile of ONE body through its linked driver
#   (kernel-rebuild:100, the one-body window):
#     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir W::/ W/vs-to-wat.wasm \
#       k1-guard-ab-<i>.txt fns <b> 1 --light --keystream
#   and, when the rebuild queued that body for the skeleton driver (W/fns-<b>-1.txt.failed and W/big/vs-to-wat-big.wasm
#   exist, kernel-rebuild:103-106, 118-141), the big driver's line (:138):
#     … W/big/vs-to-wat-big.wasm k1-guard-ab-<i>.txt skeleton.txt <b> 1 k1-guard-big-src.vs --keystream
#   <b> is the body's index among the skeleton's `(wasm/defn` items (kernel-rebuild:131-133's own mapping). PASS = rc 0, the
#   fragment written (and its .ops for the window driver, as kernel-rebuild:101 requires); the 3 fragments byte-identical.
#   THE BODY: `eval_ir` when the skeleton has it. IT DOES NOT TODAY — eval.vs is no longer a kernel source (`ls
#   vs/src/vs/kernel/wasm` has no eval.vs; `grep -rn '(wasm/defn eval_ir' vs/src/vs/kernel` finds nothing, 2026-11-06; the last
#   rebuild's provenance reads "13 windows, 0 splits", so no body took the big path). The stand-in is the body of THIS kernel
#   with the most let-bound locals, found at run time by the census below over the skeleton's defns (measured 2026-11-06 on the
#   tree's sources, approximate token census: eve_hamt_util__xxh3_len_9to16, 624 locals, eve_hamt_util.vs; eval_ir had 669).
#   K1_GUARD_AB_BODY names another. The B arm (eager realization) was the diagnosis's control: it needs an edit of
#   transpile.vs, which this lane may not make, and the fixed kernel's bar is the A arm completing 3 of 3; B is NOT RUN.
#
# OUTPUT. One `GUARD: <item> PASS|FAIL|PENDING|DRY <k>-of-3 <detail>` line per item (kernel-rebuild: 1-of-1), then
# `K1-GUARD: pass=P fail=F pending=N dry=D items=M pair=<id> kernel=<sha16> pr=<sha16> runtime=<sha16> out=<dir>`; exit 0 only
# when fail=0 and pending=0 (or --allow-pending), never on a dry run. Every line is also appended to <out>/guard.log. Times ET.
#
# VERIFIED 2026-11-06 (3:12 PM ET, pair 3261508d85821993 installed, the box measuring benches — rule: no builds, no suites):
#   - `bash -n` of this file; `--dry-run` over the installed pair dir (8 DRY + 3 PENDING lines, every command printed, nothing
#     run); `--dry-run --rebuild-dir <stub dir>` with a stub driver + a 3-defn stub skeleton: the A/B chose body index 1
#     eve_hamt_util__xxh3_len_9to16 (the census: 624 locals, 113,081 B) and printed its fragment command; the 3-of-3 plumbing
#     (guard3 / settle3 / verdict / pending / want) sourced and driven by stub items: PASS 3-of-3, FAIL 2-of-3, agree=no on
#     differing keys; the l06 serial and mesh line regexes checked against synthetic logs.
#   - kernel_direct_refused_hold.py once, on vs/src/vs/kernel/wasm/kernel.wasm (sha 66390dd728ff6593): KERNEL-REFUSED-HOLD
#     5/5 PASS, rc 0, 1,127 ms wall (the invocation this script makes).
#   - `vs test --list carry_custody_test` / `swap_escape_test`: one file each; `--list lazy_carrier_custody_long_test`:
#     "files=0 … no .vs test file matched", rc 1 (the placeholder's PENDING condition).
#   - kernel_direct_tally.py --help: its imports (spike, kernel_direct_pin_retire_threads) resolve; --kernel/--pr are its options.
#   - wasmtime 45.0.1 CLI (not on PATH by default: WASMTIME_DIR), wat2wasm in <repo>/node_modules/.bin, python wasmtime 50.0.1.
#   - vs/.work/bake-cut/wat/program-runtime.wasm exists (sha b2f854f873546bcb, mtime 2026-11-06 2:20 PM ET) — written AFTER the
#     installed pair's relink (land.log 1:24 PM ET, valuescript.wasm installed 1:37 PM ET): the last link on this box, not
#     provably the installed pair's. Hence the --pr precedence and the WARN line.
# NOT RUN (the box is measuring; these are minutes each): l06-mesh, l06-serial, the vs tests, tally-t1-t9, the A/B fragment,
#   the kernel-rebuild. Their invocations are read from the sources cited above, not executed. Their walls are unknown until
#   measured; the bounds below are run.py's own (600 s a run) or generous caps, never a price.
set -u -o pipefail

U2=$(cd "$(dirname "$0")" && pwd); VS=$(cd "$U2/../../.." && pwd); REPO=$(cd "$VS/.." && pwd)
KDIR=$VS/src/vs/kernel/wasm
usage() { sed -n '/^# USAGE/,/^# THE A\/B/p' "$0" | sed '$d'; }
[ $# -ge 1 ] || { usage >&2; exit 2; }
case "$1" in -h|--help) usage; exit 0;; esac
PAIR=$(cd "$1" 2>/dev/null && pwd) || { echo "k1-guard: no such pair dir: $1" >&2; exit 2; }; shift
W=""; REBUILD=0; REBUILD_OUT=""; KERNEL=""; PR=""; ONLY=""; ALLOW_PENDING=0; OUT=""; DRY=0
while [ $# -gt 0 ]; do case "$1" in
  --rebuild-dir) W=$(cd "$2" && pwd) || exit 2; shift 2;;
  --rebuild) REBUILD=1; shift;;
  --rebuild-out) REBUILD_OUT=$2; shift 2;;
  --kernel) KERNEL=$2; shift 2;;
  --pr) PR=$2; shift 2;;
  --only) ONLY=,$2,; shift 2;;
  --allow-pending) ALLOW_PENDING=1; shift;;
  --out) OUT=$2; shift 2;;
  --dry-run) DRY=1; shift;;
  *) echo "k1-guard: unknown option $1" >&2; usage >&2; exit 2;;
esac; done

# the pair (VALUESCRIPT_PATH / VALUESCRIPT_CORE_PATH: vs-wasm-leg:413-415; run.py:56)
[ -s "$PAIR/valuescript.wasm" ] || { echo "k1-guard: $PAIR has no valuescript.wasm" >&2; exit 2; }
export VALUESCRIPT_PATH=$PAIR/valuescript.wasm VALUESCRIPT_CORE_PATH=$PAIR/valuescript-core.wasm
PAIRID=$(sha256sum < "$VALUESCRIPT_PATH" | cut -c1-16)
# tools on PATH: the wasmtime CLI (vs-wasm-leg:480 `wasmtime` by name; run.py:207 likewise), wabt's wat2wasm (the rigs)
export PATH=$REPO/node_modules/.bin:$PATH
command -v wasmtime >/dev/null 2>&1 || { [ -n "${WASMTIME_DIR:-}" ] && export PATH=$WASMTIME_DIR:$PATH; }
command -v wasmtime >/dev/null 2>&1 || { echo "k1-guard: wasmtime not on PATH (set WASMTIME_DIR to the dir of the 45.0.1 CLI)" >&2; exit 4; }
command -v wat2wasm >/dev/null 2>&1 || { echo "k1-guard: wat2wasm not on PATH (npm wabt 1.0.39: <repo>/node_modules/.bin)" >&2; exit 4; }
python3 -c 'import wasmtime' 2>/dev/null || { echo "k1-guard: the python wasmtime package is missing (vs-mesh and the rigs need it)" >&2; exit 4; }
STAMP=$(TZ=America/New_York date '+%Y%m%d-%H%M%S')
OUT=${OUT:-${TMPDIR:-/tmp}/k1-guard-$PAIRID-$STAMP}; mkdir -p "$OUT"
WT=(wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864)   # kernel-rebuild:49, vs-wasm-leg's line
KERNEL_KEYSTREAM=${KERNEL_KEYSTREAM:-1}; KSARG=""; [ "$KERNEL_KEYSTREAM" = 1 ] && KSARG="--keystream"   # kernel-rebuild:50-51

ts() { TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET'; }
sha16() { [ -s "$1" ] && sha256sum < "$1" | cut -c1-16 || echo none; }
emit() { printf '%s\n' "$*" | tee -a "$OUT/guard.log"; }
PASSN=0; FAILN=0; PENDN=0; DRYN=0
want() { [ -z "$ONLY" ] || [[ "$ONLY" == *,"$1",* ]]; }
pending() { emit "GUARD: $1 PENDING 0-of-${3:-3} $2"; PENDN=$((PENDN+1)); }   # pending <item> <why> [of: 3]
# xrun <timeout-s> <log> <cmd…>: the command in the current directory, stdout+stderr to the log; rc 124 = the bound
xrun() { local t=$1 log=$2; shift 2; timeout "$t" "$@" > "$log" 2>&1; }
# dry <cmd…>: on --dry-run print the item's result line as DRY and succeed
dry() { [ "$DRY" = 1 ] || return 1; printf 'DRY\t\tcmd: (cd %s && %s)\n' "$PWD" "$*"; }
# settle3 <item> v1 v2 v3 k1 k2 k3 d1 d2 d3: the 3-of-3 rule — three PASS verdicts and one key
settle3() { local item=$1 v1=$2 v2=$3 v3=$4 k1=$5 k2=$6 k3=$7 d1=$8 d2=$9 d3=${10} np=0 agree=yes
  if [ "$v1" = DRY ]; then emit "GUARD: $item DRY 0-of-3 $d1"; DRYN=$((DRYN+1)); return; fi
  for v in "$v1" "$v2" "$v3"; do [ "$v" = PASS ] && np=$((np+1)); done
  { [ "$k1" = "$k2" ] && [ "$k2" = "$k3" ]; } || agree=no
  if [ $np = 3 ] && [ $agree = yes ]; then emit "GUARD: $item PASS 3-of-3 $d1"; PASSN=$((PASSN+1))
  else emit "GUARD: $item FAIL $np-of-3 agree=$agree runs=[$v1 $v2 $v3] 1: $d1 | 2: $d2 | 3: $d3"; FAILN=$((FAILN+1)); fi; }
# guard3 <item> <fn>: fn <i> <log> prints ONE line "<PASS|FAIL|DRY>\t<key>\t<detail>"; run three times, then settle3
guard3() { local item=$1 fn=$2 i line; local -a V=() K=() D=()
  for i in 1 2 3; do
    line=$($fn "$i" "$OUT/$item-$i.log" | tail -1)
    V+=("$(printf '%s' "$line" | cut -f1)"); K+=("$(printf '%s' "$line" | cut -f2)"); D+=("$(printf '%s' "$line" | cut -f3-)")
    [ "${V[$((i-1))]}" = DRY ] && break
  done
  settle3 "$item" "${V[0]}" "${V[1]:-}" "${V[2]:-}" "${K[0]}" "${K[1]:-}" "${K[2]:-}" "${D[0]}" "${D[1]:-}" "${D[2]:-}"; }
# verdict <rc> <got> <want> <detail>: PASS when rc 0 and the summary line is the expected one
verdict() { local rc=$1 got=$2 wantline=$3 detail=$4
  if [ "$rc" = 0 ] && [ "$got" = "$wantline" ]; then printf 'PASS\t%s\t%s\n' "$got" "$detail"
  else printf 'FAIL\t%s\trc=%s got="%s" %s\n' "$got" "$rc" "$got" "$detail"; fi; }

# ── the kernel modules for the rigs (precedence in USAGE) ───────────────────────────────────────────────────────────────
pick_kernel() {
  [ -n "$KERNEL" ] && return
  if [ -s "$PAIR/kernel.wasm" ]; then KERNEL=$PAIR/kernel.wasm
  elif [ -s "$OUT/kernel.wasm" ]; then KERNEL=$OUT/kernel.wasm
  else KERNEL=$KDIR/kernel.wasm; fi; }
PR_NOTE=""
pick_pr() {
  [ -n "$PR" ] && return
  if [ -s "$PAIR/program-runtime.wasm" ]; then PR=$PAIR/program-runtime.wasm
  elif [ -s "$PAIR/program-runtime.wat" ]; then
    PR=$OUT/program-runtime.wasm
    if [ "$DRY" = 1 ]; then emit "DRY: wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $PAIR/program-runtime.wat -o $PR"
    else wat2wasm --enable-threads --enable-exceptions --enable-multi-memory "$PAIR/program-runtime.wat" -o "$PR" > "$OUT/program-runtime.wat2wasm.log" 2>&1 \
      || { emit "WARN: wat2wasm of $PAIR/program-runtime.wat failed (log $OUT/program-runtime.wat2wasm.log)"; PR=""; }; fi
  elif [ -s "$VS/.work/bake-cut/wat/program-runtime.wasm" ]; then
    PR=$VS/.work/bake-cut/wat/program-runtime.wasm
    PR_NOTE="WARN: program-runtime from the LAST byform-link on this box ($PR, mtime $(TZ=America/New_York date -r "$PR" '+%Y-%m-%d %I:%M %p ET')): it is the pair's own only right after the pair's link"
  fi; }

# ── kernel-rebuild (brief :728; 1-of-1) ─────────────────────────────────────────────────────────────────────────────────
item_rebuild() {
  if [ "$REBUILD" = 1 ]; then
    W=$OUT/krb; mkdir -p "$W"
    local cmd=(env KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR="$W" ARTIFACT="$VALUESCRIPT_PATH" bash scripts/kernel-rebuild "$OUT/kernel.wat")
    if [ "$DRY" = 1 ]; then emit "GUARD: kernel-rebuild DRY 0-of-1 cmd: (cd $VS && timeout 2472 ${cmd[*]}); then wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $OUT/kernel.wat -o $OUT/kernel.wasm"; DRYN=$((DRYN+1)); return; fi
    local t0=$EPOCHSECONDS rc rc2=none
    ( cd "$VS" && xrun 2472 "$OUT/kernel-rebuild.log" "${cmd[@]}" ); rc=$?
    if [ $rc = 0 ] && [ -s "$OUT/kernel.wat" ]; then
      wat2wasm --enable-threads --enable-exceptions --enable-multi-memory "$OUT/kernel.wat" -o "$OUT/kernel.wasm" > "$OUT/kernel.wat2wasm.log" 2>&1; rc2=$?; fi
    if [ $rc = 0 ] && [ "$rc2" = 0 ]; then
      emit "GUARD: kernel-rebuild PASS 1-of-1 rc=0 wall=$((EPOCHSECONDS-t0))s $(grep -E '^kernel-rebuild: wrote' "$OUT/kernel-rebuild.log" | tail -1) kernel.wasm=$(sha16 "$OUT/kernel.wasm") (price row 1,236 s; stopped at 2x)"; PASSN=$((PASSN+1))
    else emit "GUARD: kernel-rebuild FAIL 0-of-1 rc=$rc wat2wasm=$rc2 wall=$((EPOCHSECONDS-t0))s $(tail -2 "$OUT/kernel-rebuild.log" | tr '\n' ' ') (log $OUT/kernel-rebuild.log)"; FAILN=$((FAILN+1)); fi
  elif [ -n "$W" ]; then
    local ok=yes why=""
    # exports.txt may be EMPTY: this kernel-rebuild writes each export inline on its function (its log: "wrote exports.txt
    # mode= exports ( 0 bytes )", the kernel 937 exports; U2.1 2026-11-07) — so it must exist, the other two be non-empty
    [ -e "$W/exports.txt" ] && [ -s "$W/preamble.txt" ] && [ -s "$W/count.txt" ] || { ok=no; why="no exports.txt/preamble.txt/count.txt in $W (kernel-rebuild:143-145 writes them last)"; }
    if [ -n "$REBUILD_OUT" ]; then
      if [ "$DRY" = 1 ]; then why="$why; DRY: wat2wasm --enable-threads --enable-exceptions --enable-multi-memory $REBUILD_OUT -o /dev/null"
      elif ! wat2wasm --enable-threads --enable-exceptions --enable-multi-memory "$REBUILD_OUT" -o /dev/null > "$OUT/rebuild-out.wat2wasm.log" 2>&1; then ok=no; why="$why; $REBUILD_OUT does not assemble (log $OUT/rebuild-out.wat2wasm.log)"; fi; fi
    if [ $ok = yes ]; then emit "GUARD: kernel-rebuild PASS 1-of-1 read from $W: $(cat "$W/count.txt") bodies, $(ls "$W"/fns-*.txt.ops 2>/dev/null | wc -l) windows, $(ls "$W"/*.failed 2>/dev/null | wc -l) failed-and-split, exports.txt present${REBUILD_OUT:+, $REBUILD_OUT assembles}"; PASSN=$((PASSN+1))
    else emit "GUARD: kernel-rebuild FAIL 0-of-1 $why"; FAILN=$((FAILN+1)); fi
  else pending kernel-rebuild "needs --rebuild-dir <KERNEL_REBUILD_DIR of the unit's rebuild> (+ --rebuild-out <wat>) or --rebuild" 1; fi; }

# ── refused-hold ────────────────────────────────────────────────────────────────────────────────────────────────────────
it_refused() { local i=$1 log=$2 rc
  local cmd=(python3 "$VS/wasm-threads/tests/kernel_direct_refused_hold.py" "$KERNEL")
  cd "$VS"; dry "${cmd[@]}" && return
  xrun 300 "$log" "${cmd[@]}"; rc=$?
  verdict $rc "$(grep -E '^KERNEL-REFUSED-HOLD:' "$log" | tail -1)" "KERNEL-REFUSED-HOLD: 5/5 PASS" "kernel=$(sha16 "$KERNEL") fails=[$(grep -E '^FAIL ' "$log" | cut -c6-40 | tr '\n' ';')]"; }

# ── tally T1-T9 ─────────────────────────────────────────────────────────────────────────────────────────────────────────
it_tally() { local i=$1 log=$2 rc
  [ -n "$PR" ] || { printf 'FAIL\tno-pr\tno program-runtime module: give --pr, or put program-runtime.wasm/.wat beside the pair, or run right after the pair'"'"'s link (vs/.work/bake-cut/wat/program-runtime.wasm)\n'; return; }
  local cmd=(python3 "$VS/wasm-threads/tests/kernel_direct_tally.py" --kernel "$KERNEL" --pr "$PR" t1 t2 t3 t4 t5 t6 t7 t8 t9 t10)   # t10: U2.1 K3 (RDCD); the rig selects by name prefix, so t1 ran it already
  cd "$VS"; dry "${cmd[@]}" && return
  xrun 900 "$log" "${cmd[@]}"; rc=$?
  verdict $rc "$(grep -E '^TALLY:' "$log" | tail -1)" "TALLY: 10/10 PASS" "kernel=$(sha16 "$KERNEL") pr=$(sha16 "$PR") runtime=$(sha16 "$KDIR/runtime.wasm") fails=[$(grep -E '^RESULT .* FAIL ' "$log" | cut -c8-44 | sed 's/ *$//' | tr '\n' ';')]"; }

# ── the vs tests (TEST CONTRACT, vs-wasm-leg:216-241: pattern = ERE over the path; a pattern run has no legs, :2936) ───
it_vstest() { local pat=$1 i=$2 log=$3 rc
  local cmd=(bash scripts/vs-wasm-leg --cli test "$pat")
  cd "$VS"; dry "${cmd[@]}" && return
  xrun 400 "$log" "${cmd[@]}"; rc=$?    # VS_TEST_TIMEOUT 60 s per compile and per run (vs-wasm-leg:219-220); 400 s caps the file
  verdict $rc "$(grep -E '^VS-TEST:' "$log" | tail -1)" "VS-TEST: files=1 pass=1 fail=0 walled=0" "$(grep -E '^(FAIL|WALLED|X |RUN-TRIP)' "$log" | head -2 | tr '\n' ' ')"; }
it_carry() { it_vstest carry_custody_test "$@"; }
it_swap()  { it_vstest swap_escape_test "$@"; }
it_lazy()  { it_vstest lazy_carrier_custody_long_test "$@"; }

# ── l06-serial: the program on one thread, the sizes as the program takes them (progs/l06_par_equals_serial.vs:17) ─────
PROG=wasm-threads/tests/progs/l06_par_equals_serial.vs
item_l06_serial() {
  local i rc log; local -a V=() K=() D=() C1=() C2=()
  local cmd=(bash scripts/vs-wasm-leg --cli run "$PROG")
  if [ "$DRY" = 1 ]; then emit "GUARD: l06-serial-cat-1025 DRY 0-of-3 cmd: (cd $VS && timeout 600 ${cmd[*]}) x3; then grep '^l06-c1 cat n=1025 ok=true\$'"; emit "GUARD: l06-serial-cat-10000 DRY 0-of-3 the same runs; grep '^l06-c1 cat n=10000 ok=true\$'"; emit "GUARD: l06-serial-all-cases DRY 0-of-3 the same runs; every '^l06-c1 .* ok=' line true, rc 0, the ok lines identical across the 3 runs"; DRYN=$((DRYN+3)); return; fi
  for i in 1 2 3; do
    log=$OUT/l06-serial-$i.log
    ( cd "$VS" && xrun 600 "$log" "${cmd[@]}" ); rc=$?     # run.py:1496 bounds its serial run at 600 s too
    local n f k
    n=$(grep -cE '^l06-c1 .* ok=' "$log"); f=$(grep -E '^l06-c1 .* ok=' "$log" | grep -vc 'ok=true$')
    k=$(grep -E '^l06-c1 .* ok=' "$log" | sha256sum | cut -c1-16)
    C1+=("$(grep -cE '^l06-c1 cat n=1025 ok=true$' "$log")"); C2+=("$(grep -cE '^l06-c1 cat n=10000 ok=true$' "$log")")
    if [ $rc = 0 ] && [ "$n" -gt 0 ] && [ "$f" = 0 ]; then V+=(PASS); else V+=(FAIL); fi
    K+=("$k"); D+=("rc=$rc cases=$n false=$f cat@1025=${C1[$((i-1))]} cat@10000=${C2[$((i-1))]} sizes=$(grep -oE '\(def sizes \[[^]]*\]' "$VS/$PROG") ok-lines=$k spawned=$(grep -oE 'spawned= *[0-9]+' "$log" | tail -1)")
  done
  local a b c
  for s in 1025 10000; do
    if [ $s = 1025 ]; then a=${C1[0]} b=${C1[1]} c=${C1[2]}; else a=${C2[0]} b=${C2[1]} c=${C2[2]}; fi
    settle3 "l06-serial-cat-$s" "$([ "$a" = 1 ] && echo PASS || echo FAIL)" "$([ "$b" = 1 ] && echo PASS || echo FAIL)" "$([ "$c" = 1 ] && echo PASS || echo FAIL)" "$a" "$b" "$c" "cat n=$s ok=true present=$a/$b/$c (one run per column)" "${D[1]}" "${D[2]}"
  done
  settle3 l06-serial-all-cases "${V[0]}" "${V[1]}" "${V[2]}" "${K[0]}" "${K[1]}" "${K[2]}" "${D[0]}" "${D[1]}" "${D[2]}"; }

# ── l06-mesh: run.py --only (run.py:1766 "run only tests whose name contains any of these") ─────────────────────────────
it_l06_mesh() { local i=$1 log=$2 rc v d
  local cmd=(python3 "$VS/wasm-threads/tests/run.py" --only l06-c1-par-equals-serial-mesh --workdir "$OUT/l06-mesh-$i")
  [ -n "${K1_GUARD_MAX_LOAD:-}" ] && cmd+=(--max-load "$K1_GUARD_MAX_LOAD")
  cd "$VS"; dry "${cmd[@]}" && return
  xrun 2400 "$log" "${cmd[@]}"; rc=$?    # run.py's own bounds: compile 300 s (:66), serial + 2w + 4w 600 s each (:1496-1498)
  v=$(grep -oE '^\[[A-Z]+\] l06-c1-par-equals-serial-mesh' "$log" | tail -1 | tr -d '[]' | cut -d' ' -f1)
  d=$(grep -A1 -E '^\[[A-Z]+\] l06-c1-par-equals-serial-mesh' "$log" | tail -1 | sed 's/^ *//')
  if [ $rc = 0 ] && [ "$v" = PASS ]; then printf 'PASS\t%s\t%s\n' "$v $(printf '%s' "$d" | grep -oE 'C1 [0-9]+ cases serial')" "verdict=$v load=$(grep -oE '^load \(1 min\): *[0-9.]+' "$log" | cut -d: -f2 | tr -d ' ') $d"
  else printf 'FAIL\t%s\trc=%s verdict=%s %s\n' "${v:-none}" "$rc" "${v:-none}" "${d:-$(tail -1 "$log")}"; fi; }

# ── the A/B (see the header) ────────────────────────────────────────────────────────────────────────────────────────────
AB_B=""; AB_NAME=""; AB_SRC=""; AB_BIG=0
locals_census() {   # <skeleton-names-file>: "locals<TAB>bytes<TAB>name<TAB>file", most let-bound locals first (an approximate token census)
  python3 -I - "$KDIR" "$1" <<'PY'
import re, glob, os, sys
kdir, want = sys.argv[1], set(l.strip() for l in open(sys.argv[2]) if l.strip())
rows = []
for f in sorted(glob.glob(os.path.join(kdir, '*.vs'))):
    s = open(f, encoding='utf-8', errors='replace').read()
    ms = list(re.finditer(r'\(wasm/defn-?\s+([^\s\[{]+)', s))
    for k, m in enumerate(ms):
        name = m.group(1)
        if name not in want: continue
        body = s[m.start():(ms[k + 1].start() if k + 1 < len(ms) else len(s))]
        cnt = 0
        for lm in re.finditer(r'\(wasm/let\s*\[', body):
            i = lm.end(); depth = 1; j = i
            while j < len(body) and depth > 0:
                c = body[j]; depth += (c == '[') - (c == ']'); j += 1
            toks = re.findall(r'\S+', re.sub(r':-\s*:\w+', '', body[i:j - 1]))
            cnt += len([t for t in toks[0::2] if not t.startswith('(')])
        rows.append((cnt, len(body), name, os.path.basename(f)))
rows.sort(reverse=True)
for r in rows[:5]: print("%d\t%d\t%s\t%s" % r)
PY
}
item_ab() {
  local item=ab-lazy-collect-locals
  [ -n "$W" ] || { pending $item "needs --rebuild-dir <KERNEL_REBUILD_DIR> (the linked driver W/vs-to-wat.wasm, kernel-rebuild:72-74) or --rebuild"; return; }
  [ -s "$W/vs-to-wat.wasm" ] || { emit "GUARD: $item FAIL 0-of-3 $W/vs-to-wat.wasm is not there (kernel-rebuild:72-74 links it; a fresh KERNEL_REBUILD_DIR?)"; FAILN=$((FAILN+1)); return; }
  if [ ! -s "$W/skeleton.txt" ]; then      # kernel-rebuild:119 writes it only when a body went big; the same fragment command
    if [ "$DRY" = 1 ]; then emit "DRY: (cd $W && timeout 600 ${WT[*]} --dir $W::/ $W/vs-to-wat.wasm skeleton.txt skeleton $KSARG)"
    else ( cd "$W" && xrun 600 "$OUT/ab-skeleton.log" "${WT[@]}" --dir "$W::/" "$W/vs-to-wat.wasm" skeleton.txt skeleton $KSARG ) || { emit "GUARD: $item FAIL 0-of-3 the skeleton fragment failed (log $OUT/ab-skeleton.log)"; FAILN=$((FAILN+1)); return; }; fi; fi
  if [ -s "$W/skeleton.txt" ]; then
    grep -oE '\(wasm/defn-? [^ ]+' "$W/skeleton.txt" | awk '{print $2}' > "$OUT/ab-skeleton-names.txt"   # kernel-rebuild:131's order
    local how="" line
    if [ -n "${K1_GUARD_AB_BODY:-}" ]; then AB_NAME=$K1_GUARD_AB_BODY; how="K1_GUARD_AB_BODY"
    elif grep -qx 'eval_ir' "$OUT/ab-skeleton-names.txt"; then AB_NAME=eval_ir; how="the comment's body"
    else line=$(locals_census "$OUT/ab-skeleton-names.txt" | tee "$OUT/ab-locals-census.tsv" | head -1); AB_NAME=$(printf '%s' "$line" | cut -f3); how="eval_ir absent: the body with the most let-bound locals ($(printf '%s' "$line" | cut -f1) locals, $(printf '%s' "$line" | cut -f2) B, $(printf '%s' "$line" | cut -f4))"; fi
    AB_B=$(grep -nx "$AB_NAME" "$OUT/ab-skeleton-names.txt" | head -1 | cut -d: -f1); [ -n "$AB_B" ] && AB_B=$((AB_B-1))
    [ -n "$AB_B" ] || { emit "GUARD: $item FAIL 0-of-3 body '$AB_NAME' is not a defn of the skeleton"; FAILN=$((FAILN+1)); return; }
    AB_SRC=$(grep -lE "\(wasm/defn-? $AB_NAME( |\$)" "$KDIR"/*.vs | head -1)   # kernel-rebuild:132
    [ -e "$W/fns-$AB_B-1.txt.failed" ] && [ -s "$W/big/vs-to-wat-big.wasm" ] && AB_BIG=1
    emit "INFO: A/B body $AB_B $AB_NAME ($how; source $(basename "${AB_SRC:-?}"); driver $([ $AB_BIG = 1 ] && echo big/vs-to-wat-big.wasm || echo vs-to-wat.wasm)); eval_ir in the skeleton: $(grep -cx eval_ir "$OUT/ab-skeleton-names.txt")"
  else AB_B='<b>'; AB_NAME='<eval_ir, else the most-locals body>'; fi
  guard3 $item it_ab; }
it_ab() { local i=$1 log=$2 rc out="k1-guard-ab-$i.txt"; local -a cmd
  if [ $AB_BIG = 1 ]; then cmd=("${WT[@]}" --dir "$W::/" "$W/big/vs-to-wat-big.wasm" "$out" skeleton.txt "$AB_B" 1 k1-guard-big-src.vs $KSARG)
  else cmd=("${WT[@]}" --dir "$W::/" "$W/vs-to-wat.wasm" "$out" fns "$AB_B" 1 --light $KSARG); fi
  cd "$W"; dry "${cmd[@]}" && return
  rm -f "${W:?}/${out:?}" "${W:?}/${out:?}.ops"; [ $AB_BIG = 1 ] && cp "$AB_SRC" "$W/k1-guard-big-src.vs"
  xrun 600 "$log" "${cmd[@]}"; rc=$?
  if [ $rc = 0 ] && [ -e "$W/$out" ] && { [ $AB_BIG = 1 ] || [ -s "$W/$out.ops" ]; }; then
    printf 'PASS\t%s\tbody %s %s driver=%s fragment=%s B sha=%s\n' "$(sha16 "$W/$out")" "$AB_B" "$AB_NAME" "$([ $AB_BIG = 1 ] && echo big || echo window)" "$(wc -c < "$W/$out")" "$(sha16 "$W/$out")"
  else printf 'FAIL\t%s\tbody %s %s rc=%s %s (log %s)\n' "$(sha16 "$W/$out")" "$AB_B" "$AB_NAME" "$rc" "$(tail -1 "$log" | cut -c1-160)" "$log"; fi; }

# ── run ─────────────────────────────────────────────────────────────────────────────────────────────────────────────────
emit "K1-GUARD START $(ts) pair=$PAIRID ($PAIR) core=$(sha16 "$VALUESCRIPT_CORE_PATH") load=$(cut -d' ' -f1 /proc/loadavg) cpus=$(nproc) wasmtime=$(wasmtime --version 2>/dev/null | cut -d' ' -f2) wasmtime-py=$(python3 -c 'import importlib.metadata as m; print(m.version("wasmtime"))' 2>/dev/null) out=$OUT dry=$DRY only=${ONLY:-all}"
[ -s "$VALUESCRIPT_CORE_PATH" ] || emit "WARN: no valuescript-core.wasm beside the pair: compiles will not link over the core (slower; the 60 s test bounds may wall)"
want kernel-rebuild && item_rebuild
pick_kernel; pick_pr; [ -n "$PR_NOTE" ] && emit "$PR_NOTE"
emit "INFO: rigs' kernel=$KERNEL ($(sha16 "$KERNEL")) pr=${PR:-none} ($(sha16 "${PR:-/nonexistent}")) runtime=$KDIR/runtime.wasm ($(sha16 "$KDIR/runtime.wasm"), kernel_direct_tally.py:919 reads it from the tree)"
want refused-hold && guard3 refused-hold it_refused
want tally-t1-t9 && guard3 tally-t1-t9 it_tally
want carry-custody && guard3 carry-custody it_carry
want swap-escape && guard3 swap-escape it_swap
if want lazy-carrier-custody-long; then
  if compgen -G "$VS/test/*/lazy_carrier_custody_long_test.vs" >/dev/null || [ -f "$VS/test/lazy_carrier_custody_long_test.vs" ]; then guard3 lazy-carrier-custody-long it_lazy   # (ls of two paths failed when either was absent)
  else pending lazy-carrier-custody-long "placeholder: the deftest U2.1 adds (brief :722-724) — no lazy_carrier_custody_long_test.vs under vs/test; when it lands this runs \`vs test lazy_carrier_custody_long_test\` 3 of 3"; fi; fi
want l06-serial && item_l06_serial
want l06-mesh && guard3 l06-mesh it_l06_mesh
want ab-lazy-collect-locals && item_ab
emit "K1-GUARD: pass=$PASSN fail=$FAILN pending=$PENDN dry=$DRYN items=$((PASSN+FAILN+PENDN+DRYN)) pair=$PAIRID kernel=$(sha16 "$KERNEL") pr=$(sha16 "${PR:-/nonexistent}") runtime=$(sha16 "$KDIR/runtime.wasm") out=$OUT end=$(ts)"
[ "$DRY" = 1 ] && exit 3
[ "$FAILN" = 0 ] && { [ "$PENDN" = 0 ] || [ "$ALLOW_PENDING" = 1 ]; }
