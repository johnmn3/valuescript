#!/usr/bin/env python3
"""fuelprof.py <module.wasm> <samples> [lo_frac hi_frac] — an instruction-count sampling profile of a module's run.

wasmtime's fuel counts wasm instructions; a run given F units traps when they are spent, and the trap's backtrace
names the functions on the stack (the module carries a name section: `vs compile --debug`). This script finds the
run's total fuel T by doubling and bisection, then runs the module at `samples` fuel values spread evenly over
[lo_frac*T, hi_frac*T] and tallies, per function, how many samples had it as the innermost frame (self) and how many
had it anywhere on the stack (inclusive). It is an attribution by executed wasm instructions, not by nanoseconds:
it is a measurement instrument, and it says nothing about cache misses or atomics' cost.
"""
import subprocess, sys, re, collections, os
wasm = sys.argv[1]; samples = int(sys.argv[2])
lo_f = float(sys.argv[3]) if len(sys.argv) > 3 else 0.15
hi_f = float(sys.argv[4]) if len(sys.argv) > 4 else 0.95
W = ['wasmtime', 'run', '-W', 'threads=y', '-W', 'shared-memory=y', '-W', 'exceptions=y', '-W', 'max-wasm-stack=67108864']
env = dict(os.environ, WASMTIME_BACKTRACE_DETAILS='0')
# one precompile with fuel accounting on (the same -W words), so each sample pays the run and not Cranelift
cw = wasm[:-5] + '.fuel.cwasm'
c = subprocess.run(['wasmtime', 'compile', '-W', 'threads=y', '-W', 'shared-memory=y', '-W', 'exceptions=y', '-W', 'fuel=1', wasm, '-o', cw],
                   capture_output=True, text=True)
if c.returncode != 0: sys.exit('fuelprof: precompile failed: ' + c.stderr[-300:])
def run(fuel):
    p = subprocess.run(W + ['--allow-precompiled', '-W', 'fuel=%d' % fuel, '--dir', '.::/', cw], capture_output=True, text=True, env=env)
    return p.returncode, p.stdout, p.stderr
def frames(err):
    out = []
    for line in err.splitlines():
        m = re.match(r'\s*\d+:\s+0x[0-9a-f]+ - (?:<unknown>!)?(.*)$', line)
        if m: out.append(m.group(1).strip())
    return out
# total fuel: double until the run completes, then bisect to 2%
f = 50_000_000
while True:
    rc, so, se = run(f)
    if rc == 0 and 'all fuel consumed' not in se: break
    f *= 2
    if f > 1 << 44: sys.exit('fuelprof: the run never completes')
lo, hi = f // 2, f
while hi - lo > hi // 50:
    mid = (lo + hi) // 2
    rc, so, se = run(mid)
    if rc == 0 and 'all fuel consumed' not in se: hi = mid
    else: lo = mid
T = hi
print('FUEL total ~%d units for the whole run (boot, setup, the loop)' % T)
self_c = collections.Counter(); incl_c = collections.Counter(); stacks = collections.Counter(); got = 0
for k in range(samples):
    fuel = int(T * (lo_f + (hi_f - lo_f) * (k + 0.5) / samples))
    rc, so, se = run(fuel)
    fr = frames(se)
    if not fr: continue
    got += 1
    self_c[fr[0]] += 1
    for name in set(fr): incl_c[name] += 1
    stacks[' < '.join(fr[:6])] += 1
print('SAMPLES %d of %d trapped with a backtrace' % (got, samples))
print('-- self (innermost frame)')
for n, c in self_c.most_common(25): print('%5.1f%%  %3d  %s' % (100.0 * c / got, c, n))
print('-- inclusive (anywhere on the stack)')
for n, c in incl_c.most_common(40): print('%5.1f%%  %3d  %s' % (100.0 * c / got, c, n))
print('-- stacks (innermost first, 6 frames)')
for n, c in stacks.most_common(30): print('%3d  %s' % (c, n))
