#!/usr/bin/env bash
# Fetch the pinned per-host engine tarball into this clone's src/engine/aot/ (out/ + prebuilt/).
# Usage: fetch.sh <tree-root> [check]
# Exit 0: out/vs is present (already, or unpacked here). Exit 1: no pin or fetch failed (caller falls back).
# check: the engine is present and pin.h is newer than out/pin.unpacked (bin/vs saw that); fetch the host's pack
# when the pin names another one than was unpacked, else touch the stamp.
set -eu
set -o pipefail
tree="${1:?usage: fetch.sh <tree-root>}"
pin="$tree/toolchain/engine-prebuilt/pin.h"
aot="$tree/src/engine/aot"
out="$aot/out"
# Seed what the pack carries into this user's caches, so a fresh `bin/vs` never compiles the REPL, attach-sourcemap, src, … nor
# makes eve's stream. An entry (a file; for a stream a folder of some 17,000) that is not there is put beside its place and moved
# in, whole or not at all; a folder is links to the pack's files where the disk has them. An entry that is there stays.
seed_dir() { # seed_dir <prebuilt-subdir> <cache-subdir>
  local d to
  for d in "$aot/prebuilt/$1"/*; do
    to="${XDG_CACHE_HOME:-$HOME/.cache}/$2/${d##*/}"
    if [ ! -e "$d" ] || [ -e "$to" ]; then continue; fi
    mkdir -p "${to%/*}"
    { [ -d "$d" ] && cp -al "$d" "$to.$$" 2>/dev/null; } || { rm -rf "$to.$$"; cp -a "$d" "$to.$$"; }
    mv -n "$to.$$" "$to" 2>/dev/null || :
    rm -rf "$to.$$" "$to/${to##*/}.$$"   # another first command was quicker: its entry stays
  done
}
seed_tools() {
  seed_dir tools vs-tools
  # build-and-pack's harvest keeps the keyed tools in prebuilt/vs-tools; its prebuilt/tools copy runs before the
  # dist, detranspile and attach-names tools are compiled, so on a fresh runner only vs-tools holds them, and the
  # gate's `vs dist` recompiled dist.vs cold (dist-tool: timed out after 45s, runs 46942541001 and 47061409771)
  seed_dir vs-tools vs-tools
  seed_dir vs-edit vs-edit
  seed_dir vs-src vs-src
  seed_dir vs-hosts/eve-stream vs-hosts/eve-stream
}

mode=${2:-}
# Windows names vs.exe
if [ "$mode" != check ] && { [ -x "$out/vs" ] || [ -x "$out/vs.exe" ]; }; then seed_tools; exit 0; fi
[ -f "$pin" ] || exit 1
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64|Linux-amd64) host=linux-x86_64 ;;
  Linux-aarch64|Linux-arm64) host=linux-aarch64 ;;
  Darwin-arm64) host=darwin-aarch64 ;;
  Darwin-x86_64) host=darwin-x86_64 ;;
  MINGW*|MSYS*|CYGWIN*|Windows_NT-*) host=windows-x86_64 ;;
  *) exit 1 ;;
esac
# Read pin.h here, with no other tool: one `#define ENGINE_PREBUILT_<NAME> "<value>"` per line, the common defines
# before the first #if, then one block per host, each naming itself with ENGINE_PREBUILT_HOST. The first pass finds
# this host's block; the second keeps the common defines and that block's. (Until 2026-12-01 this was a python3
# program in a here-document inside a command substitution: python3 is not on every machine, and bash 3.2, the
# /bin/bash of macOS, refuses to parse that construct — engine-prebuilt run 46760326361, job darwin-aarch64,
# "fetch.sh: line 115: unexpected EOF". Keep this file free of both.)
cr=$(printf '\r')
want=-1; n=0   # -1: no block names this host; 0: a pin.h with no #if at all (the fresh-clone gate writes one)
while read -r x y z _; do
  x=${x%"$cr"}; z=${z%"$cr"}
  case "$x" in "#if"|"#ifdef"|"#ifndef"|"#elif"|"#else") n=$((n + 1)) ;; esac
  if [ "$x" = "#define" ] && [ "$y" = ENGINE_PREBUILT_HOST ] && [ "$z" = "\"$host\"" ]; then want=$n; fi
done < "$pin"
if [ "$want" = -1 ]; then echo "vs: toolchain/engine-prebuilt/pin.h has no block for $host" >&2; exit 1; fi
n=0; cur=0
while read -r x y z _; do
  x=${x%"$cr"}; y=${y%"$cr"}; z=${z%"$cr"}
  case "$x" in
    "#if"|"#ifdef"|"#ifndef"|"#elif"|"#else") n=$((n + 1)); cur=$n ;;
    "#endif") cur=0 ;;
    "#define")
      if [ "$cur" = 0 ] || [ "$cur" = "$want" ]; then
        case "$y" in ENGINE_PREBUILT_*) ok=1 ;; *) ok=0 ;; esac
        case "$y" in *[!A-Z0-9_]*) ok=0 ;; esac
        case "$z" in \"*\") z=${z#\"}; z=${z%\"} ;; *) ok=0 ;; esac
        case "$z" in *[!A-Za-z0-9./:_-]*) ok=0 ;; esac
        if [ "$ok" = 1 ]; then eval "$y=\$z"; fi
      fi ;;
  esac
done < "$pin"
: "${ENGINE_PREBUILT_PIN_COMMIT:=}"
: "${ENGINE_PREBUILT_ZST_SHA256:=}"
: "${ENGINE_PREBUILT_GZ_SHA256:=}"
: "${ENGINE_PREBUILT_SHA256:=}"
: "${ENGINE_PREBUILT_ZST_PARTS:=1}"
: "${ENGINE_PREBUILT_GZ_PARTS:=1}"
: "${ENGINE_PREBUILT_PIN_REPO:=johnmn3/valuescript}"
case "$ENGINE_PREBUILT_ZST_PARTS" in ''|*[!0-9]*) ENGINE_PREBUILT_ZST_PARTS=1 ;; esac
case "$ENGINE_PREBUILT_GZ_PARTS" in ''|*[!0-9]*) ENGINE_PREBUILT_GZ_PARTS=1 ;; esac
# check with no pin for this host any more: the standing engine stays, and the stamp is touched so bin/vs stops asking
if [ "$mode" = check ] && { [ -z "$ENGINE_PREBUILT_SHA256" ] || { [ -z "$ENGINE_PREBUILT_PIN_COMMIT" ] && [ -z "${VS_ENGINE_PREBUILT_DIR:-}" ]; }; }; then
  if [ -f "$out/pin.unpacked" ]; then touch "$out/pin.unpacked"; fi
  exit 0
fi
# VS_ENGINE_PREBUILT_DIR: a local directory of the tarball (the fresh-clone gate, before the pin is published).
if [ -z "${ENGINE_PREBUILT_SHA256:-}" ]; then exit 1; fi
if [ -z "${ENGINE_PREBUILT_PIN_COMMIT:-}" ] && [ -z "${VS_ENGINE_PREBUILT_DIR:-}" ]; then exit 1; fi
# A DEV TREE (a git checkout that holds the engine sources) checks the pin's ENGINE_PREBUILT_ENGINE_KEY against its own
# engine sources BEFORE any download: a pack built from other sources is stale for this tree (vs.c's engine_stale would
# retire it on the first launch), and fetching it first cost the whole pack. A release install (no .git, or no
# src/engine/aot/engine-sources.h), a pin that names no key, and the gate's local pack (VS_ENGINE_PREBUILT_DIR) skip it.
# This runs where the pack is fetched or its pin re-read, never on a launch with the engine in place and the pin unchanged.
if [ -e "$tree/.git" ] && [ -f "$aot/engine-sources.h" ] && [ -n "${ENGINE_PREBUILT_ENGINE_KEY:-}" ] && [ -z "${VS_ENGINE_PREBUILT_DIR:-}" ]; then
  tkey=$(cd "$tree" && bash toolchain/engine-prebuilt/check-pin.sh --engine-key HEAD work 2>/dev/null) || tkey=
  if [ -n "$tkey" ] && [ "$tkey" != "$ENGINE_PREBUILT_ENGINE_KEY" ]; then
    echo "vs: the pinned prebuilt engine for $host is STALE for this tree: the pack was built from engine sources $ENGINE_PREBUILT_ENGINE_KEY, this tree's (src/engine/aot, the list in engine-sources.h) are $tkey. Nothing was downloaded. Cut a new pack: toolchain/engine-prebuilt/build-and-pack.sh $host <tree> <dest>, publish it and pin it (toolchain/engine-prebuilt/PIN.md). VS_ENGINE=wasmtime runs the interpreter meanwhile." >&2
    if [ "$mode" = check ] && [ -f "$out/pin.unpacked" ]; then touch "$out/pin.unpacked"; fi
    exit 1
  fi
fi
base="${ENGINE_PREBUILT_PIN_BASE:-https://raw.githubusercontent.com/$ENGINE_PREBUILT_PIN_REPO/$ENGINE_PREBUILT_PIN_COMMIT}"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/vs/engine-prebuilt/${ENGINE_PREBUILT_PIN_COMMIT:-local}"
mkdir -p "$cache"
sha() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }
fetch_raw() { # fetch_raw <name> <dest>: one file of the pin commit, as it is (get checks it)
  local name=$1 tmp=$2
  if [ -n "${VS_ENGINE_PREBUILT_DIR:-}" ] && [ -f "$VS_ENGINE_PREBUILT_DIR/$name" ]; then
    cp "$VS_ENGINE_PREBUILT_DIR/$name" "$tmp"
    return 0
  fi
  { [ -n "${VS_ENGINE_PREBUILT_URL:-}" ] && curl -fsSL --retry 3 -o "$tmp" "$VS_ENGINE_PREBUILT_URL/$name"; } ||
  { [ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ] && curl -fsSL --retry 3 \
      -H "Authorization: Bearer ${GH_TOKEN:-$GITHUB_TOKEN}" -H "Accept: application/vnd.github.raw" \
      -o "$tmp" "https://api.github.com/repos/$ENGINE_PREBUILT_PIN_REPO/contents/$name?ref=$ENGINE_PREBUILT_PIN_COMMIT"; } ||
  { command -v gh >/dev/null && gh api -H "Accept: application/vnd.github.raw" \
      "/repos/$ENGINE_PREBUILT_PIN_REPO/contents/$name?ref=$ENGINE_PREBUILT_PIN_COMMIT" > "$tmp"; } ||
  curl -fsSL --retry 3 -o "$tmp" "$base/$name" || { rm -f "$tmp"
    echo "vs: could not download $name from $ENGINE_PREBUILT_PIN_REPO@${ENGINE_PREBUILT_PIN_COMMIT:0:10}. The repository is private:" >&2
    echo "vs:   set GH_TOKEN (or GITHUB_TOKEN) to a token that can read it, or sign in with: gh auth login" >&2
    return 1; }
}
# get <name> <sha> <dest> [parts]: the pinned file, checked. A file over GitHub's 100 MiB limit is published as
# <stem>-p<i>of<n>.tar.<ext> (pack.sh); the parts are joined in order and the whole is what the digest names.
get() {
  local name=$1 want=$2 dest=$3 parts=${4:-1} tmp i ext stem
  if [ -f "$dest" ] && [ "$(sha "$dest")" = "$want" ]; then return 0; fi
  tmp="$dest.part.$$"
  if [ "$parts" -le 1 ]; then
    fetch_raw "$name" "$tmp" || return 1
  else
    case "$name" in *.tar.zst) ext=zst ;; *.tar.gz) ext=gz ;; *) return 1 ;; esac
    stem=${name%.tar.$ext}
    : > "$tmp"
    i=1
    while [ "$i" -le "$parts" ]; do
      fetch_raw "$stem-p${i}of${parts}.tar.$ext" "$tmp.p" || { rm -f "$tmp" "$tmp.p"; return 1; }
      cat "$tmp.p" >> "$tmp"
      rm -f "$tmp.p"
      i=$((i + 1))
    done
  fi
  if [ "$(sha "$tmp")" != "$want" ]; then
    echo "vs: $name: sha256 $(sha "$tmp"), pinned $want" >&2
    rm -f "$tmp"
    return 1
  fi
  mv -f "$tmp" "$dest"
}
if [ "$mode" = check ]; then
  have=""
  if [ -f "$out/pin.unpacked" ]; then read -r have < "$out/pin.unpacked" || have=""; fi
  if [ -z "$have" ] || [ "$have" = "$ENGINE_PREBUILT_SHA256" ]; then
    if [ -f "$out/pin.unpacked" ]; then touch "$out/pin.unpacked"; fi
    exit 0
  fi
  echo "vs: this checkout's pin names a new $host engine pack (${ENGINE_PREBUILT_SHA256:0:12}…, unpacked ${have:0:12}…); fetching it (no compile)" >&2
fi
# ONE FETCH AT A TIME in this clone (two first commands at once): the holder's pid is in the lock; a holder that is
# gone is taken over. The second waits, then finds out/vs and has nothing to do.
lock="$aot/.engine-fetch.lock"
mkdir -p "$aot"
waited=0
while ! mkdir "$lock" 2>/dev/null; do
  q=""
  if [ -f "$lock/pid" ]; then read -r q < "$lock/pid" || q=""; fi
  if [ -n "$q" ] && kill -0 "$q" 2>/dev/null; then
    if [ "$waited" = 0 ]; then echo "vs: waiting for this clone's engine fetch (pid $q)" >&2; fi
    waited=$((waited + 1))
    sleep 1
  else
    rm -rf "$lock"
  fi
done
echo $$ > "$lock/pid"
unp="$aot/.engine-unpack.$$"
trap 'rm -rf "$unp" "$lock"' EXIT
# `check`: the engine that stands stays until the new pack is unpacked beside it (a failed download took it away until 2026-12-26)
if { [ "$mode" != check ] || grep -q "$ENGINE_PREBUILT_SHA256" "$out/pin.unpacked"; } && { [ -x "$out/vs" ] || [ -x "$out/vs.exe" ]; }; then seed_tools; exit 0; fi
# The compressed file is what the pin names (its sha256, checked by get); it is decompressed straight into tar, so
# no raw tar is written or kept (the full pack is 437 MB raw). ENGINE_PREBUILT_SHA256, the raw tar's digest, is the
# pack's record; the pack's own gate checks it.
if command -v zstd >/dev/null && [ -n "${ENGINE_PREBUILT_ZST:-}" ] && [ -n "$ENGINE_PREBUILT_ZST_SHA256" ]; then
  kind=zst; arc="$cache/$ENGINE_PREBUILT_ZST"; want="$ENGINE_PREBUILT_ZST_SHA256"; name="$ENGINE_PREBUILT_ZST"; parts="$ENGINE_PREBUILT_ZST_PARTS"
elif [ -n "${ENGINE_PREBUILT_GZ:-}" ] && [ -n "$ENGINE_PREBUILT_GZ_SHA256" ]; then
  kind=gz; arc="$cache/$ENGINE_PREBUILT_GZ"; want="$ENGINE_PREBUILT_GZ_SHA256"; name="$ENGINE_PREBUILT_GZ"; parts="$ENGINE_PREBUILT_GZ_PARTS"
else
  exit 1
fi
if [ ! -f "$arc" ] || [ "$(sha "$arc")" != "$want" ]; then
  echo "vs: fetching the $host prebuilt engine (sha256 ${want:0:12}…)" >&2
  get "$name" "$want" "$arc" "$parts" || exit 1
fi
# UNPACKED BESIDE, THEN MOVED IN, out/vs LAST. out/vs is what says "this clone has its engine": an unpack cut short
# (Ctrl-C, a full disk) must not leave it beside half a module.so, which vs-aot now runs where it lies.
rm -rf "$unp"
mkdir -p "$unp"
if [ "$kind" = zst ]; then zstd -dcq "$arc" | tar -C "$unp" -xf - out prebuilt
else gzip -dc "$arc" | tar -C "$unp" -xf - out prebuilt; fi
if [ ! -f "$unp/out/vs" ] && [ ! -f "$unp/out/vs.exe" ]; then echo "vs: the $host engine tarball holds no out/vs" >&2; exit 1; fi
rm -f "$out/vs" "$out/vs.exe"
mkdir -p "$aot/prebuilt" "$out"
for d in "$unp/prebuilt"/*; do
  if [ -e "$d" ]; then
    b=${d##*/}
    rm -rf "${aot:?}/prebuilt/${b:?}"
    mv "$d" "$aot/prebuilt/$b"
  fi
done
for f in "$unp/out"/*; do
  if [ -e "$f" ]; then
    b=${f##*/}
    case "$b" in vs|vs.exe) ;; *) mv -f "$f" "$out/$b" ;; esac
  fi
done
for b in vs-aot vs-load vs-aot.exe vs-load.exe; do
  if [ -e "$out/$b" ]; then chmod +x "$out/$b"; fi
done
# The installed front goes with its pack (vs.c pack_front_install lays the new one): its machine code left with the old
# prebuilt/, and `vs upgrade` hydrates on it, where 958fa00a9e2's called a script this tree no longer has: refused (2027-01-01).
if [ -f "$aot/prebuilt/front/front.wasm" ]; then
  here=$(cd "$tree" && pwd -P | tr / %)
  rm -rf "${VS_AOT_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/vs/aot}/front/${here:?}"
fi
printf '%s\n' "$ENGINE_PREBUILT_SHA256" > "$out/pin.unpacked"   # what this clone holds: bin/vs compares pin.h with it
for b in vs.exe vs; do
  if [ -e "$unp/out/$b" ]; then chmod +x "$unp/out/$b"; mv -f "$unp/out/$b" "$out/$b"; fi
done
[ -x "$out/vs" ] || [ -x "$out/vs.exe" ] || exit 1
seed_tools
echo "vs: using the pinned $host prebuilt engine" >&2
exit 0
