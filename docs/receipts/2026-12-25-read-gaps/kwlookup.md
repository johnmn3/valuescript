# kw-lookup: 539 -> 323 instructions. The target of 200 is missed by 123.

`(:b m)` on a small map built at run time. Prototype in C; nothing in the repo was changed.

| part | before | after | whose |
|---|---|---|---|
| `rt-get-door` + `get_open` | 366 | 150 | mine |
| the row's closure (loop, `+`, call) | 49 | 49 | neither (compiler) |
| r_esc, r_eso, box_nil and their callees | 124 | 124 | shared, record-field agent |
| total | 539 | 323 | -40 % |

Shared 124: `U_1205_o` 50 + `U_3298` (in box_nil) 46 + `U_1205` 12 + r_esc 7 + r_eso 5 + box_nil 4.
If the shared part went to zero the row would be at 199. My part alone cannot reach 200.

15 of the 216 saved come from a C emitter change (part C below). With the kernel change alone the row is 338.

Clock (`time.sh 6 base kwlookup`, run twice, box shared with four agents):

| run | base ns | mine ns | |
|---|---|---|---|
| 1 | 27.76 | 24.36 | -12 % |
| 2 | 34.09 | 17.62 | -48 % |

The two runs disagree too much to quote a time. map-assoc, whose instructions did not change, moved +9 % and +16 % in them.
Both are above the JVM's 10 ns: **this does not reach parity**. Time it again on a quiet box.

## The three questions
1. **Recomputed on every read for a constant keyword.** Not the hash, when it is the only key the thread reads: one memo
   (the key scratch) holds the last key. But every read compares the text with it, works out the masks, and takes four
   header words, the receiver's tests and the bit position again. Two keywords in turn, or an integer key in between,
   overwrite the memo and the key is hashed on every read (table below: 648 against 375).
2. **What the walk does for a one-node map.** Root slot, page check, bitmaps, popcounts, 16-byte hash compare, step over the
   earlier entries, key compare, value slot, page check. The popcounts depend only on the node's shape and the key, and the
   hash compare says nothing the key compare does not.
3. **How the call gets there.** A direct call to `pm_get_door`: encryption word, receiver range, record tag, then `get_open`,
   which tests encryption, the range and the tag again.

## What changed
**A. A per-thread table of keyword hashes** (`kwh_fill`). 128 entries of 128 B, 16 KB a thread, made on first use. An entry
holds the key's bytes, hash and last-word mask, plus the bitmaps of the last root node it was found in and where the entry
lay for those bitmaps.
**B. The door reads the plain case itself**, each test once, then `kw_walk` for deeper maps, `kw_open` for the first read of a
key, long keys and maps with metadata, and the old code for the rest.
**C. Emitter only.** An atomic load at a constant, aligned address below the module's declared minimum memory needs no bounds
check. `ModC.java` `atomic()` (line 1693) emits `aea(I, 480, 0, 4)`; it could emit `M + 480`. Every kernel function that
reads a header word would gain; I measured it only in these functions.

**FOR JOHN: A is something remembered between reads.** It is per thread, not per call site and not keyed by expression text.
It holds no block address and keeps nothing alive. Rule 12's four clauses are answered one by one in `kernel.vs`.

## Why it is correct
- An entry is used only if the keyword's length and all its text bytes match. The address only picks the entry, so a freed
  and reused keyword block cannot be mistaken for the old one.
- The remembered place is used only if the node's two bitmaps equal the remembered ones; they alone decide it.
- The hash compare was dropped: equal key bytes are the same key, and they are still compared in full.
- No value is remembered. The value and both page checks are read from the map every time.
- No count, pin, epoch or flag is touched. Stored layouts are unchanged.

## Cases
| taken by | case |
|---|---|
| the door | unsorted map, no metadata, keyword text of 1 to 15 bytes, any depth, found or missing |
| `kw_open` | a key's first read, text of 16 to 80 bytes, metadata without a type, a region free list in use |
| old code, unchanged | encryption on, page or SHA table, tier policy, read Bloom, sets, sorted and typed maps, records, collision buckets, nil or unresolved value slots, longer keys, integer and string keys, any other receiver |

## Checks
- `proto.sh kwlookup`: ANSWERS AGREE.
- `checks/fuzz.c`: old door against new door in one process, the same arguments to both. 744,128 reads, 455,249 of them
  misses, **0 different**. Maps of 0 to 900 entries; keyword, string and integer keys; nil, 0, raw and boxed values; sets,
  sorted, typed and metadata maps; other receivers; keyword copies with junk after the text; text of 1 to 95 bytes; region
  free list off and on. With one key compare removed the same test reported 10,648 differences.
- **Not run, argued from the code only:** encryption, page or SHA table, tier policy, collision buckets, other threads
  writing, read Bloom. The first four go to the old code. For threads: the table is per thread and the map's words are read
  as `get_open` reads them.
- `kernel.vs` was never compiled. Only its parentheses were checked.
**Must go in with it:** `pm_read_tracking` has to clear this thread's table when tracking is turned on; otherwise the door
serves filled entries without noting the node and tracking misses reads. The board's copy of that function is a stub, so this is not
prototyped. The code is at the end of `kernel.vs`; it is the Bloom's only installer.

## Beyond the board's one key (instructions a call, loop included; `checks/bench.c`)
| | old | new |
|---|---|---|
| 1 key, 3 entries | 375 | 166 |
| 2 keys in turn, 3 entries | 648 | 170 |
| 8 keys, 8 entries | 679 | 319 |
| 10 keys, 60 entries (two levels) | 735 | 389 |
| missing key | 249 | 128 |
| 1 key, maps of two shapes in turn | 375 | 229 |
| 9-byte text | 392 | 186 |
| text over 15 bytes | 1,270 | 363 |
| map with metadata | 405 | 353 |

Two keys that share a table entry evict each other and hash on every read, as any two keys do today.

## Other rows (`proto.sh kwlookup`)
multimethod-call 1180 -> 1118 (-5 %, its keyword reads go through `get_open`), record-field 407 -> 403 (-1 %),
**map-get-int 942 -> 960 (+2 %, a cost)**, all others 0 %. Geomean of 18 rows 0.970.

## Where it belongs
| part | source | needs |
|---|---|---|
| new global, `thw_memo` 9 | `thread_word.vs`, spliced last in `kernel.vs` | kernel rebuild |
| `kwh_fill`, `kw_walk`, `kw_open`, `pm_get_door`, `get_open`'s keyword arm, `pm_read_tracking` | `program_runtime.vs` | kernel rebuild |
| constant-address atomic loads | `ModC.java` `atomic()` | emitter only; nothing here needs a corpus change |

## Where it meets map-get-int
In `pm_get_door`, after the map tag: a keyword takes my arm, anything else goes to `get_open`, whose integer arm is theirs and
untouched. The keyword arm of `get_open` becomes a call to `kw_open`, so edits there do not overlap. If they want one walk,
`kw_walk` takes any key given as an entry (hash, length, bytes, mask). An integer read no longer evicts a keyword's hash.

## What is left in my 150, and what would cut it
Register saves and the frame about 16; the two page checks about 30; finding and checking the table entry about 14; the walk
about 11 for each entry before the key's; the rest is header words, receiver and key tests, and the compares.
- The compiler passing "this is a literal keyword" to its own door: about 20 fewer (estimate). Corpus change.
- One header word summing up the policy words: about 9 fewer (estimate). It changes who writes those words.
- **Rejected: remembering the value by map address.** A block can be freed and its address reused with no epoch change, so
  it is unsafe without holding the map. **Rejected: the hash in the keyword's block**: stored layouts stay.
- **Tried and dropped: moving every uncommon case out of the door.** kw-lookup 330, but map-get-int +11 %, record-field +7 %.
