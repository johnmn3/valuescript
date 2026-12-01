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
# parse pin.h the same way bin/vs reads cc-wasm/pin.h: evaluate #define ENGINE_PREBUILT_* for this host
eval "$(
  s=all
  while read -r x y z _; do
    case "$x $y" in
      "#define ENGINE_PREBUILT_HOST"*) [ "$z" = "\"$host\"" ] || [ "$z" = "$host" ] || [ "$s" = all ] || continue
        ;;
    esac
    case "$x" in
      "#if"|"#elif") s=skip ;;
      "#else"*) s=other ;;
      "#endif"*) s=all ;;
    esac
    case "$x $y" in
      "#define ENGINE_PREBUILT_"*)
        # crude: only keep defines while we are in the matching host block or the common preamble
        :
        ;;
    esac
  done < "$pin"
  # simpler: awk the file for the host's #if branch
  python3 - "$pin" "$host" <<'PY'
import sys,re
pin,host=sys.argv[1],sys.argv[2]
text=open(pin,encoding='utf-8',errors='replace').read()
# grab the common defines, then the first #if/#elif block whose condition mentions this host's macros,
# or whose ENGINE_PREBUILT_HOST line is this host.
common={}
blocks=[]
cur=None
cond=None
for line in text.splitlines():
    s=line.strip()
    m=re.match(r'#define\s+(ENGINE_PREBUILT_\w+)\s+(".*"|)', s)
    if s.startswith('#if ') or s.startswith('#elif '):
        if cur is not None: blocks.append((cond,cur))
        cond,s_rest=s,{}
        cur=s_rest
        continue
    if s.startswith('#else'):
        if cur is not None: blocks.append((cond,cur))
        cond,cur='else',{}
        continue
    if s.startswith('#endif'):
        if cur is not None: blocks.append((cond,cur))
        cond,cur=None,None
        continue
    if not m: continue
    k,v=m.group(1),m.group(2).strip().strip('"')
    if cur is None: common[k]=v
    else: cur[k]=v
if cur is not None: blocks.append((cond,cur))
chosen=dict(common)
for cond,b in blocks:
    if b.get('ENGINE_PREBUILT_HOST')==host:
        chosen.update(b); break
else:
    sys.exit(0)  # no block: print nothing
for k,v in chosen.items():
    print(f'{k}={v!r}')
PY
)"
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
  curl -fsSL --retry 3 -o "$tmp" "$base/$name" || { rm -f "$tmp"; return 1; }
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
