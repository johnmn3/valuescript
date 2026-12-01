#!/usr/bin/env bash
# Build the native engine and the front / kernel / core+lib AOT objects for this host (or CROSS), then pack.
# Usage: build-and-pack.sh <host> <tree-root> <dest-dir>
# Env: CROSS=1 with host darwin-x86_64 on an arm64 Mac (clang -target), else host must match uname.
set -euo pipefail
host=${1:?}; tree=${2:?}; dest=${3:?}
tree=$(cd "$tree" && pwd)
aot="$tree/spike/chicory-selfhost/aot"
out="$aot/out"
self_host() {
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64|Linux-amd64) echo linux-x86_64 ;;
    Linux-aarch64|Linux-arm64) echo linux-aarch64 ;;
    Darwin-arm64) echo darwin-aarch64 ;;
    Darwin-x86_64) echo darwin-x86_64 ;;
    MINGW*|MSYS*|CYGWIN*|Windows_NT-*) echo windows-x86_64 ;;
    *) echo unknown ;;
  esac
}
me=$(self_host)
if [ "$me" != "$host" ] && [ "${CROSS:-0}" != 1 ]; then
  echo "build-and-pack.sh: this machine is $me, asked for $host (set CROSS=1 to cross-compile)" >&2
  exit 1
fi
export TMPDIR="${TMPDIR:-/tmp}"
mkdir -p "$TMPDIR" "$out" "$dest"

# 1. the engine binaries. CI runners have a host cc; use it (VS_HOST_CC=1). clang.wasm's
#    first-run boot is the fallback for a machine with no cc, but on Actions it failed at
#    link time (`-fuse-ld=lld` without -B, and ld64.lld -platform_version on macOS).
if [ ! -x "$out/vs" ] && [ ! -x "$out/vs.exe" ]; then
  echo "build-and-pack: building the engine (vs, vs-aot, vs-load)…"
  hostcc=$(command -v clang || command -v cc || command -v gcc || true)
  if [ -n "$hostcc" ]; then
    "$hostcc" -O2 -w -o "$out/build" "$aot/build.c"
    VS_HOST_CC=1 VS_ENGINE_CC="$hostcc" "$out/build"
  else
    VS_PREBUILT=0 VS_BOOT=1 "$tree/bin/vs" --version || true
  fi
  [ -x "$out/vs" ] || [ -x "$out/vs.exe" ] || { echo "engine build failed; see $out/boot.log or cc-*.log" >&2; exit 1; }
fi
export VS_HOST_CC="${VS_HOST_CC:-1}"
VS_AOT="$out/vs-aot"
[ -x "$VS_AOT" ] || VS_AOT="$out/vs-aot.exe"
[ -x "$VS_AOT" ] || { echo "no vs-aot" >&2; exit 1; }

install_obj() { # install_obj <wasm> <label>
  local wasm=$1 label=$2 so
  echo "build-and-pack: vs-aot --build $label ($wasm)"
  so=$("$VS_AOT" --build "$wasm")
  [ -f "$so" ] || { echo "no module.so for $label" >&2; exit 1; }
  # key is the parent of the host.recipe directory
  local hostdir keydir key
  hostdir=$(dirname "$so")
  keydir=$(dirname "$hostdir")
  key=$(basename "$keydir")
  mkdir -p "$aot/prebuilt/$key/$host"
  cp -a "$so" "$aot/prebuilt/$key/$host/module.so"
  echo "  $label key $key -> prebuilt/$key/$host/module.so ($(wc -c < "$so" | tr -d ' ') B)"
}

front="$tree/src/vs/main/front.wasm"
kernel="$tree/src/vs/kernel/wasm/valuescript.wasm"
core="$tree/src/vs/kernel/wasm/valuescript-core.wasm"
[ -f "$front" ] && install_obj "$front" front
[ -f "$kernel" ] && install_obj "$kernel" kernel
[ -f "$core" ] && install_obj "$core" core

# core+lib: derive the variant, then build it. Needs the kernel object we just built.
derive_core_lib() {
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}/vs/engine-prebuilt-build"
  local tmp="$cache/core-lib.$$"
  mkdir -p "$tmp"
  cp -a "$kernel" "$tmp/valuescript.wasm"
  [ -f "${kernel%.wasm}.names" ] && cp -a "${kernel%.wasm}.names" "$tmp/valuescript.names"
  # drop list: keep only the lib module. If we cannot derive, skip (receipt notes the gap).
  # Running the kernel's `core` verb: vs-aot --dir tmp::/ valuescript.wasm core valuescript.wasm
  # With no drop file the committed core is produced; for +lib we need the module index.
  local idx="${core%.wasm}.modules"
  if [ ! -f "$idx" ]; then
    echo "build-and-pack: no $idx; packing committed core only"
    echo "GAP: core+lib variant not derived (no module index)" >> "$dest/GAPS-$host.txt"
    rm -rf "$tmp"
    return 0
  fi
  python3 - "$idx" "$tmp/drop.txt" <<'PY'
import sys
idx,drop=sys.argv[1],sys.argv[2]
keep={"lib"}
out=[]
for line in open(idx,encoding="utf-8",errors="replace"):
    parts=line.rstrip("\n").split("\t")
    if len(parts)>=4 and parts[0]=="drop" and parts[1] not in keep:
        out.append(f"{parts[2]}\t{parts[3]}\n")
open(drop,"w").writelines(out)
print(f"drop {len(out)} functions (kept lib) from {idx}")
PY
  if [ ! -s "$tmp/drop.txt" ]; then
    echo "build-and-pack: drop.txt empty; packing committed core only"
    echo "GAP: core+lib drop list was empty" >> "$dest/GAPS-$host.txt"
    rm -rf "$tmp"
    return 0
  fi
  if "$VS_AOT" --dir "$tmp::/" "$tmp/valuescript.wasm" core drop drop.txt valuescript.wasm \
        > "$tmp/core.log" 2>&1 && [ -f "$tmp/valuescript-core.wasm" ]; then
    install_obj "$tmp/valuescript-core.wasm" core+lib
  else
    echo "build-and-pack: core+lib derive failed (log $tmp/core.log)"
    echo "GAP: core+lib derive failed" >> "$dest/GAPS-$host.txt"
    tail -20 "$tmp/core.log" || true
  fi
  rm -rf "$tmp"
}
derive_core_lib

# core+rx and core+rx+lib: the snapshot / some compiles use them (first -e snap built core+rx+lib).
derive_core_variant() {
  local label=$1
  shift
  local idx="${core%.wasm}.modules"
  if [ ! -f "$idx" ]; then
    echo "build-and-pack: no $idx; skip $label"
    echo "GAP: $label not derived (no module index)" >> "$dest/GAPS-$host.txt"
    return 0
  fi
  local cache="${XDG_CACHE_HOME:-$HOME/.cache}/vs/engine-prebuilt-build"
  local tmp="$cache/core-var.$$.$label"
  mkdir -p "$tmp"
  cp -a "$kernel" "$tmp/valuescript.wasm"
  [ -f "${kernel%.wasm}.names" ] && cp -a "${kernel%.wasm}.names" "$tmp/valuescript.names"
  python3 - "$idx" "$tmp/drop.txt" "$@" <<'PY'
import sys
idx, drop, keep = sys.argv[1], sys.argv[2], set(sys.argv[3:])
out = []
for line in open(idx, encoding="utf-8", errors="replace"):
    parts = line.rstrip("\n").split("\t")
    if len(parts) >= 4 and parts[0] == "drop" and parts[1] not in keep:
        out.append(f"{parts[2]}\t{parts[3]}\n")
open(drop, "w").writelines(out)
print(f"drop {len(out)} functions (kept {sorted(keep)}) from {idx}")
PY
  # An empty drop list is correct when every core-modules module is kept (rx+lib): the front's
  # core-variant still runs the core verb, just without `drop drop.txt` (src/vs/main/build.vs).
  if [ -s "$tmp/drop.txt" ]; then
    set -- core drop drop.txt valuescript.wasm
  else
    echo "build-and-pack: $label keeps every core-modules module (empty drop list); running core with no drop file"
    set -- core valuescript.wasm
  fi
  if "$VS_AOT" --dir "$tmp::/" "$tmp/valuescript.wasm" "$@" \
        > "$tmp/core.log" 2>&1 && [ -f "$tmp/valuescript-core.wasm" ]; then
    mkdir -p "$aot/prebuilt/eval-any"
    cp -a "$tmp/valuescript-core.wasm" "$aot/prebuilt/eval-any/valuescript-core+$label.wasm"
    [ -f "$tmp/valuescript-core.names" ] && cp -a "$tmp/valuescript-core.names" "$aot/prebuilt/eval-any/valuescript-core+$label.names"
    install_obj "$tmp/valuescript-core.wasm" "core+$label"
  else
    echo "build-and-pack: core+$label derive failed (log $tmp/core.log)"
    echo "GAP: core+$label derive failed" >> "$dest/GAPS-$host.txt"
    tail -20 "$tmp/core.log" || true
  fi
  rm -rf "$tmp"
}
derive_core_variant rx rx
derive_core_variant rx+lib rx lib

# THE FIRST-CALL TOOLS: eval-any (the generic -e evaluator), eval-snap (the wizer), and attach-sourcemap
# (every front compile). Compiled once here and packed with their AOT objects so a fresh clone's first -e
# never invokes clang.wasm.
compile_tool() { # compile_tool <src.vs> <out.wasm> <label>
  local src=$1 outw=$2 label=$3
  echo "build-and-pack: vs compile $label ($src)"
  mkdir -p "$(dirname "$outw")"
  if VS_E_SNAP=0 "$tree/bin/vs" compile "$src" -o "$outw"; then
    [ -f "$outw" ] || { echo "build-and-pack: $label compile produced no wasm" >&2; return 1; }
    install_obj "$outw" "$label"
    if [ -f "${outw%.wasm}.threads.wasm" ]; then
      install_obj "${outw%.wasm}.threads.wasm" "$label.threads"
    fi
    return 0
  fi
  echo "build-and-pack: $label compile failed"
  echo "GAP: $label compile failed" >> "$dest/GAPS-$host.txt"
  return 1
}

packc="${TMPDIR:-/tmp}/engine-prebuilt-compile-$$"
mkdir -p "$packc" "$aot/prebuilt/eval-any" "$aot/prebuilt/tools"
export XDG_CACHE_HOME="$packc"
export VS_E_SNAP=0
# attach-sourcemap first (vs-tool compiles it during this compile, keyed into vs-tools/)
if compile_tool "$tree/toolchain/attach-sourcemap.vs" "$aot/prebuilt/tools/attach-sourcemap.wasm" attach-sourcemap; then
  if ls "$packc/vs-tools"/attach-sourcemap-*.wasm >/dev/null 2>&1; then
    cp -a "$packc/vs-tools"/attach-sourcemap-* "$aot/prebuilt/tools/" 2>/dev/null || true
  fi
fi
compile_tool "$tree/toolchain/eval-any.vs" "$aot/prebuilt/eval-any/eval-any.wasm" eval-any || true
compile_tool "$tree/toolchain/eval-snap.vs" "$aot/prebuilt/eval-any/eval-snap.wasm" eval-snap || true
# seed-friendly copies of the keyed vs-tool outputs (fetch.sh copies these into $XDG_CACHE_HOME/vs-tools)
if [ -d "$packc/vs-tools" ]; then
  mkdir -p "$aot/prebuilt/tools"
  find "$packc/vs-tools" -maxdepth 1 -type f \( -name '*.wasm' -o -name '*.names' \) -exec cp -a {} "$aot/prebuilt/tools/" \;
fi
unset XDG_CACHE_HOME

bash "$tree/toolchain/engine-prebuilt/pack.sh" "$host" "$aot" "$dest"
echo "build-and-pack: done $host -> $dest"
