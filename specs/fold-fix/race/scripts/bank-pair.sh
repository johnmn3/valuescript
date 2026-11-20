#!/usr/bin/env bash
# bank-pair.sh <name>   the pair landed in /home/user/wt-collate banked under specs/fold-fix/<name>/ of the race branch,
# as pair6/ is: pair/ (the landed files), tree/ (every source, test and script that differs from the base commit),
# records.tar.gz (the records tree the pair was linked from), MANIFEST.sha256. Commit and push are the caller's.
set -u -o pipefail
N=$1; T=/home/user/wt-collate; V=$T/vs; K=$V/src/vs/kernel/wasm; P=/home/user/build/pair
R=/home/user/atom.broker; D=$R/specs/fold-fix/$N; BASE=1669cc96c86d365db48841e59f0e82fbb232cbe1
rm -rf "$D"; mkdir -p "$D/pair" "$D/tree"
for f in kernel.wasm runtime.wasm valuescript-core.manifest.json valuescript-core.modules valuescript-core.names valuescript-core.symtab valuescript-core.wasm valuescript.manifest.json valuescript.names valuescript.symtab valuescript.wasm; do
  cp -a "$K/$f" "$D/pair/" || { echo "MISSING $f"; exit 1; }
done
[ -f "$V/.unresolved-callees" ] && cp -a "$V/.unresolved-callees" "$D/pair/"
( cd "$T" && git diff --name-only "$BASE" -- vs/src vs/test vs/scripts vs/toolchain | grep -v -E 'kernel/wasm/(valuescript|kernel\.wasm|runtime\.wasm)|\.wasm$|\.names$|\.symtab$|\.modules$|manifest\.json$|prices\.tsv$' ) > "$D/tree-files.txt"
( cd "$T" && git ls-files --others --exclude-standard -- vs/src vs/test vs/scripts | grep -v -E '\.wasm$|\.names$|\.symtab$|\.modules$|manifest\.json$' ) >> "$D/tree-files.txt"
n=0; while read -r f; do [ -f "$T/$f" ] || continue; mkdir -p "$D/tree/$(dirname "$f")"; cp -a "$T/$f" "$D/tree/$f"; n=$((n+1)); done < "$D/tree-files.txt"
tar -C "$P" -czf "$D/records.tar.gz" records
( cd "$D" && find . -type f ! -name MANIFEST.sha256 | sort | xargs sha256sum > MANIFEST.sha256 )
echo "banked $N: builder $(sha256sum < "$K/valuescript.wasm" | cut -c1-16) core $(sha256sum < "$K/valuescript-core.wasm" | cut -c1-16) kernel $(sha256sum < "$K/kernel.wasm" | cut -c1-16) · $n tree files · records.tar.gz $(du -h "$D/records.tar.gz" | cut -f1) · $(du -sh "$D" | cut -f1) in all"
