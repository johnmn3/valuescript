#!/bin/bash
# r12-resume.sh — r12-build.sh from the macro image on (its ports + universe mint are in /home/user/w/runs/r12/records; the universe mint's own check reads the eve-closure records stale until eve-mint re-mints them).
# VS_DECOMMISSIONED_FLOW=1 on the :redef link: eve-mint needs a macro image of the RE-MINTED records (a landing's re-mint after a
# main merge, not a lane's per-change relink — the flow byform-link decommissions).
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
K=$M/src/vs/kernel/wasm; W2W="--enable-threads --enable-exceptions --enable-multi-memory"; R=$D/records; BLD=$(sha256sum < $K/valuescript.wasm | cut -d" " -f1)
say "R12 RESUME: kernel + runtime first (the template needs the race kernel's exports), then the macro image; records $R"
# ── kernel + runtime (the merged kernel sources) ──
rm -rf $D/krebuild; mkdir -p $D/krebuild
step kernel-rebuild 2600 env ARTIFACT=$K/valuescript.wasm KERNEL_KEYSTREAM=1 KERNEL_REBUILD_DIR=$D/krebuild bash $M/scripts/kernel-rebuild $D/kernel.wat || die kernel-rebuild
step kernel-wasm 600 wat2wasm $W2W $D/kernel.wat -o $D/kernel.wasm || die "wat2wasm kernel"
grep -aq ks_lowered $D/kernel.wasm || die "kernel census"; cp -a $D/kernel.wasm $K/kernel.wasm
step runtime-build 1200 bash -c "cd $M && KERNEL_KEYSTREAM=1 bash scripts/kernel-module-build runtime" || die runtime
grep -aq ks_lowered $K/runtime.wasm || die "runtime census"; say "kernel $(sha $K/kernel.wasm) runtime $(sha $K/runtime.wasm)"
rm -rf $M/records; cp -a $R $M/records
step dev-stream 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py linkstream vs/records "$2"' _ "$M" "$D/dev-stream" || die "dev linkstream: $(grep -a STALE $D/dev-stream.log | head -3 | tr '\n' '|' | cut -c1-300)"
step dev-link 2400 bash -c 'cd "$1" && VS_DECOMMISSIONED_FLOW=1 BYFORM_LINK_POLICY=redef KERNEL_KEYSTREAM=1 vs/toolchain/byform-link "$2" "$3"' _ "$M" "$D/dev" "$D/dev-stream" || die "dev link"
[ -s $D/dev/byform.wasm ] || die "no macro image"; say "macro image $(sha $D/dev/byform.wasm)"
step eve-mint 5400 env VS_CLI_SESSION_IMAGE=$D/dev/byform.wasm bash -c 'cd "$1" && bash vs/toolchain/eve-mint vs/toolchain/eve-closure.txt "$2" "$3"' _ "$M" "$R" "$D/eve-work" || die "eve-mint: $(grep -a '^E ' $D/eve-mint.log | head -3 | tr '\n' '|' | cut -c1-300)"
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$M" "$R"
grep -a '^RECORDS-CHECK:' $D/records-check.log | cut -c1-220
grep -aq "stale 0" $D/records-check.log && grep -aq "doubled 0" $D/records-check.log || { grep -a 'STALE\|DOUBLED' $D/records-check.log | head -6; die "records check not clean"; }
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
