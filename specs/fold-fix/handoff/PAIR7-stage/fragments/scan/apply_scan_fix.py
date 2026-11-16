#!/usr/bin/env python3
"""SCAN6 applier — the scan-fusion name-spelling fix.

Defect (proven from the compiled modules' own interned strings): the
analyzer interns every clojure.core call under the `clojure.core/…`
spelling (probe0.wasm / probe9.wasm contain `clojure.core/<`,
`clojure.core/=`, `clojure.core/+`, `clojure.core/inc`, and no
`vs.core/<`-style spellings). The bw pass's name matchers in
program_runtime.vs admit only the bare name or the `vs.core/…` spelling,
so bw_scan clause 5 (the loop test `<`) refuses every scan loop, and
bw_intro's `long`/`+` checks refuse every window intro. Pass-wide: no
scan fusion, on any shape, at the pair-6 pin.

Fix: add the `clojure.core/…` spelling as a third alternative at every
affected bw_name/bw_name4 site — bw_scan clauses 5/8/11/14, bw_intro's
long and +, and the shared predicates bw_is_eq / bw_is_plus /
bw_is_minus / bw_is_first / bw_is_parselong (same defect class, used
across the window machinery). Existing alternatives are kept verbatim:
kernel/core self-compiles may intern the bare or vs.core spellings.

Anchor-checked: every old text must occur EXACTLY once or the applier
aborts naming the site. Idempotent: if a site's new text is already
present it is reported as applied and left alone. --reverse restores
the pin byte-for-byte.
"""
import sys, os

CLOJ = '0x2e6572756a6f6c63'          # "clojure." (LE-packed)
CORE_LT = '0x00003c2f65726f63'       # "core/<"
CORE_EQ = '0x00003d2f65726f63'       # "core/="
CORE_PLUS = '0x00002b2f65726f63'     # "core/+"
CORE_MINUS = '0x00002d2f65726f63'    # "core/-"
CORE_INC = '0x636e692f65726f63'      # "core/inc"
CORE_LON = '0x6e6f6c2f65726f63'      # "core/lon"
CORE_FIR = '0x7269662f65726f63'      # "core/fir"
CORE_PAR = '0x7261702f65726f63'      # "core/par"

SITES = []

# S1 bw_is_parselong — add clojure.core/parse-long (23 bytes, bw_name4)
SITES.append(("bw_is_parselong",
"""(wasm/defn- bw_is_parselong [nm]
  (wasm/bit-or (bw_name4 nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x6f6c2d6573726170") (wasm/i64-const "0x676e") 0 18)
               (bw_name nm (wasm/i64-const "0x6f6c2d6573726170") (wasm/i64-const "0x676e") 10)))""",
"""(wasm/defn- bw_is_parselong [nm]
  (wasm/bit-or (wasm/bit-or (bw_name4 nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x6f6c2d6573726170") (wasm/i64-const "0x676e") 0 18)
               (bw_name nm (wasm/i64-const "0x6f6c2d6573726170") (wasm/i64-const "0x676e") 10))
               (bw_name4 nm (wasm/i64-const "%s") (wasm/i64-const "%s") (wasm/i64-const "0x00676e6f6c2d6573") 0 23)))""" % (CLOJ, CORE_PAR)))

# S2 bw_is_first — add clojure.core/first (18 bytes, bw_name4)
SITES.append(("bw_is_first",
"""(wasm/defn- bw_is_first [nm]
  (wasm/bit-or (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x7473726966") 13)
               (bw_name nm (wasm/i64-const "0x7473726966") 0 5)))""",
"""(wasm/defn- bw_is_first [nm]
  (wasm/bit-or (wasm/bit-or (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x7473726966") 13)
               (bw_name nm (wasm/i64-const "0x7473726966") 0 5))
               (bw_name4 nm (wasm/i64-const "%s") (wasm/i64-const "%s") (wasm/i64-const "0x7473") 0 18)))""" % (CLOJ, CORE_FIR)))

# S3 bw_is_eq — add clojure.core/= (14 bytes)
SITES.append(("bw_is_eq",
"""(wasm/defn- bw_is_eq [nm]
  (wasm/bit-or (bw_name nm (wasm/i64-const "0x3d") 0 1)
               (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x3d") 9)))""",
"""(wasm/defn- bw_is_eq [nm]
  (wasm/bit-or (wasm/bit-or (bw_name nm (wasm/i64-const "0x3d") 0 1)
               (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x3d") 9))
               (bw_name nm (wasm/i64-const "%s") (wasm/i64-const "%s") 14)))""" % (CLOJ, CORE_EQ)))

# S4 bw_is_plus — add clojure.core/+ (14 bytes)
SITES.append(("bw_is_plus",
"""(wasm/defn- bw_is_plus [nm]
  (wasm/bit-or (bw_name nm (wasm/i64-const "0x2b") 0 1)
               (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2b") 9)))""",
"""(wasm/defn- bw_is_plus [nm]
  (wasm/bit-or (wasm/bit-or (bw_name nm (wasm/i64-const "0x2b") 0 1)
               (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2b") 9))
               (bw_name nm (wasm/i64-const "%s") (wasm/i64-const "%s") 14)))""" % (CLOJ, CORE_PLUS)))

# S5 bw_is_minus — add clojure.core/- (14 bytes)
SITES.append(("bw_is_minus",
"""(wasm/defn- bw_is_minus [nm]
  (wasm/bit-or (bw_name nm (wasm/i64-const "0x2d") 0 1)
               (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2d") 9)))""",
"""(wasm/defn- bw_is_minus [nm]
  (wasm/bit-or (wasm/bit-or (bw_name nm (wasm/i64-const "0x2d") 0 1)
               (bw_name nm (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2d") 9))
               (bw_name nm (wasm/i64-const "%s") (wasm/i64-const "%s") 14)))""" % (CLOJ, CORE_MINUS)))

# S6 bw_intro long unwrap — add clojure.core/long (17 bytes, bw_name4).
# Anchor carries the preceding when/bit-and line: without it the old text
# is a substring of the patched text (the wrapped inner bit-or reproduces
# it) and the applier's exact-once check would rightly refuse a re-run.
SITES.append(("bw_intro_long",
"""(wasm/when (wasm/bit-and (wasm/= (wasm/i32-load T) 1313030476)
                  (wasm/bit-or (bw_name (bw_callname T) (wasm/i64-const "0x676e6f6c") 0 4)
                    (bw_name (bw_callname T) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x676e6f6c") 12)))""",
"""(wasm/when (wasm/bit-and (wasm/= (wasm/i32-load T) 1313030476)
                  (wasm/bit-or (wasm/bit-or (bw_name (bw_callname T) (wasm/i64-const "0x676e6f6c") 0 4)
                    (bw_name (bw_callname T) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x676e6f6c") 12))
                    (bw_name4 (bw_callname T) (wasm/i64-const "%s") (wasm/i64-const "%s") (wasm/i64-const "0x67") 0 17)))""" % (CLOJ, CORE_LON)))

# S7 bw_intro plus — add clojure.core/+ (14 bytes)
SITES.append(("bw_intro_plus",
"""(wasm/when (wasm/bit-or (bw_name (bw_callname T) (wasm/i64-const "0x2b") 0 1)
                  (bw_name (bw_callname T) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2b") 9))""",
"""(wasm/when (wasm/bit-or (wasm/bit-or (bw_name (bw_callname T) (wasm/i64-const "0x2b") 0 1)
                  (bw_name (bw_callname T) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2b") 9))
                  (bw_name (bw_callname T) (wasm/i64-const "%s") (wasm/i64-const "%s") 14))""" % (CLOJ, CORE_PLUS)))

# S8 bw_scan clause 5 (loop test <) — add clojure.core/< (14 bytes)
SITES.append(("bw_scan_clause5_lt",
"""(wasm/when (wasm/bit-or (bw_name (bw_callname test) (wasm/i64-const "0x3c") 0 1)
                  (bw_name (bw_callname test) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x3c") 9))""",
"""(wasm/when (wasm/bit-or (wasm/bit-or (bw_name (bw_callname test) (wasm/i64-const "0x3c") 0 1)
                  (bw_name (bw_callname test) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x3c") 9))
                  (bw_name (bw_callname test) (wasm/i64-const "%s") (wasm/i64-const "%s") 14))""" % (CLOJ, CORE_LT)))

# S9 bw_scan clause 8 (inner test =) — add clojure.core/= (14 bytes)
SITES.append(("bw_scan_clause8_eq",
"""(wasm/when (wasm/bit-or (bw_name (bw_callname t2) (wasm/i64-const "0x3d") 0 1)
                      (bw_name (bw_callname t2) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x3d") 9))""",
"""(wasm/when (wasm/bit-or (wasm/bit-or (bw_name (bw_callname t2) (wasm/i64-const "0x3d") 0 1)
                      (bw_name (bw_callname t2) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x3d") 9))
                      (bw_name (bw_callname t2) (wasm/i64-const "%s") (wasm/i64-const "%s") 14))""" % (CLOJ, CORE_EQ)))

# S10 bw_scan clause 11 (byte address +) — add clojure.core/+ (14 bytes)
SITES.append(("bw_scan_clause11_plus",
"""(wasm/when (wasm/bit-or (bw_name (bw_callname plus) (wasm/i64-const "0x2b") 0 1)
                          (bw_name (bw_callname plus) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2b") 9))""",
"""(wasm/when (wasm/bit-or (wasm/bit-or (bw_name (bw_callname plus) (wasm/i64-const "0x2b") 0 1)
                          (bw_name (bw_callname plus) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x2b") 9))
                          (bw_name (bw_callname plus) (wasm/i64-const "%s") (wasm/i64-const "%s") 14))""" % (CLOJ, CORE_PLUS)))

# S11 bw_scan clause 14 (recur inc) — add clojure.core/inc (16 bytes)
SITES.append(("bw_scan_clause14_inc",
"""(wasm/when (wasm/bit-or (bw_name (bw_callname rec) (wasm/i64-const "0x636e69") 0 3)
                            (bw_name (bw_callname rec) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x636e69") 11))""",
"""(wasm/when (wasm/bit-or (wasm/bit-or (bw_name (bw_callname rec) (wasm/i64-const "0x636e69") 0 3)
                            (bw_name (bw_callname rec) (wasm/i64-const "0x2f65726f632e7376") (wasm/i64-const "0x636e69") 11))
                            (bw_name (bw_callname rec) (wasm/i64-const "%s") (wasm/i64-const "%s") 16))""" % (CLOJ, CORE_INC)))


def main():
    reverse = "--reverse" in sys.argv
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1:
        print("usage: apply_scan_fix.py [--reverse] <program_runtime.vs>")
        return 2
    path = args[0]
    text = open(path).read()
    changed = 0
    for name, old, new in SITES:
        src, dst = (new, old) if reverse else (old, new)
        n_src, n_dst = text.count(src), text.count(dst)
        if n_src == 1 and n_dst == 0:
            text = text.replace(src, dst)
            changed += 1
            print(f"{name}: {'reverted' if reverse else 'applied'}")
        elif n_src == 0 and n_dst == 1:
            print(f"{name}: already {'reverted' if reverse else 'applied'} (skip)")
        else:
            print(f"{name}: ANCHOR FAILURE (old x{n_src}, new x{n_dst}) — aborting, file untouched")
            return 1
    if changed:
        open(path, "w").write(text)
    print(f"done: {changed} site(s) {'reverted' if reverse else 'applied'} in {path}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
