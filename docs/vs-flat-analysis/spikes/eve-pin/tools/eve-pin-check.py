#!/usr/bin/env python3
"""eve-pin-check.py <manifest.edn> [<eve-tree>] — PROPOSED check of the eve tree ValueScript reads against a vendoring
manifest (proposed/eve-pin.edn): is the tree the launcher will read (VS_EVE_ROOT, else the directory beside the VS
tree) the commit the manifest names?

  1. the roots digest — one sha256 over (sha256, path) of hosts.edn and every file under src/ and the :vs row's roots
     (tools/eve-roots-digest.py): works for a git checkout and for a plain file copy, and covers exactly what the
     launcher composes from;
  2. when the tree is a git checkout: HEAD's commit and tree id, and a clean `git status` under those roots.

Prints `EVE-PIN CURRENT` (exit 0) or `EVE-PIN DRIFT: <what differs>` (exit 1). Read-only. A proposal from lane M's
eve-pin unit: not wired into any gate."""
import hashlib, os, re, subprocess, sys
man = open(sys.argv[1]).read()
def field(k):
    m = re.search(r':eve/' + re.escape(k) + r'\s+"([^"]*)"', man)
    return m.group(1) if m else None
here = os.path.dirname(os.path.abspath(__file__))
vs = os.path.abspath(os.path.join(here, '..', '..', '..', '..', '..'))
tree = os.path.abspath(sys.argv[2] if len(sys.argv) > 2 else os.environ.get('VS_EVE_ROOT') or os.path.join(vs, '..', 'eve'))
bad = []
if not os.path.isfile(os.path.join(tree, 'hosts.edn')):
    print(f"EVE-PIN DRIFT: no eve tree at {tree} (no hosts.edn)"); sys.exit(1)
txt = open(os.path.join(tree, 'hosts.edn')).read()
row = re.findall(r'"([^"]+)"', re.search(r'^\s*:vs\s+\[(.*?)\]', txt, re.S | re.M).group(1))
lines = set()
def add(p): lines.add(hashlib.sha256(open(p, 'rb').read()).hexdigest() + '  ' + os.path.relpath(p, tree) + '\n')
add(os.path.join(tree, 'hosts.edn'))
for root in ['src'] + row:
    for d, _, fs in os.walk(os.path.join(tree, root)):
        for f in fs: add(os.path.join(d, f))
digest = hashlib.sha256(''.join(sorted(lines)).encode()).hexdigest()
if digest != field('roots-digest'): bad.append(f"roots digest {digest[:16]}… (manifest {str(field('roots-digest'))[:16]}…)")
def git(*a):
    r = subprocess.run(['git', '-C', tree] + list(a), capture_output=True, text=True)
    return r.stdout.strip() if r.returncode == 0 else None
top = git('rev-parse', '--show-toplevel')
if top and os.path.realpath(top) == os.path.realpath(tree):
    head = git('rev-parse', 'HEAD'); tid = git('rev-parse', 'HEAD^{tree}')
    if head != field('commit'): bad.append(f"HEAD {head} (manifest {field('commit')})")
    if tid != field('tree'): bad.append(f"tree {tid} (manifest {field('tree')})")
    dirty = git('status', '--porcelain', '--', 'hosts.edn', 'src', *row)
    if dirty: bad.append(f"{len(dirty.splitlines())} uncommitted change(s) under the roots VS reads")
    kind = 'a git checkout'
else:
    kind = 'a plain copy (no git identity: the roots digest is the whole check)'
if bad:
    print(f"EVE-PIN DRIFT ({tree}, {kind}): " + '; '.join(bad)); sys.exit(1)
print(f"EVE-PIN CURRENT ({tree}, {kind}): {field('branch')} @ {field('commit')[:12]}, roots digest {digest[:16]}…, {len(lines)} files")
