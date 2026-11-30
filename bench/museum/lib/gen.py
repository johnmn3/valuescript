#!/usr/bin/env python3
"""gen.py KIND N OUT — the museum's deterministic inputs (own LCG, no `random`, so every Python makes the same bytes).

KIND: brc (station;temp), sales (region,product,qty,cents), log (access-log lines), words (prose-like lines).
N is the line count. Files land in the data directory the runner names; they are deleted after the run."""
import sys

class Lcg:
    def __init__(self, seed):
        self.x = seed

    def next(self, k):
        self.x = (self.x * 1103515245 + 12345) % 2147483648
        return (self.x >> 8) % k

SYL = ["ka", "lo", "mi", "ra", "su", "te", "vo", "ne", "pa", "di", "zu", "ho", "be", "ga", "fi", "yo"]

def word(r, lo, hi):
    return "".join(SYL[r.next(len(SYL))] for _ in range(lo + r.next(hi - lo + 1)))

def gen(kind, n, out):
    r = Lcg({"brc": 1, "sales": 2, "log": 3, "words": 4}[kind])
    stations = [word(r, 2, 4).capitalize() for _ in range(400)]
    regions = ["north", "south", "east", "west", "central", "islands"]
    products = [word(r, 1, 3) for _ in range(250)]
    paths = ["/" + word(r, 1, 2) + "/" + word(r, 1, 3) for _ in range(120)]
    vocab = [word(r, 1, 3) for _ in range(3000)]
    statuses = [200] * 14 + [201, 204, 301, 302, 304, 400, 403, 404, 404, 500]
    with open(out, "w", newline="\n") as f:
        for _ in range(n):
            if kind == "brc":
                t = r.next(1999) - 999
                s = "-" if t < 0 else ""
                f.write("%s;%s%d.%d\n" % (stations[r.next(400)], s, abs(t) // 10, abs(t) % 10))
            elif kind == "sales":
                f.write("%s,%s,%d,%d\n" % (regions[r.next(6)], products[r.next(250)], 1 + r.next(12), 99 + r.next(50000)))
            elif kind == "log":
                ip = "10.%d.%d.%d" % (r.next(4), r.next(256), r.next(256))
                f.write('%s - - [24/Nov/2026:%02d:%02d:%02d] "%s %s HTTP/1.1" %d %d\n' % (
                    ip, r.next(24), r.next(60), r.next(60), ["GET", "GET", "GET", "POST", "PUT"][r.next(5)],
                    paths[r.next(120)], statuses[r.next(len(statuses))], r.next(90000)))
            else:
                k = 4 + r.next(12)
                f.write(" ".join(vocab[min(r.next(3000), r.next(3000))] for _ in range(k)) + "\n")

if __name__ == "__main__":
    gen(sys.argv[1], int(sys.argv[2]), sys.argv[3])
