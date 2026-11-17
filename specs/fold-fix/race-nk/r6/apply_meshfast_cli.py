#!/usr/bin/env python3
"""THE MESH RUN CACHE's fast path in one sourced file (race-nk 2026-11-16): bin/vs sources scripts/mesh-fast before any
second bash, and the C embedder checks the entry's stat signature (vs-embed mesh --cache-entry, term/hosts/c/mesh.c
run_cache_hit) — no `stat` process. The leg sources the same file for GUEST_SWITCHES and keeps the fast path for a direct
`vs-wasm-leg --cli mesh`. Usage: apply_meshfast_cli.py <vs root>"""
import sys, os
root = sys.argv[1]
def edit(path, old, new):
    p = os.path.join(root, path); s = open(p).read()
    if s.count(old) != 1:
        sys.exit(f'apply_meshfast_cli: {path}: expected 1 of {old[:70]!r}, found {s.count(old)}')
    open(p, 'w').write(s.replace(old, new))
edit('bin/vs', '''exec bash "$d/../scripts/vs-wasm-leg" --cli "$@"''',
'''# THE MESH RUN CACHE's fast path (scripts/mesh-fast, sourced here so a cached `vs mesh` starts no second bash and forks
# no `stat`: the C embedder checks the entry; MEASURED race-nk LOG 2026-11-16 8:20 PM ET: bin/vs mesh hello 11.93-12.07 ms
# against vs-embed direct 5.84). It returns when it cannot decide, and the leg runs as before.
if [ "${1:-}" = mesh ]; then . "$d/../scripts/mesh-fast" && _mesh_fast "$d/.." "$d/../scripts/vs-wasm-leg" "${@:2}"; fi
exec bash "$d/../scripts/vs-wasm-leg" --cli "$@"''')
leg = os.path.join(root, 'scripts/vs-wasm-leg'); s = open(leg).read()
a = s.index("# THE COMPILER'S SWITCHES (env words the guest reads")
b = s.index('VSROOT="$(cd "$(dirname "$0")/.." && pwd)"')
new = '''# THE COMPILER'S SWITCHES (GUEST_SWITCHES: env words the guest reads, read by guest_env_args, compile_cache_key and THE
# MESH RUN CACHE) and THE MESH RUN CACHE's FAST PATH (_mesh_fast) live in scripts/mesh-fast — one copy, sourced by bin/vs
# before any second bash and here. THE MESH RUN CACHE (2026-11-16, race-nk): `vs mesh <file.vs> [--workers N] [--host
# embed] [-- args…]` whose entry stands runs the cached thread-transformed module on the C embedder (`vs-embed mesh`,
# term/hosts/c/mesh.c) with no compile, no transform and no parse of the rest of this file. cli_mesh (the slow path,
# below) writes the entry after a compile and a transform: <cache>/vs/mesh-run/<key>/ holds prog.threads.wasm (+ its
# .tcb.json), `paths` (the program, every library its lib_chain read, the builder, the core and its module index, this
# launcher, the thread transform and the embedder, one a line), `stats` (their `stat -c '%n %d %i %s %y'` at write
# time) and `switches` (THE COMPILER'S SWITCHES' values it was compiled under). <key> = the program's absolute path. A
# hit is the switches equal (bash builtins, mesh-fast) and the stat signature equal byte for byte (`vs-embed mesh
# --cache-entry`, run_cache_hit: stat(2), no `stat` process); a miss there execs this file's slow path with
# VS_MESH_RUN_CACHE_SKIP=1. Not in the key: the composed preludes' own sources (compile_cache_key's `prelude` row); a
# prelude edit with no builder or launcher change is served the old module — VS_MESH_RUN_CACHE=0 turns the cache off.
case "$0" in */*) _vsfast="${0%/*}" ;; *) _vsfast="$(dirname "$(command -v "$0")")" ;; esac
. "$_vsfast/mesh-fast"
if [ "${1:-}" = --cli ] && [ "${2:-}" = mesh ]; then _mesh_fast "$_vsfast/.." "$0" "${@:3}"; fi
'''
s = s[:a] + new + s[b:]
open(leg, 'w').write(s)
print('apply_meshfast_cli: bin/vs + scripts/vs-wasm-leg wired to scripts/mesh-fast')
