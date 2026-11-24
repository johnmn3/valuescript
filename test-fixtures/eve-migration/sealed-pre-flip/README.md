# sealed-pre-flip — old bytes for the new reader

CORRECTNESS.md §2, "sealed data read back across the flip": atoms sealed by the pre-flip builders, each with the EDN
of what was written, read back by every later builder — every value equal, every block's address verifying, nothing
refused. A value that does not read back blocks landing C. EM6 C5 reads this directory after its change; EM9 C4 reads
it again on the flipped builder.

| directory    | sealed by                                                                                                                 | when                                              |
| ------------ | ------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------- |
| `landing-a/` | landing A's builder, `valuescript.wasm` `60ae551b…` (source `a5e3038b8`), with landing A's own library tree (`3659ca036`) | 2026-10-19 ET, before EM6's first change (EM6 C5) |
| `landing-b/` | landing B's builder (the last pre-flip one)                                                                               | at landing B                                      |

Each holds `MANIFEST.edn` (the builder's SHA-256, the commit sealed at) and one directory a kind:

- `network-atom/atoms.edn` — values written by VS's own network writer (`vs.net.remote-atom/reset!`: the VSNP root
  blob, the walker's blocks, `cas-root`) through a broker and object-store stand-in: the network-atoms work's G1 corpus
  (`vs/test/vs/fixtures/vsv2-blocks.edn`; a non-map value as `{:v value}`) and ADAPTERS.md §5's four shapes. A row is
  `{:atom :value (EDN text) :root-key :root-blob (base64) :blocks {key base64}}`, everything the store held after the
  write; a value the writer refuses, or whose writer traps, is a comment naming that.
- `broker-state/atoms.edn` — the script broker's state (`script.broker.seed/demo-atoms`: users, org, repos and its
  index, the atoms `test/script_broker`'s run seeds), one network atom a broker atom, written the same way.
- `disk-domain/` — `eve_mmap_tiers.py` C11's run-1 shape: `disk_domain.vs` under `vs-eve-host --cache-path`, the
  runtime atom `reset!` to `value.edn`, then exit. `pages.edn` holds every non-zero file of the slab directory
  (gzip, base64, its SHA-256) and names the zero ones.

## Commands

```
vs/hosts/eve-mmap/build                                               # the disk kind's host, once
python3 vs/test-fixtures/eve-migration/sealed-pre-flip/seal.py <dir>  # seal with VALUESCRIPT_PATH (or the committed builder)
VALUESCRIPT_PATH=<builder> python3 vs/test-fixtures/eve-migration/sealed-pre-flip/read_back.py landing-a
```

`read_back.py` checks every block's key against the SHA-256 of its bytes (a set root's: XOR 0xEE…) and every root key
against its blob with no builder, then serves each row to a fresh reader (one process a row) and compares its value
with the EDN by `=` in the program; the disk kind is rebuilt and read by C11's run 2. It prints a line a row and
`READ-BACK: PASS` only when every row passes.

## What landing A's builder wrote (2026-10-19)

- **The pre-narrowing image.** Landing A predates MD-0's narrowed seal image (`5d51d216`, a slot 64 image bytes): its
  blocks carry 256-byte slot images (a map root 261 B, a vector root 529 B, a list root 261 B). A reader of the
  narrowed image alone cannot read them; that is what this fixture is for.
- **Three rows refused by the writer, named in the file:** `g1:vec-1100` (the writer's process traps: out-of-bounds at
  `0xffffffff` with memory at 2 GiB — the slab exhausted), `g1:list-mixed` (`walk: not portable — a list holding a
  collection`), `shape:4` `{:big 4294967296}` (`snapshot: a long outside int32 is not serializable`).
- **Landing A's own reader, over what it wrote** (`landing-a/read-back-landing-a.txt`, 2026-10-19 9:15 PM ET): network
  atoms 17/23, broker state 2/7, disk domain 1/1. Every failure is EVK-6's fault — a vector holding a collection, read
  by a fresh reader, throws `IllegalStateException "block <eight slab addresses> is not resident"` (the slot read from
  the wrong memory in the kernel's block tier). The rows are complete and every address verifies; the reader is what
  fails, which is what EM6 replaces.
- **Not sealed with main's committed builder at `281b20e73`.** That builder (`4fdc2474…`, the Branch A declare-fix
  landing) was chained from `2c0f96ab`, which predates the narrowed seal and MD-2: it cuts 256-byte-slot images while
  main's `vs.net.walk` reads the narrowed offsets, so its writer uploads no block below a top-level map's root (every
  nested row read back `Blob fetch failed … 404`), and `vs.core/rt-check-canonical` is unresolved in it.
  `check-artifact-freshness` reads STALE there. Landing A's builder with landing A's library is self-consistent.
