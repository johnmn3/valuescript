# Unit N, step N.0 (c): the number-model census

2026-12-11, tree `118cc688a505` (main), branch `ts/unit-n`. The tool is `toolchain/num-census.vs`
(`docs/type-system/UN-one-number-system.md` §2.5). This receipt is the first whole run; N.3 runs it again on the tree
L1 leaves, and that run is the work list of N.4–N.6.

## 1. What was run

The marked files: `git grep -l ':vs/lang'` names 742 tracked files; 711 of them are sources the tool reads (710 `.vs`,
1 `.clj`). The other 31 are 19 `.md`, 3 `.py`, 1 `.sh`, 1 `.prog`, 6 scripts without an extension and
`src/vs/main/front.wasm`, which name the marker in text or carry it in a compiled string (UN §1.1).

The tool was compiled once and run natively, a home at a time, a file over 300 KB alone:

```
bin/vs compile toolchain/num-census.vs -o .work/census/num-census.wasm
src/engine/aot/out/vs-aot --host --inherit-env --dir $PWD::/ $PWD/.work/census/num-census.wasm \
    --rows <home>.rows.tsv --counts <home>.counts.tsv <file.vs> …
```

`bin/vs run toolchain/num-census.vs …` answers the same rows (checked on `src/vs/cst.vs`: the two TSVs are
byte-equal) but compiles the tool on every run, 1 min 13 s here; the compiled module reads `src/vs/cst.vs` in 1.0 s.

The run: 2:46 PM – 2:50 PM ET (`sweep.txt`; its last line reads `DONE 02:50:32 PM ET`), 38 runs of the tool, every
one exit 0, no file unread; the tool's wall clock summed over the runs is 279.1 s, 70.4 s of it
`src/vs/kernel/wasm/program_runtime.vs` (6.96 MB) and 17.0 s `src/vs/analyzer.vs` (1.48 MB). The driver that looped
over the homes was a scratch shell loop, not kept: each of its runs is the command above, and `sweep.txt` names each.

## 2. The files here

- `<home>.rows.tsv`: one row a site, `<file> <line> <class> <head> <the form's first 80 bytes>`, tab-separated, in
  file order.
- `<home>.counts.tsv`: `<file> <class> <count>`, the classes with a site only.
- `totals.tsv`: `<home> <files> <sites> <div> <bits> <toint32> <wide> <ovf> <eq> <class> <print> <text> <byte> <hint>
  <declare> <hash>`.
- `sweep.txt`: the run's own lines, one `RUN` a tool invocation with its wall clock and the tool's summary.

## 3. The counts

711 files, 18,303 sites. A home with no site (`src-javax`, `test-fixtures`, `vendor`) has no TSV here.

| home | files | sites | div | bits | toint32 | wide | ovf | eq | class | print | text | byte | hint | declare | hash |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `bazel-rules_vs` | 28 | 254 | 0 | 0 | 0 | 0 | 0 | 0 | 2 | 4 | 244 | 4 | 0 | 0 | 0 |
| `corpus` | 13 | 2039 | 22 | 443 | 99 | 29 | 0 | 0 | 125 | 11 | 688 | 1 | 0 | 621 | 0 |
| `docs` | 1 | 153 | 0 | 10 | 0 | 1 | 0 | 0 | 2 | 14 | 126 | 0 | 0 | 0 | 0 |
| `front` | 2 | 105 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 0 | 104 | 0 | 0 | 0 | 0 |
| `kernel-ports` | 63 | 140 | 0 | 0 | 0 | 0 | 0 | 0 | 6 | 5 | 129 | 0 | 0 | 0 | 0 |
| `src-cljs_thread` | 1 | 4 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 4 | 0 | 0 | 0 | 0 |
| `src-clojure` | 24 | 145 | 0 | 22 | 2 | 4 | 0 | 0 | 12 | 0 | 63 | 41 | 0 | 0 | 1 |
| `src-edit` | 45 | 1150 | 17 | 11 | 6 | 0 | 3 | 0 | 5 | 3 | 1100 | 4 | 0 | 1 | 0 |
| `src-engine` | 5 | 135 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 7 | 128 | 0 | 0 | 0 | 0 |
| `src-goog` | 10 | 156 | 2 | 7 | 0 | 0 | 0 | 0 | 0 | 0 | 142 | 5 | 0 | 0 | 0 |
| `src-java` | 184 | 1964 | 68 | 141 | 3 | 89 | 0 | 15 | 354 | 5 | 1230 | 52 | 0 | 0 | 7 |
| `src-javax` | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `src-js` | 18 | 297 | 8 | 11 | 3 | 4 | 0 | 1 | 17 | 0 | 239 | 14 | 0 | 0 | 0 |
| `src-veil` | 27 | 500 | 5 | 9 | 0 | 0 | 0 | 0 | 4 | 3 | 471 | 8 | 0 | 0 | 0 |
| `src-vs` | 136 | 7899 | 44 | 791 | 72 | 39 | 7 | 5 | 299 | 33 | 6501 | 96 | 0 | 0 | 12 |
| `test-eve-kernel` | 1 | 14 | 0 | 0 | 0 | 0 | 0 | 0 | 6 | 0 | 4 | 2 | 0 | 0 | 2 |
| `test-fixtures` | 7 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| `test-hosts` | 2 | 11 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 11 | 0 | 0 | 0 | 0 |
| `test-kernels` | 5 | 3 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 3 | 0 | 0 | 0 | 0 |
| `test-veil` | 22 | 197 | 0 | 0 | 0 | 0 | 0 | 3 | 4 | 0 | 157 | 33 | 0 | 0 | 0 |
| `test-vs-e-new` | 1 | 8 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 4 | 4 | 0 | 0 | 0 | 0 |
| `test-vs` | 21 | 252 | 7 | 9 | 0 | 4 | 4 | 4 | 38 | 5 | 172 | 4 | 0 | 0 | 5 |
| `test-xfail` | 13 | 28 | 0 | 0 | 0 | 0 | 1 | 0 | 0 | 0 | 26 | 0 | 0 | 1 | 0 |
| `toolchain` | 80 | 2849 | 9 | 104 | 17 | 1 | 4 | 0 | 56 | 45 | 2593 | 20 | 0 | 0 | 0 |
| `vendor` | 1 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 0 |
| **all** | 711 | 18303 | 182 | 1558 | 202 | 172 | 19 | 28 | 930 | 139 | 14139 | 284 | 0 | 623 | 27 |

Reading it:

- **`text` is 77% of the rows** (14,139): every `count`, `subs`, `nth`, `get` and `seq` the tool cannot prove is over
  a collection. It is the class the model-neutral recipe (UN §2.6) spends its reading on, and the one unit 1's types
  would clear most of.
- **`declare` is the corpus's** (621 of 623; 549 in `core.vs`): a `declare` of a name its file never defs, the
  kernel's rows (`rt-…`) most of them. UN §7 Q2 decides what such a `declare` means without the marker.
- **`bits` and `toint32`** (1,558 and 202) are where 32-bit answers become 64-bit ones; 443 and 99 of them are in the
  corpus.
- **`hint` is 0.** `^long` and `^double` occur on 29 lines of the marked files, every one inside a comment or a
  docstring (`grep -n '^[^;]*\^\(long\|double\)'` over the 711 files names one line, `src/clojure/math.vs:2`, a
  docstring). UN §1.3's 24 and 15 were grep lines.
- **`ovf` is 19**: the code that catches the overflow throw D1 removes. Each is read at N.2 (the tests) or N.4–N.6.

## 4. What the tool reads, and what it cannot

A site is a list whose head is one of the names of UN §2.5's classes. The tool reads the concrete syntax tree
(`vs.cst/parse`), so a name in a comment or a string is never a site, and it skips `#_` forms, `(comment …)` and the
`ns` form. Inside a plain quote only the `class` rows of an integral float literal are reported (a quoted DSL body's
`1.0` is typed by `float?`, analyzer.vs 20218-20220; its heads are data).

Limits, each a reason a row is a candidate and not a verdict:

1. **No types.** `(count x)` is a `text` site whether `x` is a string or a vector: the tool has no types, so the `text`
   class is every `count`, `subs`, `nth`, `get` and `seq` whose operand is not a collection built in place (a `get`
   by a keyword is left out). The per-file recipe (UN §2.6) reads each row.
2. **No resolution.** A head is matched by its spelling: a local or a `def` named `count` is reported, and an alias
   (`(str/index-of …)`) is matched by its name part.
3. **Syntax-quoted bodies are walked.** A macro's template is code the macro's user compiles, in the user's namespace;
   the row names the macro's file.
4. **A kernel port's body is not walked.** It is one quoted form (`(def body '(…))`), data the DSL emitter reads,
   so its `wasm/+` and `wasm/bit-and` are not rows; the 140 rows of the `kernel-ports` home are code outside a quote,
   most of them in the tools beside the ports (`wat-port.vs` 46, `node_shapes.vs` 31, `vs-to-wat.vs` 23).
5. **The marker itself is not a row.** The files are the marked files by the list above, not by the tool.

## 5. How the tool was checked

- `src/vs/cst.vs`: 46 sites (bits 13, class 3, text 30). `grep -c` on the same file: `(count ` 9 lines against 9
  `count` rows; `(nth ` 15 against 15; `(get ` 18 against 6 rows, the other 12 being lookups by a keyword, which the
  tool leaves out; the `bit-` heads on 12 lines against 13 rows (one line holds two).
- `toolchain/build-census.vs`: 71 sites, all `text`; the first row's line (32, `(count s)`) is the file's.
- `src/vs/analyzer.vs`: 195 sites, the last at line 23,691 of 23,850, so the walk reaches the file's end.
- The big kernel ports report 0: their bodies are one quoted form (`(def body '(…))`), inside which only an integral
  float literal is a row, and the ports spell an f64 constant as a string (`(wasm/f64-const "0")`).
- `bin/vs run` and the compiled module wrote byte-equal rows for `src/vs/cst.vs`.
