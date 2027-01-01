#!/usr/bin/env bash
# Pack a built aot/ tree (out/ + prebuilt/) into engine-<host>.tar, .zst and .gz under DEST.
# Usage: pack.sh <host> <aot-dir> <dest-dir>
set -euo pipefail
host=${1:?}; aot=${2:?}; dest=${3:?}
# Windows (Git Bash / MSYS2): GNU tar reads D:\…\engine-<host>.tar as host D ("tar: Cannot connect to D: resolve
# failed"); the POSIX spelling of the same directory has no colon.
if command -v cygpath >/dev/null 2>&1; then dest=$(cygpath -u "$dest"); aot=$(cygpath -u "$aot"); fi
mkdir -p "$dest"
stage=$(mktemp -d "${TMPDIR:-/tmp}/engine-pack.XXXXXX")
cleanup() { rm -rf "$stage"; }
trap cleanup EXIT
mkdir -p "$stage/out" "$stage/prebuilt"
# binaries the first run needs
for b in vs vs-aot vs-load vs-term vs.exe vs-aot.exe vs-load.exe vs-term.exe engine.sources; do
  [ -e "$aot/out/$b" ] && cp -a "$aot/out/$b" "$stage/out/"
done
# optional extras if present (rebuild / embed)
for b in cc-wasm-boot cc-wasm vs-embed-native vs-interp vs-boot vs-unit \
         cc-wasm-boot.exe cc-wasm.exe vs-embed-native.exe vs-interp.exe; do
  [ -e "$aot/out/$b" ] && cp -a "$aot/out/$b" "$stage/out/"
done
if [ ! -x "$stage/out/vs" ] && [ ! -x "$stage/out/vs.exe" ]; then
  echo "pack.sh: no out/vs in $aot/out" >&2; exit 1
fi
# Counted, not `find | grep -q`: under pipefail grep's early exit breaks find's pipe and the pipeline FAILS when there
# are many matches — engine-prebuilt run 46760326361, job linux-x86_64: 96 minutes of pack, then "find: write error"
# and "pack.sh: no prebuilt module.so" with every object present.
nso=0
if [ -d "$aot/prebuilt" ]; then nso=$(find "$aot/prebuilt" \( -name 'module.so' -o -name 'module.dll' \) | wc -l | tr -d ' '); fi
if [ "$nso" -eq 0 ]; then
  echo "pack.sh: no prebuilt module.so under $aot/prebuilt" >&2; exit 1
fi
# copy prebuilt/<key>/<host>/module.so (and any host.recipe copies if present)
cp -al "$aot/prebuilt"/. "$stage/prebuilt/" 2>/dev/null || cp -a "$aot/prebuilt"/. "$stage/prebuilt/"   # links: a second copy was 1.2 GB
# receipt
{
  echo "host $host"
  echo "uname $(uname -s) $(uname -m)"
  echo "packed $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [ -d "$aot/../.." ]; then
    echo "source $(git -C "$aot/../../.." rev-parse -q --verify HEAD 2>/dev/null || true)"
  fi
  echo
  (cd "$stage" && find out prebuilt -type f | sort | while read -r f; do
    sz=$(wc -c < "$f" | tr -d ' ')
    h=$( { sha256sum "$f" 2>/dev/null || shasum -a 256 "$f"; } | cut -d' ' -f1)
    echo "$h  $sz  $f"
  done)
} > "$stage/RECEIPT.txt"
cp "$stage/RECEIPT.txt" "$dest/RECEIPT-$host.txt"
tar -C "$stage" -cf "$dest/engine-$host.tar" out prebuilt RECEIPT.txt
raw=$( { sha256sum "$dest/engine-$host.tar" 2>/dev/null || shasum -a 256 "$dest/engine-$host.tar"; } | cut -d' ' -f1)
rawn=$(wc -c < "$dest/engine-$host.tar" | tr -d ' ')
echo "raw engine-$host.tar $rawn B sha256 $raw"
sha() { { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1; }
# --long=27: a 128 MiB window, which every zstd decodes with no flag. The modules share most of their code, and a
# plain -19 window (8 MiB) does not reach from one to the next. MEASURED 2026-12-01 on the darwin-aarch64 pack of
# engine-prebuilt run 46760326361 (437,244,928 B raw): -19 75,430,486 B; -19 --long=27 55,738,369 B; gzip -9 115,803,560 B.
# THE TWO COMPRESSIONS RUN AT ONCE, zstd on every core (-T0) beside gzip. One after the other, each on one core, they
# were nearly all of this script's time: MEASURED 2026-12-03, linux-x86_64, the pack of ee70017e020 (678,717,440 B raw),
# 6 min 55 s for pack.sh.
# EVERY PACK SHIPS A .zst, and its digest is in PIN-<host>.txt (ZST_SHA256, ZST_PARTS). A machine with no zstd used to
# skip it silently, and the pin then named only the .gz: MEASURED 2026-12-13, a fresh linux-x86_64 clone at 3298335813a
# spent 19.8 s fetching the 279.9 MB .gz and 13.8 s in gzip (zstd decodes 1 GB in 1.1 s here), while the artifacts
# commit fbb3b3a21a9 still carried an EARLIER pack's .zst parts (raw 61fb128e…, not the pinned 970fef29…). So: no zstd,
# no pack; and this host's old compressed files and parts leave the dest dir before the new ones are written.
command -v zstd >/dev/null || { echo "pack.sh: zstd is required (every pack ships engine-$host.tar.zst; install zstd)" >&2; exit 1; }
rm -f "$dest/engine-$host.tar.zst" "$dest/engine-$host.tar.gz" "$dest"/engine-"$host"-p*of*.tar.zst "$dest"/engine-"$host"-p*of*.tar.gz
zstd -f -19 --long=27 -T0 -q -o "$dest/engine-$host.tar.zst" "$dest/engine-$host.tar" &
zpid=$!
gzip -9 -n -c "$dest/engine-$host.tar" > "$dest/engine-$host.tar.gz"
wait "$zpid"
zsha=$(sha "$dest/engine-$host.tar.zst")
echo "zst $zsha $(wc -c < "$dest/engine-$host.tar.zst" | tr -d ' ') B"
gsha=$(sha "$dest/engine-$host.tar.gz")
echo "gz  $gsha $(wc -c < "$dest/engine-$host.tar.gz" | tr -d ' ') B"
# A FILE OVER GITHUB'S LIMIT IS PUBLISHED IN PARTS. GitHub refuses a file over 100 MiB in a push, and the contents API
# serves at most 100 MB raw (that pack's .gz, 115.8 MB, could not be published at all). A compressed tarball over
# PART_MAX is cut into engine-<host>-p<i>of<n>.tar.<ext> (names the workflow's publish step already copies) and the
# whole file is removed; its digest stays the pin, checked by fetch.sh over the parts joined in order.
PART_MAX=${ENGINE_PREBUILT_PART_MAX:-95000000}
parts_of() { # parts_of <ext>: prints the number of parts (1: the file as it is)
  local ext=$1 f="$dest/engine-$host.tar.$1" n i t
  [ -f "$f" ] || { echo 0; return 0; }
  if [ "$(wc -c < "$f" | tr -d ' ')" -le "$PART_MAX" ]; then echo 1; return 0; fi
  t=$(mktemp -d "${TMPDIR:-/tmp}/engine-parts.XXXXXX")
  split -b "$PART_MAX" "$f" "$t/p." || exit 1
  n=$(ls "$t" | wc -l | tr -d ' ')
  i=0
  for x in $(ls "$t" | sort); do
    i=$((i + 1))
    mv "$t/$x" "$dest/engine-$host-p${i}of${n}.tar.$ext" || exit 1
  done
  rmdir "$t"
  rm -f "$f"
  echo "$n"
}
zparts=$(parts_of zst)
[ "$zparts" -gt 0 ] || { echo "pack.sh: no engine-$host.tar.zst was written" >&2; exit 1; }
gparts=$(parts_of gz)
echo "parts: zst $zparts, gz $gparts (limit $PART_MAX B a file)"
# drop the raw tar if it is over GitHub's 100 MiB raw limit; fetchers use .zst/.gz
if [ "$rawn" -gt 104857600 ]; then
  echo "raw $rawn B is over GitHub's 100 MiB limit; not keeping engine-$host.tar in the publish dir"
  rm -f "$dest/engine-$host.tar"
fi
# write a pin snippet for pin.h
{
  echo "HOST=$host"
  echo "SHA256=$raw"
  echo "BYTES=$rawn"
  echo "ZST_SHA256=$zsha"
  echo "ZST_PARTS=$zparts"
  echo "GZ_SHA256=$gsha"
  echo "GZ_PARTS=$gparts"
} > "$dest/PIN-$host.txt"
cat "$dest/PIN-$host.txt"
