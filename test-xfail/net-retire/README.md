# The network atom's swap (MD-4) — red-first

`net_retire_shared_test.vs`: `vs.net.remote-atom` retires a block its new value still reaches when the block is shared by
a dropped position and a kept subtree the swap does not descend (measured on `cae3974`: the shared `{:x 1}` key is in the
retired set while `:s :inner` names it). Run from `vs/` (it requires `net-wire-stand-in`, which lives in `test/vs/`):

```
cp test-xfail/net-retire/net_retire_shared_test.vs test/vs/ && VS_TEST_TIMEOUT=120 vs test -v 'test/vs/net_retire_shared_test'; rm test/vs/net_retire_shared_test.vs
```

Why it is not fixed in MD-4 (`docs/merkle/lanes/MD-4-report-2026-10-19.md`, _Defects_): the VS client faults its value in
lazily, so it does not hold the keys inside a kept subtree; exact retirement needs a choice — fault the kept subtrees in
(O(kept) per swap), count references over every block the handle has seen (eve.net's way, which holds the whole tree), or
retire only the old top-level path (no deletion of a live block; garbage below it left to a sweep). `eve.net` (cljc) now
retires exactly by reference counts.

`net_swap_collection_test.vs`: a swap whose `f` adds a map. Red on `main`'s builder (`929194207`: the nested case 404s —
the walk banked one block of a locally built two-level map, so its children were never uploaded) and on every builder
landed from the current sources (MD-1's, MD-2's, MD-4's: `walk: not portable …, head 9999…cccc`, a map root the walker
found unheaded, on a value the snapshot deserialized). Not root-caused in MD-4: it is red at the base, outside eve's
files, and the symptom moves with the builder (the train's unlanded program-runtime / boot / analyzer changes first
landed with MD-1, its report's _What else the landing carries_). Run it as the row above, with its file name.
