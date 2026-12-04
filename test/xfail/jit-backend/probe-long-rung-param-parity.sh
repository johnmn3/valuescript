#!/usr/bin/env bash
# probe-long-rung-param-parity.sh <builder.wasm> [<vs-dir>] — the byte emitter == the DSL backend on the parameter edge's frames (L12 C4-1b).
#
# The UNI frame is framed by vs.wasm.backend (the DSL backend, the default) or by the byte emitter (vs.jit.runtime-abi/wuni-module-for-bytes,
# VS_UNI_FRAME=bytes); the guarded frame's entry (the Long-in-i32 test, the unbox into the i64 aliases, the two bodies over a remapped local
# range) is written by both, and they must write the same instructions. toolchain/dsl-backend-parity cannot run over a builder whose runtime
# lacks the binding-site hold legs (its driver binds host values), so this is the same comparison over the probe's driver: the SAME program
# (jit_long_rung_param_test.vs's shapes, the probe's driver) is compiled twice over the builder — the default frame, then VS_UNI_FRAME=bytes —
# and every defined function of the two modules is compared BY NAME, instruction by instruction (wasm-objdump -d; a call's target by its
# name, so a user callee's function index, which moves with the module's function order, is not a difference).
#   PARITY: <n> identical, <d> differ, <a> only-DSL, <b> only-bytes       exit 0 only when every function is identical
# Run it in the background (two compiles of the driver, minutes a builder): rule 5.
#   from vs/:  bash test/xfail/jit-backend/probe-long-rung-param-parity.sh <work>/link/all.wasm
set -uo pipefail
export PATH=/opt/node24/bin:$PATH
HERE="$(cd "$(dirname "$0")" && pwd)"
VSDIR="${2:-$(cd "$HERE/../../.." && pwd)}"
B="${1:?builder.wasm}"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
# the driver: the probe's, kept (PROBE_KEEP) — its compile and runs are not wanted here, so it is generated and stopped after the compile
PROBE_DRIVER_ONLY=1 PROBE_KEEP="$W/a" bash "$HERE/probe-long-rung-param.sh" "$B" "$VSDIR" > /dev/null 2>&1
[ -s "$W/a/drv.vs" ] || { echo "BAD  driver: not generated"; exit 1; }
mkdir -p "$W/b"; cp "$W/a/drv.vs" "$W/b/drv.vs"
( cd "$W/a" && VALUESCRIPT_PATH="$B" timeout 600 "$VSDIR/bin/vs" compile drv.vs -o drv.wasm > c.out 2>&1 ) || { echo "BAD  compile (DSL frame): $(tail -c 200 "$W/a/c.out")"; exit 1; }
( cd "$W/b" && VS_UNI_FRAME=bytes VALUESCRIPT_PATH="$B" timeout 600 "$VSDIR/bin/vs" compile drv.vs -o drv.wasm > c.out 2>&1 ) || { echo "BAD  compile (byte frame): $(tail -c 200 "$W/b/c.out")"; exit 1; }
python3 - "$W/a/drv.wasm" "$W/a/drv.names" "$W/b/drv.wasm" "$W/b/drv.names" <<'PY'
import re, subprocess, sys
def names(p):
    d = {}
    for l in open(p, errors='replace'):
        parts = l.rstrip('\n').split(None, 1)
        if len(parts) == 2 and parts[0].isdigit(): d[int(parts[0])] = parts[1]
    return d
def funcs(wasm, nm):
    out = subprocess.run(['wasm-objdump', '-d', wasm], capture_output=True, text=True).stdout
    res = {}; cur = None
    for line in out.split('\n'):
        m = re.match(r'^[0-9a-f]+ func\[(\d+)\]', line)
        if m:
            idx = int(m.group(1)); cur = nm.get(idx, 'func%d' % idx)
            if cur in res: cur = cur + '#%d' % idx
            res[cur] = []; continue
        if cur is None: continue
        m = re.match(r'^\s+[0-9a-f]+: (?:[0-9a-f]{2} )+\s*\| (.*)$', line)
        if not m: continue
        ins = m.group(1).strip()
        mc = re.match(r'^(return_call|call) (\d+)', ins)
        if mc: ins = '%s <%s>' % (mc.group(1), nm.get(int(mc.group(2)), mc.group(2)))
        res[cur].append(ins)
    return res
a = funcs(sys.argv[1], names(sys.argv[2])); b = funcs(sys.argv[3], names(sys.argv[4]))
same = 0; diffs = []; only_a = [k for k in a if k not in b]; only_b = [k for k in b if k not in a]
for k in sorted(set(a) & set(b)):
    if a[k] == b[k]: same += 1
    else:
        i = next((i for i, (x, y) in enumerate(zip(a[k], b[k])) if x != y), min(len(a[k]), len(b[k])))
        diffs.append((k, i, a[k][i] if i < len(a[k]) else '-', b[k][i] if i < len(b[k]) else '-'))
g = sorted(k for k, v in a.items() if 'i32.const -791621423' in v and 'i64.extend_i32_u' in v)   # a guarded frame: the INT32 type-key test and the alias unbox
print('GUARDED frames (the Long-in-i32 test and the unbox of an alias): %d: %s' % (len(g), ' '.join(g)))
print('PARITY: %d identical, %d differ, %d only-DSL, %d only-bytes' % (same, len(diffs), len(only_a), len(only_b)))
for d in diffs[:10]: print('DIFF', d)
sys.exit(0 if not diffs and not only_a and not only_b else 1)
PY
