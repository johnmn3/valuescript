# fast-lines: native UTF-8 validity row (for stream 1's CP20 landing)

Non-ASCII UTF-8 text is the one input the line readers still decode in VS code a character at a time:

- `java.io.InputStreamReader/-read-text` returns an ASCII chunk as its own string. It knows the chunk is ASCII from
  the leaf's index word (`vs.core/char-count`, then `rt-text-ascii-base`). Any other chunk goes through
  `java.nio.charset.Charset/-utf8-decode-part`. That loop calls `utf8-unit` once per character and copies the valid
  runs with `subs`.
- `clojure.java.io/reader` over a file (lane D2's `file-reader`) decodes the whole file through
  `Charset/-decode "UTF-8"`, which is the same loop.

Valid UTF-8 bytes are already the string. The loop only checks that and finds the malformed units that become
U+FFFD. A native check makes valid non-ASCII text cost the same as ASCII.

## The row (program-runtime; needs the kernel/runtime re-encode, so a landing)

`vs.core/rt-utf8-valid-end bs k`: the first byte index at or after `k` where the byte string `bs` stops being
well-formed UTF-8, following the JDK decoder's rules: no overlongs, no surrogates, nothing above U+10FFFF. When the
whole tail from `k` is valid, the row answers `(count bs)`. A character cut off at the very end stops the scan at
its first byte, so the caller can keep it as `:pending`.

## The source side (ready to apply once the row exists)

```clojure
;; Charset/-utf8-decode-part, before its loop:
(let [n (count bs) v (vs.core/rt-utf8-valid-end bs k)]
  (if (= v n)
    [(if (= k 0) bs (subs bs k n)) n]
    ;; else the existing loop, started at j = v with run = k (bytes k..v are one valid run)
    ...))
```

`InputStreamReader/-read-text` then needs no ASCII special case. A chunk with nothing pending is answered as
`bs` when the row reaches its end. When it stops at a cut-off character, the answer is
`(subs bs 0 v)` and the rest becomes `:pending`.

## Measured now (no row), box, allocation per line (vs.memstat, 2,000-line run less 1,000-line run)

See PROGRESS.md, "-z status": lalloc rows U8-LF against LF.

## Implemented on grok/fast-lines-z (2026-11-29/30 ET)

The row is in `src/vs/kernel/wasm/program_runtime.vs` as
`prog:vs.core/rt-utf8-valid-end`. Callers (`Charset/-utf8-decode-part`,
`InputStreamReader/-read-text`, `clojure.java.io` file-reader) compare it to
`vs.core/rt-strlen` (the byte length). On this tip `count` of a UTF-8 string is
code points, so a `count` comparison would miss the fast path on every non-ASCII
input. Stream 1 still has to land the kernel/runtime re-encode; the local land
used for verification is builder `8a57b3351de3d62f`.

