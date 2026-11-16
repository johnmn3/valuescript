#!/usr/bin/env python3
# apply_fix.py — CTIME4: guard java_roots' composition awk in
# scripts/vs-wasm-leg against class findings in the vs. tree.
#
# WHY (measured, heron round 2 + this lane's re-derivation): bin/vs compile
# textually scans the program (java_scan) for Java spellings and composes a
# source prelude of the files they name, compiled as one unit with the
# program. The scanner's fqcn pattern matches the dotted name
# vs.ThreadUnsafePscr — a program-runtime namespace whose vars are prog:
# exports — as a fully-qualified CLASS token (F finding). java_roots turned
# any F finding into interop=1 + vs.interop composed (74 forms), even
# though src/vs/ThreadUnsafePscr.vs does not exist; and beside a (slurp …)
# the io rule then composed clojure.java.io + its require chain (406
# prelude forms against vanilla's 24). A program carrying the fold walk's
# lowered fold-chunk__aggl defn (which calls vs.ThreadUnsafePscr/open!)
# compiled 430 forms / 83 s where vanilla compiles 23 / 8 s. The fix: an
# F / I / Q name under vs. composes nothing and sets no interop — the same
# vs. exclusion the R rule in the same awk already applies. Fragment text:
# fragments/vs_wasm_leg_java_roots_guard.txt.
#
# Usage: python3 apply_fix.py <vs-dir> [--reverse]
#   <vs-dir> = the tree's vs/ directory (the one holding scripts/vs-wasm-leg).
# Anchor-checked: the OLD block must occur exactly once (or the NEW block,
# for idempotence / --reverse). Prints sha256 before and after.
import hashlib
import os
import sys

PIN_SHA256 = "c04105272ddd883ffa31bfee27fdba0fe9251463fa8f9754eb647b38faad7d8a"

OLD = (
    '    $1 == "F" || $1 == "I" { interop = 1; cls($2); next }\n'
    '    $1 == "Q" { if (quoted != "0") cls($2); next }\n'
)

NEW = (
    "    # an F / I / Q name in the vs. tree is a namespace of the language itself (vs.ThreadUnsafePscr: a\n"
    "    # program-runtime namespace, its vars prog: exports the analyzer resolves natively), never a Java class:\n"
    "    # it composes nothing and sets no interop — the same vs. line the R rule below draws (CTIME4)\n"
    '    $1 == "F" || $1 == "I" { if (substr($2, 1, 3) != "vs.") { interop = 1; cls($2) } next }\n'
    '    $1 == "Q" { if (quoted != "0" && substr($2, 1, 3) != "vs.") cls($2); next }\n'
)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def main():
    args = [a for a in sys.argv[1:] if a != "--reverse"]
    reverse = "--reverse" in sys.argv
    if len(args) != 1:
        sys.exit("usage: apply_fix.py <vs-dir> [--reverse]")
    path = os.path.join(args[0], "scripts", "vs-wasm-leg")
    with open(path, "rb") as f:
        data = f.read()
    text = data.decode("utf-8")
    before = sha(data)
    src, dst, verb = (NEW, OLD, "reversed") if reverse else (OLD, NEW, "applied")
    n_src, n_dst = text.count(src), text.count(dst)
    if n_src == 0 and n_dst == 1:
        print(f"apply_fix: already {verb} (no change) {path} sha256={before}")
        return 0
    if n_src != 1:
        sys.exit(
            f"apply_fix: ABORT — anchor block occurs {n_src} times (want 1), "
            f"other block {n_dst} times, in {path} sha256={before}"
        )
    out = text.replace(src, dst, 1).encode("utf-8")
    with open(path, "wb") as f:
        f.write(out)
    note = "" if before == PIN_SHA256 or reverse else " (base differs from pair-6 pin)"
    print(f"apply_fix: {verb} {path} sha256 {before} -> {sha(out)}{note}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
