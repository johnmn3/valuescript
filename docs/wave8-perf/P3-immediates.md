# P3 (a) — the 31-bit immediate: the scope, not the build

Wave 8, unit P3, 2026-11-30 (ET). PLAN.md §3 P3(a): widen the immediate integer from 16 bits to 31. **This changes the
value representation across the kernel and is John's decision.** This file scopes it; nothing here is built.

## What a number is today

A value is an `i32` handle into the slab. `program_runtime.vs` `k7nthv` (≈ line 10494) shows the three cases every
numeric reader handles:

| handle                    | meaning                                                                        |
| ------------------------- | ------------------------------------------------------------------------------ |
| `0`                       | nil                                                                            |
| `1 … 65,535`              | a raw scalar: the integer itself (the slab's first 64 KiB is the header band, never a block) |
| `≥ 65,536`, type key `0xD0D0D0D1` | an INT32 block, the payload at `+16`                                   |
| type key FLOAT64          | a Double block                                                                 |
| a LONG / BIGF block       | an integer past i32 / past a long                                              |

`cbox_i32` (`program_runtime.vs:20840`) boxes: 0 … 4,095 answer a permanent box from the constant table (`bcache`);
−1,024 … −1 and 4,096 … 65,535 one from the wide table (`bc_wide`); anything else a fresh INT32 block (memoized outside
scopes). The raw sub-65,536 handle is what emitted code passes (the parameter edge's comment: "the raw scalars every
caller passes"); every reader accepts both forms. So a small integer has two representations today, and the census
below is also the list of readers that reconcile them.
Every block is 16-aligned (`alloc.vs:675`, `:2119`, L00's invariant), so a block handle's low four bits are zero.

## The tag scheme

**Low bit 1 = an immediate integer; low bit 0 = a block (or 0, nil).** An immediate `h` is the integer `h >> 1`
(arithmetic shift): the range −2^30 … 2^30 − 1. Block handles are untouched (16-aligned, even). Because block
alignment already leaves the low bit free, nothing about allocation changes.

- untag: `i32.shr_s h 1`; tag: `(v << 1) | 1`, valid when `v` is in range (`(v << 1) >> 1 == v`).
- add of two immediates without untagging: `a + (b − 1)`, overflow by the i32 add's sign test; sub `a − (b − 1)`.
- compare of two immediates: the handles compare as the integers (the shift is monotone).
- `nil` stays 0; `true` / `false` and the other canonical blocks stay blocks.
- Integers outside ±2^30 stay INT32 / LONG blocks. One integer has one representation: a value in range is always
  immediate (the boxers must never make an INT32 block for an in-range value), or `identical?` and the seal diverge.

## What changes — the census (this tree, `3bfc095ecd41`, measured by `grep`)

| where                                    | sites | what each becomes                          |
| ---------------------------------------- | ----- | ------------------------------------------ |
| kernel `src/vs/kernel/wasm/*.vs`, comparisons `(<u x 65536)` and kin | 236 lines, of which 14 are Unicode code-point tests (`cp` / `c`), not values → **222** | `(bit-and x 1)` for "is an immediate"; the value read `x` becomes `(shr_s x 1)` |
| — `program_runtime.vs`                   | 185 (11 code-point) | the reader / tower / boxers; `$i32p`, `$i32x`, `k7nthv`, `cbox_i32`, `bc_wide` |
| — `boot.vs`                              | 23    | the boot driver's value decode             |
| — `eve_core.vs`                          | 21 (3 code-point) | eve's value readers                 |
| — `vars.vs` 2 · `numtower.vs` 2 · `mesh.vs` 1 · `node_shapes.vs` 1 · `runtime.vs` 1 | 7 |                    |
| all `65536` lines in the kernel          | 445   | the other ~209 are page arithmetic (`memory.size × 65536`) and the header band; they stay |
| emitter `src/vs/jit_wasm.vs`             | 108 lines | the parameter edge (`w5-emit-guard-test-one`, `-unbox-one`), the rung's box / unbox, inline readers |
| DSL twin `src/vs/wasm/backend.vs`        | 24 lines | the same arms, form for form                |
| `src/vs/core.vs`                         | 8 lines |                                             |

Command: `grep -nE '\((wasm/)?(<u|>=u|<|>=|<=|>u|>) [a-zA-Z_0-9-]+ 65536\)' src/vs/kernel/wasm/*.vs` (and `grep -c 65536`
for the compiler files, which mix page arithmetic in).

## What breaks

1. **Identity.** A collection's seal hashes its element handles' encodings. Every collection holding an integer of
   1 … 65,535 (raw today, tagged after) or 65,536 … 2^30 (a block today, immediate after) gets a new CID. Everything
   sealed and stored — eve's durable domains, the mmap tier's files, the broker's atom roots, records that carry
   sealed data — is a different value after the flip. A migration, or a version byte in the CID, is part of the change.
2. **The header band as data.** Today a handle below 65,536 is never dereferenced, and several sites use that band for
   other meanings: `why < 65536` is a gap-site index, not a string (`eve_core.vs` ≈ 411), header-band words stay raw in
   the atomics wrapper (`program_runtime.vs:106`). Each such site must be re-read: an odd handle in that band is now a
   number, an even one still means what it meant.
3. **Every kernel port is rebuilt** (`--kernel`), and the dev image; the shipped pair's records are all re-minted
   because the emitter's inline readers change (no record compiled against the old edge stays valid).
4. **Host embedders** that decode values (`hosts/cloudflare/`, `term/hosts/node/`, the browser page) decode a scalar.
5. **Negative small integers** move from a wide-table box to immediates — `bc_wide` and the box memo shrink to the
   range outside ±2^30.
6. **`0` is nil** today and the integer 0 is the constant table's box when boxed (how the emitter's raw path
   spells 0 is not traced here); with the tag, integer 0 is handle 1 and the ambiguity is gone.

## The measured price (hand shape)

`bench/perfc/p3_tag.vs`: the same untyped add, `(+ acc x)` with `x` a local the compiler does not type, today against
the tagged path written by hand in the rung (both tags tested, one untagged, the add, the 31-bit range check, the slow
arm present and untaken). Receipt: `bench/perfc/runs-2026-11-30/p3-dbl-tag-shipped.txt`.

| row (shipped pair f7a16406, wasmtime, one worker, n = 1,000,000, 3 runs, load 1.2–2.7) | ns an add         |
| --------------------------------------------------------------------------------------- | ----------------- |
| `untyped-add-today` — `(+ acc x)`, acc past 65,536 after 9,363 adds                      | 838 · 775 · 781   |
| `untyped-add-tagged` — the tagged path by hand                                          | 16.3 · 15.0 · 15.5 |

About ×50 on the add itself. The tagged hand shape does not reach the typed loop's 1.5 ns: it carries the two tag
tests, the range check and a live slow arm; how much of the 15 ns the emitter would keep is not measured.

The hand shape is the floor of the tagged path: the arithmetic and the tag tests, no read. It does not measure what
the change costs elsewhere (one extra `shr_s` on every integer read the kernel makes; the seal's re-encode).

## What P3 shipped instead (the typed half, no representation change)

The long loop of F1's indexed arm, the inline int edge, and Double literals in the rung's scope decision — branch
`perfc/p3-numbers`. Those make typed code cheaper without changing what a value is. The immediate is the half that
makes *untyped* code cheaper, and only John can say yes to it.
