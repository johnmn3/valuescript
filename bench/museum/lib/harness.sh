# lib/harness.sh — sourced by run.sh and ref.sh. One probe run on one engine, hashed the same way on both.
#
#   exec_probe ENGINE ID MODE FILE INPUT N WORKERS   ->  stdout: "rc hash allocs units ns"
#
# ENGINE is `jvm` (JVM Clojure + shim/, the reference) or `vs:<tree>` (a ValueScript checkout whose
# src/vs/kernel/wasm/valuescript.wasm is the builder). The probe runs with $MUSEUM_DATA as its working directory
# (VS preopens the working directory as `/`), so every path it gets is relative. The hash is sha256 over the
# probe's stdout minus its `#museum` line, then the bytes of its output file or of what the loopback peer
# received, if the mode has one; first 16 hex digits.

MUSEUM_DIR="${MUSEUM_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
MUSEUM_DATA="${MUSEUM_DATA:-/workspace/jobs/vol/1brc/museum-data}"
MUSEUM_TIMEOUT="${MUSEUM_TIMEOUT:-1800}"

ts() { TZ=America/New_York date '+%Y-%m-%d %I:%M:%S %p ET'; }
log() { echo "[$(ts)] $*" >&2; }

data_file() { # KIND N -> relative file name, generated on first use
  local f="$1-$2.txt"
  [ -s "$MUSEUM_DATA/$f" ] || python3 "$MUSEUM_DIR/lib/gen.py" "$1" "$2" "$MUSEUM_DATA/$f" || return 1
  echo "$f"
}

start_peer() { # MODE FILE -> PEER_PORT, PEER_PID (no command substitution: the peer must not hold its pipe)
  local pf="$MUSEUM_DATA/.port.$$"
  rm -f "$pf"
  python3 "$MUSEUM_DIR/lib/peer.py" "$1" "$pf" "$MUSEUM_DATA/$2" > /dev/null 2>&1 < /dev/null &
  PEER_PID=$!
  local i
  for i in $(seq 1 300); do [ -s "$pf" ] && break; sleep 0.1; done
  PEER_PORT="$(cat "$pf" 2>/dev/null)"
  rm -f "$pf"
}

engine_cmd() { # ENGINE MODE WORKERS FILE -> the command words in CMD (array)
  local eng="$1" mode="$2" w="$3" file="$4"
  case "$eng" in
    jvm) CMD=(clojure -Sdeps "{:paths [\"$MUSEUM_DIR/shim\"]}" -M -e "(require 'vs.core 'vs.net)" "$MUSEUM_DIR/$file") ;;
    vs:*)
      local t="${eng#vs:}"
      case "$mode" in
        d2s | s2d | a2s) CMD=(python3 "$t/term/hosts/wasmtime/vs-term" --bridge "$MUSEUM_DIR/$file") ;;
        # every vs run is multi-threaded (a worker a core by default): the workers named on every run, so the w column
        # is the count the run had; there is no mesh verb
        *) CMD=("$t/bin/vs" run --workers "$w" "$MUSEUM_DIR/$file") ;;
      esac ;;
  esac
}

exec_probe() {
  local eng="$1" id="$2" mode="$3" file="$4" input="$5" n="$6" w="${7:-1}"
  local tag="$id-$n-$$" in="" out="" port="" args=() rc
  mkdir -p "$MUSEUM_DATA"
  [ "$input" = - ] || in="$(data_file "$input" "$n")" || { echo "90 gen-failed 0 0 0"; return; }
  PEER_PID= PEER_PORT=
  case "$mode" in
    run) args=("$n") ;;
    disk) args=("$in") ;;
    d2d) out="out-$tag.txt"; args=("$in" "$out") ;;
    d2s) out="sink-$tag.txt"; start_peer sink "$out"; port="$PEER_PORT"; args=("$in" "$port") ;;
    s2d) out="out-$tag.txt"; start_peer source "$in"; port="$PEER_PORT"; args=("$port" "$out") ;;
    a2s) out="sink-$tag.txt"; start_peer sink "$out"; port="$PEER_PORT"; args=("$n" "$port") ;;
  esac
  if [ -n "$PEER_PID" ] && [ -z "$port" ]; then kill "$PEER_PID" 2>/dev/null; echo "91 no-peer 0 0 0"; return; fi
  engine_cmd "$eng" "$mode" "$w" "$file"
  local so="$MUSEUM_DATA/.so-$tag" se="$MUSEUM_DATA/.se-$tag"
  (cd "$MUSEUM_DATA" && timeout "$MUSEUM_TIMEOUT" "${CMD[@]}" "${args[@]}" > "$so" 2> "$se" < /dev/null)
  rc=$?
  if [ -n "$PEER_PID" ]; then
    local k
    for k in $(seq 1 600); do kill -0 "$PEER_PID" 2>/dev/null || break; sleep 0.1; done
    kill "$PEER_PID" 2>/dev/null
    wait "$PEER_PID" 2>/dev/null
  fi
  local hash meta
  hash="$({ grep -v '^#museum' "$so"; [ -n "$out" ] && cat "$MUSEUM_DATA/$out" 2>/dev/null; } | sha256sum | cut -c1-16)"
  meta="$(grep '^#museum' "$so" | tail -1)"
  if [ "$rc" != 0 ] || [ -z "$meta" ]; then
    log "$id n=$n $eng rc=$rc: $(head -c 400 "$se" | tr '\n' ' ') … $(tail -c 300 "$se" | tr '\n' ' ')"
    mkdir -p "${MUSEUM_WORK:-/workspace/jobs/vol/1brc/museum-work}"
    cp "$se" "${MUSEUM_WORK:-/workspace/jobs/vol/1brc/museum-work}/fail-$id-$n.err" 2>/dev/null
    [ "$rc" = 0 ] && rc=92
  fi
  rm -f "$so" "$se" "$MUSEUM_DATA/$out" 2>/dev/null
  # "#museum units U allocs A ns T"
  set -- $meta
  echo "$rc $hash ${5:-0} ${3:-0} ${7:-0}"
}

manifest_rows() { # [REGEX] -> manifest rows (tab-separated), id matching REGEX
  awk -F'\t' -v re="${1:-.}" '!/^#/ && $1 ~ re' "$MUSEUM_DIR/manifest.tsv"
}
