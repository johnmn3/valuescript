# vs-eve-host — the wasmtime embedder of the cross-process mmap tier

`vs-eve-host` runs a linked VS program the way `wasmtime run -W threads=y -W shared-memory=y -W exceptions=y
-W max-wasm-stack=67108864` does (WASI preview1: arguments, `--env`, `--dir` preopens, the three stdio streams), with one
capability more: **a file's pages mapped into the program's own linear memory**, shared with every other process that
maps the file. It is what lets a wasm program take part in eve's disk atoms (`{base}.root .rmap .slab0-6 .slabN.bm`)
beside eve's JVM, Node and Babashka runtimes. C, the wasmtime 45.0.1 C API, one static binary.

```
vs/hosts/eve-mmap/build                                  # fetches the C API once into vs/.work/eve-mmap/, compiles
vs/.work/eve-mmap/vs-eve-host [--dir HOST::GUEST]… [--env NAME=VALUE]… [--eve-root DIR]… <program.wasm> [args…]
```

`--eve-root` names a directory the program may map files under (absolute, no `..`; repeatable). Nothing else is
mappable. Exit: the program's WASI exit code; 134 when it traps (the trap's message on stderr); 135 when it touches a
mapped page past its file's end (below); 2 usage; 1 a host failure before the program ran.

## Why not an import

A VS artifact imports the 19 WASI functions and nothing else (gate 3, `check-imports`), and every program links
against the shipped core. The capability therefore lives in the program-runtime as plain memory instructions — the
`prog:mmap/*` arms (`program-runtime.wat`, MMAP ARMS) — and the host's only edge is one page of shared memory it
serves:

- before `_start` the host grows the program's shared memory to its 32,768-page maximum (2 GiB) and announces the
  **doorbell**, the last wasm page `0x7FFF0000`, as `VS_EVE_DOORBELL` in the environment (version word = 1). No slab
  region reaches it: the slab's last region, slot 2046, ends at `0x7FF10000` (alloc.vs `LAST_SOUND_REGION_SLOT`);
- the program reserves a window, `(mmap/reserve! n)`: a **foreign run** of `ceil((n + 64 KiB) / 1 MiB)` consecutive
  slab regions, the window 64 KiB into it. No allocator hands a block out of the run, and the first region's first
  8 bytes mark it — `FOREIGN_MAGIC` 'FRGN' (`1313296966`), then the run's region count — so the kernel's region walks
  (`scan_pages_for_free`, `alloc_census`, `alloc_c15_audit`) step over the whole run without reading it;
- it posts a MAP request on the doorbell; a host thread maps the file `MAP_SHARED | MAP_FIXED` over the window;
- from then on `(mmap/load-i32 a)`, `(mmap/cas-i32! a e d)`, `(mmap/i64 a)`, `(mmap/bytes a n)` … are single wasm
  memory instructions on the very pages the other processes see: an `i32.atomic.rmw.cmpxchg` there is the same
  `lock cmpxchg` the JVM's VarHandle and Node's native addon issue.

`vs.region` (`vs/src/vs/region.vs`, over `vs.base.region`, was `vs.mmap`) is the program's side: `map-file!`, `try-map-file!`, `extend-file!`, `file-size`,
`unmap!`, `scratch!`; under `--cache-path DIR` (the program's own slab as per-page files, L14 C11) also `evict!`,
`resident-regions` (the working-set mechanism vs.tier's policy runs, C9/C10) and `page-window!`, `map-page!`,
`tier-counts` (the disk tier past 2 GiB, C12: OP_PAGE remaps a window region over `DIR/page.<k>.bin`, k past slot 2046
included, after syncing the region's present mapping; VS_EVE_WINDOW_MB bounds the resident bytes, never the total —
the header comment of `vs-eve-host.c` is the op reference). `vs.atom` over `vs.base.atom` (`vs/src/vs/base/atom.vs`; was
`vs.eve-disk`, `vs/src/vs/eve_disk.vs`) is eve's format and protocol over it.

## eve's atoms are blocks (FORMAT-DECISIONS §13, 2026-12-02)

A new atom — named or anonymous — is one class-0 block of the slab: `+0` the i32 `0x21`, `+4` the root pointer (the CAS
word), `+8` the FNV-1a hash of its name (0 anonymous), `+12..+31` written 0. The registry (slot 0's map) maps a name to the
block's reference `[0xEE 0xDB 0x21][block]`; a slot index there (a domain written before §13) still resolves to its slot,
read and written as before. A value read here answers an atom as its handle `{:domain d :slot loc}` (a block's loc is
`(- -1 block)`), swapped through the block's `+4` word with the slot protocol (the new root held before the CAS, the old
one let go after a won CAS). This participant has no GC hook, so a handle holds no count and an anonymous atom keeps its
maker's count for good (eve's rule for such a host). Storing an atom: its own domain only, never a slot atom, never a key
or set element; as another atom's whole value always (the root's hold is the swap's own); inside a collection only where
eve.tally counts the reference — its `:atom` kind, which the vendored eve (0.9.3.2) lacks: until the eve family is
re-vendored and re-minted (docs/build.md, *The vendored eve*), such a store is refused by name rather than left
uncounted. What that tally cannot read costs two more things, which no store of this participant's makes: a collection
it frees lets none of its atoms go (a leak), and a node it path-copies hands its atom references to the copy uncounted —
the count moves with the node, exact while that node has one holder; a node another value shares too can, once eve frees
it, let the atom go once more than it is held. The re-mint closes all three.

**Journaled domains.** eve's disk domains are journaled by default (`persistent-atom-domain`: `<base>.jlog`, eve's
doc/jlog-redo-spec.md), and a recovery (an open no live process holds) folds the log's newest anchor and the records
after it over the root's table and the atom blocks' root words. So this participant journals its commits through eve's
own `eve.jlog` (over `eve.region` on these windows), as `eve.atom`'s writer does: the seq reserved after the old root is
read and before the CAS, ABORT for a lost CAS, the COMMIT — its delta keyed by the slot, or by the block as `(- -1 block)`,
and the redo of its new blocks and touched rows — or NOREDO after a force when it allocates in the coalesced class; then
the wait until the prefix watermark passes it (the host's msync, `OP_SYNC`), and only then the old root let go. A block
atom's making is its own COMMIT, durable before the atom can be named; a reservation past half the ring checkpoints
first, and `close!` checkpoints as eve's close does (an ANCHOR with the BLK1 block statements, then the reader map and
the root forced). Its open is eve's joiner's: under the recovery hold (`ROOT_HOLD` =
`HOLD_RECOVERING`) a live domain is joined as it stands, and one no live process holds is recovered first — the prefix's
redo replayed, the table and the block words laid, the records past the prefix voided, a fresh ANCHOR — before its slot
is claimed inside the hold. A legacy `<base>.journal` is left to an eve process to migrate (the open refuses).

## The doorbell page (little-endian)

| offset | field       |                                                                                                                                                                                                                                                                                                                                           |
| ------ | ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| +0     | i32 state   | 0 idle · 3 claimed by a guest thread (CAS 0→3) · 1 request posted · 2 answered                                                                                                                                                                                                                                                            |
| +4     | i32 op      | 1 MAP · 2 EXTEND · 3 SIZE · 4 UNMAP · 5 PING · under `--cache-path` (L14): 6 EVICT · 7 RESIDENT · 8 PAGE · 9 TIER                                                                                                                                                                                                                         |
| +8     | i32 addr    | MAP: the window's start (64 KiB aligned); every other op: the window's start, its key                                                                                                                                                                                                                                                     |
| +12    | i32 flags   | MAP: bit 0 — create the file when it does not exist                                                                                                                                                                                                                                                                                       |
| +16    | i64 len     | MAP: the window's length (64 KiB multiple) · EXTEND: the size the file must reach                                                                                                                                                                                                                                                         |
| +24    | i64 min     | MAP: the file's minimum size (extended when smaller, never shrunk)                                                                                                                                                                                                                                                                        |
| +32    | i32 result  | 0, or the host's errno                                                                                                                                                                                                                                                                                                                    |
| +40    | i64 size    | the file's size after the op                                                                                                                                                                                                                                                                                                              |
| +48    | i32 pathlen | MAP: the path's byte count (≤ 4032)                                                                                                                                                                                                                                                                                                       |
| +52    | i32 version | written 1 by the host before `_start`                                                                                                                                                                                                                                                                                                     |
| +64    | bytes       | MAP: the host path, under an `--eve-root` · RESIDENT: the region bitmap (a page in memory), at +320 an i64: the 4 KiB pages of the slab in memory, and at +384 a second bitmap: the regions with more than 32 pages in memory — a page of data past the allocator's header area (round 3) · TIER: i64 remaps, i64 page files, i64 RssFile |

The guest waits with `memory.atomic.wait32` on the state word; the host thread polls it (20 µs, doubling to 1 ms while
idle). A file only ever grows: EXTEND is `fallocate(fd, 0, 0, size)` — atomic against another process's growth, never a
shrink; a filesystem without `fallocate` gets eve's own `fstat` + `ftruncate`. A window maps the whole `len`, past the
file's end too, so a page another process grows into appears without a remap. A guest access to a page still past the
end is a SIGBUS, which wasmtime leaves to its default (a silent kill): the host names it instead —

```
vs-eve-host: SIGBUS — the program touched a mapped page past its file's end: guest address 0x2910000, window 0x2810000 +0x100000, file size 0x10040
```

— and exits 135. That line is how the region-walk collision was found: `0x2910000` is region slot 41's start, inside
the `.slab0` window and past the 65,600-byte file; the kernel's `scan_pages_for_free` was reading every claimed region's
first word, the window's included. The foreign-run marker closed it (COOP-ATOM-REPORT.md).

## Measured

See `test/coop-atom/COOP-ATOM-REPORT.md` for the scenarios this host runs — the round trip Node → JVM → bb → wasm and
the contention runs — with their times and results.
