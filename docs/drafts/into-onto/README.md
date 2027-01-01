# `(into V XF SRC)` onto a vector that holds items conj'd each output persistently

Found 2026-12-31 on pair `7060839db2199883`, one processor, onto 100 items, ns an item, two runs: at 1,000 items 2,265 and 2,256, where `(into V SRC)` takes
236 and 231; at 20,000 items 3,026 and 2,583 against 219.

`01-outputs-first.patch` (`core.vs`, after `conj-reduce/01`): with stages that are all the library's own, the outputs fill a transient of their own and join V
once, by `into/2`, in the completion. A transducer fn of the program's, or `halt-when`, may read the accumulator and keeps the old way, also inside a `comp`.

From ten known source items on; under that a transient of their own costs more than it saves.

`into_onto_test.vs`: 1,066 checks, which pass with the change and without it.

**Not to land.** Pair `8386bafd473e955d` against `7060839db2199883`, one thread, the fastest of three alternating runs, the speed as a multiple of the old:

| outputs of `(map inc)` | onto 5 | onto 100 | onto 5,000 |
| ---: | ---: | ---: | ---: |
| 1 | 0.96 | 1.06 | 1.00 |
| 3 | 0.97 | 1.01 | 0.96 |
| 10 | 1.30 | **0.88** | **0.83** |
| 30 | 1.77 | **0.84** | **0.84** |
| 100 | 1.99 | 1.69 | **0.87** |
| 1,000 | 2.62 | 2.64 | **0.88** |

It wins only when the outputs outnumber the items the target holds: the join copies the target's transient only then. A rule by the two counts, source at least
as long as the target, would keep the wins; a `filter` stage makes the outputs fewer than the source, so it needs a margin. Not built.
