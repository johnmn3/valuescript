#!/bin/bash
# r11-mint.sh — the records of R11 = the race lineage at R10 (d6482223c) merged with the macro lane @ d846315d1 (the core
# walk's mint rule holds: the runtime spread by name deleted, the value set doubled; core's Java collection view). u5-mint.sh
# with its roots moved: the worktree is /home/user/valuescript (the uncommitted merge), the ports boot + program_runtime
# re-encoded whole, the corpus files core.vs + wasm/backend.vs minted in one serial mint. The rest is u5-mint.sh's text:
# builder of record (pair 13's b35b5bb0, the minter `records.py check` names) exactly as r9-build.sh / reenc.sh mint:
#   1. a mint root /home/user/w/wt/u5mint — the merged worktree's files (no .git, no specs), `vs -> .`, pair 13's nine
#      pair files installed (kernel.wasm / runtime.wasm stay R9D's, as in the coordinator's clone), core_vars.vs pinned
#      to repro-pair6's (the lineage's mint pin, r9-build.sh);
#   2. the three kernel ports the merge changed re-encoded whole (census k1 → dsl-emit → parity → kernel-records), serially:
#      closures, boot, program_runtime;
#   3. the four corpus files the merge changed minted in ONE serial mint (analyzer.vs analyzer_scope.vs core.vs
#      reader.vs) into a copy of the records with the three ports' new records in place and the seven analyzer defs the
#      merge removed dropped;
#   4. records.py check of the result (stale 0 · doubled 0 wanted), then the records copied back into the worktree.
# One log per step under /home/user/w/runs/u5/mint/ (U5_MINT_DIR); every failure writes a DIE line. Nothing detached.
# U5_PORTS (the "<port>:<ns>" list to re-encode), U5_CORPUS_FILES (the corpus files of the one serial mint) and
# U5_CORPUS=0 (no corpus mint) scope a later unit's re-mint.
set -uo pipefail
U5=/home/user/valuescript; M=/home/user/w/wt/r11mint; D=${U5_MINT_DIR:-/home/user/w/runs/r11/mint}
mkdir -p $D; LOG=$D/driver.log; exec >>$LOG 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $TMPDIR
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; echo "U5-MINT: FAILED - $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n (leash ${l}s)"; timeout $l "$@" > $D/$n.log 2>&1; local rc=$?; tail -3 $D/$n.log | cut -c1-300 | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
PAIR_FILES="valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json valuescript-core.modules"
say "R11 MINT (u5-mint.sh recipe) start"; say "U5 MINT start; worktree $(git -C $U5 log --oneline -1 | cut -c1-70) (uncommitted merge)"
# ── 1. the mint root ──
if [ "${U5_KEEP_ROOT:-0}" != 1 ]; then
  rm -rf $M; mkdir -p $M
  (cd $U5 && tar --exclude=./.git --exclude=./specs --exclude=./.work -cf - .) | (cd $M && tar -xf -) || die "copy the worktree"
  ln -sfn . $M/vs
  for f in $PAIR_FILES; do git -C $U5 show 4b90c246c:src/vs/kernel/wasm/$f > $M/src/vs/kernel/wasm/$f || die "pair 13 $f"; done
  SB=$(git -C $U5 log --format=%H --grep='^repro-pair6' -1 HEAD); [ -n "$SB" ] || die "no repro-pair6 commit"
  git -C $U5 show "$SB:src/vs/core_vars.vs" > $M/src/vs/core_vars.vs || die "core_vars pin"
fi
B=$(sha256sum $M/src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
[ "${B:0:8}" = b35b5bb0 ] || die "mint root's builder is not pair 13's"
say "mint root ready: builder ${B:0:16} kernel $(sha256sum < $M/src/vs/kernel/wasm/kernel.wasm | cut -c1-16) wabt $(wat2wasm --version)"
# ── 2. the ports, re-encoded whole (reenc.sh's recipe, rooted at the mint root) ──
W2W="--enable-threads --enable-exceptions --enable-multi-memory"
[ -s $D/kernel-encode.wasm ] || cp /home/user/w/wt/renc/kernel-encode.wasm $D/kernel-encode.wasm || die "kernel-encode.wasm"
PORTS="${U5_PORTS:-boot:vs.kernel.wasm.boot program_runtime:vs.kernel.wasm.program-runtime}"
for pn in $PORTS; do
  P=${pn%%:*}; NS=${pn#*:}
  if [ -d $D/renc-$P/$NS ] && [ "${U5_REUSE_RENC:-0}" = 1 ]; then say "reenc $P: reused"; continue; fi
  w=".work/pair-$P"; rm -rf "$M/$w"; mkdir -p "$M/$w"; cp $D/kernel-encode.wasm "$M/$w/kernel-encode.wasm"
  step $P-census 3600 bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census "src/vs/kernel/wasm/$2.vs" k1 "$3/kernel-encode.wasm" "$3/plan"' _ "$M" "$P" "$w" || die "$P census"
  grep -a -q "refused 0 · failed 0" $D/$P-census.log || die "$P census not clean: $(tail -1 $D/$P-census.log)"
  step $P-ref-emit 1800 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/$3.vs" "$2/ref.wat" "$2/emitw"' _ "$M" "$w" "$P" || die "$P ref-emit"
  ncen=$(wc -l < "$M/$w/plan/defns"); nfunc=$(grep -ao '(func ' "$M/$w/ref.wat" | wc -l); say "$P: census defns $ncen, ref.wat funcs $nfunc"
  [ "$nfunc" -ge "$ncen" ] || die "$P ref-emit wrote $nfunc funcs for $ncen defns"
  step $P-ref-wasm 300 bash -c 'cd "$1" && wat2wasm $3 "$2/ref.wat" -o "$2/ref.wasm"' _ "$M" "$w" "$W2W" || die "$P ref-wasm"
  step $P-parity 600 bash -c 'cd "$1" && python3 toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$M" "$w" || die "$P parity"
  rm -rf $D/renc-$P; step $P-records 600 python3 $M/toolchain/kernel-records "$M/src/vs/kernel/wasm/$P.vs" "$NS" "$M/$w/plan" "$M/$w/plan/encode.out" "$B" "$D/renc-$P" || die "$P records"
  [ -d "$D/renc-$P/$NS" ] || die "no $NS records written"
  say "REENC-DONE $P $(ls $D/renc-$P/$NS | wc -l) records"
done
# ── 3. the corpus mint over the records with the ports in place ──
rm -rf $D/records $D/mint-work; cp -a $M/records $D/records
for pn in $PORTS; do
  P=${pn%%:*}; NS=${pn#*:}; rm -rf $D/records/$NS; cp -a $D/renc-$P/$NS $D/records/ || die "copy $NS"
done
if [ "${U5_CORPUS:-1}" = 1 ]; then
python3 -I - $D/records <<'PY' || die "drops"
import os, shutil, sys, urllib.parse
root = sys.argv[1]
for name in ['mx-stamp', 'mx-stamp-arity', 'ses-load-now-form?', 'ses-mx-registered?', 'ses-mx-seen', 'sq-any-splice?', 'sq-each']:
    hit = [e for e in os.listdir(os.path.join(root, 'vs.analyzer')) if urllib.parse.unquote(e) == name]
    for h in hit: shutil.rmtree(os.path.join(root, 'vs.analyzer', h)); print('dropped vs.analyzer/' + h)
PY
CORPUS_FILES="${U5_CORPUS_FILES:-src/vs/core.vs src/vs/wasm/backend.vs}"; specs=(); for f in $CORPUS_FILES; do specs+=("$f=$f"); done
say "corpus mint: $CORPUS_FILES"
step mint-corpus 3600 bash -c 'r=$1 w=$2 t=$3; shift 3; cd "$r" && python3 vs/toolchain/mint-records "$w" "$t" --into-existing --serial "$@"' _ "$M" "$D/mint-work" "$D/records" "${specs[@]}" || die "mint corpus: $(grep -a 'E \|Unable\|FAIL\|refused' $D/mint-corpus.log | head -3 | tr '\n' '|' | cut -c1-400)"
grep -aE 'RECORDS-WRITE|MINT-RECORDS-SERIAL|RECORDS-SKIPPED' $D/mint-corpus.log | cut -c1-200 | head -6
else say "corpus mint skipped (U5_CORPUS=0: no corpus file changed)"; fi
step records-check 600 bash -c 'cd "$1" && python3 vs/toolchain/records.py check "$2"' _ "$M" "$D/records"
grep -a "^RECORDS-CHECK" $D/records-check.log | cut -c1-240
grep -aq "stale 0" $D/records-check.log && grep -aq "doubled 0" $D/records-check.log || { grep -a "STALE" $D/records-check.log | head -8; die "records check not clean"; }
# ── 4. back into the worktree ──
rm -rf $U5/records; cp -a $D/records $U5/records || die "copy back"
say "U5-MINT: DONE (records in $U5/records)"
echo "U5-MINT: DONE"
