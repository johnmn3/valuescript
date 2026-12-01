#!/usr/bin/env bash
# Pack a built aot/ tree (out/ + prebuilt/) into engine-<host>.tar, .zst and .gz under DEST.
# Usage: pack.sh <host> <aot-dir> <dest-dir>
set -euo pipefail
host=${1:?}; aot=${2:?}; dest=${3:?}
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
for b in cc-wasm-boot cc-wasm vs-embed-native vs-interp vs-boot \
         cc-wasm-boot.exe cc-wasm.exe vs-embed-native.exe vs-interp.exe; do
  [ -e "$aot/out/$b" ] && cp -a "$aot/out/$b" "$stage/out/"
done
if [ ! -x "$stage/out/vs" ] && [ ! -x "$stage/out/vs.exe" ]; then
  echo "pack.sh: no out/vs in $aot/out" >&2; exit 1
fi
if [ ! -d "$aot/prebuilt" ] || ! find "$aot/prebuilt" -name 'module.so' -o -name 'module.dll' | grep -q .; then
  echo "pack.sh: no prebuilt module.so under $aot/prebuilt" >&2; exit 1
fi
# copy prebuilt/<key>/<host>/module.so (and any host.recipe copies if present)
cp -a "$aot/prebuilt"/. "$stage/prebuilt/"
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
if command -v zstd >/dev/null; then
  zstd -f -19 -q -o "$dest/engine-$host.tar.zst" "$dest/engine-$host.tar"
  echo "zst $( { sha256sum "$dest/engine-$host.tar.zst" 2>/dev/null || shasum -a 256 "$dest/engine-$host.tar.zst"; } | awk '{print $1, $NF}')"
fi
gzip -9 -n -c "$dest/engine-$host.tar" > "$dest/engine-$host.tar.gz"
echo "gz  $( { sha256sum "$dest/engine-$host.tar.gz" 2>/dev/null || shasum -a 256 "$dest/engine-$host.tar.gz"; } | awk '{print $1, $NF}')"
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
  [ -f "$dest/engine-$host.tar.zst" ] && echo "ZST_SHA256=$( { sha256sum "$dest/engine-$host.tar.zst" 2>/dev/null || shasum -a 256 "$dest/engine-$host.tar.zst"; } | cut -d' ' -f1)"
  echo "GZ_SHA256=$( { sha256sum "$dest/engine-$host.tar.gz" 2>/dev/null || shasum -a 256 "$dest/engine-$host.tar.gz"; } | cut -d' ' -f1)"
} > "$dest/PIN-$host.txt"
cat "$dest/PIN-$host.txt"
