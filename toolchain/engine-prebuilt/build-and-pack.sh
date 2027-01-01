#!/usr/bin/env bash
# Build the native engine and the front / kernel / core+lib AOT objects for this host (or CROSS), then pack.
# Usage: build-and-pack.sh <host> <tree-root> <dest-dir>
# Env: CROSS=1 with host darwin-x86_64 on an arm64 Mac (clang -target), else host must match uname.
set -euo pipefail
# A pack reads no input. run_to starts each warm-up in a process group of its own, and a background group that reads a
# terminal is stopped (SIGTTIN) until run_to's bound: `vs edit --no-open` sat its full 600 s on John's Mac (2026-12-03,
# release 3d5610df643, the pack started from a terminal), where the lane box's run, stdin /dev/null, ended it at once
# ("hello.vs: 176 bytes, 0 saves"). The REPL warm-ups pipe their own ':quit' into run_to and are unaffected.
exec < /dev/null
host=${1:?}; tree=${2:?}; dest=${3:?}
tree=$(cd "$tree" && pwd)
# Windows (Git Bash / MSYS2): the workflow's destination is D:\a\_temp/engine-prebuilt, and GNU tar reads an archive
# name with a colon as host:path — "tar: Cannot connect to D: resolve failed" (run 46803357166, the last step, after
# the front, the kernel, the core and the tool objects had all built). The POSIX spelling has no colon. winpath is the
# other direction, for an argument MSYS does not rewrite itself (`--dir <path>::/` reached vs-load as /c/Users/…).
if command -v cygpath >/dev/null 2>&1; then
  dest=$(cygpath -u "$dest")
  winpath() { cygpath -m "$1"; }
else
  winpath() { printf '%s\n' "$1"; }
fi
aot="$tree/src/engine/aot"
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
# A MAC PACK RUNS ON macOS 11 AND LATER, whatever the runner's own version. clang takes its minimum from this
# variable; without it the engine and every module.so carry the runner's version — MEASURED 2026-12-01 on the pinned
# darwin-aarch64 pack (artifacts 4cab56a9dd, built on macos-15): LC_BUILD_VERSION minos 15.0.0 in out/vs, out/vs-aot,
# out/vs-load and module.so — and dyld refuses them on an older macOS. The first-run clang.wasm boot already targets
# <arch>-apple-macos11 (bin/vs, cc-wasm-boot.c); the pack now says the same.
case "$(uname -s)" in Darwin) export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-11.0}" ;; esac
# WINDOWS: the module's big C files need big COFF objects. MSYS2 gcc 15.2, the front's module.c (run 46798950604):
# as.exe "can't write 105 bytes to section .rdata … file too big". vs-aot takes its compiler from $CC as one word, so
# the flag rides in a two-line driver built here: gcc with -Wa,-mbig-obj in front of the arguments it was given.
if [ "$host" = windows-x86_64 ] && [ -z "${CC:-}" ] && command -v gcc >/dev/null; then
  cat > "$out/cc-bigobj.c" <<'WRAP'
#include <process.h>
#include <stdlib.h>
int main(int argc, char **argv) {
  const char **a = calloc((size_t) argc + 2, sizeof *a);
  int n = 0, i;
  if (!a) return 70;
  a[n++] = "gcc";
  a[n++] = "-Wa,-mbig-obj";
  for (i = 1; i < argc; i++) a[n++] = argv[i];
  a[n] = 0;
  return (int) _spawnvp(_P_WAIT, "gcc", a);
}
WRAP
  if gcc -O2 -o "$out/cc-bigobj.exe" "$out/cc-bigobj.c"; then
    export CC="$out/cc-bigobj.exe"
    echo "build-and-pack: windows objects through $CC (gcc -Wa,-mbig-obj)"
  fi
  rm -f "$out/cc-bigobj.c"
fi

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
# THE MODULES' COMPILER ON LINUX IS THE BUNDLED CLANG (2026-12-26), the one a user's machine compiles with; CC overrides.
# gcc 13 does not finish the emitter's kernel files that carry copied helpers (ModC.java VS_COPY): front.wasm's
# module.n._28unnamed_29.103.c ran past the 900 s stall limit; clang takes 2.2 s
if [ "$host" = linux-x86_64 ] && [ -z "${CC:-}" ] && [ -x "$out/cc-wasm-boot" ]; then export CC="$out/cc-wasm-boot"; echo "build-and-pack: modules through $CC"; fi
VS_AOT="$out/vs-aot"
[ -x "$VS_AOT" ] || VS_AOT="$out/vs-aot.exe"
[ -x "$VS_AOT" ] || { echo "no vs-aot" >&2; exit 1; }

# THE PACK REBUILDS ONLY WHAT CHANGED (John 2026-12-02: "Why are we recompiling the whole world every time? ... Are we
# choosing to recompile things incrementally?"). Every product here is keyed by its inputs and none by the engine's C:
# vs-aot's modules and objects by the module's bytes, its names and the compiler (vs-aot.c, the cache law); the front's
# programs by their sources, their library chain, the builder and the core (build.vs vs-tool-src, run.vs src-program
# and edit-compile). The pack kept everything after the front, the kernel and the core in a cache made new each run, so
# it rebuilt all of it every time. MEASURED 2026-12-02, linux-x86_64, the pack of ee70017e020, whose tree differs from
# the last pack's (1fba71fdf8c) in vs.c and two pack scripts only: the front, the kernel and the core came from the
# persistent cache whole (no C file compiled), and everything after them was built again from its .vs sources. Three
# stores now outlive the pack:
#   - vs-aot's cache, for every module the pack builds, the one bin/vs uses (VS_AOT_CACHE; before, only the front, the
#     kernel and the core used it);
#   - the front's program caches (vs-edit, vs-tools, vs-src), carried in from the last pack and back out after the
#     harvest: a hit is the front's own key lookup, and a program rebuilt under a new key drops its old key before the
#     harvest, so the pack carries no stale program (pstore below, VS_PACK_CACHE moves it);
#   - the tool compiles (compile_tool), under a key of the tree's tracked sources outside the engine, the docs, the
#     benches, the specs and these scripts (pack_src_key); a tree with changes or untracked files gets no key.
export VS_AOT_CACHE="${VS_AOT_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/vs/aot}"
pstore="${VS_PACK_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/vs/pack-cache}/$host"
mkdir -p "$VS_AOT_CACHE" "$pstore"
sha16() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | cut -c1-16; }
pack_src_key() {
  [ -z "$(git -C "$tree" status --porcelain 2>/dev/null)" ] && git -C "$tree" rev-parse -q --verify HEAD >/dev/null 2>&1 || return 0
  # the key is check-pin.sh's (one definition: release/ and the other data stay out of it there)
  (cd "$tree" && bash toolchain/engine-prebuilt/check-pin.sh --key HEAD)
}
srckey=$(pack_src_key)
echo "build-and-pack: stores $VS_AOT_CACHE ($(find "$VS_AOT_CACHE/.objects" -name '*.o' 2>/dev/null | wc -l | tr -d ' ') objects), $pstore; source key ${srckey:-none (the tree has changes)}"
# prebuilt/ holds this run's harvest and nothing else: pack.sh tars all of it. Left in place it carried whatever earlier
# runs had put there: John's Mac, the pack of 3d5610df643 (2026-12-03), 2,084,377,600 B raw, against 690,319,360 B for
# the lane box's pack of the same sources, whose prebuilt/ had been emptied by hand before the run. The stores above
# (the object cache and the program memos) are what make a run incremental; prebuilt/ is only their copy for the tar.
rm -rf "$aot/prebuilt"

install_obj() { # install_obj <wasm> <label>
  # return 1 on AOT failure (do not exit): harvest of path-keyed vs/ cache can hit
  # non-modules (MEASURED, darwin-aarch64 run 46754052004: install_obj exit 1 on
  # %var%folders%...%front.wasm aborted the pack; the gate never ran).
  local wasm=$1 label=$2 so rc
  echo "build-and-pack: vs-aot --build $label ($wasm)"
  local errf="${TMPDIR:-/tmp}/engine-prebuilt-aot-err.$$"
  # VS_AOT_KEEP_C=1: the module's universal C stays in VS_AOT_CACHE when its object is reused too (vs-aot keep_c); the
  # darwin-aarch64 pack is cross-built from it (--cross-pack emits nothing; MEASURED 2026-12-13: 15 of 36 modules lacked it)
  so=$(VS_AOT_KEEP_C=1 "$VS_AOT" --build "$wasm" 2> "$errf") && rc=0 || rc=$?
  cat "$errf" >&2
  so=${so##*$'\n'}
  if [ "$rc" -ne 0 ] || [ -z "$so" ] || [ ! -f "$so" ]; then
    echo "no module.so for $label (vs-aot exit $rc)" >&2
    # the compiler's own words: vs-aot names its log ("compile failed (module.c); log <path>"), and a runner's cache
    # is gone with the job (windows-x86_64, run 46760326361: "compile failed (module.c)" and nothing more to read)
    local cl
    cl=$(sed -n 's/.*; log \(.*cc\.log\).*/\1/p' "$errf" | tail -1)
    if [ -n "$cl" ] && [ -f "$cl" ]; then echo "---- last 40 lines of $cl" >&2; tail -40 "$cl" >&2; echo "----" >&2; fi
    rm -f "$errf"
    return 1
  fi
  rm -f "$errf"
  # key is the parent of the host.recipe directory
  local hostdir keydir key
  hostdir=$(dirname "$so")
  keydir=$(dirname "$hostdir")
  key=$(basename "$keydir")
  mkdir -p "$aot/prebuilt/$key/$host"
  # vs-aot answers with the prebuilt itself once it is installed (the object in place); nothing to copy then. A link,
  # not a copy, where the filesystem allows one: vs-aot publishes a module.so by rename and never writes it again, and
  # a copy of every module the cache already holds (~650 MB on linux-x86_64) cost the pack that much disk and time.
  [ "$so" -ef "$aot/prebuilt/$key/$host/module.so" ] \
    || ln -f "$so" "$aot/prebuilt/$key/$host/module.so" 2>/dev/null \
    || cp -a "$so" "$aot/prebuilt/$key/$host/module.so"
  echo "  $label key $key -> prebuilt/$key/$host/module.so ($(wc -c < "$so" | tr -d ' ') B)"
}

front="$tree/src/vs/main/front.wasm"
kernel="$tree/src/vs/kernel/wasm/valuescript.wasm"
core="$tree/src/vs/kernel/wasm/valuescript-core.wasm"
[ -f "$front" ] && install_obj "$front" front
# the pack's own front (vs.c THE PACK'S OWN FRONT): a fresh clone's installed front, so a front delta's hydrate runs on it
mkdir -p "$aot/prebuilt/front" && cp -a "$front" "${front%.wasm}.names" "${front%.wasm}.sources" "$aot/prebuilt/front/"

# The module translator (PIN.md THE MODULE TRANSLATOR) is C in the engine, and that C is its ValueScript's: no pack is made
# of an engine whose vs-modc-seed.c is not what the tree's sources compile to.
(cd "$tree" && mkdir -p .work/modc-seed && bin/vs compile toolchain/modc-seed.vs -o .work/modc-seed/tool.wasm \
  && src/engine/aot/out/vs-aot --host --inherit-env --dir "$PWD::/" .work/modc-seed/tool.wasm check) || { echo "build-and-pack: src/engine/aot/vs-modc-seed.c is not the C of src/engine/emit-c/modc-vs" >&2; exit 1; }
for k in "$kernel" "${kernel%.wasm}-dev.wasm"; do if [ -f "$k" ]; then install_obj "$k" "$(basename "$k" .wasm)"; fi; done   # the dev image: `vs run` (THE INCREMENTAL RUN) loads it
[ -f "$core" ] && install_obj "$core" core
# THE PINNED RELEASE TOOL (toolchain/release.pin; docs/release/RELEASE-MODEL.md): bin/vs runs it from the release store
# on vs-aot only when its object is here (VS_AOT_NO_COMPILE), else on wasmtime — John's M5 receipt
# (docs/release/receipts/mac-20261206-1702.txt) compiled it, and the front with it, on first use. Its object is keyed by
# the module's bytes alone (no .names beside a store blob), the key the client computes. The blob comes from the release
# store branch (vs release pull: $VS_RELEASE_REMOTE, else this checkout's origin), sha256-verified.
rpin="$tree/toolchain/release.pin"
if [ -f "$rpin" ]; then
  rh=$(awk '$1 == "wasm" { print $2 }' "$rpin")
  rst="${VS_RELEASE_STORE:-${XDG_CACHE_HOME:-$HOME/.cache}/vs/release/store}"
  [ -f "$rst/sha256/$rh" ] || "$tree/bin/vs" release pull || true
  rgot=""   # under set -e an absent blob made the bare $( [ -f … ] && … ) assignment end the pack (run 47827211020)
  if [ -f "$rst/sha256/$rh" ]; then rgot=$({ sha256sum "$rst/sha256/$rh" 2>/dev/null || shasum -a 256 "$rst/sha256/$rh"; } | cut -c1-64); fi
  if [ "$rgot" = "$rh" ]; then
    install_obj "$rst/sha256/$rh" release-tool || echo "build-and-pack: GAP the release tool ${rh:0:16} did not build" >&2
  else
    echo "build-and-pack: GAP the pinned release tool ${rh:0:16} is not in the release store (bin/vs runs it on wasmtime)" >&2
  fi
fi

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
  if "$VS_AOT" --dir "$(winpath "$tmp")::/" "$tmp/valuescript.wasm" core drop drop.txt valuescript.wasm \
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
  if "$VS_AOT" --dir "$(winpath "$tmp")::/" "$tmp/valuescript.wasm" "$@" \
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
  local src=$1 outw=$2 label=$3 key="" kept="" x
  mkdir -p "$(dirname "$outw")" "$packc/pack-tools"
  # the tool as the last pack of these sources compiled it: <pstore>/pack-tools/<label>-<key>.{wasm,names,threads.wasm};
  # this run's go to $packc/pack-tools, the next pack's store once this one is through (the end of this script)
  if [ -n "$srckey" ]; then
    key="$label-$(printf 'pack-tool-v1\n%s\n%s\n%s\n' "$label" "${src#"$tree"/}" "$srckey" | sha16)"
    kept="$pstore/pack-tools/$key"
  fi
  if [ -n "$key" ] && [ -s "$kept.wasm" ]; then
    echo "build-and-pack: $label from the last pack of these sources ($kept.wasm)"
    for x in wasm names threads.wasm; do if [ -f "$kept.$x" ]; then cp -a "$kept.$x" "${outw%.wasm}.$x"; fi; done
  else
    echo "build-and-pack: vs compile $label ($src)"
    if ! VS_E_SNAP=0 "$tree/bin/vs" compile "$src" -o "$outw" || [ ! -f "$outw" ]; then
      echo "GAP: $label compile failed" | tee -a "$dest/GAPS-$host.txt"; return 1
    fi
  fi
  if [ -n "$key" ]; then
    for x in wasm names threads.wasm; do if [ -f "${outw%.wasm}.$x" ]; then cp -a "${outw%.wasm}.$x" "$packc/pack-tools/$key.$x"; fi; done
  fi
  # Every `vs -e` maps the evaluator, the first one on a fresh install in 50 ms: over this size no pack is made of it.
  if [ "$label" = eval-any ] && [ "$(wc -c < "$outw")" -gt 24500000 ]; then echo "build-and-pack: eval-any.wasm is over 24,500,000 B: no pack" >&2; exit 1; fi
  install_obj "$outw" "$label"
  if [ -f "${outw%.wasm}.threads.wasm" ]; then install_obj "${outw%.wasm}.threads.wasm" "$label.threads"; fi
  return 0
}

packc="${TMPDIR:-/tmp}/engine-prebuilt-compile-$$"
mkdir -p "$packc" "$aot/prebuilt/eval-any" "$aot/prebuilt/tools"
export XDG_CACHE_HOME="$packc"
# the front's program caches as the last pack left them (see the header of the stores, after the engine's build).
# runmark: what the harvest finds newer than it was built by this run; anything older came from the store.
progdirs="vs-edit vs-tools vs-src"
runmark="$packc/.run-start"
: > "$runmark"
for d in $progdirs; do
  [ -d "$pstore/$d" ] || continue
  mkdir -p "$packc/$d"
  find "$pstore/$d" -maxdepth 1 -type f \( -name '*.wasm' -o -name '*.names' \) ! -name '*.building.wasm' -exec cp -a {} "$packc/$d/" \;
  echo "build-and-pack: $d carried in from the last pack: $(find "$packc/$d" -maxdepth 1 -name '*.wasm' | wc -l | tr -d ' ') programs"
done
export VS_E_SNAP=0
# attach-sourcemap first (vs-tool compiles it during this compile, keyed into vs-tools/)
if compile_tool "$tree/toolchain/attach-sourcemap.vs" "$aot/prebuilt/tools/attach-sourcemap.wasm" attach-sourcemap; then
  if ls "$packc/vs-tools"/attach-sourcemap-*.wasm >/dev/null 2>&1; then
    cp -a "$packc/vs-tools"/attach-sourcemap-* "$aot/prebuilt/tools/" 2>/dev/null || true
  fi
fi
compile_tool "$tree/toolchain/eval-any.vs" "$aot/prebuilt/eval-any/eval-any.wasm" eval-any || true
compile_tool "$tree/toolchain/eval-snap.vs" "$aot/prebuilt/eval-any/eval-snap.wasm" eval-snap || true
# THE -e SNAPSHOT'S TWO MODULES (vs.c snap_kick). After its first -e a clone builds its own snapshot: eval-snap
# instruments eval-any (instr.wasm), that runs to the snap point and dumps its memory, and bake-image writes the
# module vs-load maps the dump under (snap.wasm). Both are new modules to vs-aot, so on a user's machine each was a
# whole compile by clang.wasm, or — with no wasmtime — the snapshot failed and every -e stayed on eval-any (MEASURED
# 2026-12-01, linux-x86_64, no wasmtime: "cc-wasm-boot: cannot run wasmtime", "FAILED (not retried at this commit)").
# Both are functions of eval-any.wasm and eval-snap alone: snap.wasm baked from two dumps taken under different
# trees, working directories and environments is the same bytes (MEASURED, sha256 83cf438d… twice), so their objects
# are packed here under their content keys and the clone's snapshot build compiles nothing. The names are the
# kick's: no .names beside instr.wasm or snap.wasm (the key of an unnamed build is the toolchain and the module).
# which evaluator the two modules are of, written beside them: the launcher uses them with no other (vs.c snap_kick)
snap_of() { { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi; } | cut -c1-64 > "$aot/prebuilt/eval-any/snap.of"; }
snap_objects() {
  local d="$packc/snap-objects" ea="$aot/prebuilt/eval-any/eval-any.wasm" es="$aot/prebuilt/eval-any/eval-snap.wasm"
  rm -f "$aot/prebuilt/eval-any/"{instr.wasm,snap.wasm,snap.dumplen,snap.of}   # an evaluator of before this pack's
  if [ ! -f "$ea" ] || [ ! -f "${ea%.wasm}.names" ] || [ ! -f "$es" ]; then
    echo "GAP: -e snapshot objects: eval-any or eval-snap was not compiled" | tee -a "$dest/GAPS-$host.txt"; return 0
  fi
  mkdir -p "$d" "$packc/pack-tools"
  # the two modules as the last pack of this eval-any and eval-snap built them (they are functions of those alone, the
  # comment above): no instrument, no run to the snap point, no bake — 36 s of the 76bf9f9ebb5 pack (MEASURED 2026-12-03)
  local skey kept
  skey="snap-$(cat "$ea" "${ea%.wasm}.names" "$es" | sha16)"
  kept="$pstore/pack-tools/$skey"
  if [ -s "$kept.instr.wasm" ] && [ -s "$kept.snap.wasm" ] && [ -s "$kept.dumplen" ]; then
    echo "build-and-pack: the -e snapshot's modules from the last pack of this eval-any and eval-snap ($kept.*)"
    cp "$kept.instr.wasm" "$d/instr.wasm"
    cp "$kept.snap.wasm" "$d/snap.wasm"
    if install_obj "$d/instr.wasm" snap-instr && install_obj "$d/snap.wasm" snap-baked; then
      cp "$d/instr.wasm" "$aot/prebuilt/eval-any/instr.wasm"
      cp "$d/snap.wasm" "$aot/prebuilt/eval-any/snap.wasm"
      cp "$kept.dumplen" "$aot/prebuilt/eval-any/snap.dumplen"
      snap_of "$ea"
      for x in instr.wasm snap.wasm dumplen; do cp -a "$kept.$x" "$packc/pack-tools/$skey.$x"; done
      echo "build-and-pack: packed instr.wasm, snap.wasm and snap.dumplen ($(cat "$aot/prebuilt/eval-any/snap.dumplen") B)"
      return 0
    fi
  fi
  cp "$ea" "$d/eval-any.wasm"
  cp "${ea%.wasm}.names" "$d/eval-any.names"
  echo "build-and-pack: the -e snapshot's instrumented module"
  if ! "$VS_AOT" --dir /::/ "$es" instrument "$d/eval-any.wasm" "$d/eval-any.names" "$d/instr.wasm" || ! install_obj "$d/instr.wasm" snap-instr; then
    echo "GAP: -e snapshot objects: instrument failed" | tee -a "$dest/GAPS-$host.txt"; return 0
  fi
  if ! ( cd "$tree" && env -u VS_E_FORM -u VS_FRONT -u VS_MESH_PREOPEN VSROOT="$tree" PWD="$tree" \
           "$VS_AOT" --inherit-env --dir /::/ "$d/instr.wasm" > "$d/dump.bin" ); then
    echo "GAP: -e snapshot objects: the instrumented run failed" | tee -a "$dest/GAPS-$host.txt"; return 0
  fi
  echo "build-and-pack: the -e snapshot's baked module (dump $(wc -c < "$d/dump.bin" | tr -d ' ') B)"
  if ! "$VS_AOT" --dir /::/ "$es" bake-image "$d/eval-any.wasm" "$d/eval-any.names" "$d/dump.bin" "$d/snap.wasm" || ! install_obj "$d/snap.wasm" snap-baked; then
    echo "GAP: -e snapshot objects: bake-image failed" | tee -a "$dest/GAPS-$host.txt"; return 0
  fi
  # and the two modules themselves, with the dump length the baked one is for: the clone's snapshot build copies
  # them instead of running instrument (4.2 s) and bake-image (11.0 s), 15.2 s of its 15.9 s (vs.c snap_kick)
  cp "$d/instr.wasm" "$aot/prebuilt/eval-any/instr.wasm"
  cp "$d/snap.wasm" "$aot/prebuilt/eval-any/snap.wasm"
  wc -c < "$d/dump.bin" | tr -d ' ' > "$aot/prebuilt/eval-any/snap.dumplen"
  snap_of "$ea"
  cp "$d/instr.wasm" "$packc/pack-tools/$skey.instr.wasm"
  cp "$d/snap.wasm" "$packc/pack-tools/$skey.snap.wasm"
  cp "$aot/prebuilt/eval-any/snap.dumplen" "$packc/pack-tools/$skey.dumplen"
  echo "build-and-pack: packed instr.wasm, snap.wasm and snap.dumplen ($(cat "$aot/prebuilt/eval-any/snap.dumplen") B)"
  rm -f "$d/dump.bin"
}
snap_objects
# THE EVALUATOR AS UNITS (B-25; src/engine/aot/vs-unit.c): a `vs -e` line's definitions are compiled alone and run beside it,
# so what a clone compiles for a new function is that function. Two modules over the builder, their objects packed here.
eval_units() {
  local d="$packc/eval-unit"
  rm -rf "$d" "$aot/prebuilt/eval-unit"
  if "$out/vs-unit" pack "$tree" "$d" && install_obj "$d/evaluator.wasm" eval-unit && install_obj "$d/entry.wasm" eval-unit-entry; then
    cp -a "$d" "$aot/prebuilt/eval-unit"
  else
    echo "GAP: the evaluator's units: a new function's first vs -e compiles a whole program" | tee -a "$dest/GAPS-$host.txt"
  fi
}
eval_units
# seed-friendly copies of the keyed vs-tool outputs (fetch.sh copies these into $XDG_CACHE_HOME/vs-tools)
if [ -d "$packc/vs-tools" ]; then
  mkdir -p "$aot/prebuilt/tools"
  find "$packc/vs-tools" -maxdepth 1 -type f \( -name '*.wasm' -o -name '*.names' \) -exec cp -a {} "$aot/prebuilt/tools/" \;
fi

# ── first-run programs: same cache keys the client looks up ──────────────────
# Compile every module a fresh `bin/vs` can invoke (REPL engine+host, file run, src, tools,
# edit, serve, veil-page, inspect, build, nREPL engine) under $XDG_CACHE_HOME, then harvest the cache into
# prebuilt/ and install each wasm's AOT object. The release gate (gate.sh) then
# runs those paths with VS_AOT_NO_COMPILE=1.
# run_to <sec> [--ready <regex>] -- <cmd…>: <cmd> on this script's stdin, in a process group of its own, its output
# into the pack's log when it ends. At <sec> seconds the GROUP ends — <cmd> and every process it started — exit 124;
# with --ready, as soon as a line of its output matches <regex> (exit 0: the program is up, all a warm-up needs).
# THE WARM-UPS OF THE TWO SERVERS NEVER ENDED ON THEIR OWN. `vs edit --browser` and `vs edit --dom` start the browser
# host, which serves until it is stopped, and the old run_to (python) stopped bin/vs alone: MEASURED 2026-12-03,
# linux-x86_64, release 76bf9f9ebb5 — serve.vs compiled and its host up in 6 s, then 594 s waiting for the bound;
# veil-page up in 11 s, then the rest of its 900 s; and both hosts still running after the pack, orphans holding the
# pack's stdout. A pack piped into tee therefore never ended after "done" (John's Mac, the pack of ee70017e020).
run_to() {
  local sec=$1 ready="" pid rc=0 n=0 limit log
  shift
  if [ "${1:-}" = "--ready" ]; then ready=$2; shift 2; fi
  [ "${1:-}" = "--" ] && shift
  limit=$((sec * 4))
  log="$packc/run_to.$$.$n.$RANDOM.log"
  : > "$log"
  set -m
  "$@" <&0 > "$log" 2>&1 &
  pid=$!
  set +m
  while kill -0 "$pid" 2>/dev/null; do
    if [ -n "$ready" ] && grep -E -q -- "$ready" "$log"; then rc=up; break; fi
    if [ "$n" -ge "$limit" ]; then rc=124; break; fi
    sleep 0.25
    n=$((n + 1))
  done
  if [ "$rc" = 0 ]; then
    wait "$pid" && rc=0 || rc=$?
  else
    kill -TERM -- "-$pid" 2>/dev/null || true
    n=0
    while kill -0 -- "-$pid" 2>/dev/null && [ "$n" -lt 40 ]; do sleep 0.25; n=$((n + 1)); done
    kill -KILL -- "-$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    if [ "$rc" = up ]; then rc=0; fi
  fi
  cat "$log"
  rm -f "$log"
  return "$rc"
}
gap() { echo "GAP: $*" | tee -a "$dest/GAPS-$host.txt"; }
# count_files <dir> <name pattern>: how many files match (0 for no directory). Counted with wc, never `find | grep -q`:
# under pipefail grep's early exit fails the pipeline when find has more to write (see pack.sh).
count_files() {
  if [ -d "$1" ]; then find "$1" -type f -name "$2" | wc -l | tr -d ' '; else echo 0; fi
}
hello="$tree/toolchain/engine-prebuilt/gate/hello.vs"

# ENGINE_PREBUILT_ONLY=base packs the first-run base alone — the engine, the front, the kernel, the core variants,
# eval-any, eval-snap, attach-sourcemap and the snapshot's objects — and skips the programs below (the REPL, the
# editor, the tools). It is what lets a host keep a current engine when its full pack is late or failed.
if [ "${ENGINE_PREBUILT_ONLY:-all}" = base ]; then
  echo "build-and-pack: ENGINE_PREBUILT_ONLY=base — the first-run programs are not packed"
  gap "base pack: the REPL, editor and tool modules are not in this pack"
else
# REPL + host: the real client path (edit-compile into vs-edit/repl-<key>.wasm).
echo "build-and-pack: compiling the REPL (repl.vs + host.vs) via bin/vs --repl"
set +e
printf ':quit\n' | run_to 1200 -- "$tree/bin/vs" --repl
ec=$?
set -e
if [ "$ec" -ne 0 ] && [ "$ec" -ne 124 ]; then
  gap "REPL compile/run failed (exit $ec)"
elif [ "$(count_files "$packc/vs-edit" 'repl-*.wasm')" -eq 0 ]; then
  gap "REPL did not produce vs-edit/repl-*.wasm"
else
  echo "build-and-pack: REPL landed in vs-edit:"
  ls -l "$packc/vs-edit"/repl*.wasm "$packc/vs-edit"/repl*.names 2>/dev/null || true
fi
# THE REPL SNAPSHOT'S OBJECTS (John 2026-12-02: they belong in the pack). A start by the kept entry builds the host's and
# the engine's images in the foreground (VS_REPL_SNAP_SYNC=1, vs.c repl_snap_kick) and keeps the four intermediate
# modules (host/engine .instr.wasm, .bak.wasm) in vs/repl-snap/, where the harvest below compiles and packs them: a
# user's first REPL start then builds its images with no compile (before: clang.wasm, in the background, for minutes).
# The four are the same bytes from pack to pack while their inputs are: MEASURED 2026-12-03, linux-x86_64, the packs of
# ee70017e020 and 76bf9f9ebb5 (other trees, other working directories, other pids) — host.bak ec32e0f6…, engine.instr
# 67b37820…, host.instr 333e089f…, engine.bak 12795811… in both. So they are kept with the tools, under a key of what
# they are made from — the REPL's two programs, eval-snap, the kernel, the cores and the engine's sources — and a pack
# of the same inputs harvests them with no instrument, no run and no bake (51 s of the 76bf9f9ebb5 pack). A key that
# takes in a program a new tree left behind only misses, once: the harvest then drops the old program.
rkey="replsnap-$( { for f in $(ls "$packc/vs-edit"/repl-host-*.wasm "$packc/vs-edit"/repl-[0-9a-f]*.wasm 2>/dev/null | sort) \
                         "$aot/prebuilt/eval-any/eval-snap.wasm" "$aot/prebuilt/eval-any/eval-snap.names" "$kernel" "$core" \
                         $(ls "$aot/prebuilt/eval-any"/valuescript-core+*.wasm 2>/dev/null | sort) "$out/engine.sources"; do
                    if [ -f "$f" ]; then printf '%s\n' "${f##*/}"; cat "$f"; fi
                  done; } | sha16)"
rkept="$pstore/pack-tools/$rkey"
mkdir -p "$packc/pack-tools"
replsnap_mods="host.instr host.bak engine.instr engine.bak"
rhit=1
for m in $replsnap_mods; do [ -s "$rkept.$m.wasm" ] || rhit=0; done
if [ "$rhit" = 1 ]; then
  echo "build-and-pack: the REPL snapshot's modules from the last pack of these inputs ($rkept.*)"
  mkdir -p "$packc/vs/repl-snap/pack-kept"
  for m in $replsnap_mods; do
    cp "$rkept.$m.wasm" "$packc/vs/repl-snap/pack-kept/$m.wasm"
    cp -a "$rkept.$m.wasm" "$packc/pack-tools/$rkey.$m.wasm"
  done
else
  echo "build-and-pack: the REPL snapshot's modules (instrument, run to the point, bake) for the harvest"
  set +e
  printf ':quit\n' | run_to 1800 -- env VS_REPL_SNAP_SYNC=1 "$tree/bin/vs"
  ec=$?
  set -e
  if ls "$packc"/vs/repl-snap/*/engine.bak.wasm >/dev/null 2>&1; then
    ls -l "$packc"/vs/repl-snap/*/*.wasm
    rdir=$(dirname "$(ls "$packc"/vs/repl-snap/*/engine.bak.wasm | head -1)")
    for m in $replsnap_mods; do
      if [ -f "$rdir/$m.wasm" ]; then cp "$rdir/$m.wasm" "$packc/pack-tools/$rkey.$m.wasm"; fi
    done
  else
    gap "REPL snapshot modules not built (exit $ec); log: $(ls -d "$packc"/vs/repl-snap/*/ 2>/dev/null | head -1)log"
  fi
fi

# File-run fixture: compile + run so AOT objects and the compile cache exist.
if [ -f "$hello" ]; then
  echo "build-and-pack: compile + run gate fixture $hello"
  mkdir -p "$packc/gate-out"
  set +e
  # Named by its tree path, as gate.sh's compile names it: a compile's source map otherwise names the program relative
  # to the output's folder, and the gate compiles into another folder of another checkout — other bytes, so this
  # object missed and the gate's no-compile compile was refused. MEASURED: the pack of 02cc310c9ea (this box,
  # 2026-12-03) mapped "../../../home/user/wt-f28/toolchain/engine-prebuilt/gate/hello.vs"; the darwin-aarch64 gate of
  # run 46815645812 (bec3ed349a3) failed compile and compile-aot on "the native engine's build exited 69".
  VS_SOURCEMAP_SOURCE=toolchain/engine-prebuilt/gate/hello.vs "$tree/bin/vs" compile "$hello" -o "$packc/gate-out/hello.wasm"
  cec=$?
  VS_RUN_KEEP="$packc/run-keep" "$tree/bin/vs" "$hello"   # VS_RUN_KEEP: the threads module kept for --pack-objects (run.vs mesh-exec)
  rec=$?
  "$tree/bin/vs" count "$hello" >/dev/null
  VS_RUN_KEEP="$packc/run-keep" "$tree/bin/vs" eval "$hello" >/dev/null
  # and as a fresh install runs it: no session image (VS_RUN_SESSION=0: mesh-run, not THE INCREMENTAL RUN) and, until
  # its `vs upgrade`, no release deltas (VS_RELEASE_DELTAS=0). MEASURED 2026-12-10: the pack of cec0f2b7a38 was built
  # on a tree with both, and a fresh clone's run matched none of its objects.
  for rd in 1 0; do
    # eve.vs, a program over eve: eve's stream and the machine code of eve's definitions are packed from what it leaves
    for f in "$hello" "${hello%/*}/eve.vs"; do
      VS_RELEASE_DELTAS=$rd VS_RUN_SESSION=0 VS_RUN_KEEP="$packc/run-keep" "$tree/bin/vs" "$f" >/dev/null || gap "fixture run of $f (deltas $rd) failed"
    done
    VS_RELEASE_DELTAS=$rd VS_RUN_KEEP="$packc/run-keep" "$tree/bin/vs" eval "$hello" >/dev/null || gap "fixture eval (deltas $rd) failed"
  done
  set -e
  if [ "$cec" -eq 0 ] && [ -f "$packc/gate-out/hello.wasm" ]; then
    install_obj "$packc/gate-out/hello.wasm" gate-hello
    if [ -f "$packc/gate-out/hello.threads.wasm" ]; then
      install_obj "$packc/gate-out/hello.threads.wasm" gate-hello.threads
    fi
  else
    gap "gate fixture compile failed (exit $cec)"
  fi
  if [ "$rec" -ne 0 ]; then gap "gate fixture run failed (exit $rec)"; fi
else
  gap "missing gate fixture $hello"
fi

# src, dwarf, detranspile, dist, attach-names: compile the tools / programs the verbs use.
set +e
"$tree/bin/vs" src "$hello" >/dev/null
[ -f "$packc/gate-out/hello.wasm" ] && "$tree/bin/vs" detranspile "$packc/gate-out/hello.wasm" -o "$packc/gate-out/hello.dt"
[ -f "$packc/gate-out/hello.wasm" ] && "$tree/bin/vs" dwarf "$packc/gate-out/hello.wasm" -o "$packc/gate-out/hello.dwarf.wasm"
"$tree/bin/vs" dist >/dev/null
# attach-names is pulled in by a --debug compile; compile with --debug if supported
"$tree/bin/vs" compile "$hello" --debug -o "$packc/gate-out/hello-debug.wasm" >/dev/null
# test --list should not need a heavy runner but warms whatever it touches
VS_TEST_DIR="$tree/toolchain/engine-prebuilt/gate" "$tree/bin/vs" test --list >/dev/null
# vs-build (edit-compile of toolchain/vs-build.vs). `vs build usage` compiles it and runs it to its usage line (exit 2);
# `--plan`, the warm-up before, then computed the records' stale set: 74 s of the 76bf9f9ebb5 pack (MEASURED 2026-12-03)
run_to 600 -- "$tree/bin/vs" build usage
# editor (src/edit/edit.vs); kill once compile finishes / vs-term starts
if [ -x "$out/vs-term" ] || [ -x "$out/vs-term.exe" ]; then
  run_to 600 -- "$tree/bin/vs" edit --no-open "$hello"
  # serve.vs (edit-compile stem "serve")
  if [ -f "$tree/src/term/hosts/browser/serve.vs" ]; then
    echo "build-and-pack: compiling serve.vs via vs edit --browser --no-open"
    run_to 600 --ready 'browser host: http' -- "$tree/bin/vs" edit --browser --no-open "$hello" ||
      gap "serve.vs: vs edit --browser did not reach its host (exit $?)"
  fi
  # veil-page (edit-compile stem "veil-page"). Its failure is a GAP: no darwin pack carried the page (88e851f011c,
  # f540ea6c196, 0e3b7c316db) and no pack log said so — the page did not compile on macOS (TMPDIR's trailing slash,
  # vs.main.build/tmpdir), and run_to's exit went unread.
  if [ -f "$tree/src/edit/src/veil/app/page.vs" ]; then
    echo "build-and-pack: compiling veil-page via vs edit --dom --no-open"
    run_to 900 --ready 'browser host: http' -- "$tree/bin/vs" edit --dom --no-open "$hello" ||
      gap "veil-page: vs edit --dom did not reach its host (exit $?)"
  fi
fi
# inspect in-tree modules (stems inspect, inspect-host, inspect-cf_sim, inspect-blob_broker,
# inspect-thread_runtime). inspect-run requires a broker path; a stub compiles the in-tree
# programs under the same edit-compile keys. A real atom.broker's inspect-broker key is
# checkout-specific and is not packed here.
# NOT RUN UNLESS ENGINE_PREBUILT_INSPECT=1. Until 2026-12-02 this warm-up compiled nothing on any host: the front's
# environment list did not carry VS_INSPECT_BROKER, so `vs inspect` answered "the atom broker's program is absent"
# and every pack log ends in five GAP lines (Actions run 46803357166, darwin-aarch64). The front carries the variable
# now, so the warm-up would run for the first time — five more programs and their objects, and a simulator that runs
# until run_to's 900 s — in jobs whose time is not known to have room for it (linux-x86_64: past 110 min of its 180
# with no full pack finished yet). It is its own unit: measure it on one host, then turn it on.
if [ "${ENGINE_PREBUILT_INSPECT:-0}" != 1 ]; then
  gap "the inspect programs are not packed (ENGINE_PREBUILT_INSPECT=1 packs them; not yet measured on any host)"
elif [ -f "$tree/src/inspect/dashboard.vs" ]; then
  stub="$packc/inspect-broker-stub.vs"
  printf '%s\n' '(defn -main [& _args] nil)' > "$stub"
  echo "build-and-pack: compiling inspect programs via vs inspect --no-open (stub broker)"
  VS_INSPECT_BROKER="$stub" run_to 900 -- "$tree/bin/vs" inspect --no-open
  for stem in inspect inspect-host inspect-cf_sim inspect-blob_broker inspect-thread_runtime; do
    if [ "$(count_files "$packc/vs-edit" "${stem}-*.wasm")" -eq 0 ]; then
      gap "inspect warmup did not produce vs-edit/${stem}-*.wasm"
    fi
  done
fi
# nREPL engine wasm (also used by src/repl/vs-nrepl)
if [ -f "$tree/src/repl/nrepl.vs" ]; then
  compile_tool "$tree/src/repl/nrepl.vs" "$aot/prebuilt/eval-any/nrepl.wasm" nrepl || gap "nrepl compile failed"
fi
set -e
fi

# A program the run rebuilt under a new key drops the keys the store carried in for it (<stem>-<16 hex>.*), so the
# harvest packs only what this tree's programs are; a program the run found in the store is untouched.
hex16='[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]'
for d in $progdirs; do
  [ -d "$packc/$d" ] || continue
  for s in $(find "$packc/$d" -maxdepth 1 -type f -newer "$runmark" -name "*-$hex16.*" | sed 's#.*/##; s/-[0-9a-f]\{16\}\..*$//' | sort -u); do
    find "$packc/$d" -maxdepth 1 -type f ! -newer "$runmark" -name "$s-$hex16.*" -print -exec rm -f {} \; | sed 's#^#build-and-pack: stale #'
  done
done

# Harvest client caches into the tarball and install AOT objects for every wasm.
harvest_dir() { # harvest_dir <cache-subdir> <prebuilt-subdir>
  local src="$packc/$1" dest="$aot/prebuilt/$2"
  [ -d "$src" ] || return 0
  mkdir -p "$dest"
  # copy the tree as the client will look it up (files only, keep basenames at the dest root
  # for vs-edit / vs-tools / vs-src; keep relative dirs for vs/compile etc.)
  while IFS= read -r rel; do
    f="$packc/$rel"
    tail="${rel#"$1"/}"
    mkdir -p "$dest/$(dirname "$tail")"
    cp -a "$f" "$dest/$tail"
  done < <(cd "$packc" && find "$1" -type f \( -name '*.wasm' -o -name '*.names' -o -name '*.so' -o -name 'module.so' \) ! -name '*.building.wasm')
  # AOT every wasm so a fresh vs-aot hits prebuilt/<content-key>/$HOST/module.so
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    echo "build-and-pack: harvest AOT $(basename "$w")"
    install_obj "$w" "cache-$(basename "$w" .wasm)" || gap "AOT failed for $w"
  done < <(find "$src" -type f -name '*.wasm' ! -name '*.building.wasm')
}
harvest_dir vs-edit vs-edit
harvest_dir vs-tools vs-tools
harvest_dir vs-src vs-src
mkdir -p "$aot/prebuilt/vs-hosts/eve-stream"   # the streams this run made; one half made is <key>.mint.<x>
find "$packc/vs-hosts/eve-stream" -mindepth 1 -maxdepth 1 -type d ! -name '*.mint.*' -exec cp -a {} "$aot/prebuilt/vs-hosts/eve-stream/" \; || gap "no stream of eve's"
# vs/compile and vs/run-fast are path-keyed (run-cache-key includes the tree path);
# we still AOT content-keyed wasm (module.so may still match) but do not seed those
# caches. Skip path-encoded names (%var%folders%…, %Users%…): they are not modules
# the client looks up, and AOT of one aborted the darwin pack (run 46754052004).
if [ -d "$packc/vs" ]; then
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    base=$(basename "$w")
    case "$base" in
      *%*) echo "build-and-pack: skip path-keyed $base"; continue ;;
    esac
    echo "build-and-pack: harvest AOT $base from vs/ cache"
    install_obj "$w" "cache-${base%.wasm}" || gap "AOT failed for $w"
  done < <(find "$packc/vs" -type f -name '*.wasm' ! -name '*.building.wasm')
fi

# THE -e TIER-UP'S SYSTEM OBJECTS (John 2026-12-07 7:53 AM ET: "It needs to stop putting entire system compiles on to end
# users like that. That's a regression."). A `vs -e` form the interpreter answered slowly is compiled natively in the
# background (vs.c tier_kick): its program is the whole system linked with the form — the validation build of out.wasm
# (528 C files) and the mesh's e.threads.wasm (1012) at 4c3a4ad633 — and on John's M5 each form compiled all of it
# (8 min a form, two at once). Two forms share all but a file or a few (fib 25 / fib 27: 527/528 and 1011/1012), so the
# pack carries the objects of a few representative forms under prebuilt/objects/<host> (vs-aot --pack-objects: keyed by
# the text and the flags, not the compiler), and a user's tier-up compiles the files its form changes, at most
# VS_AOT_MAX_COMPILE (64); with no prebuilt/objects the tier-up does not run at all.
eobj="$aot/prebuilt/objects/$host"
rm -rf "$eobj"
mkdir -p "$eobj"
for form in '(+ 1 2)' \
            '(do (defn- fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (println (fib 27)))' \
            '(do (defn- f [m] (reduce-kv (fn [a k v] (assoc a (keyword (str k)) (* v v))) {} m)) (println (count (f (zipmap (range 1000) (range 1000))))))' \
            '(println (apply str (interpose "," (map (fn [x] (str "x" x)) (filter odd? (range 50))))))'; do
  for rd in 1 0; do   # with and without the release deltas, as the fixture above
    echo "build-and-pack: -e tier-up objects for $form (deltas $rd)"
    VS_RELEASE_DELTAS=$rd VS_RUN_KEEP="$packc/run-keep" VS_E_SNAP=0 VS_E_ANY=0 VS_E_TIER=0 VS_MESH_PRECOMPILE_ONLY=1 VS_AOT_MAX_COMPILE=0 VS_AOT_NO_COMPILE= \
      run_to 3600 -- "$tree/bin/vs" -e "$form" || gap "-e tier-up compile failed for $form (deltas $rd)"
  done
done
while IFS= read -r w; do
  "$VS_AOT" --pack-objects "$w" "$eobj" || gap "-e tier-up objects: $w"
done < <(find "$packc/run-keep" -name '*.wasm' 2>/dev/null)   # run-keep (VS_RUN_KEEP, run.vs mesh-exec): the -e forms' and the fixture's threads modules
# (vs/run-e and vs/compile, harvested here before, are gone with the run caches, 7c9f3f743fe: the packs of builds 10-15,
# 2026-12-09, carried 0 objects and their fresh-clone gates failed file-run, run and eval-file on "exited 69")
# the fixture's threads modules whole (prebuilt/<key>/<host>/module.so, keyed by the module's bytes), as gate-hello is:
# under VS_AOT_NO_COMPILE vs-aot loads a whole prebuilt or refuses, it does not link from objects. MEASURED
# 2026-12-10: the pack of 691cabd1dce carried the objects, and its fresh-clone gate failed file-run, run and
# eval-file on "VS_AOT_NO_COMPILE: no prebuilt for hello.threads.wasm".
while IFS= read -r w; do
  install_obj "$w" gate-run || gap "fixture threads module: $w"
done < <(find "$packc/run-keep" -name 'hello.threads.wasm' 2>/dev/null)
echo "build-and-pack: -e tier-up objects: $(find "$eobj" -name '*.o' | wc -l | tr -d ' ') in $eobj ($(du -sh "$eobj" | cut -f1))"
# A pack with no objects makes a fresh install's `vs <file>` and `vs run` compile the whole system: no pack, not a GAP.
[ "$(count_files "$eobj" '*.o')" -gt 0 ] || { echo "build-and-pack: no -e tier-up objects in $eobj: refusing to pack" >&2; exit 1; }

unset XDG_CACHE_HOME

# the store for the next pack: this run's programs and tools, exactly (a run that stops before here leaves the last one)
for d in $progdirs pack-tools; do
  [ -d "$packc/$d" ] || continue
  rm -rf "$pstore/$d.new"
  mkdir -p "$pstore/$d.new"
  find "$packc/$d" -maxdepth 1 -type f \( -name '*.wasm' -o -name '*.names' -o -name '*.dumplen' \) ! -name '*.building.wasm' \
    -exec cp -a {} "$pstore/$d.new/" \;
  rm -rf "$pstore/$d"
  mv "$pstore/$d.new" "$pstore/$d"
done

bash "$tree/toolchain/engine-prebuilt/pack.sh" "$host" "$aot" "$dest"
# the engine sources this pack was built from (the working tree's, which are what vs.c checks the engine against): pin.h
# carries it as ENGINE_PREBUILT_ENGINE_KEY, and check-pin.sh and fetch.sh refuse a tree whose engine sources differ.
enginekey=$(cd "$tree" && bash toolchain/engine-prebuilt/check-pin.sh --engine-key HEAD work)
echo "ENGINE_KEY=$enginekey" >> "$dest/PIN-$host.txt"
echo "ENGINE_KEY=$enginekey"
# the sources this pack is of: pin.h carries it as ENGINE_PREBUILT_SOURCE_KEY, and check-pin.sh refuses a main whose
# key a pinned host's pack does not have. A tree with changes has no key, and its pack cannot be pinned.
if [ -n "$srckey" ]; then
  echo "SOURCE_KEY=$srckey" >> "$dest/PIN-$host.txt"
  echo "SOURCE_KEY=$srckey"
else
  echo "build-and-pack: the tree had changes: no source key, and this pack is not one to pin" >&2
fi
# THIS TREE NOW HOLDS THE PACK IT BUILT (out/ and prebuilt/ are the tar's), so it is kept as fetch.sh keeps an unpacked
# one: out/pin.unpacked names the raw tar's digest, so a pin.h naming another pack has bin/vs fetch it; and the packed
# programs are seeded into this user's caches, so this machine's next `bin/vs` runs the packed REPL, editor and tools.
# MEASURED before (John's Mac, 2026-12-02 after 11:12 PM ET, main 58360829bd3 over that machine's own pack of
# 3743598b3e74c92a): out/vs carried no stamp, so bin/vs never ran fetch.sh and nothing was seeded; the REPL's engine
# was compiled again (sha256 66fd81e8, the pack's 6c9b1d1a; 60 of its 1,339 C files, 148 s) and the fast start was
# built again from it in the background.
raw=$(sed -n 's/^SHA256=//p' "$dest/PIN-$host.txt")
if [ -n "$raw" ]; then printf '%s\n' "$raw" > "$out/pin.unpacked"; fi
bash "$tree/toolchain/engine-prebuilt/fetch.sh" "$tree" || echo "build-and-pack: the packed programs were not seeded into this user's caches" >&2
# the run's scratch (~2 GB on linux-x86_64, MEASURED 2026-12-02: 1.9 GB at ee70017e020's gate) goes with a pack that
# finished; a run that stopped keeps it, for its logs
rm -rf "$packc"
echo "build-and-pack: done $host -> $dest in $SECONDS s"
