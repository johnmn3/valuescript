#!/usr/bin/env python3
"""apply_d2semi_fix.py — splice the D2SEMI semi-row correction into
bytewin_d_test.vs. Anchor-checked, idempotent (fermi apply_fix pattern).

Usage: python3 apply_d2semi_fix.py <path-to-bytewin_d_test.vs>
Exit 0: applied, or already applied (same result bytes). Exit 1: anchor
missing and fix absent — the file is not the pair-6 pin; nothing written.
"""
import hashlib
import os
import sys

OLD = '(is (= (or (str/index-of s ";") (count s)) (bw2-find-semi (str/replace s "\\n" ";"))) (str "semi " (pr-str s)))'
NEW = '(is (= (or (str/index-of (str/replace s "\\n" ";") ";") (count s)) (bw2-find-semi (str/replace s "\\n" ";"))) (str "semi " (pr-str s)))'
PAIR6_SHA256 = "d6de3faac1ccae5b86b74b87b97c0ff27d07801ec1966b6fce0b949ebcd75527"


def main() -> int:
    path = sys.argv[1]
    data = open(path, "rb").read()
    text = data.decode()
    before = hashlib.sha256(data).hexdigest()
    if NEW in text:
        print(f"already applied: {path} sha256 {before} (unchanged)")
        return 0
    if text.count(OLD) != 1:
        print(f"ABORT: anchor occurs {text.count(OLD)}x (want 1) in {path} "
              f"sha256 {before}; pair-6 pin is {PAIR6_SHA256}. Nothing written.")
        return 1
    text = text.replace(OLD, NEW)
    tmp = path + ".d2semi.tmp"
    with open(tmp, "w") as fh:
        fh.write(text)
    os.replace(tmp, path)  # atomic: a failed write never truncates the target
    after = hashlib.sha256(text.encode()).hexdigest()
    print(f"applied: {path} sha256 {before} -> {after}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
