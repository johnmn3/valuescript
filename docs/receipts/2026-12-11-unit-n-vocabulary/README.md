# Unit N, step N.1: the byte functions

2026-12-11, 3:10–3:14 PM ET. Tree `ts/unit-n` at `b24d9e682` plus this step's edit of `src/vs/core.vs`; pair
`53e611a8919c290b`; dev image `57f9a2af668a8459`. Spec: `docs/type-system/UN-one-number-system.md` §2.3, §3 N.1.

## 1. What a marked namespace calls today

The spec left this NOT VERIFIED. `marked-probe.txt` holds the program (a namespace carrying the marker, seven one-line
functions) and its run; `marked-probe-calls.txt` is `wasm-objdump -d` of the seven functions in the compiled module
(`bin/vs compile --debug`), calls only:

| the marked namespace writes | it calls |
| --- | --- |
| `(count s)` | `vs.core/prog--count--1` |
| `(subs s b)` · `(subs s b e)` | the kernel's `program/sub1` · `program/sub2` (`$sub_clamped`, `program_runtime.vs:8616`) |
| `(clojure.string/index-of s x)` · with `from` | `vs.core/prog--clojure-string--index-of` · `…--index-of--3` |
| `(clojure.string/last-index-of s x)` · with `from` | `vs.core/prog--clojure-string--last-index-of` · `…--last-index-of--3` |

Its answers over `"héllo"` (6 bytes, 5 chars): count 6 · `(subs s 3)` "llo" · `(subs s 1 3)` "é" · index-of "l" 3 ·
from 4, 4 · last-index-of "l" 4 · from 3, 3 · `(subs s 2 99)` the 4 bytes from 2 (a slice through `é`) · `(subs s 99)`
"" · index-of "z" nil · `(subs s 3 1)` "é" (begin past end swaps) · `(subs s -2 3)` "hé" · `(subs s -1)` the whole
string · index-of from -5, 3 · last-index-of from 99, 4 · from -1, nil · index-of the char `\l` 3 · `(count "é")` 2.

## 2. The functions

`src/vs/core.vs`, after `char-last-index-of`: `byte-count`, `byte-subs` (`prog--vs-core--byte-subs--2` / `--3`),
`byte-index-of` (and `prog--vs-core--byte-index-of--3`), `byte-last-index-of` (and `…--3`), with their `;;@arity` row.
`byte-count` of a string is `rt-strlen`, of anything else `prog--count--1`. The two search functions call the byte
rows above. `byte-subs` spells `$sub_clamped`'s clamp and swap over `rt-strlen` and `rt-ssub`, so its answer does not
depend on what this file's own `subs` means once the corpus loses the marker (N.6).

## 3. Checked in the dev image's session

`session-requests.txt` (the requests, blocks separated by `----`) and `session.txt` (each request and its row). The
eight definitions load (after a `declare` of the siblings they name, as `toolchain/fast-loop` sends), and called from
`user` the bodies answer the marked namespace's answers of §1, case for case:

    [6 "llo" "é" 3 4 4 3]
    [true 4 "" nil "é" 0]          ;; (subs s 2 99) = (subs s 2 6), 4 bytes
    ["hé" "héllo" 3 4 nil 3 2]
    [5 "él" 3 0 "" "" "héllo"]     ;; a user namespace's count and subs stay in chars; byte-count of a vector, of nil

## 4. What is not shown here

- The session does not serve a by-name call at a per-arity body: `(vs.core/byte-subs s 1 3)` from `user` answers
  `E … vs.core/byte-subs`. A program link finds `prog--vs-core--byte-subs--3` for the name (boot.vs `$st_pfind`, step
  0b, as it finds `char-subs`'s bodies); the session calls above name the bodies. So
  `test/xfail/type-system/un/un_semantics_test.vs` `byte-functions-read-bytes` turns green on a landed pair, not here.
- No records: `vs build` does not bank a corpus edit's records from this box
  (`docs/receipts/2026-12-11-unit-n-baselines/README.md` §3). The eight definitions' records, the release delta and
  any `toolchain/core-set.tsv` row are the landing's.
