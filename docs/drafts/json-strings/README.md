# vs.cljs.json: long strings by the runtime's own search (draft)

A program's socket write crosses the host bridge as a JSON string (`src/vs/host.vs` `-frame-arg`), and any text with a
quote or a newline is escaped by `quote-str` a byte at a time. The namespace is marked `{:vs/lang true}`, where that
loop costs about 298 ns a character (9 ns in an ordinary namespace), and `(conj out a b)` costs about 8.5 us.

`01-runtime-search.patch` (one file, `src/vs/cljs/json.vs`):

- writing a text over 128 bytes: one `index-of` a character JSON escapes, and one `replace` for each that occurs;
- reading: the next quote and the next backslash are found by `index-of`, each searched again only once passed;
- `(conj (conj v a) b)` for `(conj v a b)`.

Measured natively on 6.4 MB of log lines: write 7,037 -> 221 ms, read 4,041 -> 2,804 ms (`../raw/json-strings.txt`).
Against the old code: the same answers on 200 texts written, 200 read back and 14 odd or malformed texts, messages
included; `vs_json_test` and `hi_json_test` pass.

Landing it needs no compiler pair, but `json.vs` is a row of `src/vs/main/front.sources`: the front seed and the engine
packs must be rebuilt with it.

`02-read-by-replace.patch`, after 01 (2026-12-30): a string token over 128 bytes is unescaped by one `replace` for each kind of escape it holds. A
token with `\\`, `\u` or a bad escape is read as in 01 and gains nothing. Reading 6.4 MB, medians of three in turn under wasmtime:
4,644 ms on main, 1,740 with 01, 722 with 02; allocations 714,912, 642,551 and 33,311 ([receipt](../raw/json-and-records.txt)). The three agree on
1,500 random texts, 951 valid and the rest malformed, messages included; `vs_json_test` and `hi_json_test` pass.

`03-collections-by-transients.patch`, after 02 (2026-12-30), in `vs.cljs.json` and `vs.json`: arrays, objects and the written text are built in transients.
The gain is in writing. All three patches against main, three runs in turn, 2026-12-30 ([receipt](../raw/json-three-patches.txt)):

| value | write, ms | read, ms |
|---|---|---|
| 5,000 numbers | 116 → 37 | 97 → 89 |
| 1,000 rows | 545 → 326 | 323 → 340 |
| an object of 2,000 keys | 132 → 72 | 83 → 94 |
| 173,000 characters of log text | 511 → 6 | 158 → 42 |

Reading rows and objects is no faster, and may be slightly slower; an earlier noisy run that showed a gain there did not repeat. The four JSON tests pass with 01 to 03 together, 2,338
checks. Both versions read the same values.

To land them, and `records-offsets` with them: new front seed after the pair they travel with, then the engine packs.
