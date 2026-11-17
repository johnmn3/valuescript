#!/usr/bin/env bash
# mint1.sh <corpus file, e.g. src/vs/analyzer.vs>... [--drop <ns>/<def>]... — the lane's harvest of the edited corpus files
# (docs/procedure.md §1.5): the file minted by the shipped pair into a copy of the records tree, the copy diffed against
# the tree, and what differs installed — the edited defs' records, dependents' records and `built/` stamps, and the
# records whose only change is their `minter … cutoff=` line (the evidence the pair reproduces the tree). `--drop` names a
# def the edit REMOVED from the source: its record directory is deleted (a mint into an existing tree leaves it standing).
# Prints what changed by kind, then `records.py check`'s line. Run through the nested layout: MINT_ROOT (default
# /home/user/vsroot) holds `vs -> <this repository>`; the scratch is MINT_W (default /home/user/w/mint1).
set -euo pipefail
files=(); drops=()
while [ $# -gt 0 ]; do if [ "$1" = --drop ]; then drops+=("$2"); shift 2; else files+=("$1"); shift; fi; done
[ ${#files[@]} -gt 0 ] || { echo "usage: mint1.sh <file>... [--drop ns/def]..." >&2; exit 2; }
R=${MINT_ROOT:-/home/user/vsroot}; W=${MINT_W:-/home/user/w/mint1}; cd "$R"
rm -rf "$W/root"; mkdir -p "$W"; cp -r vs/records "$W/root"
# every edited file in ONE mint (the mint checks the whole tree it wrote: a file edited and not minted reads stale), a
# removed def's directory gone from the copy before it (its span matches no form: stale too)
for d in "${drops[@]+"${drops[@]}"}"; do
  python3 -I -c 'import os,shutil,sys,urllib.parse
root,d=sys.argv[1:3]; ns,name=d.split("/",1)
hit=[e for e in os.listdir(os.path.join(root,ns)) if urllib.parse.unquote(e)==name]
assert hit, "no record directory for "+d
shutil.rmtree(os.path.join(root,ns,hit[0]))' "$W/root" "$d"
done
specs=(); for f in "${files[@]}"; do specs+=("vs/$f=$f"); done
s=$(date +%s)
python3 vs/toolchain/mint-records "$W/work" "$W/root" --into-existing --serial "${specs[@]}" > "$W/mint.log" 2>&1 || { tail -5 "$W/mint.log" | cut -c1-300 >&2; exit 1; }
grep -E 'RECORDS-WRITE|MINT-RECORDS-SERIAL|RECORDS-SKIPPED|E |X ' "$W/mint.log" | cut -c1-200 | head -8
python3 -I - "$R/vs/records" "$W/root" "${drops[@]+"${drops[@]}"}" <<'PY'
import filecmp, os, shutil, sys, urllib.parse
tree, new = sys.argv[1:3]; drops = sys.argv[3:]
real = cut = added = 0; dirs = set()
for dp, dn, fn in os.walk(new):
    rel = os.path.relpath(dp, new)
    for x in fn:
        a = os.path.join(tree, rel, x); b = os.path.join(dp, x)
        if not os.path.exists(a):
            os.makedirs(os.path.dirname(a), exist_ok=True); shutil.copy2(b, a); added += 1; dirs.add(rel); continue
        if filecmp.cmp(a, b, shallow=False): continue
        if x == 'record':
            la = [l for l in open(a, encoding='utf-8') if not l.startswith('minter')]
            lb = [l for l in open(b, encoding='utf-8') if not l.startswith('minter')]
            if la == lb: cut += 1
            else: real += 1; dirs.add(rel)
        else: real += 1; dirs.add(rel)
        shutil.copy2(b, a)
# files the mint removed from a def's directory (a stamp renamed): only inside directories the mint rewrote
gone = 0
for rel in sorted(dirs):
    ta = os.path.join(tree, rel)
    for dp, dn, fn in os.walk(ta):
        r2 = os.path.relpath(dp, tree)
        for x in fn:
            if not os.path.exists(os.path.join(new, r2, x)): os.remove(os.path.join(dp, x)); gone += 1
for d in drops:
    ns, name = d.split('/', 1)
    cands = [os.path.join(tree, ns, e) for e in os.listdir(os.path.join(tree, ns)) if urllib.parse.unquote(e) == name]
    hit = [c for c in cands if os.path.isdir(c)]
    assert hit, 'no record directory for ' + d
    shutil.rmtree(hit[0]); print('dropped', os.path.relpath(hit[0], tree))
print('MINT1: changed files %d · added %d · removed %d · cutoff-only records %d · directories: %s' % (real, added, gone, cut, ' '.join(sorted(d for d in dirs if d.count('/') == 1))[:900]))
PY
python3 vs/toolchain/records.py check vs/records 2>&1 | grep -o 'definitions [0-9]* · stale [0-9]* · doubled [0-9]*.*unpriced [0-9]*' | cut -c1-160
echo "mint1 secs=$(( $(date +%s)-s ))"
