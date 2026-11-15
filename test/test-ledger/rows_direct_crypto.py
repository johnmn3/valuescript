#!/usr/bin/env python3
"""L16 C6/C7 ROWS-DIRECT known-answer tests (tooling, not product code): the four `vs.crypto` rows of program_runtime.vs
(`prog:vs.core/rt-crypto-sha256`, `-aes-ctr`, `-aead-seal`, `-aead-open`) EXECUTED — no builder carries them yet, so this links
the pieces a builder would: kernel.wasm + runtime.wasm + the program-runtime module assembled from program-runtime.wat (the DSL
mirror dsl-port-gate checks IDENTICAL) on one shared memory (the link shape of vs/test-xf*/persistence-tiers/port_direct_pin.py);
every import nothing here serves is a stub that raises. Strings are built by the kernel's own `string_create` and read back by
`string_length` / `string_byte_at`, so what crosses is what a compiled program's `vs.core/rt-crypto-*` call would pass.

  sha256      the row over FIPS 180-4 "abc", "", the 448-bit and 896-bit messages, 10^6 x "a", and 100 random messages (0..20000 B)
              against hashlib. Both arms of the row run: a STRING_LEAF (string_create, up to 10,000 B here) is hashed IN PLACE; a longer
              message is a kernel string_concat ROPE (a binary node over leaves), staged through put_str; and a LARGE leaf — the 100,000-byte
              answer of the aes-ctr row (a program's own large string is a leaf) — is hashed in place and checked against hashlib over the
              bytes read back
  aes-ctr     NIST SP 800-38A F.5.5 encrypt and decrypt (4 blocks) and a 37-byte prefix, through the row
  aead        NIST GCM cases 13-16 (test/aegis/fixtures/vectors/gcm_13_16.json): seal = C || T, open = P; a flipped tag byte / last
              tag byte / ciphertext byte / AAD byte answers the 0 sentinel; a sealed input shorter than a tag answers 0
  shapes      a key / iv / sealed argument of a size the row cannot take TRAPS (unreachable) — vs.crypto checks and refuses by name
              before it reaches a row, this is the row's own backstop: it never reads past its staging block

RETIREMENT CONDITION: this file and its caller (tl-03g) are deleted in the commit that shows crypto_kat_test.vs,
crypto_kat_million_a_test.vs and crypto_aead_kat_test.vs green on a landed builder (master plan §2 rule 1).
usage: rows_direct_crypto.py <kernel.wasm> <runtime.wasm> <program-runtime.wasm>      exit 0 only when every check PASSes"""
import ctypes, hashlib, json, os, random, sys
import wasmtime as w
from wasmtime import _ffi as _ffi

def _as_extern(self):
    u = _ffi.wasmtime_extern_union(sharedmemory=self.ptr())
    return _ffi.wasmtime_extern_t(_ffi.WASMTIME_EXTERN_SHAREDMEMORY, u)
w.SharedMemory._as_extern = _as_extern

FAILS = 0
def check(name, cond, detail=""):
    global FAILS
    print(("PASS " if cond else "FAIL ") + name + ((" [" + str(detail) + "]") if detail != "" else ""), flush=True)
    if not cond: FAILS += 1

kpath, rpath, ppath = sys.argv[1:4]
c = w.Config(); c.signals_based_traps = False; c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
eng = w.Engine(c); store = w.Store(eng)
mem = w.SharedMemory(eng, w.MemoryType(w.Limits(4096, 32768), shared=True))
def base(): return ctypes.cast(mem.data_ptr(), ctypes.c_void_p).value
def put(o, b): ctypes.memmove(base() + o, b, len(b))

def inst(path, provided):
    m = w.Module.from_file(eng, path)
    args = []
    for im in m.imports:
        if im.module == "env" and im.name == "memory": args.append(mem); continue
        if im.name in provided: args.append(provided[im.name]); continue
        def mk(name):
            def f(*a): raise RuntimeError("stub reached: %s.%s" % name)
            return f
        args.append(w.Func(store, im.type, mk((im.module, im.name))))
    i = w.Instance(store, m, args)
    return {e.name: i.exports(store)[e.name] for e in m.exports}

K = inst(kpath, {})
for i in range(32): ctypes.cast(base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]   # the page-CID salt
# no alloc_set_current_thread_id: a main-thread program has allocator id 0 (alloc_sized above 10,240 B takes the shared class-15 protocol)
R = inst(rpath, K)
prov = dict(K); prov.update(R)
P = inst(ppath, prov)
ROWS = {n: P["prog:vs.core/rt-crypto-" + n] for n in ("sha256", "aes-ctr", "aead-seal", "aead-open")}

STAGE = K["claim_region"](store)              # one 1 MiB region of the kernel's own: the bytes a string is created from
def mkstr(b):
    """the string of bytes b: string_create's own blocks are bitmap-class (at most 10,240 B with the header), so a longer string is
    a pairwise kernel string_concat of 10,000-byte pieces — a ROPE (kernel/wasm/string.vs STRING_ROPE), the shape a concatenated string has"""
    if len(b) > 10000:
        pieces = [mkstr(b[i:i + 10000]) for i in range(0, len(b), 10000)]
        while len(pieces) > 1:
            pieces = [K["string_concat"](store, pieces[i], pieces[i + 1]) if i + 1 < len(pieces) else pieces[i] for i in range(0, len(pieces), 2)]
            assert all(p > 0 for p in pieces), pieces
        return pieces[0]
    put(STAGE, b if b else b"\0")
    r = K["string_create"](store, STAGE, len(b)); assert r > 0, r
    return r
def rd(s):
    n = K["string_length"](store, s)
    return bytes(K["string_byte_at"](store, s, i) & 255 for i in range(n))
def row(name, *args):
    return ROWS[name](store, *args)

def traps(fn):
    try: fn(); return False
    except Exception: return True

# ---- sha256
fips = [("abc", b"abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        ("empty", b"", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
        ("448-bit", b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
        ("896-bit", b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
         "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"),
        ("10^6 x a", b"a" * 1000000, "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")]
for name, msg, want in fips:
    got = rd(row("sha256", mkstr(msg))).hex()
    check("row rt-crypto-sha256 FIPS 180-4 " + name, got == want, "" if got == want else got)
rnd = random.Random(2026); bad = 0
for i in range(100):
    m = bytes(rnd.getrandbits(8) for _ in range(rnd.randint(0, 20000)))
    if rd(row("sha256", mkstr(m))) != hashlib.sha256(m).digest(): bad += 1
check("row rt-crypto-sha256 agrees with hashlib on 100 random messages (0..20000 B)", bad == 0, f"{bad} differ")
check("row rt-crypto-sha256 of a non-string argument traps (unreachable)", traps(lambda: row("sha256", 0)))
# a LARGE LEAF: the aes-ctr row answers leaf_of_buf (a leaf of any size) — the keystream is the answer for an all-zero message
_zk, _zi = mkstr(bytes(range(32))), mkstr(bytes(range(16)))
_big = row("aes-ctr", _zk, _zi, mkstr(bytes(100000)))
_isleaf = ctypes.c_int64.from_address(base() + _big).value == -7523094288207667918          # STRING_LEAF_CID_LO: in place, not a rope
_bytes = rd(_big)
check("row rt-crypto-sha256 of a 100,000-byte LEAF (hashed in place) agrees with hashlib over the bytes read back",
      _isleaf and len(_bytes) == 100000 and rd(row("sha256", _big)) == hashlib.sha256(_bytes).digest(), "leaf" if _isleaf else "NOT a leaf")

# ---- aes-ctr (SP 800-38A F.5.5)
key = bytes.fromhex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
ctr = bytes.fromhex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
pt = bytes.fromhex("6bc1bee22e409f96e93d7e117393172a" "ae2d8a571e03ac9c9eb76fac45af8e51" "30c81c46a35ce411e5fbc1191a0a52ef" "f69f2445df4f9b17ad2b417be66c3710")
ct = bytes.fromhex("601ec313775789a5b7a7f504bbf3d228" "f443e3ca4d62b59aca84e990cacaf5c5" "2b0930daa23de94ce87017ba2d84988d" "dfc9c58db67aada613c2dd08457941a6")
k_s, iv_s = mkstr(key), mkstr(ctr)
check("row rt-crypto-aes-ctr SP 800-38A F.5.5 encrypt (4 blocks)", rd(row("aes-ctr", k_s, iv_s, mkstr(pt))) == ct)
check("row rt-crypto-aes-ctr SP 800-38A F.5.5 decrypt (4 blocks)", rd(row("aes-ctr", k_s, iv_s, mkstr(ct))) == pt)
check("row rt-crypto-aes-ctr a 37-byte prefix", rd(row("aes-ctr", k_s, iv_s, mkstr(pt[:37]))) == ct[:37])
check("row rt-crypto-aes-ctr the empty message answers the empty string", rd(row("aes-ctr", k_s, iv_s, mkstr(b""))) == b"")
check("row rt-crypto-aes-ctr leaves its arguments alone (the key, iv and message strings are immutable)",
      rd(k_s) == key and rd(iv_s) == ctr)
check("row rt-crypto-aes-ctr a 31-byte key traps (unreachable)", traps(lambda: row("aes-ctr", mkstr(key[:31]), iv_s, mkstr(pt))))
check("row rt-crypto-aes-ctr a 15-byte iv traps (unreachable)", traps(lambda: row("aes-ctr", k_s, mkstr(ctr[:15]), mkstr(pt))))

# ---- aead (GCM cases 13-16)
vecs = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "test", "aegis", "fixtures", "vectors", "gcm_13_16.json")))["vectors"]
for v in vecs:
    Kb, Pb, Ab, IVb, Cb, Tb = (bytes.fromhex(v[x]) for x in ("K", "P", "A", "IV", "C", "T"))
    ks, ivs, aads = mkstr(Kb), mkstr(IVb), mkstr(Ab)
    sealed = rd(row("aead-seal", ks, ivs, aads, mkstr(Pb)))
    check(f"row rt-crypto-aead-seal NIST test case {v['case']}: C || T", sealed == Cb + Tb, "" if sealed == Cb + Tb else sealed.hex())
    opened = row("aead-open", ks, ivs, aads, mkstr(Cb + Tb))
    check(f"row rt-crypto-aead-open NIST test case {v['case']}: P", opened != 0 and rd(opened) == Pb)
v = vecs[-1]
Kb, Pb, Ab, IVb, Cb, Tb = (bytes.fromhex(v[x]) for x in ("K", "P", "A", "IV", "C", "T"))
flip = lambda b, i: b[:i] + bytes([b[i] ^ 1]) + b[i + 1:]
ks, ivs = mkstr(Kb), mkstr(IVb)
sealed = Cb + Tb
check("row rt-crypto-aead-open tamper: a flipped first tag byte answers 0 (nil), no plaintext", row("aead-open", ks, ivs, mkstr(Ab), mkstr(Cb + flip(Tb, 0))) == 0)
check("row rt-crypto-aead-open tamper: a flipped last tag byte answers 0", row("aead-open", ks, ivs, mkstr(Ab), mkstr(Cb + flip(Tb, 15))) == 0)
check("row rt-crypto-aead-open tamper: a flipped ciphertext byte answers 0", row("aead-open", ks, ivs, mkstr(Ab), mkstr(flip(Cb, 3) + Tb)) == 0)
check("row rt-crypto-aead-open tamper: a flipped AAD byte answers 0", row("aead-open", ks, ivs, mkstr(flip(Ab, 2)), mkstr(sealed)) == 0)
check("row rt-crypto-aead-open tamper: a flipped iv byte answers 0", row("aead-open", ks, mkstr(flip(IVb, 0)), mkstr(Ab), mkstr(sealed)) == 0)
check("row rt-crypto-aead-open a sealed input shorter than a tag (15 B) answers 0", row("aead-open", ks, ivs, mkstr(Ab), mkstr(sealed[:15])) == 0)
o = row("aead-open", ks, ivs, mkstr(Ab), mkstr(sealed))
check("row rt-crypto-aead-open control: the untampered case 16 still opens", o != 0 and rd(o) == Pb)
check("row rt-crypto-aead-seal a 16-byte iv traps (unreachable)", traps(lambda: row("aead-seal", ks, mkstr(IVb + b"\0\0\0\0"), mkstr(Ab), mkstr(Pb))))
check("row rt-crypto-aead-seal a 31-byte key traps (unreachable)", traps(lambda: row("aead-seal", mkstr(Kb[:31]), ivs, mkstr(Ab), mkstr(Pb))))
print("ROWS-DIRECT-CRYPTO:", "FAIL (%d)" % FAILS if FAILS else "OK")
sys.exit(1 if FAILS else 0)
