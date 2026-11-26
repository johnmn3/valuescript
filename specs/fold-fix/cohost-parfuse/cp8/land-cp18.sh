#!/bin/bash
# land-cp18.sh <work> <phase> — CP18: wave 3's KERNEL + RECORDS landing (change list frozen in ../LOG.md, "CP18 (wave 3
# landing), CHANGE LIST FROZEN"). Phases, run in order, each its own background run with its own log:
#   kernel  — kernel-rebuild (KERNEL_KEYSTREAM=1, fresh dir, window 160) · wat2wasm · census (ks_lowered) · runtime leg
#   reenc   — the program_runtime port re-encoded whole (../tools/reenc.sh: census k1 · dsl-emit · parity · kernel-records)
#   mint    — the universe minted by the installed builder INTO the tree (pmint2.do_files, jobs 4: whole-file sessions,
#             records.py write into the existing records, so cutoff= / diverged= provenance is kept)
#   eve     — a :redef dev image of the tree's records · toolchain/eve-mint over eve-closure.txt into the tree
#   land    — (tree committed and clean) linkstream · byform-link · byform-land · the nine files · unresolved callees
#   tests   — the named tests (bin/vs test), one at a time
# EVERY heavy step runs under `flock /home/user/w/landing.lock` (the landing's own lock, coordinator 2026-11-23); its wall is measured from the moment
# the lock is held. Leashes: 2x the prices.tsv row, or 2x the step's receipt where it has no row (LOG.md). A failure writes DIE.
set -uo pipefail
T=${T:-/home/user/valuescript/.claude/worktrees/lane-land}; R=$T/.work/dev-image; K=$T/src/vs/kernel/wasm
D=$(mkdir -p "${1:?work}" && cd "$1" && pwd); PH=${2:?phase}
LOCK=/home/user/w/landing.lock
export TMPDIR=$D/tmp PATH=/root/.local/opt/wabt-1.0.39/bin:$HOME/.local/bin:$PATH; mkdir -p $D/tmp $D/logs
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
W2W="--enable-threads --enable-exceptions --enable-multi-memory"
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; exit 1; }
sha(){ sha256sum "$1" | cut -c1-16; }
cat > $D/locked.sh <<'SH'
#!/bin/bash
# locked.sh <startfile> <limit> cmd… — run under the held lock: the start stamped, the command leashed
sf=$1; l=$2; shift 2; date +%s > "$sf"; exec timeout -k 30 "$l" "$@"
SH
# CP18_HELD=1: the caller already holds the lock for the whole chain (coordinator, 2026-11-23: ONE flock for the chain,
# so the box is not interleaved with other lanes' jobs) — a nested flock on the same file would wait on itself
LK=(flock $LOCK); [ "${CP18_HELD:-0}" = 1 ] && LK=()
step(){ local n=$1 l=$2; shift 2; local w0=$(date +%s); say "STEP $n (leash ${l}s; load $(cut -d' ' -f1 /proc/loadavg))"
  "${LK[@]}" bash $D/locked.sh $D/logs/$n.start "$l" "$@" > $D/logs/$n.log 2>&1; local rc=$?; local e=$(date +%s); local s=$(cat $D/logs/$n.start 2>/dev/null || echo $w0)
  tail -4 $D/logs/$n.log | cut -c1-260 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc wall $(( e - s ))s (lock wait $(( s - w0 ))s) load $(cut -d' ' -f1 /proc/loadavg)"; return $rc; }
[ -L $R/vs ] || { mkdir -p $R && ln -sfn ../.. $R/vs; }
B=$K/valuescript.wasm; BSHA=$(sha256sum $B | cut -d' ' -f1)
say "CP18 phase $PH · tree $(git -C $T rev-parse --short=10 HEAD) · builder ${BSHA:0:16} · kernel $(sha $K/kernel.wasm) · runtime $(sha $K/runtime.wasm)"
case $PH in
kernel)
  [ "${BSHA:0:16}" = 9556c54e4560cc06 ] || die "the installed builder is not CP17's"
  # CP18_KERNEL_REUSE=1: the kernel this driver built from the same sources in this work dir (12:15 AM ET), kept when only
  # the census line below was at fault (grep -q under pipefail: an early match SIGPIPEs wasm-objdump — a false stop)
  if [ "${CP18_KERNEL_REUSE:-0}" = 1 ] && [ -s $D/kernel.wasm ] && [ -s $D/kernel.wat ]; then say "kernel: reused $(sha $D/kernel.wasm) (built 12:15 AM ET, kernel-rebuild 326 s)"; else
  rm -rf $D/krb; mkdir -p $D/krb
  step kernel-rebuild 2472 env ARTIFACT=$B KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krb bash $T/scripts/kernel-rebuild $D/kernel.wat 160 || die kernel-rebuild
  step wat2wasm 600 wat2wasm $W2W $D/kernel.wat -o $D/kernel.wasm || die wat2wasm
  fi
  wasm-objdump -x -j Export $D/kernel.wasm > $D/kernel.exports 2>/dev/null   # to a file: grep -q on a pipe SIGPIPEs objdump under pipefail
  grep -q '"ks_lowered"' $D/kernel.exports || die "census: the rebuilt kernel.wasm is not K1"
  for e in tally_floor_mark tally_floor_reset tally_store_rel ${CP18_EXTRA_EXPORTS:-}; do grep -q "\"$e\"" $D/kernel.exports || die "the rebuilt kernel lacks F2's export $e"; done
  say "CENSUS ks_lowered present (K1): kernel.wasm $(sha $D/kernel.wasm) $(stat -c %s $D/kernel.wasm) B (was $(sha $K/kernel.wasm)); F2 exports present"
  cmp -s $D/kernel.wasm $K/kernel.wasm && die "the rebuilt kernel is byte-identical to the installed one: the edit did not reach it"
  cp -a $K/kernel.wasm $D/kernel.cp17.wasm; cp -a $D/kernel.wasm $K/kernel.wasm
  cp -a $K/runtime.wasm $D/runtime.cp17.wasm
  step runtime-leg 1200 env KERNEL_KEYSTREAM=1 bash $T/scripts/kernel-module-build runtime || die runtime-leg
  # runtime.vs changed (fde23ec814: runtime_is_slab_form's unsigned memory-end compare), so the module MUST move
  # against CP17's committed runtime.wasm (28dc8f141f): this tree may already carry CP18's first rebuild
  git -C $T show 28dc8f141f:src/vs/kernel/wasm/runtime.wasm > $D/runtime.cp17.wasm
  cmp -s $K/runtime.wasm $D/runtime.cp17.wasm && die "runtime.wasm byte-identical to CP17's: fde23ec814 did not reach it"
  say "runtime.wasm CHANGED $(sha $K/runtime.wasm) (was $(sha $D/runtime.cp17.wasm)); $(cmp -l $K/runtime.wasm $D/runtime.cp17.wasm 2>/dev/null | wc -l) bytes differ, size $(stat -c %s $K/runtime.wasm) vs $(stat -c %s $D/runtime.cp17.wasm)"
  wasm-objdump -x -j Export $K/runtime.wasm > $D/runtime.exports 2>/dev/null; grep -q '"ks_lowered"' $D/runtime.exports || die "census: runtime.wasm is not K1"
  say "KERNEL-PHASE-END" ;;
reenc)
  mkdir -p $D/renc; cp "$(bash $T/scripts/vs-wasm-leg --tool kernel-encode | tail -1)" $D/renc/kernel-encode.wasm || die "kernel-encode tool"
  say "kernel-encode $(sha $D/renc/kernel-encode.wasm)"
  step reenc-program_runtime 1238 bash $T/specs/fold-fix/cohost-parfuse/tools/reenc.sh program_runtime vs.kernel.wasm.program-runtime $T $D/renc || die "reenc: $(grep -a DIE $D/renc/reenc-program_runtime.log | tail -1)"
  grep -a 'STEP\|census defns\|REENC' $D/renc/reenc-program_runtime.log | tail -14 | sed 's/^/  [reenc] /'
  grep -aq 'REENC-DONE program_runtime' $D/renc/reenc-program_runtime.log || die "reenc not done"
  N=$T/records/vs.kernel.wasm.program-runtime
  say "port records: tree $(ls $N | wc -l) · re-encoded $(ls $D/renc/renc-program_runtime/vs.kernel.wasm.program-runtime | wc -l) · differing bodies $(cd $D/renc/renc-program_runtime/vs.kernel.wasm.program-runtime && for d in *; do cmp -s $d/k1.body $N/$d/k1.body 2>/dev/null || echo $d; done | wc -l)"
  rm -rf $N; cp -a $D/renc/renc-program_runtime/vs.kernel.wasm.program-runtime $T/records/ || die "copy port records"
  say "REENC-PHASE-END" ;;
mint)
  rm -rf $D/mint-work; mkdir -p $D/mint-work
  cat > $D/mint-uni.py <<'PY'
import importlib.util, os, sys, time
vs, work, out, builder = sys.argv[1:5]
import importlib.machinery
def load(n, p):
    l = importlib.machinery.SourceFileLoader(n, p); s = importlib.util.spec_from_loader(n, l)
    m = importlib.util.module_from_spec(s); l.exec_module(m); return m
sys.argv = ['mint-records']; MR = load('mintrecords', os.path.join(vs, 'toolchain', 'mint-records'))
files = MR.resolve_files(os.environ.get('CP18_MINT_SET', 'universe').split())
os.environ[MR.MINT.MINTER_ENV] = MR.sha_file(builder)
print(f'MINT-UNIVERSE: {len(files)} files · builder {MR.sha_file(builder)[:16]} · INTO {out} · jobs 4', flush=True)
t = time.time()
try:
    MR.P2.do_files(work, out, builder, 4, files)
    print('MINT-UNIVERSE: tree check clean', flush=True)
except SystemExit as e:
    print(f'MINT-UNIVERSE: do_files ended: {e} (the eve family is not minted yet)', flush=True)
print(f'MINT-UNIVERSE: wall {time.time() - t:.1f}s', flush=True)
PY
  [ -f $T/toolchain/mint-records ] || die "no mint-records"
  step mint-universe 938 python3 $D/mint-uni.py $R/vs $D/mint-work $T/records $B || die mint-universe
  grep -aE '^FILES|^MINT-UNIVERSE|^RECORDS-CHECK' $D/logs/mint-universe.log | cut -c1-240 | sed 's/^/  [mint] /'
  say "MINT-PHASE-END" ;;
devimg)
  rm -rf $D/devstream $D/devlink
  step dev-linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$R" "$D/devstream" || die dev-linkstream
  step dev-link 1100 bash -c 'cd "$1" && BYFORM_LINK_POLICY=redef BYFORM_LINK_PURPOSE=macro-image KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$R" "$D/devlink" "$D/devstream" || die dev-link
  I=$D/img/${BSHA:0:16}-cp18records; rm -rf $I; mkdir -p $I
  cp $D/devlink/byform.wasm $D/devlink/byform.symtab $I/ || die "dev image files"; [ -f $D/devlink/byform.names ] && cp $D/devlink/byform.names $I/
  say "dev image $(sha $I/byform.wasm) $(stat -c %s $I/byform.wasm) B"
  say "DEVIMG-PHASE-END" ;;
eve)
  I=$D/img/${BSHA:0:16}-cp18records; [ -s $I/byform.wasm ] || die "no dev image (phase devimg)"
  rm -rf $D/eve-work; mkdir -p $D/eve-work
  # leash: 2x the receipt (11,152 s) capped by the background task's two-hour bound less the lock wait (CP18_EVE_LEASH)
  # CP18_EVE_LIST: the sources to mint (default: the whole closure). After the universe re-mint the check named only
  # src/vs/interop.vs stale — the closure's first source, so it mints alone in its own context (W3-B, 9f9be81863^)
  step eve-mint ${CP18_EVE_LEASH:-11152} env VS_CLI_SESSION_IMAGE=$I/byform.wasm bash $T/toolchain/eve-mint ${CP18_EVE_LIST:-$T/toolchain/eve-closure.txt} $T/records $D/eve-work
  erc=$?; grep -aE '^eve-mint|^RECORDS-CHECK|^RECORDS-STAMPS|^RECORDS-WRITE' $D/logs/eve-mint.log | cut -c1-240 | sed 's/^/  [eve] /'
  say "EVE-PHASE-END rc=$erc" ;;
check)
  step records-check 600 python3 $T/toolchain/records.py check $T/records
  grep -a '^RECORDS-CHECK' $D/logs/records-check.log | cut -c1-300
  grep -a '^RECORDS-CHECK:' $D/logs/records-check.log > $D/check.line; grep -q 'stale 0 · doubled 0' $D/check.line || { grep -aE 'RECORDS-(STALE|DOUBLED|UNVERIFIED)' $D/logs/records-check.log | cut -c1-200 | head -12; die "records check not clean"; }
  say "CHECK-PHASE-END" ;;
commit)
  cd $T && git add -A -- records src specs toolchain scripts bench || die "git add"
  if [ -s $D/commit.msg ]; then git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -F $D/commit.msg || die "commit"; else
  git -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -m "CP18 records: wave 3's kernel + universe + eve re-mint by the CP17 builder 9556c54e (stale 0 · doubled 0)

The kernel leg (tally.vs / alloc.vs / eve_core.vs / header-map.vs: F2 THE READ FLOOR) rebuilt K1; runtime.wasm rebuilt
(fde23ec814, runtime_is_slab_form unsigned); the program_runtime port re-encoded whole (F2's three imports); the universe
and the eve family re-minted by 9556c54e into the tree. Closes the STALE of the wave 3 merges (splice fix, java.lang
closure route, F2, D2 streams, records.py order/closures, tuple fixes). Change list: specs/fold-fix/cohost-parfuse/LOG.md
(CP18). Driver: specs/fold-fix/cohost-parfuse/cp8/land-cp18.sh.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
Claude-Session: https://claude.ai/code/session_01SZEb4CXgvZmRE88zjQLu3G" || die "commit"; fi
  say "COMMITTED $(git rev-parse --short=10 HEAD); tree $(git status --short | wc -l) changed" ;;
chain)
  # the frozen chain, in order, in this one process (run it under ONE flock with CP18_HELD=1). The background task's
  # two-hour bound cuts it into segments (CP18_PHASES): kernel..devimg · eve check commit · land — each one flock
  for p in ${CP18_PHASES:-kernel reenc mint devimg eve check commit link landbuild micro install}; do bash "$0" "$D" $p || die "chain stopped at phase $p"; done
  say "CHAIN-END" ;;
link)
  [ -z "$(git -C $T status --short)" ] || die "tree not clean: the landing builds a committed source"
  git -C $T rev-parse HEAD > $D/link.source; PRE="$(git -C $T status --short)"
  bash $T/scripts/check-procedure-current | tail -1
  rm -rf $D/stream $D/link
  step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$R" "$D/stream" || die linkstream
  step byform-link 3100 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$R" "$D/link" "$D/stream" || die byform-link
  grep -aE 'VALID|ARM-CHECK|unresolved' $D/logs/byform-link.log | tail -4 | cut -c1-240 | sed 's/^/  [link] /'
  [ "$(git -C $T status --short)" = "$PRE" ] || die "the tree changed during the link"
  say "LINK-PHASE-END" ;;
landbuild)
  # byform-land over the link: its core, seals and SPEED-GATE; the nine files stay in <link>/land until `install`
  C=$(cat $D/link.source); [ "$(git -C $T rev-parse HEAD)" = "$C" ] || die "HEAD moved since the link"
  # the land (its SPEED-GATE) under the heavy lock TOO (coordinator, 2026-11-23): no concurrent mint beside the gate's runs;
  # the step's own line records the load at its start and end. The leash counts from the moment both locks are held.
  say "landbuild: waiting for /home/user/w/heavy.lock (load $(cut -d' ' -f1-3 /proc/loadavg))"
  # outer leash = the heavy-lock wait + the land; the land itself is held to 2x its row by its own price guard
  lrc=0; step byform-land 5400 flock /home/user/w/heavy.lock bash -c 'echo "heavy.lock held $(TZ=America/New_York date +%r) ET load $(cut -d" " -f1-3 /proc/loadavg)"; cd "$1" && vs/toolchain/byform-land "$2" "$3"; rc=$?; echo "land done load $(cut -d" " -f1-3 /proc/loadavg)"; exit $rc' _ "$R" "$D/link" "$C" || lrc=$?
  grep -aE 'heavy.lock held|land done load' $D/logs/byform-land.log | sed 's/^/  [land] /'
  grep -aE 'SPEED-GATE|SYMTAB' $D/logs/byform-land.log | tail -3
  [ $lrc = 0 ] || die "byform-land rc=$lrc"
  for f in $PAIR_FILES; do [ -s $D/link/land/$f ] || die "landed $f missing"; done
  say "LANDBUILD-PHASE-END" ;;
micro)
  # the bar before install (coordinator, 2026-11-23): an aget + an aset + the iteration's toss (cp18-attr/tossa.vs) and the
  # aget-only loop (ag.vs), each pair compiling and running its own, 5 alternating rounds; tossa's min ratio <= 1.01
  A=$T/specs/fold-fix/cohost-parfuse/cp8/cp18-attr; M=$D/micro; rm -rf $M; mkdir -p $M; cp $A/tossa.vs $A/ag.vs $M/
  for spec in "tossa 2000000" "ag 5000000"; do set -- $spec; for r in 1 2 3 4 5; do for pair in cp17 cp18; do
    if [ $pair = cp17 ]; then P=$D/cp17pair; else P=$D/link/land; fi
    o=$(cd $M && VS_WORKERS=1 VALUESCRIPT_PATH=$P/valuescript.wasm VALUESCRIPT_CORE_PATH=$P/valuescript-core.wasm timeout 600 $T/bin/vs run $1.vs $2 2>&1 | tail -1)
    echo "$pair $1 run $r :: $o" | tee -a $M/micro.log
  done; done; done
  python3 - $M/micro.log <<'PY2' | tee $M/verdict.txt
import re, sys, collections
d = collections.defaultdict(list)
for l in open(sys.argv[1]):
    m = re.match(r'(cp1[78]) (\w+) run \d+ :: \w+ \d+ -?\d+ (\d+) ms', l)
    if m: d[(m.group(2), m.group(1))].append(int(m.group(3)))
for p in ('tossa', 'ag'):
    a, b = d[(p, 'cp17')], d[(p, 'cp18')]
    print('MICRO %s min cp17 %s cp18 %s ratio %.3f median %.3f' % (p, min(a), min(b), min(b)/min(a), sorted(b)[2]/sorted(a)[2]) if len(a) == 5 and len(b) == 5 else 'MICRO %s INCOMPLETE %d/%d' % (p, len(a), len(b)))
PY2
  r=$(grep -a 'MICRO tossa' $M/verdict.txt | sed -n 's/.* ratio \([0-9.]*\) .*/\1/p')
  [ -n "$r" ] && awk -v r=$r 'BEGIN{exit !(r <= 1.01)}' || die "micro bar missed: tossa ratio ${r:-none} > 1.01 (not installed)"
  say "MICRO-PHASE-END tossa ratio $r <= 1.01" ;;
install)
  for f in $PAIR_FILES; do [ -s $D/link/land/$f ] || die "landed $f missing"; cp -a $D/link/land/$f $K/$f; done
  say "LANDED builder $(sha $K/valuescript.wasm) core $(sha $K/valuescript-core.wasm) kernel $(sha $K/kernel.wasm) runtime $(sha $K/runtime.wasm); tree: $(git -C $T status --short | wc -l) changed"
  bash $T/scripts/check-unresolved-callees 2>&1 | tail -2 | sed 's/^/  [unresolved] /'
  say "INSTALL-PHASE-END" ;;
tests)
  for t in ${CP18_TESTS:-splice_real_site agg_stage_splice pscr_agg fold_par fold_site small_vector_tuple door_tuple d2_stream_alloc pkt_a6b_java_io eve_host_macro_route reduced_tag_tally retire_class15_proof bit_door aget_inline tatwd_u2_kernel_rows tatwd_u3_view auto_par_scan reduce_range_long nested_anon_fn}; do
    step test-$t 1200 bash -c 'cd "$1" && bin/vs test "test/vs/$2_test.vs"' _ "$T" "$t"
    grep -aE 'VS-TEST|Ran |FAIL|ERROR|passed|failed' $D/logs/test-$t.log | tail -4 | cut -c1-240 | sed "s/^/  [$t] /"
  done
  say "TESTS-PHASE-END" ;;
*) die "unknown phase $PH" ;;
esac
