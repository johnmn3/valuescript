# The front seed on landing #28's pair, and the checks asked before the packs

2026-12-29, 4 CPUs, 16 GB. Tree: landing #28's, pair `dd42ecf8ac897359`, core `b52c82734cc790c3`, kernel
`5774790fcfc9eac4`, runtime `cba89232d69736b6`. No pack and no pin is cut here: `toolchain/engine-prebuilt/pin.h` still
names the packs of the release before. The packs, when they are cut, are cut from `dd42ecf8ac897359` and this seed;
nothing was cut from `57db61fece0e8b3a`, landing #27's pair, which occurs in the tree only as the builder that
`valuescript.manifest.json` names.

## The front seed

`src/vs/main/front.wasm`, 22,980,851 bytes, sha256 `d5e531b4c7a9c63a…`; `front.names` `20201c12bec8e677…`. Compiled from the
29 sources of `front.sources`, none changed since the seed before it (`09c53f731da7abfd…`), by the pair above.

The committed seed made it in 750 s. Compiled again by itself it is the same file: with the compile cache off and the
libraries' kept records set aside, so that all 1,472 forms were compiled anew (735 s), `front.wasm`, `front.names` and the
4,987 files of the libraries' records are byte for byte the same (the 4,988th is a log with times in it). A first try had
answered in 20 s because the libraries' records of the compile before were served; it proves nothing and is not counted.

A launch keeps an installed front whose sources are unchanged, whatever pair made it, so a tree that ran the seed before
this one goes on running that; the two are made from the same sources.

## The checks

| check | result |
| --- | --- |
| `string_ctor_trap.vs` (6c3c5fae626, `docs/receipts/2026-12-27-c12-census/`), 50,000 | exit 0, 37.1 blocks a unit |
| the same, 500,000; exit 134, `no memory left in the slab`, before landing #27 | exit 0, 40.3 blocks a unit |
| `test/vs/pkt_a6b_charset_url_test.vs`, the corrected expectation `[104 233 12356 55357 56832]` | 48 passed, 0 failed |

The three probes of `test/perf/museum/c12-strings`, interpreter tier off (`VS_F6=0`); the printed answer's hash against
`test/perf/museum/refs.tsv`, blocks allocated a unit against the numbers measured on the probe pair `7741c96927ecb319`:

| probe | units | answer | blocks a unit here | on `7741c96927ecb319` |
| --- | --- | --- | --- | --- |
| `str_join_build` | 50,000 | equal | 35.27 | 35.27 |
| `str_join_build` | 500,000 | equal | 42.90 | 42.90 |
| `split_parse` | 50,000 | equal | 42.91 | 42.91 |
| `split_parse` | 500,000 | equal | 45.01 | 45.01 |
| `format_pad` | 20,000 | equal | 185.39 | 185.39 |
| `format_pad` | 200,000 | equal | 190.26 | 190.26 |

## Private function names, held for the next release

**Superseded the same day.** The repair is in this release after all (operator, 2026-12-29): [landing #29](../2026-12-29-landing-29/README.md)
holds it, and the last row of the table below is right there. PRIVATE-NAME-1 is closed.

The repair is one commit, 181be57c94f (`claude/dreamy-meitner-3h03ct-backup-private-names-on-main`; its handoff and tests
33c1374f05c). It is not in this tree (operator, 2026-12-29): it changes two kernel files and so takes a kernel build, a pair
and packs of its own. `docs/maintenance.md` §Open defects has the two rows, PRIVATE-NAME-1 and
TWICE-1, and an older fault found beside them, BRANCH-DEFN-1.

What was run on this tree, whose `vs run` compiles a program that requires files whole, and whose records tool has no
`own-records`:

| what | result |
| --- | --- |
| a line that stands twice, then one of the two deleted, as a program of one file and as a required file, plain and with a `letfn` in it | right every time (`[:a 1 2]`, then `[:a 1]`) |
| one file, a function with a `letfn` added between two runs, then the two turned round | right (`:a1 :b1`); the kept records hold two different names |
| the ten windows the front is compiled in, each a process of its own | 2 private names, none in two windows |
| `vs -e`, two functions in one line, each with a `letfn` of the same shape | WRONG: `[:b1 :b1]` for `[:a1 :b1]`, no error; 958fa00a9e2 is right |

The last row was run with this tree's `vs-unit.c`, `vs-load.c`, `vs-aot.c` and `vs.c` and the units evaluator built on the pair
`0b0cd587efd67929`; none is built on `dd42ecf8ac897359` yet, that is part of the pack. `lf_name` is the same text in both.
