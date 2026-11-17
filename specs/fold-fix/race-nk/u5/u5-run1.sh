#!/bin/bash
# u5-run1.sh <label> <image.wasm> <probe.vs> [eve root] — one probe through THE SESSION route on a dev image (the macro
# lane's sem.sh route: VS_CLI_SESSION_IMAGE=<image> VS_CLI_HOST=embed VS_CLI_COMPILE=session, this worktree's launcher,
# `--cli run`), a fresh directory per run, the cwasm cache shared by the runs of one image. The program is linked by the
# installed pair (R9D) as the launcher links it. Prints the probe's stdout, then `rc=<n> <seconds> s`; the kept session
# dir (VS_SESSION_KEEP=1) is under /home/user/w/runs/u5/<label>/tmp.
set -u
LBL=$1; IMG=$2; PRB=$3; EVE=${4:-/home/user/w/eve-u5}
U5=/home/user/w/wt/u5; X=/home/user/w/runs/u5/$LBL; C=/home/user/w/runs/u5/cache-$(sha256sum < "$IMG" | cut -c1-16)
rm -rf "$X"; mkdir -p "$X/tmp" "$X/src" "$C"; cp "$PRB" "$X/src/"
t0=$(date +%s)
(cd $X/src && TMPDIR=$X/tmp XDG_CACHE_HOME=$C VS_EVE_ROOT="$EVE" VS_CLI_SESSION_IMAGE="$IMG" VS_CLI_HOST=embed VS_CLI_COMPILE=session \
  VS_SESSION_KEEP=1 env ${U5_EXTRA_ENV:-} timeout ${U5_TIMEOUT:-300} bash $U5/scripts/vs-wasm-leg --cli run "$(basename "$PRB")") > $X/out 2> $X/err; rc=$?
cat $X/out; echo "rc=$rc $(( $(date +%s) - t0 )) s · err: $(grep -av '^W ' $X/err | grep -a 'E \|X \|trap\|panic\|error' | head -3 | cut -c1-200 | tr '\n' '|')"
