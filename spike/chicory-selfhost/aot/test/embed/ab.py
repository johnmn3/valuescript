#!/usr/bin/env python3
"""A/B of the dynamic-link ABI's dev protocol (docs/dynamic-link-abi.md §6): the same request stream through
vs-embed (wasmtime 45.0.1, vs/term/hosts/c/vs-embed) and vs-embed-native (ABI-3 native modules), rows compared with
their timing fields blanked.

  ab.py --wasm-tools <wasm-tools> --vs-embed <vs-embed> --native <vs-embed-native> --engine <vs-engine> --work <dir>

The image is image.wat beside this file (a fake THE SESSION answering each request with its script's next rows, plus
the members a record reaches); the records below exercise each class of §3 (env.memory; c.<name> of a table, a tag,
a global and a by-index function; an exact-name export <mod>.<name>; leg rows → f<i>; a named stub), §4's row and
fill (vr-row-alloc through the symtab's function row, tbl grown and set, vr-row-record), a form record run at load,
traps (unreachable, divide by zero, out-of-bounds memory, a stub), an exception caught across modules and one
uncaught, and a worker thread (spawn, xcall) instantiating every record without an image instance (§5).
Exit 0 when the rows match, 1 otherwise (the diff on stdout).
"""
import argparse, os, re, shutil, struct, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
MEM = '(import "env" "memory" (memory 1 64 shared))'
RECORDS = [
    # 0: a fn record with a row (invoke.d0-d3); its body calls the leg r.inc twice
    f'''(module {MEM} (import "r" "inc" (func $inc (param i32) (result i32)))
      (func $e (export "$entry") (param i32) (result i32) (call $inc (call $inc (local.get 0))))
      (func (export "invoke.d0") (param i32) (result i32) (call $e (local.get 0)))
      (func (export "invoke.d1") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 10)))
      (func (export "invoke.d2") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 100)))
      (func (export "invoke.d3") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 1000))))''',
    # 1: a form record: reads record 0's row from the registry the image keeps, calls 4R+0 and 4R+1 through c.tbl
    f'''(module {MEM} (import "c" "tbl" (table 1 funcref)) (type $t (func (param i32) (result i32)))
      (func (export "$entry") (result i32) (local $r i32)
        (local.set $r (i32.load (i32.const 1024)))
        (i32.add (i32.mul (call_indirect (type $t) (i32.const 5) (i32.shl (local.get $r) (i32.const 2))) (i32.const 1000))
                 (call_indirect (type $t) (i32.const 5) (i32.add (i32.shl (local.get $r) (i32.const 2)) (i32.const 1))))))''',
    # 2: a leg nothing binds: a named stub
    '''(module (import "h" "n0" (func $n (param i32) (result i32)))
      (func (export "$entry") (param i32) (result i32) (call $n (local.get 0))))''',
    # 3: an uncaught VS throw (the image's r.boom throws t0 with the word)
    '''(module (import "r" "boom" (func $b (param i32) (result i32)))
      (func (export "$entry") (param i32) (result i32) (call $b (local.get 0))))''',
    # 4: the same throw caught in the record by the image's tag (c.t0)
    '''(module (import "c" "t0" (tag $t0 (param i32))) (import "r" "boom" (func $b (param i32) (result i32)))
      (func (export "$entry") (param i32) (result i32)
        (block $h (result i32) (try_table (result i32) (catch $t0 $h) (call $b (local.get 0))) (return))
        (i32.add (i32.const 1))))''',
    # 5: unreachable
    '(module (func (export "$entry") (param i32) (result i32) unreachable))',
    # 6: out of bounds of the session's memory
    f'(module {MEM} (func (export "$entry") (param i32) (result i32) (i32.load (i32.const 0x7ffffff0))))',
    # 7: a form record that traps at load
    '(module (func (export "$entry") (result i32) unreachable))',
    # 8: the image's global by c.<name>
    '''(module (import "c" "g0" (global $g (mut i32)))
      (func (export "$entry") (param i32) (result i32) (i32.add (global.get $g) (local.get 0))))''',
    # 9: a by-index member c.f7 and an exact-name export r.dir
    '''(module (import "c" "f7" (func $d (param i32) (result i32))) (import "r" "dir" (func $r (param i32) (result i32)))
      (func (export "$entry") (param i32) (result i32) (i32.add (call $d (local.get 0)) (call $r (local.get 0)))))''',
    # 10: pure: runs on any thread
    '(module (func (export "$entry") (param i32) (result i32) (i32.mul (local.get 0) (i32.const 3))))',
    # 11: two parameters; integer divide by zero
    '(module (func (export "$entry") (param i32 i32) (result i32) (i32.div_s (local.get 0) (local.get 1))))',
    # 12: a second row
    '''(module (func (export "$entry") (param i32) (result i32) (local.get 0))
      (func (export "invoke.d0") (param i32) (result i32) (local.get 0)))''',
]

# a kernel record (THE KERNEL ROW, ABI §6 kload/kcall): one function at its own type; its global g.p/gg is the image's
# g:p/gg, its callee kernel.f7 the image's export of the field f7
KERNEL = '''(module (import "g" "p/gg" (global $g (mut i32))) (import "kernel" "f7" (func $d (param i32) (result i32)))
  (func (export "kd") (param i64 i32) (result i64)
    (i64.add (i64.add (i64.extend_i32_s (global.get $g)) (local.get 0)) (i64.extend_i32_s (call $d (local.get 1))))))'''

def req(op, rid, payload=''):
    b = payload.encode()
    return f'{op} {rid} {len(b)}\n'.encode() + b

STREAM = b''.join([
    req('ecall', 1, '1 5\n(defn a [x] x)'),          # m0, m1: row, fill, form runs; calls m0(5)
    req('ecall', 2, '2 1 0\n(defn b [x] x)'),        # m2…m12; calls the last two-parameter record, m11(1, 0)
    req('call', 3, '2 5'), req('call', 4, '3 9'), req('call', 5, '4 9'), req('call', 6, '5 1'),
    req('call', 7, '6 1'), req('call', 8, '8 3'), req('call', 9, '9 3'), req('call', 10, '10 4'),
    req('call', 11, '11 7 2'), req('call', 12, '12 41'),
    req('stat', 13),
    req('spawn', 14),
    req('xcall', 15, '1 10 4'), req('xcall', 16, '1 0 5'), req('xcall', 17, '1 5 0'), req('xcall', 18, '1 6 0'),
    req('call', 19, '10 6'),
    req('kload', 20, 'k900.wasm 900'), req('kcall', 21, '900 5 3'), req('kcall', 22, '900 -9 1'),
    req('kload', 23, 'k900.wasm 900'),                # a k already loaded is refused
    req('kecall', 24, 'k901.wasm 901 2 4 1\n(kernel-edit)'),   # eval, kload, kcall through its row: 7 + 4 + 2
    req('quit', 25),
])

def symtab(path, legs, fns):
    """an unsealed VSYM image: nrows @16, rows @20, pool @32; 24-byte rows (key off, key len, kind, n, fi)"""
    pool, rows = b'', b''
    for kind, key, fi in [(5, k, f) for k, f in legs] + [(3, k, f) for k, f in fns]:
        kb = key.encode()
        rows += struct.pack('<IHBBi', len(pool), len(kb), kind, 255, fi) + b'\0' * 12
        pool += kb
    nrows = len(rows) // 24
    hdr = bytearray(36)
    hdr[0:4] = b'VSYM'
    struct.pack_into('<I', hdr, 16, nrows)
    struct.pack_into('<I', hdr, 20, 36)
    struct.pack_into('<I', hdr, 32, 36 + len(rows))
    open(path, 'wb').write(bytes(hdr) + rows + pool)

def norm(line):
    """a row with its timing fields blanked: L compile/instantiate µs, R call ns, X call ns, D the µs columns"""
    f = line.split(' ')
    if not f or len(f[0]) != 1 or not f[0].isupper():
        return line
    t = f[0]
    if t == 'L' and len(f) > 5: f[4] = f[5] = '_'
    elif t == 'R' and len(f) > 5: f[5] = '_'
    elif t == 'X' and len(f) > 4: f[4] = '_'
    elif t == 'D' and len(f) > 7 and re.fullmatch(r'-?\d+', f[3] or ''):
        f[3:7] = ['_'] * 4
    return ' '.join(f)

def main():
    ap = argparse.ArgumentParser()
    for a in ('--wasm-tools', '--vs-embed', '--native', '--engine', '--work'):
        ap.add_argument(a, required=True)
    ap.add_argument('--cold', action='store_true', help='a fresh vs-engine cache under <work>: every record built')
    o = ap.parse_args()
    w = os.path.abspath(o.work)
    shutil.rmtree(w, ignore_errors=True)
    os.makedirs(w)
    if o.cold:
        os.environ['VS_ENGINE_CACHE'] = os.path.join(w, 'cache')
    img = os.path.join(w, 'image.wasm')
    subprocess.run([o.wasm_tools, 'parse', os.path.join(HERE, 'image.wat'), '-o', img], check=True)
    symtab(os.path.join(w, 'image.symtab'), [('r.inc', 2), ('r.boom', 3)], [('vr-row-alloc', 4), ('vr-row-record', 5)])
    for side in ('wasmtime', 'native'):
        d = os.path.join(w, side)
        os.makedirs(d)
        for k, src in enumerate(RECORDS):
            open(os.path.join(w, f'r{k}.wat'), 'w').write(src)
            subprocess.run([o.wasm_tools, 'parse', os.path.join(w, f'r{k}.wat'), '-o', os.path.join(d, f'm{k}.wasm')], check=True)
        open(os.path.join(w, 'k900.wat'), 'w').write(KERNEL)
        subprocess.run([o.wasm_tools, 'parse', os.path.join(w, 'k900.wat'), '-o', os.path.join(d, 'k900.wasm')], check=True)
        shutil.copy(os.path.join(d, 'k900.wasm'), os.path.join(d, 'k901.wasm'))
    so = subprocess.run([o.engine, 'build', img], check=True, capture_output=True, text=True).stdout.strip() + '/m.so'
    runs = {
        'wasmtime': [o.vs_embed, '--dir', os.path.join(w, 'wasmtime') + '::/', img, 'session'],
        'native': [o.native, '--so', so, '--engine', o.engine, '--dir', os.path.join(w, 'native') + '::/', img, 'session'],
    }
    # wasmtime 45.0.1 under vs-embed: an out-of-bounds trap in a call made from a host callback (the read point) ends
    # in the engine's own assertion `fault.is_none()` (trap::from_runtime_box; MEASURED here, request 7) unless traps
    # are explicit checks — vs-embed's VS_EMBED_NO_SIGNALS diagnostic, which this A/B therefore turns on
    envs = {'wasmtime': dict(os.environ, VS_EMBED_NO_SIGNALS='1'), 'native': dict(os.environ)}
    out = {}
    for side, cmd in runs.items():
        p = subprocess.run(cmd, input=STREAM, capture_output=True, timeout=120, env=envs[side])
        open(os.path.join(w, side + '.rows'), 'wb').write(p.stdout)
        open(os.path.join(w, side + '.err'), 'wb').write(p.stderr)
        out[side] = [norm(l) for l in p.stdout.decode(errors='replace').splitlines()]
        print(f'{side}: exit {p.returncode}, {len(out[side])} rows ({w}/{side}.rows)')
    a, b = out['wasmtime'], out['native']
    same = a == b
    for i in range(max(len(a), len(b))):
        x = a[i] if i < len(a) else '<none>'
        y = b[i] if i < len(b) else '<none>'
        print(('  = ' if x == y else '  ≠ ') + x + ('' if x == y else '\n      native: ' + y))
    print('ROWS MATCH' if same else 'ROWS DIFFER')
    return 0 if same else 1

if __name__ == '__main__':
    sys.exit(main())
