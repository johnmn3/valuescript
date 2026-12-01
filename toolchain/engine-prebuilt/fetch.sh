#!/usr/bin/env bash
# Fetch the pinned per-host engine tarball into this clone's spike/chicory-selfhost/aot/ (out/ + prebuilt/).
# Usage: fetch.sh <tree-root>
# Exit 0: out/vs is present (already, or unpacked here). Exit 1: no pin or fetch failed (caller falls back).
set -eu
tree="${1:?usage: fetch.sh <tree-root>}"
pin="$tree/toolchain/engine-prebuilt/pin.h"
aot="$tree/spike/chicory-selfhost/aot"
out="$aot/out"
# Seed packed first-run caches (vs-tools, vs-edit, vs-src) so a fresh `bin/vs` never
# recompiles the REPL, attach-sourcemap, src, etc. Harmless when a directory is absent.
seed_dir() { # seed_dir <prebuilt-subdir> <cache-subdir>
  local src="$aot/prebuilt/$1"
  [ -d "$src" ] || return 0
  local dest="${XDG_CACHE_HOME:-$HOME/.cache}/$2"
  local rel ddir
  # walk the packed tree; skip existing dest files (do not clobber a newer cache)
  (cd "$src" && find . -type f) | while read -r rel; do
    rel=${rel#./}
    ddir="$dest/$(dirname "$rel")"
    mkdir -p "$ddir"
    if [ ! -e "$dest/$rel" ]; then cp -a "$src/$rel" "$dest/$rel"; fi
  done
}
seed_tools() {
  seed_dir tools vs-tools
  seed_dir vs-edit vs-edit
  seed_dir vs-src vs-src
}

# Windows names vs.exe
if [ -x "$out/vs" ] || [ -x "$out/vs.exe" ]; then seed_tools; exit 0; fi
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
want=0; n=0
while read -r x y z _; do
  x=${x%"$cr"}; z=${z%"$cr"}
  case "$x" in "#if"|"#ifdef"|"#ifndef"|"#elif"|"#else") n=$((n + 1)) ;; esac
  if [ "$x" = "#define" ] && [ "$y" = ENGINE_PREBUILT_HOST ] && [ "$z" = "\"$host\"" ]; then want=$n; fi
done < "$pin"
if [ "$want" = 0 ]; then echo "vs: toolchain/engine-prebuilt/pin.h has no block for $host" >&2; exit 1; fi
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
: "${ENGINE_PREBUILT_PIN_REPO:=johnmn3/valuescript}"
# VS_ENGINE_PREBUILT_DIR: a local directory of the tarball (the fresh-clone gate, before the pin is published).
if [ -z "${ENGINE_PREBUILT_SHA256:-}" ]; then exit 1; fi
if [ -z "${ENGINE_PREBUILT_PIN_COMMIT:-}" ] && [ -z "${VS_ENGINE_PREBUILT_DIR:-}" ]; then exit 1; fi
base="${ENGINE_PREBUILT_PIN_BASE:-https://raw.githubusercontent.com/$ENGINE_PREBUILT_PIN_REPO/$ENGINE_PREBUILT_PIN_COMMIT}"
cache="${XDG_CACHE_HOME:-$HOME/.cache}/vs/engine-prebuilt/${ENGINE_PREBUILT_PIN_COMMIT:-local}"
mkdir -p "$cache"
sha() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }
get() { # get <name> <sha> <dest>
  local name=$1 want=$2 dest=$3
  if [ -f "$dest" ] && [ "$(sha "$dest")" = "$want" ]; then return 0; fi
  local tmp="$dest.part.$$"
  if [ -n "${VS_ENGINE_PREBUILT_DIR:-}" ] && [ -f "$VS_ENGINE_PREBUILT_DIR/$name" ]; then
    cp -a "$VS_ENGINE_PREBUILT_DIR/$name" "$tmp"
  fi
  { [ -f "$tmp" ] || { [ -n "${VS_ENGINE_PREBUILT_URL:-}" ] && curl -fsSL --retry 3 -o "$tmp" "$VS_ENGINE_PREBUILT_URL/$name"; }; } ||
  { [ -n "${GH_TOKEN:-${GITHUB_TOKEN:-}}" ] && curl -fsSL --retry 3 \
      -H "Authorization: Bearer ${GH_TOKEN:-$GITHUB_TOKEN}" -H "Accept: application/vnd.github.raw" \
      -o "$tmp" "https://api.github.com/repos/$ENGINE_PREBUILT_PIN_REPO/contents/$name?ref=$ENGINE_PREBUILT_PIN_COMMIT"; } ||
  { command -v gh >/dev/null && gh api -H "Accept: application/vnd.github.raw" \
      "/repos/$ENGINE_PREBUILT_PIN_REPO/contents/$name?ref=$ENGINE_PREBUILT_PIN_COMMIT" > "$tmp"; } ||
  curl -fsSL --retry 3 -o "$tmp" "$base/$name" || { rm -f "$tmp"
    echo "vs: could not download $name from $ENGINE_PREBUILT_PIN_REPO@${ENGINE_PREBUILT_PIN_COMMIT:0:10}. The repository is private:" >&2
    echo "vs:   set GH_TOKEN (or GITHUB_TOKEN) to a token that can read it, or sign in with: gh auth login" >&2
    return 1; }
  [ "$(sha "$tmp")" = "$want" ] || { echo "vs: $name: sha256 $(sha "$tmp"), pinned $want" >&2; rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$dest"
}
tarf="$cache/engine-$host.tar"
if [ ! -f "$tarf" ] || [ "$(sha "$tarf")" != "$ENGINE_PREBUILT_SHA256" ]; then
  echo "vs: fetching the $host prebuilt engine (sha256 ${ENGINE_PREBUILT_SHA256:0:12}…)" >&2
  if command -v zstd >/dev/null && [ -n "${ENGINE_PREBUILT_ZST:-}" ] && [ -n "$ENGINE_PREBUILT_ZST_SHA256" ]; then
    get "$ENGINE_PREBUILT_ZST" "$ENGINE_PREBUILT_ZST_SHA256" "$cache/$ENGINE_PREBUILT_ZST" || exit 1
    zstd -dqf "$cache/$ENGINE_PREBUILT_ZST" -o "$tarf.part" && mv -f "$tarf.part" "$tarf"
  elif [ -n "${ENGINE_PREBUILT_GZ:-}" ] && [ -n "$ENGINE_PREBUILT_GZ_SHA256" ]; then
    get "$ENGINE_PREBUILT_GZ" "$ENGINE_PREBUILT_GZ_SHA256" "$cache/$ENGINE_PREBUILT_GZ" || exit 1
    gzip -dc "$cache/$ENGINE_PREBUILT_GZ" > "$tarf.part" && mv -f "$tarf.part" "$tarf"
  else
    exit 1
  fi
  [ "$(sha "$tarf")" = "$ENGINE_PREBUILT_SHA256" ] || { echo "vs: engine-$host.tar: sha256 $(sha "$tarf"), pinned $ENGINE_PREBUILT_SHA256" >&2; rm -f "$tarf"; exit 1; }
fi
mkdir -p "$aot"
# tarball roots are out/ and prebuilt/ (and RECEIPT / MANIFEST)
tar -C "$aot" -xf "$tarf" out prebuilt
# +x in case a checkout dropped the bit
chmod +x "$out/vs" "$out/vs-aot" "$out/vs-load" 2>/dev/null || true
chmod +x "$out/vs.exe" "$out/vs-aot.exe" "$out/vs-load.exe" 2>/dev/null || true
[ -x "$out/vs" ] || [ -x "$out/vs.exe" ] || exit 1
seed_tools
echo "vs: using the pinned $host prebuilt engine" >&2
exit 0
