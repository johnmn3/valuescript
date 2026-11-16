#!/usr/bin/env python3
"""SCAN6 proof — source-level verification of apply_scan_fix.py.

Checks, all against a scratch copy of the pair-6 pin's program_runtime.vs:
 1. Every new i64 constant set in the applier decodes (LE packing, the
    mklit idiom) to exactly the intended clojure.core/… name.
 2. The intended names are exactly the interned spellings observed in
    probe0.wasm / probe9.wasm (strings evidence), and the admitted-before
    spellings (vs.core/< etc.) are absent from those modules.
 3. The applier applies all 11 sites, each anchor exactly once.
 4. Paren balance of the patched file equals the pin's (each edit is
    internally balanced).
 5. The patched file differs from the pin ONLY at the 11 sites (every
    changed line belongs to a site's old/new text).
 6. Idempotent: a second apply changes nothing.
 7. --reverse restores the pin byte-for-byte.
"""
import re, subprocess, sys, os, shutil

LANE = os.path.expanduser("~/workspace/1brc-pickup/lanes/SCAN6")
PIN = os.path.expanduser("~/workspace/1brc-pickup/fermi/pair6/tree/vs/src/vs/kernel/wasm/program_runtime.vs")
SCRATCH = "/tmp/scan6_proof"
sys.path.insert(0, LANE)
import apply_scan_fix as A

fails = []
def check(label, ok, detail=""):
    print(("PASS " if ok else "FAIL ") + label + (f" — {detail}" if detail else ""))
    if not ok:
        fails.append(label)

def decode(*i64s_and_len):
    *i64s, ln = i64s_and_len
    b = b"".join(int(x, 16).to_bytes(8, "little") for x in i64s)
    return b[:ln].decode()

# 1. constant decoding
INTENDED = {
    "bw_is_parselong": ("clojure.core/parse-long", (A.CLOJ, A.CORE_PAR, "0x00676e6f6c2d6573", 23)),
    "bw_is_first": ("clojure.core/first", (A.CLOJ, A.CORE_FIR, "0x7473", 18)),
    "bw_is_eq": ("clojure.core/=", (A.CLOJ, A.CORE_EQ, 14)),
    "bw_is_plus": ("clojure.core/+", (A.CLOJ, A.CORE_PLUS, 14)),
    "bw_is_minus": ("clojure.core/-", (A.CLOJ, A.CORE_MINUS, 14)),
    "bw_intro_long": ("clojure.core/long", (A.CLOJ, A.CORE_LON, "0x67", 17)),
    "bw_intro_plus": ("clojure.core/+", (A.CLOJ, A.CORE_PLUS, 14)),
    "bw_scan_clause5_lt": ("clojure.core/<", (A.CLOJ, A.CORE_LT, 14)),
    "bw_scan_clause8_eq": ("clojure.core/=", (A.CLOJ, A.CORE_EQ, 14)),
    "bw_scan_clause11_plus": ("clojure.core/+", (A.CLOJ, A.CORE_PLUS, 14)),
    "bw_scan_clause14_inc": ("clojure.core/inc", (A.CLOJ, A.CORE_INC, 16)),
}
for site, (name, parts) in INTENDED.items():
    got = decode(*parts)
    check(f"decode {site}", got == name, f"{got!r} vs {name!r}")
    # and the constant set actually appears in the site's new text
    new_text = dict((n, nw) for n, o, nw in A.SITES)[site]
    check(f"constants present in {site} fragment",
          all(p in new_text for p in parts[:-1]))

# 2. strings evidence from the compiled probes
PROBES = os.path.expanduser("~/workspace/1brc-pickup/lanes/SCAN2/scratch/probes")
for probe in ("probe0", "probe9"):
    out = subprocess.run(["strings", "-n", "3", f"{PROBES}/{probe}.wasm"],
                         capture_output=True, text=True).stdout.splitlines()
    lines = set(out)
    for want in ("clojure.core/<", "clojure.core/=", "clojure.core/+", "clojure.core/inc"):
        check(f"{probe} interns {want}", want in lines)
    for absent in ("vs.core/<", "vs.core/=", "vs.core/+", "vs.core/inc"):
        check(f"{probe} lacks {absent}", absent not in lines)

# 3-7. apply on scratch, balance, diff whitelist, idempotency, reverse
os.makedirs(SCRATCH, exist_ok=True)
work = f"{SCRATCH}/program_runtime.vs"
shutil.copy(PIN, work)
pin_text = open(PIN).read()
r = subprocess.run([sys.executable, f"{LANE}/apply_scan_fix.py", work],
                   capture_output=True, text=True)
check("applier rc=0", r.returncode == 0, r.stdout.strip().splitlines()[-1] if r.stdout else r.stderr)
patched = open(work).read()
check("all 11 sites applied", r.stdout.count(": applied") == 11,
      f"{r.stdout.count(': applied')} applied lines")

def parens(s):
    return s.count("(") - s.count(")")
check("paren balance preserved", parens(patched) == parens(pin_text),
      f"pin {parens(pin_text)} patched {parens(patched)}")

# Confinement, exactly: strip each site (old text in the pin, new text in
# the patched file) to a sentinel — the remainders must be byte-equal,
# i.e. nothing outside the 11 anchored spans changed.
SENT = "\x00SITE\x00"
stripped_pin, stripped_pat = pin_text, patched
ok_strip = True
for _, o, n in A.SITES:
    if stripped_pin.count(o) != 1 or stripped_pat.count(n) != 1:
        ok_strip = False
        break
    stripped_pin = stripped_pin.replace(o, SENT)
    stripped_pat = stripped_pat.replace(n, SENT)
check("diff confined to the 11 sites", ok_strip and stripped_pin == stripped_pat)

r2 = subprocess.run([sys.executable, f"{LANE}/apply_scan_fix.py", work],
                    capture_output=True, text=True)
check("idempotent second apply", r2.returncode == 0 and open(work).read() == patched)

r3 = subprocess.run([sys.executable, f"{LANE}/apply_scan_fix.py", "--reverse", work],
                    capture_output=True, text=True)
check("reverse restores pin byte-for-byte",
      r3.returncode == 0 and open(work).read() == pin_text)

print(f"\n{'ALL PASS' if not fails else 'FAILURES: ' + ', '.join(fails)}")
sys.exit(1 if fails else 0)
