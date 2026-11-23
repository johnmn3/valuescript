#!/usr/bin/env python3
"""The builder's own session (src/vs/kernel/wasm/valuescript.wasm, `session session.vs`) through vs-embed (wasmtime
45.0.1) and vs-embed-native (its ABI-3 native .so), the same request stream — T-edit's edits as ecalls
(vs/term/hosts/c/t-edit), calls of the loaded records, a second thread — rows compared with timing blanked.

  builder-ab.py --side wasmtime|native|both --vs-embed <bin> --native <bin> --so <builder m.so> --image <builder.wasm>
                --work <dir> [--cwasm <builder.cwasm>] [--cpus <taskset list>] [--engine <vs-engine>]

Each side runs in its own preopen <work>/<side>; rows land in <work>/<side>.rows (stderr: .err). With --side both
the normalized rows are compared and the native side's per-record build lines are summarized. Exit 0 on a match.
"""
import argparse, os, re, shutil, subprocess, sys, time

def req(op, rid, payload=''):
    b = payload.encode()
    return f'{op} {rid} {len(b)}\n'.encode() + b

# T-edit's warm form and edits (vs/term/hosts/c/t-edit), then defs whose bodies call legs, a two-argument call,
# a record called again by k, a second thread, a call there
EDITS = [
    ('1 11', '(defn te [x] x)'),
    ('1 1002', '(defn te [x] (do x))'),
    ('1 1003', '(defn te [x] (let [y x] y))'),
    ('1 1004', '(defn te [y] y)'),
    ('1 1005', '(defn te [x] (let [a x b a] b))'),
    ('1 1006', '(defn te [x] x)'),
    ('1 1007', '(defn te [x] [x x])'),
    ('1 1008', '(defn te [x] [x [x 1]])'),
    ('1 41', '(defn h3 [x] (inc x))'),
    ('2 3 4', '(defn add2 [a b] (+ a b))'),
    ('1 5', '(defn cnt [x] (count [x x x]))'),
    ('0', '(def answer 42)'),
]

def stream():
    out, rid = [], 1
    for args, src in EDITS:
        out.append(req('ecall', rid, args + '\n' + src))
        rid += 1
    return out, rid

# --mode exec: THE SESSION under `session exec lazy print` answers each eval with a delta frame the embedder serves by
# the ABI (--exec-load abi: the request's records loaded by its stream, a def published by its form record)
EVALS = ['(defn te [x] x)', '(te 5)', '(def v (te [1 2 3]))', '(count v)', '(defn sq [x] (* x x))', '(sq 12)',
         '(map inc [1 2 3])', '(str "a" "b" "c" "d")', '(+ 1 2 3 4 5)', '(reduce + (range 10))']

def norm(line):
    f = line.split(' ')
    if not f or len(f[0]) != 1 or not f[0].isupper():
        return line
    t = f[0]
    if t == 'L' and len(f) > 5: f[4] = f[5] = '_'
    elif t == 'R' and len(f) > 5: f[5] = '_'
    elif t == 'X' and len(f) > 4: f[4] = '_'
    elif t == 'D' and len(f) > 7 and f[-1] in ('ecall', 'call', 'xcall', 'spawn', 'kcall', 'kload', 'kecall'):
        f[3:7] = ['_'] * 4
    # THE SESSION's own rows carry its own clocks (boot.vs ses_row): V's µs, T's three phases, D's µs
    elif t == 'V' and len(f) > 6: f[6] = '_'
    elif t == 'T' and len(f) > 5: f[3:6] = ['_'] * 3
    elif t == 'D' and len(f) > 7 and f[-1] == '-': f[5] = '_'
    elif t == 'Q' and len(f) > 3: f[3] = '_'                       # the delta's load µs
    return ' '.join(f)

def run_exec(side, o, w):
    """all evals in one stream, then quit; the rows read to the end"""
    d = os.path.join(w, side)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    data = b''.join(req('eval', i + 1, s) for i, s in enumerate(EVALS)) + req('quit', len(EVALS) + 1)
    args = ['--exec-load', 'abi', '--dir', d + '::/', o.image, 'session', 'exec', 'lazy', 'print', 'session.vs']
    if side == 'wasmtime':
        cmd = [o.vs_embed] + (['--cwasm', o.cwasm] if o.cwasm else []) + args
    else:
        cmd = [o.native, '--so', o.so] + (['--engine', o.engine] if o.engine else []) + args
    if o.cpus:
        cmd = ['taskset', '-c', o.cpus] + cmd
    t0 = time.time()
    p = subprocess.run(cmd, input=data, capture_output=True, timeout=600)
    open(os.path.join(w, side + '.rows'), 'wb').write(p.stdout)
    open(os.path.join(w, side + '.err'), 'wb').write(p.stderr)
    lines = p.stdout.decode(errors='replace').splitlines()
    for l in lines:
        if l.startswith(('Q ', 'R ', 'E ')) and not l.startswith('E 0 '):
            print(f'{side}: {l}', flush=True)
    print(f'{side}: exit {p.returncode}, {len(lines)} rows, {time.time() - t0:.1f} s wall', flush=True)
    return [norm(l) for l in lines]

def run_side(side, o, w):
    d = os.path.join(w, side)
    shutil.rmtree(d, ignore_errors=True)
    os.makedirs(d)
    reqs, rid = stream()
    if side == 'wasmtime':
        cmd = [o.vs_embed] + (['--cwasm', o.cwasm] if o.cwasm else []) + ['--dir', d + '::/', o.image, 'session', 'session.vs']
    else:
        cmd = [o.native, '--so', o.so] + (['--engine', o.engine] if o.engine else []) + ['--dir', d + '::/', o.image, 'session', 'session.vs']
    if o.cpus:
        cmd = ['taskset', '-c', o.cpus] + cmd
    rows_path, err_path = os.path.join(w, side + '.rows'), os.path.join(w, side + '.err')
    t0 = time.time()
    with open(rows_path, 'wb') as rf, open(err_path, 'wb') as ef:
        p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=ef)
        lines = []
        def wait_for(rid, suffix):
            while True:
                l = p.stdout.readline()
                if not l:
                    return None
                rf.write(l); rf.flush()
                s = l.decode(errors='replace').rstrip('\n')
                lines.append(s)
                if s.startswith(f'D {rid} ') and s.endswith(' ' + suffix):
                    return s
        last_k = None
        for i, r in enumerate(reqs):
            p.stdin.write(r); p.stdin.flush()
            got = wait_for(i + 1, 'ecall')
            if got is None:
                break
            print(f'{side}: {EDITS[i][1]:40s} {got}', flush=True)
        # the last fn record that answered an R row: call it again by k, then from a second thread
        for s in lines:
            m = re.match(r'R \d+ 0 (\d+) ', s)
            if m: last_k = int(m.group(1))
        tail = []
        if last_k is not None:
            tail = [('call', f'{last_k} 7'), ('spawn', ''), ('xcall', f'1 {last_k} 4242')]
        for op, pl in tail:
            p.stdin.write(req(op, rid, pl)); p.stdin.flush()
            got = wait_for(rid, op)
            print(f'{side}: {op} {pl:30s} {got}', flush=True)
            rid += 1
        p.stdin.write(req('quit', rid)); p.stdin.flush()
        p.stdin.close()
        for l in p.stdout:
            rf.write(l)
            lines.append(l.decode(errors='replace').rstrip('\n'))
        p.wait(timeout=60)
    print(f'{side}: exit {p.returncode}, {len(lines)} rows, {time.time() - t0:.1f} s wall', flush=True)
    return [norm(l) for l in lines]

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--side', default='both')
    ap.add_argument('--mode', default='ecall', choices=('ecall', 'exec'))
    for a in ('--vs-embed', '--native', '--so', '--cwasm', '--cpus', '--engine'):
        ap.add_argument(a)
    ap.add_argument('--image', required=True)
    ap.add_argument('--work', required=True)
    o = ap.parse_args()
    w = os.path.abspath(o.work)
    os.makedirs(w, exist_ok=True)
    sides = ['wasmtime', 'native'] if o.side == 'both' else [o.side]
    out = {s: (run_side if o.mode == 'ecall' else run_exec)(s, o, w) for s in sides}
    if len(sides) == 2:
        a, b = out['wasmtime'], out['native']
        for i in range(max(len(a), len(b))):
            x = a[i] if i < len(a) else '<none>'
            y = b[i] if i < len(b) else '<none>'
            print(('  = ' if x == y else '  ≠ ') + x + ('' if x == y else '\n      native: ' + y))
        print('ROWS MATCH' if a == b else 'ROWS DIFFER')
        return 0 if a == b else 1
    return 0

if __name__ == '__main__':
    sys.exit(main())
