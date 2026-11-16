#!/usr/bin/env bash
# Regression: file size/offset past 4 GiB, and a >4 GB streamed fold's hash vs cfast.
#
#   1. Sparse file of size (2^32 + 123456789) bytes. wasi/file-size must equal stat.
#      file-range-size / FileRange len are printed (pair 11's baked core still
#      truncates them; the core.vs fix lands in a later pair).
#   2. If a dense >=4.3 GB 1BRC file can be built (concat of m5.txt), compile
#      vanilla_stream.vs (64-bit wasi/file-size driver), run 1w, compare hash
#      and MAIN rows to cfast.
#
# Does not touch the repo's installed kernel/wasm pair. Work dir is ephemeral.
set -euo pipefail

ROOT=${ROOT:-$(cd "$(dirname "$0")/../../.." && pwd)}
WORK=${WORK:-/workspace/jobs/vol/1brc/size64-reg}
PAIR=${VS_PAIR_DIR:-$ROOT/specs/fold-fix/pair11/pair}
M5=${M5:-}
SIZE=$(( (1<<32) + 123456789 ))   # 4,414,424,085 bytes; mod 2^32 = 123456789
NEED_HASH=${NEED_HASH:-1}

say() { printf '%s %s\n' "$(date '+%I:%M:%S %p ET')" "$*"; }
die() { say "FAIL: $*"; exit 1; }

cleanup() {
  if [ -n "${SPARSE:-}" ]; then rm -f "$SPARSE"; fi
  if [ -n "${DENSE:-}" ] && [ "${KEEP_DENSE:-0}" != 1 ]; then rm -f "$DENSE"; fi
}
trap cleanup EXIT

[ -s "$PAIR/valuescript.wasm" ] && [ -s "$PAIR/valuescript-core.wasm" ] && [ -s "$PAIR/kernel.wasm" ] \
  || die "pair not found at $PAIR"

mkdir -p "$WORK/vs/src/vs/kernel/wasm" "$WORK/bench" "$WORK/runs"
# Isolated tree: symlink the repo, but install pair 11 binaries into a private wasm dir
# (do not overwrite the repo's c0ed/be93 kernel/wasm).
if [ ! -e "$WORK/vs/bin" ]; then
  ln -s "$ROOT/bin" "$WORK/vs/bin"
  ln -s "$ROOT/scripts" "$WORK/vs/scripts"
  ln -s "$ROOT/term" "$WORK/vs/term"
  ln -s "$ROOT/wasm-threads" "$WORK/vs/wasm-threads"
  [ -e "$ROOT/package.json" ] && ln -s "$ROOT/package.json" "$WORK/vs/package.json"
  mkdir -p "$WORK/vs/src/vs/kernel"
  for p in "$ROOT/src/vs/"*; do
    n=$(basename "$p")
    if [ "$n" != kernel ]; then ln -s "$p" "$WORK/vs/src/vs/$n"; fi
  done
  for p in "$ROOT/src/vs/kernel/"*; do
    n=$(basename "$p")
    if [ "$n" != wasm ]; then ln -s "$p" "$WORK/vs/src/vs/kernel/$n"; fi
  done
  for p in "$ROOT/src/vs/kernel/wasm/"*; do
    n=$(basename "$p")
    case "$n" in
      valuescript.wasm|valuescript.symtab|valuescript.names|valuescript.manifest.json|\
      valuescript-core.wasm|valuescript-core.symtab|valuescript-core.names|valuescript-core.manifest.json|\
      valuescript-core.modules|kernel.wasm|runtime.wasm) ;;
      *) ln -s "$p" "$WORK/vs/src/vs/kernel/wasm/$n" ;;
    esac
  done
fi
for f in valuescript.wasm valuescript.symtab valuescript.names valuescript.manifest.json \
         valuescript-core.wasm valuescript-core.symtab valuescript-core.names valuescript-core.manifest.json \
         valuescript-core.modules kernel.wasm runtime.wasm; do
  [ -e "$PAIR/$f" ] && cp -a "$PAIR/$f" "$WORK/vs/src/vs/kernel/wasm/$f"
done
[ -x "$WORK/vs/bin/vs" ] || die "bin/vs missing in isolated tree"

SPARSE=$WORK/bench/sparse-4g.dat
say "sparse file $SPARSE size=$SIZE (2^32+123456789)"
: > "$SPARSE"
# POSIX sparse: seek past EOF and write one byte, then truncate to exact size
python3 - "$SPARSE" "$SIZE" <<'PY'
import os, sys
path, size = sys.argv[1], int(sys.argv[2])
fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o644)
try:
    os.lseek(fd, size - 1, os.SEEK_SET)
    os.write(fd, b"\n")
    os.ftruncate(fd, size)
finally:
    os.close(fd)
print("wrote sparse", path, "stat", os.path.getsize(path))
PY
stat_sz=$(stat -c '%s' "$SPARSE")
[ "$stat_sz" = "$SIZE" ] || die "stat size $stat_sz != $SIZE"

PROBE=$ROOT/specs/fold-fix/probes/file_size64_probe.vs
[ -f "$PROBE" ] || die "missing $PROBE"
say "compile file_size64_probe.vs with pair 11"
set +e
( cd "$WORK/vs" && VS_COMPILE_CACHE=0 timeout 600 ./bin/vs compile "$PROBE" -o "$WORK/bench/size64.wasm" ) \
  > "$WORK/runs/build-size64.log" 2>&1
rc=$?
set -e
if [ $rc != 0 ] || [ ! -s "$WORK/bench/size64.wasm" ]; then
  tail -40 "$WORK/runs/build-size64.log"
  die "compile file_size64_probe failed rc=$rc"
fi
# probe is single-thread; vs-mesh runs the untransformed wasm too if we pass it, but
# vs run is simpler and uses the same pair.
# vs run preopens the working directory (or the source dir) as guest / —
# use a relative path from bench/, where the sparse file lives.
cp "$PROBE" "$WORK/bench/file_size64_probe.vs"
say "run size probe on sparse file"
set +e
( cd "$WORK/bench" && timeout 120 "$WORK/vs/bin/vs" run ./file_size64_probe.vs -- sparse-4g.dat ) \
  > "$WORK/runs/probe-size64.out" 2>"$WORK/runs/probe-size64.err"
prc=$?
set -e
if [ $prc != 0 ]; then
  echo "----- stdout -----"; cat "$WORK/runs/probe-size64.out"
  echo "----- stderr -----"; tail -40 "$WORK/runs/probe-size64.err"
  die "size probe failed rc=$prc"
fi
cat "$WORK/runs/probe-size64.out"
wsize=$(sed -n 's/^wasi\/file-size //p' "$WORK/runs/probe-size64.out" | tail -1 | tr -d '[:space:]')
frsz=$(sed -n 's/^file-range-size //p' "$WORK/runs/probe-size64.out" | tail -1 | tr -d '[:space:]')
[ -n "$wsize" ] || die "probe printed no wasi/file-size"
if [ "$wsize" != "$SIZE" ] && [ "$wsize" != "${SIZE}.0" ]; then
  die "wasi/file-size $wsize != stat $SIZE (kernel/host size is truncated)"
fi
say "PASS wasi/file-size=$wsize equals stat $SIZE"
if [ "$frsz" = "$SIZE" ] || [ "$frsz" = "${SIZE}.0" ]; then
  say "PASS file-range-size=$frsz (core stamp is 64-bit in this pair)"
else
  say "NOTE file-range-size=$frsz (stat $SIZE, mod 2^32=$((SIZE % (1<<32)))) — expected on pair 11's baked core; fixed in src/vs/core.vs for a later pair"
fi

if [ "$NEED_HASH" != 1 ]; then
  say "skip dense hash compare (NEED_HASH=$NEED_HASH)"
  exit 0
fi

# locate a 5M-row m5.txt to concatenate
if [ -z "$M5" ]; then
  for cand in \
      /workspace/jobs/vol/1brc/w11/bench/m5.txt \
      /workspace/jobs/vol/1brc/wvs10c/bench/m5.txt \
      /workspace/jobs/vol/1brc/wvs/bench/m5.txt \
      "$ROOT/../w11/bench/m5.txt"; do
    if [ -s "$cand" ]; then M5=$cand; break; fi
  done
fi
[ -n "$M5" ] && [ -s "$M5" ] || die "no m5.txt found to build a dense >4 GB file (set M5=)"

m5_bytes=$(stat -c '%s' "$M5")
copies=$(( (SIZE + m5_bytes - 1) / m5_bytes ))
# one extra copy so we are comfortably past 4.3 GB
copies=$((copies + 1))
DENSE=$WORK/bench/v4g.txt
need=$((copies * m5_bytes))
avail=$(df -Pk "$WORK" | awk 'NR==2{print $4}')
# avail is KB
if [ $((need / 1024 + 1024*1024)) -gt ${avail:-0} ]; then
  die "need ~$((need/1024/1024)) MB for dense file, have ${avail:-0} KB on $WORK"
fi
m5_rows=$(wc -l < "$M5" | tr -d ' ')
rows=$((copies * m5_rows))
say "dense file $DENSE = ${copies} x $M5 ($m5_bytes B, $m5_rows rows) -> $need bytes, $rows rows"
python3 - "$M5" "$DENSE" "$copies" <<'PY'
import sys, shutil
src, dst, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
with open(dst, "wb") as out:
    for i in range(n):
        with open(src, "rb") as inp:
            shutil.copyfileobj(inp, out, 8 << 20)
        if (i + 1) % 10 == 0 or i + 1 == n:
            print("copied", i + 1, "/", n, "bytes", out.tell(), flush=True)
PY
dstat=$(stat -c '%s' "$DENSE")
[ "$dstat" -ge 4300000000 ] || die "dense file is $dstat bytes, want >= 4300000000"
drows=$(wc -l < "$DENSE" | tr -d ' ')
[ "$drows" = "$rows" ] || die "dense rows $drows != $rows"

# cfast
csrc=$ROOT/bench/1brc/cfast.c
[ -f "$csrc" ] || die "cfast.c not found"
say "build cfast"
cc -O3 -pthread -o "$WORK/bench/cfast" "$csrc"
ans_hash() { grep -aE '^\{|^stations=' "$1" | sha256sum | awk '{print substr($1,1,16)}'; }

say "cfast 1w on dense file ($drows rows)"
set +e
timeout 600 "$WORK/bench/cfast" "$DENSE" --workers 1 > "$WORK/runs/cfast-4g.out" 2>"$WORK/runs/cfast-4g.err"
crc=$?
set -e
[ $crc = 0 ] || { tail -20 "$WORK/runs/cfast-4g.err"; die "cfast failed rc=$crc"; }
chash=$(ans_hash "$WORK/runs/cfast-4g.out")
crows=$(sed -n 's/.*rows=\([0-9][0-9]*\).*/\1/p' "$WORK/runs/cfast-4g.err" | tail -1)
say "cfast hash=$chash rows=${crows:-?} (expect $drows)"
[ "${crows:-}" = "$drows" ] || die "cfast rows ${crows:-missing} != $drows"

# compile + transform vans
vsrc=$ROOT/specs/fold-fix/probes/vanilla_stream.vs
[ -f "$vsrc" ] || die "missing $vsrc"
say "compile vanilla_stream.vs (vans)"
set +e
( cd "$WORK/vs" && VS_COMPILE_CACHE=0 timeout 900 ./bin/vs compile "$vsrc" -o "$WORK/bench/vans.wasm" ) \
  > "$WORK/runs/build-vans.log" 2>&1
vrc=$?
set -e
if [ $vrc != 0 ] || [ ! -s "$WORK/bench/vans.wasm" ]; then
  tail -50 "$WORK/runs/build-vans.log"
  die "compile vans failed rc=$vrc"
fi
say "transform vans"
set +e
python3 -I "$ROOT/wasm-threads/transform.py" "$WORK/bench/vans.wasm" "$WORK/bench/vans.names" "$WORK/bench/vans.threads.wasm" \
  > "$WORK/runs/transform-vans.log" 2>&1
trc=$?
set -e
if [ $trc != 0 ] || [ ! -s "$WORK/bench/vans.threads.wasm" ]; then
  tail -40 "$WORK/runs/transform-vans.log"
  die "transform vans failed rc=$trc"
fi

say "vans 1w on dense file"
set +e
( cd "$WORK/vs" && timeout 600 python3 "$ROOT/term/hosts/wasmtime/vs-mesh" \
    "$WORK/bench/vans.threads.wasm" --workers 1 -- "$DENSE" 250000 phases ) \
  > "$WORK/runs/vans-4g.out" 2>"$WORK/runs/vans-4g.err"
vrc=$?
set -e
if [ $vrc != 0 ]; then
  tail -40 "$WORK/runs/vans-4g.err"
  tail -20 "$WORK/runs/vans-4g.out"
  die "vans failed rc=$vrc"
fi
vhash=$(ans_hash "$WORK/runs/vans-4g.out")
vrows=$(sed -n 's/.*MAIN rows \([0-9][0-9]*\).*/\1/p' "$WORK/runs/vans-4g.out" | tail -1)
say "vans hash=$vhash MAIN rows=${vrows:-?} (expect $drows)"
if [ "${vrows:-}" != "$drows" ]; then
  die "vans MAIN rows ${vrows:-missing} != $drows (32-bit size/offset truncation or a short read)"
fi
if [ "$vhash" != "$chash" ]; then
  die "hash mismatch vans=$vhash cfast=$chash"
fi
say "PASS >4 GB streamed vans hash=$vhash equals cfast, rows=$drows"
echo "OK"
