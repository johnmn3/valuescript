# c12 strings: the headroom census

2026-12-27, 4:09–4:40 PM ET. The census the perf mailbox has owed since 2026-11-25 (`MAILBOX.md` on `grok/1brc-mailbox`,
HANDOFF 01:38 ET, ASK 11:31 ET). Measurement only: no compiler, kernel or library source is changed.

- **Tree and builder:** main `958fa00a9e2`, shipped pair `7b174cfe60108016`. The brief's builder `a1e26109de831770` is
  2026-11-24's; its rows are in `test/perf/museum/results.tsv` and are quoted below as history.
- **Tools:** native engine from the pinned pack, bash 5.2.21, OpenJDK 21.0.13.1, a 4-core Linux box.
- **Settings:** `VS_F6=0`, one worker, the museum's own. Allocations are the measure. Other jobs ran beside these, so no
  museum time here is a timing claim.

## Catalog, floor, prize

Allocations a unit. Every hash equals `test/perf/museum/refs.tsv`.

| probe | size | 11-24 `a1e26109` | today | hand floor | prize |
| --- | --- | --- | --- | --- | --- |
| str_join_build | s | 160.00 | 143.47 | 6.34 | 137.1 |
| str_join_build | m | 181.62 | 165.15 | 9.66 | 155.5 |
| split_parse | s | 68.60 | 42.91 | 13.79 | 29.1 |
| split_parse | m | 70.80 | 45.01 | 14.60 | 30.4 |
| format_pad | s | 203.19 | 185.39 | 2.15 | 183.2 |
| format_pad | m | 208.80 | 190.26 | 2.01 | 188.3 |

c12 is not thin. The floors are `floor_*.vs`:

- **str_join_build:** one flat `str` a line, a transient vector, one `str/join`. It upper-cases only the 40 characters
  printed.
- **split_parse:** one byte array scanned in place. It indexes the sums by the key's digit, which is knowledge of this probe
  and not something a compiler would find. It is the best hand version measured, not a proven minimum: what its 14 a unit
  are is not attributed.
- **format_pad:** each row written into one reused byte array; only the last becomes a string.

## Where the allocations go

`stages.vs` (n = 20,000), `stages_join.vs` (n = 50,000), `format_parse.vs` (n = 20,000), allocations a unit:

| probe | stage | allocations |
| --- | --- | --- |
| str_join_build | `str/upper-case` of the text (from the proof below) | 108.2 |
| | the lines, lazily mapped, through `apply str (interpose …)` | 34.25 |
| | the same lines through `str/join` | 10.61 |
| format_pad | the whole `format` of a row | 179.6 |
| | reading the format string alone, again on every call | 81.0 |
| | `%08d` / `%-6s` / `%10.2f` / `%x`, each as its own call | 53 / 38 / 75 / 29 |
| split_parse | `str/split kv #"="` | 19.0 |
| | `reduce` with `update`, `fnil`, `parse-long` | 10.3 |
| | the pair's `str` | 4.0 |
| | `str/split text #";"` | 1.25 |

In `stages.txt` the `str/upper-case` row reads 26.29 a unit over split_parse's text, which is 7.39 characters a unit: 3.6
allocations a character.

## The worked idea: upper-case and lower-case of an ASCII string

- **Site:** `prog-h-cs-case`, `src/vs/core.vs:16929`, behind `char-upper-case` and `char-lower-case`. For every character it
  makes a substring of up to four bytes, a char and the converted char.
- **Rewrite:** when the string's character count equals its byte count it is all ASCII, and the kernel's byte row
  (`prog:clojure.string/upper-case`, which the language's own namespaces already use) gives the same answer in one string.
- **Fallback:** any non-ASCII character keeps today's walk, `ß` → `SS` included.
- **Proof** (`idea_ascii_upper.vs`, the probe as written with that test in front, no compiler change): s 143.47 → 35.27
  (−75 %), m 165.15 → 42.90 (−74 %), both hashes equal.
- **Not done:** the change itself. It needs a landing, a `lower-case` test and the full museum before and after.

**The next one, format_pad:** `prog-h-fmt-run` (`src/vs/core.vs`) parses its format string on every call, 81 of 179
allocations. A literal format string's parse cannot change, so it could be made once a site. This is an upper bound read from
one stage, not a proof.

## Defects met

1. **`(String. bytes off len charset)` copies the bytes into a persistent vector** (`src/java/lang/String.vs:307`, and the
   other byte[] arities). `string_ctor_trap.vs`, main `958fa00a9e2`, fresh process: at n = 50,000 it costs 347.8 allocations
   a unit, more than the probe it was meant to undercut. At n = 500,000 (a 20 MB array) it runs out of slab and traps, rc 134:
   `no memory left in the slab, building a vector`, under `java.lang.String/new-string` → `prog--vec--1`. Not fixed here.
2. **The museum's nine socket probes could not start** (c03, c04, c06, c21): `test/perf/museum/lib/harness.sh` named
   `term/hosts/wasmtime/vs-term`, which moved to `src/term/` in the 2026-12-04 cleanup. The path is fixed in this commit.
   `event_writes` s now runs with its reference hash, 300.59 allocations a unit; the other eight were not run.

## c19, measured in the same run

Boxed doubles are gone from two of three probes: leibniz_pi 5.50 → 78 allocations in the whole run, kahan_mean_var 10.01 → 138
in the whole run, trapezoid 21.17 → 7.00 a unit.

## The scoreboard

`vs bench --runs 3`, alone on the box (`raw/board.txt`; load 2.5 at the start, falling):

- **Headline:** geomean VS ÷ JVM **×0.184**, 31 rows, answers 31/31.
- **Stored rows:** **×35.9** (map2 ×40.3, vec2 ×39.7, record ×28.9), answers 3/3.
- **Slowest headline rows:** str-concat ×2.4, vec-assoc ×1.7, aset-long ×1.5, map-get-int ×1.5, record-field ×1.4.

The handoff prompt's ×0.99 does not reproduce here. Its "stored-array put ×75.5" and "triangular-mul ×0.005" name no row of
this board or the museum. The ×75.5 in the tree is `vec-nth` in `docs/perf-research/GEOMEAN-LEVERS.md`; that row now reads
×0.739.

## Corrections to the earlier bank

`specs/perf-worker/PROGRESS.md` on `perf-worker/c12-census-z` lists 182 / 71 / 209 as size s; they are the size m rows. Its first
"refs" hash, `e3b0c44298fc1c14`, is the hash of empty input. The hashes in its last line are the right ones.
