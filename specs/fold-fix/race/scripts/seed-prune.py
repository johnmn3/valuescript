#!/usr/bin/env python3
"""seed-prune.py <records-root> <ns> <source.vs> — drop from a mint seed the records of <ns> whose definition <source.vs>
no longer holds (a def that left the file must not linger: records.py check reads it stale). Every other record
stays: the provenance check needs the file's unchanged records to show the minter reproduces the builder of record.
Prints the names dropped."""
import os, re, shutil, sys, urllib.parse
root, ns, src = sys.argv[1], sys.argv[2], sys.argv[3]
text = open(src).read()
names = set(re.findall(r'^\((?:defn-?|def|defmacro|defonce|defmulti|declare)\s+(?:\^\S+\s+)*([^\s()\[\]{}]+)', text, flags=re.M))
for m in re.finditer(r'^\(declare\s+([^()]*)\)', text, flags=re.M):
    names.update(m.group(1).split())
d = os.path.join(root, ns)
dropped = []
for e in sorted(os.listdir(d)):
    nm = urllib.parse.unquote(e)
    if nm not in names:
        dropped.append(nm)
        shutil.rmtree(os.path.join(d, e))
print(f"seed-prune {ns}: {len(os.listdir(d))} kept · {len(dropped)} dropped: {' '.join(dropped)}")
