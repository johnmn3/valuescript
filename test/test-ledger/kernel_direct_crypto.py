#!/usr/bin/env python3
"""L16 C6/C7 kernel-direct known-answer tests (tooling, not product code): python `wasmtime` over kernel.wasm alone, one
shared memory (the harness shape of vs/test-xf*/retirement-epochs/kernel_direct.py), calling the kernel's own crypto
exports with published vectors. This is the verification leg for the kernel half of TL-03 until a builder that carries the
`vs.crypto` rows exists (crypto_kat_test.vs runs on it). RETIREMENT CONDITION: this file and tl-03f are deleted in the commit
that shows crypto_kat_test.vs, crypto_kat_million_a_test.vs and crypto_aead_kat_test.vs green on a landed builder (master plan §2 rule 1).
It reads test/aegis/fixtures/vectors/gcm_13_16.json from the repo root: a full checkout only.

  sha256      FIPS 180-4 examples: "abc", "", the 448-bit and 896-bit messages, 10^6 x "a"; and 100 random messages of
              random length against hashlib (the one-shot over the streaming hasher, any length: the 10^6 message is
              one call)
  aes-block   FIPS 197 C.3 (AES-256): key 000102..1f, plaintext 00112233..ff -> 8ea2b7ca516745bfeafc49904b496089
  aes-ctr     NIST SP 800-38A F.5.5 (CTR-AES256) encrypt and decrypt, four blocks; and a 37-byte prefix (the keystream's
              truncation: a length that is not a multiple of 16)
  gcm         NIST GCM test cases 13-16 (test/aegis/fixtures/vectors/gcm_13_16.json): seal reproduces C and T, open
              returns P, a flipped tag byte / ciphertext byte / AAD byte fails open with the buffer untouched — on the
              kernel's own aes_gcm_* exports when it has them (gcm.vs is spliced into kernel.vs by L16 C7), and, with
              --aead <aead.wasm> (built by `vs/scripts/kernel-module-build --out <dir> aead`), on the standalone module

  ctr-iv      the contract tl-03c/tl-03d bind to, executed: encrypt-then-decrypt with the same (key, iv) is the identity at every
              length 0..100 that straddles a block edge; the same (key, iv) gives the same ciphertext; a different iv (one bit,
              any of the 16 bytes) gives a different ciphertext; a different key gives a different ciphertext; the keystream
              of a 37-byte message is the prefix of the keystream of a 100-byte one

usage: kernel_direct_crypto.py <kernel.wasm> [--aead <aead.wasm>] [--only <group>[,<group>...]]
       groups: sha, aes (block + SP 800-38A CTR vectors), ctr-iv, gcm (needs the kernel's aes_gcm_* exports: a kernel without
       them FAILS this group, it is not skipped). No --only runs sha, aes, ctr-iv and, when the exports exist, gcm.
       exit 0 only when every check PASSes (and, with --only, at least one check ran per named group)"""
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
    print(("PASS " if cond else "FAIL ") + name + ((" [" + detail + "]") if detail else ""), flush=True)
    if not cond: FAILS += 1

class Kern:
    def __init__(self, path):
        c = w.Config(); c.wasm_threads = True; c.shared_memory = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
        self.engine = w.Engine(c)
        self.module = w.Module.from_file(self.engine, path)
        self.mem = w.SharedMemory(self.engine, w.MemoryType(w.Limits(2048, 32768), shared=True))
        self.store = w.Store(self.engine)
        linker = w.Linker(self.engine); linker.define(self.store, "env", "memory", self.mem)
        self.ex = linker.instantiate(self.store, self.module).exports(self.store)
        for i in range(32): ctypes.cast(self.base() + 592 + i, ctypes.POINTER(ctypes.c_uint8))[0] = os.urandom(1)[0]   # the page-CID salt
    def f(self, n, *a): return self.ex[n](self.store, *a)
    def base(self): return ctypes.cast(self.mem.data_ptr(), ctypes.c_void_p).value
    def put(self, off, data): ctypes.memmove(self.base() + off, data, len(data))
    def get(self, off, n): return ctypes.string_at(self.base() + off, n)

def sha256_checks(k):
    region = k.f("claim_region"); assert region > 0, region          # a 1 MiB region of the kernel's own: message then digest
    def digest(msg):
        k.put(region, msg); out = region + len(msg)
        k.f("sha256", region, len(msg), out); return k.get(out, 32).hex()
    fips = [("abc", b"abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            ("empty", b"", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("448-bit", b"abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
             "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"),
            ("896-bit", b"abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu",
             "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1"),
            ("10^6 x a", b"a" * 1000000, "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")]
    for name, msg, want in fips:
        got = digest(msg)
        check("sha256 FIPS 180-4 " + name, got == want, "" if got == want else got)
    rnd = random.Random(2026)
    bad = 0
    for i in range(100):
        m = bytes(rnd.getrandbits(8) for _ in range(rnd.randint(0, 20000)))
        if digest(m) != hashlib.sha256(m).hexdigest(): bad += 1
    check("sha256 agrees with hashlib on 100 random messages (0..20000 B, past the 9216-B padding bound)", bad == 0, f"{bad} differ")

def aes_checks(k):
    base = k.f("claim_region"); assert base > 0
    key, rk, buf, iv, scr, tmp = base, base + 64, base + 512, base + 4096, base + 4160, base + 4224
    key_a = bytes(range(32))
    k.put(key, key_a); r = k.f("aes_expand_key", key, rk); check("aes_expand_key answers 1", r == 1, str(r))
    k.put(buf, bytes.fromhex("00112233445566778899aabbccddeeff"))
    k.f("aes_encrypt_block", rk, buf, buf + 16, tmp)
    got = k.get(buf + 16, 16).hex()
    check("aes-256 block, FIPS 197 C.3", got == "8ea2b7ca516745bfeafc49904b496089", got)
    # SP 800-38A F.5.5 CTR-AES256
    key = bytes.fromhex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4")
    ctr = bytes.fromhex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff")
    pt = bytes.fromhex("6bc1bee22e409f96e93d7e117393172a" "ae2d8a571e03ac9c9eb76fac45af8e51"
                       "30c81c46a35ce411e5fbc1191a0a52ef" "f69f2445df4f9b17ad2b417be66c3710")
    ct = bytes.fromhex("601ec313775789a5b7a7f504bbf3d228" "f443e3ca4d62b59aca84e990cacaf5c5"
                       "2b0930daa23de94ce87017ba2d84988d" "dfc9c58db67aada613c2dd08457941a6")
    k.put(base, key); k.f("aes_expand_key", base, rk)
    def ctr_xor(data, n=None):
        n = len(data) if n is None else n
        k.put(buf, data); k.put(iv, ctr)
        r = k.f("aes_ctr_xor_iv", rk, iv, buf, n, scr)
        return r, k.get(buf, n)
    r, enc = ctr_xor(pt); check("aes-256-ctr SP 800-38A F.5.5 encrypt (4 blocks)", r == 1 and enc == ct, enc.hex())
    r, dec = ctr_xor(ct); check("aes-256-ctr SP 800-38A F.5.5 decrypt (4 blocks)", r == 1 and dec == pt, dec.hex())
    r, part = ctr_xor(pt[:37]); check("aes-256-ctr a 37-byte prefix is the ciphertext's 37-byte prefix", r == 1 and part == ct[:37], part.hex())
    check("aes_ctr_xor_iv leaves the iv alone (a pure counter read)", k.get(iv, 16) == ctr)

def ctr_iv_checks(k):
    base = k.f("claim_region"); assert base > 0
    key, rk, buf, iv, scr = base, base + 64, base + 512, base + 4096, base + 4160
    def encrypt(keyb, ivb, data):
        k.put(key, keyb); assert k.f("aes_expand_key", key, rk) == 1
        k.put(buf, data if data else b"\0"); k.put(iv, ivb)
        r = k.f("aes_ctr_xor_iv", rk, iv, buf, len(data), scr)
        return r, k.get(buf, len(data))
    K = bytes(range(32)); IV = bytes(range(100, 116)); msg = bytes((i * 7 + 3) & 255 for i in range(100))
    ok_rt = True; lens = (0, 1, 15, 16, 17, 31, 32, 33, 47, 48, 49, 100)
    for n in lens:
        r1, c = encrypt(K, IV, msg[:n]); r2, p = encrypt(K, IV, c)
        if not (r1 == 1 and r2 == 1 and p == msg[:n] and (n == 0 or c != msg[:n])): ok_rt = False
    check("aes-256-ctr round trip (same key and iv) is the identity at lengths %s, the ciphertext differs from the plaintext" % (lens,), ok_rt)
    _, c1 = encrypt(K, IV, msg); _, c2 = encrypt(K, IV, msg)
    check("aes-256-ctr same key and iv give the same ciphertext", c1 == c2)
    diff = 0
    for i in range(16):
        iv2 = IV[:i] + bytes([IV[i] ^ 1]) + IV[i + 1:]
        _, c3 = encrypt(K, iv2, msg)
        if c3 != c1: diff += 1
    check("aes-256-ctr a different iv (one bit flipped, each of the 16 byte positions) gives a different ciphertext", diff == 16, f"{diff}/16 differ")
    _, c4 = encrypt(K[:5] + bytes([K[5] ^ 1]) + K[6:], IV, msg)
    check("aes-256-ctr a different key (one bit) gives a different ciphertext", c4 != c1)
    _, c5 = encrypt(K, IV, msg[:37])
    check("aes-256-ctr the keystream of a 37-byte message is the prefix of a 100-byte message's", c5 == c1[:37])

def gcm_checks(call, put, get, base, label):
    """NIST GCM test cases 13-16 and tamper rejection through `call(name, *args)` over a memory with put/get; base is the
    first byte of a free region of at least 8 KiB (the context, key, iv, tag, aad and data buffers go there)."""
    CTX, KEY, IV, TAG, AAD, BUF = base, base + 512, base + 576, base + 608, base + 704, base + 4096
    vecs = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "test", "aegis", "fixtures", "vectors", "gcm_13_16.json")))["vectors"]
    for v in vecs:
        K, P, A, IVh, C, T = (bytes.fromhex(v[x]) for x in ("K", "P", "A", "IV", "C", "T"))
        put(KEY, K); put(IV, IVh); put(AAD, A)
        assert call("aes_gcm_init", KEY, CTX) == 1
        put(BUF, P)
        r = call("aes_gcm_encrypt", CTX, IV, AAD, len(A), BUF, len(P), TAG)
        check(f"gcm[{label}] NIST test case {v['case']}: seal reproduces C and T", r == 1 and get(BUF, len(P)) == C and get(TAG, 16) == T)
        put(BUF, C); put(TAG, T)
        r = call("aes_gcm_decrypt", CTX, IV, AAD, len(A), BUF, len(C), TAG)
        check(f"gcm[{label}] NIST test case {v['case']}: open returns P", r == 1 and get(BUF, len(C)) == P)
    v = vecs[-1]                      # case 16: the one with AAD and a partial block
    K, P, A, IVh, C, T = (bytes.fromhex(v[x]) for x in ("K", "P", "A", "IV", "C", "T"))
    put(KEY, K); put(IV, IVh); assert call("aes_gcm_init", KEY, CTX) == 1
    def open_with(c, t, a):
        put(AAD, a); put(BUF, c); put(TAG, t)
        r = call("aes_gcm_decrypt", CTX, IV, AAD, len(a), BUF, len(c), TAG)
        return r, get(BUF, len(c))
    flip = lambda b, i: b[:i] + bytes([b[i] ^ 1]) + b[i + 1:]
    r, buf = open_with(C, flip(T, 0), A);  check(f"gcm[{label}] tamper: a flipped tag byte fails open (0), the buffer untouched", r == 0 and buf == C)
    r, buf = open_with(C, flip(T, 15), A); check(f"gcm[{label}] tamper: a flipped last tag byte fails open", r == 0 and buf == C)
    r, buf = open_with(flip(C, 3), T, A);  check(f"gcm[{label}] tamper: a flipped ciphertext byte fails open, the buffer untouched", r == 0 and buf == flip(C, 3))
    r, buf = open_with(C, T, flip(A, 2));  check(f"gcm[{label}] tamper: a flipped AAD byte fails open", r == 0 and buf == C)
    r, buf = open_with(C, T, A);           check(f"gcm[{label}] control: the untampered case 16 still opens", r == 1 and buf == P)

def gcm_checks_aead_module(aead_path):
    c = w.Config(); c.wasm_threads = True; c.wasm_multi_memory = True; c.wasm_exceptions = True
    e = w.Engine(c); m = w.Module.from_file(e, aead_path); s = w.Store(e)
    ex = w.Linker(e).instantiate(s, m).exports(s); mem = ex["memory"]
    gcm_checks(lambda n, *a: ex[n](s, *a), lambda off, b: mem.write(s, b, off), lambda off, n: bytes(mem.read(s, off, off + n)), 65536, "aead.wasm")

def gcm_checks_kernel(k):
    base = k.f("claim_region"); assert base > 0
    gcm_checks(k.f, k.put, k.get, base, "kernel")

if __name__ == "__main__":
    args = sys.argv[1:]
    if not args: print(__doc__); sys.exit(2)
    k = Kern(args[0])
    only = args[args.index("--only") + 1].split(",") if "--only" in args else None
    want = lambda g: only is None or g in only
    if only is not None and not set(only) <= {"sha", "aes", "ctr-iv", "gcm"}: print("unknown --only group:", only); sys.exit(2)
    if want("sha"): sha256_checks(k)
    if want("aes"): aes_checks(k)
    if want("ctr-iv"): ctr_iv_checks(k)
    if want("gcm"):
        if "aes_gcm_init" in k.ex: gcm_checks_kernel(k)
        elif only is not None: check("kernel exports aes_gcm_init/encrypt/decrypt (gcm.vs spliced into kernel.vs)", False, "no aes_gcm_* export: run vs/scripts/kernel-rebuild")
        else: print("NOTE kernel has no aes_gcm_* exports (gcm.vs not spliced): the kernel GCM leg is skipped")
    if "--aead" in args: gcm_checks_aead_module(args[args.index("--aead") + 1])
    print("KERNEL-DIRECT-CRYPTO:", "FAIL (%d)" % FAILS if FAILS else "OK")
    sys.exit(1 if FAILS else 0)
