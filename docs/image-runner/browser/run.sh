#!/bin/sh
# run.sh <tag> <manifest> [cache=idb|none] [clear=1] : one boot in headless Chrome; prints BROWSER-RESULT
# profile dir persists IndexedDB between a cold and a warm run: ~/.cache/vs-boot/<key>/chrome-profile
L=/workspace/image-runner-spike; W=$L/work; H=$(dirname "$0")
PORT=${PORT:-18950}; PROF=${PROF:-$HOME/.cache/vs-boot/f45b5f57dd240d58-core-chrome/profile}
[ "$4" = 1 ] && rm -rf "$PROF"; mkdir -p "$PROF"
node $H/server.mjs $PORT $W/image-core.jar $W/u1/u1-leg-delta.jar $2 $W/smoke.in > $W/br-$1.out 2>&1 &
SP=$!
timeout 120 google-chrome --headless=new --no-sandbox --disable-gpu --user-data-dir="$PROF" --no-first-run --disable-extensions "http://127.0.0.1:$PORT/?cache=${3:-idb}&tag=$1" > $W/br-$1.chrome 2>&1 &
CP=$!
for i in $(seq 240); do kill -0 $SP 2>/dev/null || break; sleep 0.5; done
kill $CP 2>/dev/null; pkill -f "user-data-dir=$PROF" 2>/dev/null; kill $SP 2>/dev/null
cat $W/br-$1.out | cut -c1-1500
