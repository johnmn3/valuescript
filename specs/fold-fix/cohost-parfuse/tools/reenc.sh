#!/bin/bash
# reenc.sh <port-basename> <ns> <clone> <work> : (race-nk tools/reenc.sh, the clone and work dir as arguments) re-encode one kernel port's records (pair13-linux.sh step 4, verbatim recipe) in the
# build clone; records written to $D/renc-<port>/<ns>. One log; every failure writes a DIE line into it.
set -uo pipefail
P=$1; NS=$2; T=${3:?clone}; V=$T; D=${4:?work}; mkdir -p $D
LOG=$D/reenc-$P.log; exec >>$LOG 2>&1
export PATH=$HOME/.local/bin:$HOME/.local/opt/wabt-1.0.39/bin:$PATH TMPDIR=$D/tmp VS_PROCEDURE_STALE_OK=1; mkdir -p $TMPDIR
say(){ echo "[$(TZ=America/New_York date '+%I:%M:%S %p ET')] $*"; }
die(){ say "DIE $*"; exit 1; }
step(){ local n=$1 l=$2; shift 2; say "STEP $n"; timeout $l "$@" > $D/$P-$n.log 2>&1; local rc=$?; tail -3 $D/$P-$n.log | sed "s/^/  [$n] /"; say "STEP $n rc=$rc"; return $rc; }
B=$(sha256sum $V/src/vs/kernel/wasm/valuescript.wasm | cut -d' ' -f1)
W2W="--enable-threads --enable-exceptions --enable-multi-memory"
say "REENC $P ($NS) builder ${B:0:16} wabt $(wat2wasm --version)"
w=".work/pair-$P"; rm -rf "$V/$w"; mkdir -p "$V/$w"
if [ ! -s $D/kernel-encode.wasm ]; then
  step compile-encode 900 bash -c 'cd "$1" && vs/bin/vs compile vs/toolchain/kernel-encode.vs -o "$2"' _ "$T" "$D/kernel-encode.wasm" || die compile-encode
fi
cp $D/kernel-encode.wasm "$V/$w/kernel-encode.wasm"
step census 3600 bash -c 'cd "$1" && KERNEL_CENSUS_CHUNK=16 bash toolchain/kernel-census "src/vs/kernel/wasm/$2.vs" k1 "$3/kernel-encode.wasm" "$3/plan"' _ "$V" "$P" "$w" || die census
grep -a -q "refused 0 · failed 0" $D/$P-census.log || die "census not clean: $(tail -1 $D/$P-census.log)"
step ref-emit 1800 bash -c 'cd "$1" && KERNEL_KEYSTREAM=1 bash toolchain/dsl-emit "$2/plan/wat-port.wasm" "src/vs/kernel/wasm/$3.vs" "$2/ref.wat" "$2/emitw"' _ "$V" "$w" "$P" || die ref-emit
ncen=$(wc -l < "$V/$w/plan/defns"); nfunc=$(grep -ao '(func ' "$V/$w/ref.wat" | wc -l); say "census defns $ncen, ref.wat funcs $nfunc"
[ "$nfunc" -ge "$ncen" ] || die "ref-emit wrote $nfunc funcs for $ncen defns"
step ref-wasm 300 bash -c 'cd "$1" && wat2wasm $3 "$2/ref.wat" -o "$2/ref.wasm"' _ "$V" "$w" "$W2W" || die ref-wasm
step parity 600 bash -c 'cd "$1" && python3 toolchain/kernel-encode-parity "$2/ref.wasm" "$2/plan/encode.out"' _ "$V" "$w" || die parity
rm -rf $D/renc-$P; step records 600 python3 $V/toolchain/kernel-records "$V/src/vs/kernel/wasm/$P.vs" "$NS" "$V/$w/plan" "$V/$w/plan/encode.out" "$B" "$D/renc-$P" || die records
[ -d "$D/renc-$P/$NS" ] || die "no $NS records written"
say "REENC-DONE $P $(ls $D/renc-$P/$NS | wc -l) records"
