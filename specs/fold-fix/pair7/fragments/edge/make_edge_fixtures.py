#!/usr/bin/env python3
"""make_edge_fixtures.py <dir> — the eight line-boundary fixtures probes/edge_probe.vs reads (e1..e8.txt).
The probe hard-codes /home/user/build/bench/edge (the venue it was written on); no generator was in the branch, so
on any other box the probe died at its first slurp (FileNotFoundException) and the battery read 0/64. The probe
compares a pmap-over-partition-all rebuild of the lines against split-lines itself, so any content is a valid
fixture; these eight are the boundary shapes: 1 line no EOL, 1 line + EOL, blank lines inside, trailing blank
lines, CRLF, 1000 short lines, 3 long lines, 200 station rows without a final EOL. Deterministic."""
import os, sys
d = sys.argv[1]; os.makedirs(d, exist_ok=True)
fx = {
 "e1.txt": "Oslo;1.0",
 "e2.txt": "Oslo;1.0\n",
 "e3.txt": "a;1.0\n\nb;2.0\n\n\nc;3.0\n",
 "e4.txt": "a;1.0\nb;2.0\n\n\n",
 "e5.txt": "a;1.0\r\nb;2.0\r\nc;3.0\r\n",
 "e6.txt": "".join(f"s{i};{i%100}.{i%10}\n" for i in range(1000)),
 "e7.txt": "".join(("x" * 5000) + f";{i}.0\n" for i in range(3)),
 "e8.txt": "\n".join(f"Station{i%37};{(i*7)%99}.{i%10}" for i in range(200)),
}
for n, s in fx.items():
    open(os.path.join(d, n), "w", newline="").write(s)
print("EDGE-FIXTURES:", d, " ".join(sorted(fx)))
