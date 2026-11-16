#!/usr/bin/env python3
# PLAN.md Unit 0 item 7 (vs/bench/runs-2026-11-05/cspeed/PLAN.md:604): a 1BRC data file whose stations include pairs
# with EQUAL (bench hash, name length) and DIFFERENT bytes, so a table keyed by (hash, length) alone merges them and a
# table with the full key compare keeps them apart (the Unit 0 test at PLAN.md:610).
#
#   python3 -I collide.py [outdir]     (default: this script's directory)
#
# Writes <outdir>/collide.txt (the rows), <outdir>/collide.expected.txt (the expected output: cfast's format) and
# <outdir>/collide.pairs.txt (the pairs, their hash, and which compare path each one drives). Deterministic.
#
# The bench hash is bench_mmap.vs's / bench_stream.vs's scan-rows :else arm, bit for bit (and cfast.c:44-54, 67 up to
# the 32-bit mask): words of the name loaded little-endian 8 bytes at a time until the word holding ';';
#   h = (h ^ w) * 0x9E3779B97F4A7C15            per full word (mod 2^64)
#   hw = (h ^ (w & ((1 << 8*pos) - 1))) * K       the word holding ';' at byte pos (pos 0: the mask is 0)
#   hk = (hw ^ (hw >>> 29)) & 0xFFFFFFFF         the slot's stored hash; the probe starts at hk & 4095
# The expected output is a reference aggregator with cfast's arithmetic (cfast.c:91-95, 133-148): integer tenths,
# the mean round-half-away-from-zero, entries "name=min/mean/max" sorted as byte strings, then "stations=N".
import os
import random
import string
import sys

K = 0x9E3779B97F4A7C15
M64 = (1 << 64) - 1


def bench_hash(name: bytes) -> int:
    assert b";" not in name and b"\n" not in name
    h = 0
    full = len(name) // 8
    for i in range(full):
        w = int.from_bytes(name[8 * i:8 * i + 8], "little")
        h = ((h ^ w) * K) & M64
    tail = name[8 * full:]                       # pos = len(tail) bytes before the ';'
    hw = ((h ^ int.from_bytes(tail, "little")) * K) & M64
    return (hw ^ (hw >> 29)) & 0xFFFFFFFF


def search(make, space):
    """the first two candidates of `space` (in order) with equal bench hash; make(c) -> name bytes"""
    seen = {}
    for n, c in enumerate(space):
        name = make(c)
        hk = bench_hash(name)
        other = seen.get(hk)
        if other is not None and other != name:
            return other, name, hk, n + 1
        seen[hk] = name
    raise SystemExit("no collision found in the space")


L = string.ascii_lowercase


def letters(seed, k):
    """an endless seeded stream of k-letter tuples. Not a lexicographic enumeration: that varies the HIGHEST byte of
    the word fastest, a change in byte j moves only bits >= 8j of the product, so hk's bits barely mix -- a 300k
    enumeration found no collision for B, C or D (measured 2026-11-06)."""
    rng = random.Random(seed)
    while True:
        yield tuple(rng.choice(L) for _ in range(k))


PAIRS = [
    # (label, what it drives, make, space)
    ("A", "same first word, different last (masked) word: len 12, the rk <= 8 masked compare",
     lambda c: b"Collide " + "".join(c).encode(), letters(1, 4)),
    ("B", "different first word, same last word: len 12, the rk > 8 word-mismatch path",
     lambda c: ("Bx" + "".join(c) + " Hub").encode(), letters(2, 6)),
    ("C", "one word: len 7, the masked compare at cpk 0",
     lambda c: ("Sm" + "".join(c)).encode(), letters(3, 5)),
    ("D", "len 16, differing in the second word: the last word is exactly 8 bytes (rk = 8, shift 0)",
     lambda c: ("Sixteen Sq" + "".join(c)).encode(), letters(4, 6)),
]

NORMAL = ["Hamburg", "Bulawayo", "Palembang", "St. John's", "Cracow", "Bridgetown", "Istanbul", "Roseau",
          "Conakry", "Porto", "Porto Alegre", "São Paulo", "Abéché", "Ouagadougou", "Petropavlovsk-Kamchatsky"]
LATE = ["Zürich", "Late Station Only In The Last Quarter"]   # stations new to the merge's dst (the NUL-name fix)


def fmt_tenths(v):
    a = -v if v < 0 else v
    return ("-" if v < 0 else "") + f"{a // 10}.{a % 10}"


def round_div(a, b):
    neg = a < 0
    aa = -a if neg else a
    q = (aa + b // 2) // b
    return -q if neg else q


def reference(rows):
    agg = {}
    for name, t in rows:
        s = agg.get(name)
        if s is None:
            agg[name] = [t, t, t, 1]
        else:
            s[0] = min(s[0], t); s[1] = max(s[1], t); s[2] += t; s[3] += 1
    ents = sorted(name + b"=" + "/".join([fmt_tenths(mn), fmt_tenths(round_div(sm, n)), fmt_tenths(mx)]).encode()
                  for name, (mn, mx, sm, n) in agg.items())
    return b"{" + b", ".join(ents) + b"}\nstations=" + str(len(ents)).encode() + b"\n"


def main():
    outdir = sys.argv[1] if len(sys.argv) > 1 else os.path.dirname(os.path.abspath(__file__))
    pairs, receipt = [], []
    for label, what, make, space in PAIRS:
        a, b, hk, tried = search(make, space)
        assert a != b and len(a) == len(b) and bench_hash(a) == bench_hash(b) == hk
        pairs.append((a, b))
        receipt.append(f"{label}\t{a.decode()}\t{b.decode()}\tlen={len(a)}\thk=0x{hk:08x}\tslot={hk & 4095}"
                       f"\ttried={tried}\t{what}")
    firsts = [p[0] for p in pairs]
    seconds = [p[1] for p in pairs]
    normal = [n.encode() for n in NORMAL]
    late = [n.encode() for n in LATE]

    rng = random.Random(20261106)
    N = 4000
    rows = []
    for i in range(N):
        q = i * 4 // N
        if q == 0:      # the first quarter (worker 0 at 4 workers: the merge's dst) holds only each pair's first member
            pool = firsts + normal
        elif q < 3:
            pool = firsts + seconds + normal
        else:           # the last quarter adds stations no earlier worker saw
            pool = firsts + seconds + normal + late
        name = rng.choice(pool)
        t = rng.randint(-999, 999)
        rows.append((name, t))
    # each pair's second member and each late station appear at least once (they are in their pools; make it certain)
    for i, name in enumerate(seconds + late):
        rows[N - 1 - i] = (name, rows[N - 1 - i][1])

    data = b"".join(name + b";" + fmt_tenths(t).encode() + b"\n" for name, t in rows)
    with open(os.path.join(outdir, "collide.txt"), "wb") as f:
        f.write(data)
    with open(os.path.join(outdir, "collide.expected.txt"), "wb") as f:
        f.write(reference(rows))
    with open(os.path.join(outdir, "collide.pairs.txt"), "w") as f:
        f.write("pair\tfirst\tsecond\tlength\tbench hash\tstart slot\tcandidates tried\tpath\n")
        f.write("\n".join(receipt) + "\n")
    print("\n".join(receipt))
    print(f"rows={N} bytes={len(data)} stations={len(set(n for n, _ in rows))}")


if __name__ == "__main__":
    main()
