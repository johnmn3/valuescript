#!/usr/bin/env bash
# DHAT validation subset for the Rust adapter: pattern A only
# (Vec<[u64;2]> x 1,000,000 = one 16,000,000 B backing allocation,
# retained at exit) under valgrind --tool=dhat. DHAT counts the whole
# process (Rust runtime startup included), so the bar is +/-2% on
# total allocated bytes with the delta reported, not hidden.
# Evidence lands in evidence/dhat-rust.txt.
set -u
cd "$(dirname "$0")"
mkdir -p evidence
export PATH="$HOME/.cargo/bin:$PATH"
cargo build --release 2>&1 | tail -1
{
  echo "rust adapter DHAT validation — $(date -Is) — box: $(hostname) — $(valgrind --version) — $(rustc --version)"
  ./target/release/conformance --dhat-a
  valgrind --tool=dhat --num-callers=4 ./target/release/conformance --dhat-a 2>&1 | \
    grep -E "^==[0-9]+== (Total:|At t-gmax:|At t-end:)" | sed 's/^==[0-9]*== //'
  echo "adapter figure for pattern A: one 16,000,000 B backing allocation (plus runtime bookkeeping); DHAT also counts process startup"
  python3 - <<'PYEOF'
import re, subprocess
out = subprocess.run(["valgrind", "--tool=dhat", "--num-callers=4",
                      "./target/release/conformance", "--dhat-a"],
                     capture_output=True, text=True).stderr
m = re.search(r"Total:\s+([\d,]+) bytes in ([\d,]+) blocks", out)
if m:
    tot = int(m.group(1).replace(",", ""))
    err = abs(tot - 16_000_000) / 16_000_000 * 100.0
    print(f"dhat total bytes={tot} vs pattern 16000000 -> delta {tot-16000000} B, err {err:.4f}% (bar 2%: runtime+loader noise)")
    print("DHAT_VALIDATION=" + ("PASS" if err <= 2.0 else "FAIL"))
else:
    print("DHAT_VALIDATION=FAIL (no Total line parsed)")
PYEOF
} | tee evidence/dhat-rust.txt
