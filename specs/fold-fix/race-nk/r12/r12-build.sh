#!/bin/bash
# r12-build.sh — R12 = main merged into the race lineage (R11 + pair 21). One driver, stops at the first failure:
# mint root (the worktree copied, main's kernel/runtime for the mints) → re-encode boot / program_runtime / vars →
# universe mint (the 13 corpus files; their old records dropped first — no zombies, no doubles) → a :redef macro image
# of those records → eve-mint (toolchain/eve-closure.txt) → records check (stale 0 · doubled 0) → kernel-rebuild + runtime
# leg → records/kernel/runtime into the worktree, the merge committed (msg-merge.txt) → in the clone: linkstream ·
# byform-link · byform-land. Log /home/user/w/runs/r12/driver.log.
set -uo pipefail
B=/home/user/valuescript; M=/home/user/w/wt/r12mint; D=/home/user/w/runs/r12; T=/home/user/w/wt/tree; H=$B/specs/fold-fix/race-nk/r12
mkdir -p $D/tmp; exec >>$D/driver.log 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "R12-VERDICT: FAILED - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s)"; timeout "$l" "$@" > $D/$n.log 2>&1; local rc=$?; tail -3 $D/$n.log | cut -c1-260 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
sha(){ sha256sum < "$1" | cut -c1-16; }
CORPUS_NS="vs.analyzer vs.analyzer-scope vs.compiler-utils vs.core vs.ir vs.jit-wasm vs.jit.runtime-abi vs.jit.wasm-builder vs.jit.wasm-numtype vs.macros vs.reader vs.wasm.backend vs.wasm.encode"
say "R12 start; worktree $(git -C $B log --oneline -1 | cut -c1-60)"
rm -rf $M; mkdir -p $M; (cd $B && tar --exclude=./.git --exclude=./specs --exclude=./.work -cf - .) | (cd $M && tar -xf -) || die copy
ln -sfn . $M/vs; K=$M/src/vs/kernel/wasm
for f in kernel.wasm runtime.wasm; do git -C $B show origin/main:src/vs/kernel/wasm/$f > $K/$f || die "main $f"; done
BLD=$(sha256sum < $K/valuescript.wasm | cut -d' ' -f1); say "mint root: builder ${BLD:0:16} kernel $(sha $K/kernel.wasm) runtime $(sha $K/runtime.wasm)"
if ! git -C $B diff --quiet HEAD -- term/hosts/c; then step vs-embed 900 bash -c "cd $M && bash term/hosts/c/build" || die "vs-embed build"; cp -a $M/term/hosts/c/vs-embed $B/term/hosts/c/vs-embed; fi
# ── ports ──
W2W="--enable-threads --enable-exceptions --enable-multi-memory"; R=$D/records; rm -rf $R; cp -a $M/records $R
for pn in boot:vs.kernel.wasm.boot program_runtime:vs.kernel.wasm.program-runtime vars:vs.kernel.wasm.vars; do
  P=${pn%%:*}; NS=${pn#*:}; w=".work/pair-$P"; rm -rf "$M/$w"; mkdir -p "$M/$w"; cp /home/user/w/wt/renc/kernel-encode.wasm "$M/$w/"
  step $P-census 3600 bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census "src/vs/kernel/wasm/$2.vs" k1 "$3/kernel-encode.wasm" "$3/plan"' _ "$M" "$P" "$w" || die "$P census"
  grep -aq "refused 0 · failed 0" $D/$P-census.log || die "$P census not clean"
  step $P-emit 1800 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/$3.vs" "$2/ref.wat" "$2/emitw"' _ "$M" "$w" "$P" || die "$P emit"
  step $P-wasm 300 bash -c 'cd "$1" && wat2wasm $3 "$2/ref.wat" -o "$2/ref.wasm"' _ "$M" "$w" "$W2W" || die "$P wasm"
  step $P-parity 600 bash -c 'cd "$1" && python3 toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$M" "$w" || die "$P parity"
  rm -rf $D/renc-$P; step $P-records 600 python3 $M/toolchain/kernel-records "$M/src/vs/kernel/wasm/$P.vs" "$NS" "$M/$w/plan" "$M/$w/plan/encode.out" "$BLD" "$D/renc-$P" || die "$P records"
  rm -rf $R/$NS; cp -a $D/renc-$P/$NS $R/ || die "copy $NS"
done
# ── the universe, its old records dropped ──
for ns in $CORPUS_NS; do rm -rf "$R/$ns"; done
step mint-universe 3600 bash -c 'cd "$1" && python3 vs/toolchain/mint-records "$2" "$3" --into-existing --serial universe' _ "$M" "$D/mint-work" "$R" || die "universe mint: $(grep -a 'E \|FAIL\|Error' $D/mint-universe.log | tail -2 | tr '\n' '|' | cut -c1-300)"
# ── a :redef macro image of the new records, then eve's closure ──
rm -rf $M/records; cp -a $R $M/records
step dev-stream 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$M" "$D/dev-stream" || die "dev linkstream: $(grep -a STALE $D/dev-stream.log | head -3 | tr '\n' '|' | cut -c1-300)"
step dev-link 2400 bash -c 'cd "$1" && BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$M" "$D/dev" "$D/dev-stream" || die "dev link"
[ -s $D/dev/byform.wasm ] || die "no macro image"; say "macro image $(sha $D/dev/byform.wasm)"
step eve-mint 5400 env VS_CLI_SESSION_IMAGE=$D/dev/byform.wasm bash -c 'cd "$1" && bash vs/toolchain/eve-mint vs/toolchain/eve-closure.txt "$2" "$3"' _ "$M" "$R" "$D/eve-work" || die "eve-mint: $(grep -a '^E ' $D/eve-mint.log | head -3 | tr '\n' '|' | cut -c1-300)"
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$M" "$R"
grep -a '^RECORDS-CHECK:' $D/records-check.log | cut -c1-220
grep -aq "stale 0" $D/records-check.log && grep -aq "doubled 0" $D/records-check.log || { grep -a 'STALE\|DOUBLED' $D/records-check.log | head -6; die "records check not clean"; }
# ── kernel + runtime (the merged kernel sources) ──
rm -rf $D/krebuild; mkdir -p $D/krebuild
step kernel-rebuild 2600 env ARTIFACT=$K/valuescript.wasm KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krebuild bash $M/scripts/kernel-rebuild $D/kernel.wat || die kernel-rebuild
step kernel-wasm 600 wat2wasm $W2W $D/kernel.wat -o $D/kernel.wasm || die "wat2wasm kernel"
grep -aq ks_lowered $D/kernel.wasm || die "kernel census"; cp -a $D/kernel.wasm $K/kernel.wasm
step runtime-build 1200 bash -c "cd $M && KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build runtime" || die runtime
grep -aq ks_lowered $K/runtime.wasm || die "runtime census"; say "kernel $(sha $K/kernel.wasm) runtime $(sha $K/runtime.wasm)"
# ── into the worktree; the merge committed ──
rm -rf $B/records; cp -a $R $B/records; cp -a $K/kernel.wasm $K/runtime.wasm $B/src/vs/kernel/wasm/
git -C $B add -A records src/vs/kernel/wasm/kernel.wasm src/vs/kernel/wasm/runtime.wasm term/hosts/c 2>/dev/null; git -C $B add -A records
git -C $B -c user.name=Claude -c user.email=noreply@anthropic.com commit -q -F $H/msg-records.txt || die "commit records"
C0=$(git -C $B rev-parse HEAD); say "records committed $C0"
# ── the clone: link + land ──
[ -z "$(git -C $T status --porcelain)" ] || die "clone not clean"
git -C $T fetch -q origin 1brc-race-nice-keller && git -C $T checkout -q -B r12 FETCH_HEAD || die "clone checkout"
[ "$(git -C $T rev-parse HEAD)" = "$C0" ] || die "clone head != merge"
rm -rf $D/stream $D/link
step linkstream 300 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream "$1/vs/records" "$2"' _ "$T" "$D/stream" || die linkstream
step byform-link 3000 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$T" "$D/link" "$D/stream" || die byform-link
grep -a "VALID\|UNRESOLVED-CALLEES\|ARM-CHECK" $D/link/byform-link.log | tail -3 | cut -c1-200
lrc=0; step byform-land 3000 bash -c 'cd "$1" && vs/toolchain/byform-land "$2" "$3"' _ "$T" "$D/link" "$C0" || lrc=$?
grep -aE "SPEED-GATE|FATAL|core's walk" $D/byform-land.log | tail -3
[ $lrc = 0 ] || die "byform-land rc=$lrc"
say "PAIR R12 LANDED: builder $(sha $D/link/land/valuescript.wasm) core $(sha $D/link/land/valuescript-core.wasm)"
echo "R12-VERDICT: LANDED"
