#!/usr/bin/env python3
"""ks_runtime_direct.py <kernel.wasm> <runtime.wasm> — runtime.wasm's ops across ks_enable / ks_disable, kernel-direct
(Act 5 U5.1 flip-trap lane, 2026-10-30).

runtime.wasm is a committed input of every cut (bake.vs `load-inputs`): its bodies run in the shipped pair beside the
kernel's. Before its K1 leg (scripts/kernel-module-build, KERNEL_KEYSTREAM=1) it was the plaintext build: every load and
store it makes ran raw while the keystream was ON. `runtime_box_i32` writes a new box's payload at +16 with a raw
store, so a box minted after the enable held plaintext inside a class-(d) block and every keyed reader (ks_load32, the
port modules, the hoisted twins) decrypted value XOR keystream — ks_enable_flip_test's run trap (an rt-ssub length
read as garbage) and its corrupted pass counter (`-1504519259 passed`: the disable's XOR scrambled the plaintext
payload). This harness drives runtime.wasm exactly as the cut binds it — instantiated over the kernel's shared memory,
each import resolved to the kernel export of the same name (bake.vs `kn-export`) — and checks that the runtime's
writes and reads agree with the kernel's keyed readers in both postures. Tooling (the python `wasmtime` package,
ks_flip_direct.py's harness), not product code.

Deterministic: the keystream is random per run (the page CIDs come from the boot salt), but a plaintext payload read
through it differs from the value unless the keystream word is 0 (2^-32 per check). On the plaintext runtime.wasm the
checks marked [K0 FAILS] fail on every run; on the K1 build every check passes.

Prints one PASS / FAIL line per check, then `KS-RUNTIME-DIRECT: <p> passed, <f> failed (<runtime.wasm>)`; exit 0 only
when nothing failed."""
import ctypes, os, sys, importlib.util
import wasmtime as w

HERE = os.path.dirname(os.path.abspath(__file__))
VS = os.path.abspath(os.path.join(HERE, "..", ".."))
_spec = importlib.util.spec_from_file_location("kd", os.path.join(VS, "test", "xfail", "retirement-epochs", "kernel_direct.py"))
kd = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(kd)

if len(sys.argv) < 3:
    print("usage: ks_runtime_direct.py <kernel.wasm> <runtime.wasm>", file=sys.stderr)
    sys.exit(2)
K, R = sys.argv[1], sys.argv[2]
k = kd.fresh(K)
k.f("alloc_set_current_thread_id", 1)

# runtime.wasm over the kernel's memory, in the kernel's store: env.memory the shared memory, every function import the
# kernel export of its name (the bake's binding rule) — so the runtime's lowered ks_* calls reach the same KS_ON_G the
# kernel's ks_enable sets
rmod = w.Module.from_file(k.engine, R)
lk = w.Linker(k.engine)
missing = []
for imp in rmod.imports:
    if imp.module == "env" and imp.name == "memory":
        lk.define(k.store, "env", "memory", k.mem)
    elif imp.name in k.ex:
        lk.define(k.store, imp.module, imp.name, k.ex[imp.name])
    elif imp.module == "host":
        # the cut bakes host.* to trap stubs (bake-cut --host-trap-stubs); no op this harness calls reaches one
        def stub(*_a, _n=imp.name): raise w.WasmtimeError("host." + _n + " reached (a trap stub, as in the cut)")
        lk.define(k.store, "host", imp.name, w.Func(k.store, imp.type, stub))
    else:
        missing.append(imp.module + "." + imp.name)
if missing:
    print("FAIL runtime.wasm imports a name the kernel does not export  [" + " ".join(missing) + "]", flush=True)
    print(f"KS-RUNTIME-DIRECT: 0 passed, 1 failed ({os.path.basename(R)})", flush=True)
    sys.exit(1)
rinst = lk.instantiate(k.store, rmod)
rx = rinst.exports(k.store)
def rf(n, *a):
    # a trap is an answer here, not a crash: a plaintext runtime reading ciphertext can die on what it read
    try: return rx[n](k.store, *a)
    except (w.Trap, w.WasmtimeError) as e: return "trap: " + str(e).splitlines()[0][:80]

npass = nfail = 0
def check(name, cond, detail=""):
    global npass, nfail
    if cond: npass += 1
    else: nfail += 1
    print(("PASS " if cond else "FAIL ") + name + (("  [" + str(detail) + "]") if detail != "" else ""), flush=True)
def raw32(off): return k.ld(off)
def keyed32(off): return k.f("ks_load32", off)

k1 = "ks_lowered" in rx
check("C0 runtime.wasm is the K1 build (exports ks_lowered) [K0 FAILS]", k1, "K1" if k1 else "plaintext")

# ── before the flip: the runtime's own boxes, plaintext at rest ──
A, B, C = 4321, 777777, 1234567
a = rf("runtime_box_i32", A)
check("P1 runtime_box_i32 boxes, runtime_unbox_i32 reads it back (keystream off)", rf("runtime_unbox_i32", a) == A, rf("runtime_unbox_i32", a))
check("P2 the payload is plaintext in memory", raw32(a + 16) == A, raw32(a + 16))

# ── the flip ──
gak = k.f("alloc_block", 3); assert gak > 0, gak
for i, c in enumerate(b"0123456789abcdef0123456789abcdef"): k.f("ks_store8", gak + i, c)
rc = k.f("ks_enable", gak); k.f("ks_sync")
check("ks_enable over the live slab answers 1, the flag on", rc == 1 and k.f("ks_enabled") == 1, rc)
check("E1 the pre-flip box's payload is ciphertext in memory (the migration ran over it)", raw32(a + 16) != A, hex(raw32(a + 16) & 0xffffffff))

# ── under the keystream ──
check("E2 runtime_unbox_i32 reads the migrated pre-flip box through the keystream [K0 FAILS]",
      rf("runtime_unbox_i32", a) == A, rf("runtime_unbox_i32", a))
b = rf("runtime_box_i32", B)
check("E3 a box runtime_box_i32 mints under the keystream reads back through ks_load32 — the payload is keyed at rest "
      "(the flip test's trap: a fresh box read by the port modules) [K0 FAILS]", keyed32(b + 16) == B, keyed32(b + 16))
check("E4 ...and is not plaintext in memory [K0 FAILS]", raw32(b + 16) != B, hex(raw32(b + 16) & 0xffffffff))
s = rf("runtime_add", a, a)
check("E5 runtime_add over the migrated box answers 2A, read by the kernel's keyed reader [K0 FAILS]",
      keyed32(s + 16) == 2 * A, keyed32(s + 16))
kb = k.f("alloc_block", 3); assert kb > 0, kb
k.f("eve_int32_cid", kb); k.f("ks_store32", kb + 16, C)
check("E6 runtime_unbox_i32 reads a box the kernel wrote under the keystream [K0 FAILS]", rf("runtime_unbox_i32", kb) == C, rf("runtime_unbox_i32", kb))
i1 = rf("runtime_inc", kb)
check("E7 runtime_inc over it answers C+1, keyed at rest [K0 FAILS]", keyed32(i1 + 16) == C + 1, keyed32(i1 + 16))

# ── back off ──
rc = k.f("ks_disable"); k.f("ks_sync")
check("ks_disable answers 1, the flag off", rc == 1 and k.f("ks_enabled") == 0, rc)
check("D1 the box minted under the keystream is plaintext in memory after the disable — the flip test's corrupted pass "
      "counter was this payload, scrambled by the disable's XOR [K0 FAILS]", raw32(b + 16) == B, raw32(b + 16))
check("D2 runtime_unbox_i32 reads it [K0 FAILS]", rf("runtime_unbox_i32", b) == B, rf("runtime_unbox_i32", b))
check("D3 runtime_add's result reads 2A [K0 FAILS]", rf("runtime_unbox_i32", s) == 2 * A, rf("runtime_unbox_i32", s))
check("D4 the pre-flip box reads A", rf("runtime_unbox_i32", a) == A and raw32(a + 16) == A, raw32(a + 16))
check("D5 runtime_inc's result reads C+1 [K0 FAILS]", raw32(i1 + 16) == C + 1, raw32(i1 + 16))

print(f"KS-RUNTIME-DIRECT: {npass} passed, {nfail} failed ({os.path.basename(R)})", flush=True)
sys.exit(0 if nfail == 0 else 1)
