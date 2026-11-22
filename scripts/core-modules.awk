# core-modules.awk — scripts/core-modules' `need` in awk, so `vs run` starts no python3 (operator, 2026-11-22: `vs` must
# not need Python to run a program). The same answer: the modules a record stream needs, in the order `rx lib`, one line —
# their names joined by `+` (empty when none), a tab, then `<module>:<the first leaf that needed it>` for each, space-joined.
# The stream arrives as one line of hex, either case (`basenc --base16 -w0`, or `od -An -v -tx1 | tr -d ' \n'` where
# coreutils predates basenc), after the modules file:
#
#   basenc --base16 -w0 <stream> | awk -f scripts/core-modules.awk <modules> -
#
# The stream (vs/docs/abi.md, compile pair's p.rec), LEB128 throughout: tag 1 a form — form, kind, the name (length,
# bytes), the leaves (count; each an address, a length, the bytes), the module's length; tag 2 a closure table (count;
# each a length, the bytes, two numbers); tag 0 a window's end; any other tag, or a stream cut short, ends the reading.
# A leaf is compared, as hex, with the hex of the modules file's `leaf <module> <name>` rows (several modules per name
# kept) — byte for byte, as the Python compares; hex keeps a leaf's bytes a substr (a per-byte walk of a 2.8 MB stream
# took 1.96 s; this reading 0.19 s with basenc, the Python 0.15 s, MEASURED). scripts/core-modules stays the reference
# (VS_NS_READER=py in scripts/vs-wasm-leg runs it) and the keeper of `drops`, which runs once per builder (core_variant's
# cache), not per run.
BEGIN {
  for (c = 0; c < 256; c++) { h = sprintf("%02X", c); HX[h] = c; ORD[sprintf("%c", c)] = h }
}
FNR == NR {
  if (split($0, p, "\t") == 3 && p[1] == "leaf") {
    x = ""; n = length(p[3]); for (k = 1; k <= n; k++) x = x ORD[substr(p[3], k, 1)]
    LEAF[x] = (x in LEAF) ? LEAF[x] " " p[2] : p[2]; NAME[x] = p[3]
  }
  next
}
{ H = H toupper($0) }
END {
  NB = length(H) / 2
  I = 1; ok = 1
  while (ok && I <= NB) {
    t = u(); if (!ok) break
    if (t == 0) continue
    if (t == 1) {
      u(); u(); nl = u(); I += nl
      n = u()
      for (q = 0; ok && q < n; q++) {
        u(); ln = u()
        s = substr(H, 2 * I - 1, 2 * ln)   # a leaf cut short is still read (the Python slice); the next number ends it
        I += ln
        if (s in LEAF) { m = split(LEAF[s], ms, " "); for (j = 1; j <= m; j++) if (!(ms[j] in NEED)) NEED[ms[j]] = NAME[s] }
      }
      u()
    } else if (t == 2) {
      n = u()
      for (q = 0; ok && q < n; q++) { cl = u(); I += cl; u(); u() }
    } else break
  }
  # a string row that takes a pattern too (rx.text) needs the engine only beside a run-time reader (rx.read)
  if (!("rx" in NEED) && ("rx.text" in NEED) && ("rx.read" in NEED)) NEED["rx"] = NEED["rx.text"] "+" NEED["rx.read"]
  names = ""; why = ""
  if ("rx" in NEED) { names = "rx"; why = "rx:" NEED["rx"] }
  if ("lib" in NEED) { names = names (names == "" ? "" : "+") "lib"; why = why (why == "" ? "" : " ") "lib:" NEED["lib"] }
  print names "\t" why
}
function u(   r, s, b) {   # one LEB128 number; ok = 0 when the stream ends inside it
  r = 0; s = 1
  while (1) {
    if (I > NB) { ok = 0; return 0 }
    b = HX[substr(H, 2 * I - 1, 2)]; I++
    r += (b % 128) * s; s *= 128
    if (b < 128) return r
  }
}
