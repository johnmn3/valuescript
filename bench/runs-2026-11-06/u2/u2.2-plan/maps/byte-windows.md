# F4 — byte windows: rows F4 (`bw_root`, program_runtime.vs) and the byte-window part of OP68

*Read-only plan at HEAD `11b29751fb3a` on `claude/vs-1brc-o4c` (ls-remote verified). Every line
number below is a HEAD line I read. Sources: `U2.2-CHANGES.md` §1c F4 + §1b OP68; the closing brief
`docs/vs-in-vs/closing-briefs/c-speed-unit2-transducer-core.md` (byte sources §2.2, the vanilla walk
§2.4/U2.2, the port list); `vs/bench/runs-2026-11-05/cspeed/PLAN.md` §2.C F4 (:339-358), the
pre-pass/emitter table (:62-63) and C-1.4 (:404); `HANDOFF.md` + `U2.1-RESULT.md` §3 lessons
(core spellings inside vs.core, forward declares + `tools/preflight-mint.py` before a mint, a `try`
in core.vs lowers into lifted closures, verify a fix on a real pair). Sibling format: the banked
TUP and LV results in `u2.2-plan/u22-lane-plan.journal.partial.jsonl`.*

**What F4 is.** Inside fused arm (a) only, a string is not walked as a value but as a **window**:
three i64 locals `[base ws we]` over a STRING_LEAF's bytes (brief §2.2 "Byte sources"; PLAN §2.C F4).
`bw_root` is the kernel IR pre-pass that performs the rewrites; it lives in
`vs/src/vs/kernel/wasm/program_runtime.vs` (87,566 lines at HEAD), in `clobox`'s pipeline.
A window becomes a real STRING_LEAF only when it escapes (a map key, `str`, a return, a store) —
that materialisation is core's `bw-view`, and removing it where the window does not escape is the
point of the row (core.vs:16289's own comment: "F4 (Unit 2) removes it where the window does not
escape").

**Drift check — the change-list description against HEAD.** The §1c row still matches PLAN §2.C
word for word, but the before-state at HEAD is not the brief's:

- `bw_root` **does not exist**. No window machinery exists in the port's pre-pass at all
  (`grep window` over program_runtime.vs finds only unrelated prose). F4 is a new pre-pass, not an
  edit of an existing one.
- `rt-text-ascii-base` **does not exist**. The INDEX WORD machinery it reads is present but at
  different lines than PLAN cites (PLAN: program_runtime.vs:86205-86210, 86595-86620 — at HEAD
  those regions are var machinery and WASI scratch). HEAD: the section is :86469-87033.
- `VS_F4` **exists nowhere** — no switch, no reader, no plumbing in any source file at HEAD
  (the §1e GUEST_SWITCHES row is the tooling reader's; see D1).
- OP68's port half **already exists**: `pm_addr` {:27918} exports `prog:vs.core/rt-addr`. The JIT
  half does not: op 68 is unassigned in jit_wasm.vs (ops 65/66 F3d, 67 F3h at :3521-3522).
- Unit 1 already landed the port's **LEAF FAST PATHS** (`leaf_addr`, `$lf_find`, `cs_find`,
  :23730-23810), which the change list never mentions: a bounded SWAR scan and a guarded leaf
  admission exist as *callable port forms*. F4's fused-loop scan is a second, inline site (D2).

## Rows

| id | files / forms (HEAD lines) | design | test | validate_in |
|---|---|---|---|---|
| F4-0 the pass itself | program_runtime.vs `clobox` :15991 — `(il_root root)` at :16001, `(sv_walk hold)` next; `iltmpl` :15984 also calls `il_root` :15986 | A new pre-pass `bw_root` inserted in clobox's pipeline in PLAN's order (:62: THE INLINER, then F3e's unique-slot pass, then F2, then F4) — i.e. after `(il_root root)` and before `sv_walk`. None of F3e/F2/F4 exists at HEAD, so the insertion is one of three sibling insertions into this single form (collision C1). Whether iltmpl's inliner-only path also gains the pass is part of D1: iltmpl's contract is "the inliner and nothing else" (:15978-15980), so on the text, no. | probe pair 1 gate (build order §2.3): `VS_RUNG=why` on arm (a) — any reason other than F5's missing table joins the list before F5 is written | probe-pair |
| F4-1 the window + the door | leaf layout: kernel/wasm/string.vs:10-24 (length i32 @+16, index word i32 @+20, bytes @+24; largest leaf payload 10,216 B); the door's existing admission: `leaf_addr` :23738 (CID check + one guarded read via `pg_string_byte_at`, then direct reads under one pin, `pm_enter`/`pm_unpin` in `cs_find` :23793) | A window is `[base ws we]`, three i64 locals; `base` = the leaf's byte address (leaf + 24). The door test needs only a STRING_LEAF, not ASCII, for index-of / subs / first-= / parse-long: an index found by matching an ASCII needle, used only as `subs` bounds on the same string and moved only ±1 past that needle, is byte-exact on any UTF-8 text (PLAN :349). `count`, and any index that reaches user arithmetic, need the ASCII proof — that is F4-4's export. A rope or non-string fails the door and keeps the unfused form (leaf_addr answers 0 for exactly those). Whether the fused door reuses `leaf_addr`'s pin discipline is D6. | `bytewin_test`: door admits a leaf, refuses a rope and a non-string; the same program unfused (`VS_F4=0` shape / original form) answers identically | probe-pair |
| F4-2 the rewrites | the call shapes today: char rows `f1103j/k/l` (`rt-text-count` :22176, `rt-text-subs2` :22178, `rt-text-subs3` :22180) over `str_ccount` :22097 / `str_csub` :22144; byte path `cs_find` :23793 over `$lf_find` :23746 | Over a window source, bw_root rewrites (PLAN :341-347): `count` → `we - ws` (under the ASCII proof, F4-4); `str/index-of` with a one-byte needle → the scan (F4-2a); `subs` → a narrower window `[base, ws+b, ws+e)`; `(= (first w) \c)` → a byte compare at `ws`; `parse-long` whose only consumer is arithmetic → a byte loop into an unboxed i64 (the WINDOW PHI sign window of F4-3 is its vanilla shape); `.charCodeAt` → the byte at `ws+i` under the ASCII proof; `=` against a string literal → length + word compares over the window. Every other use materialises (core `bw-view` :16289). | `bytewin_test`: each rewrite against its unfused answer on ASCII **and multibyte** fixtures (the door's byte-exactness claim is the risky one — brief :1517's multibyte fixture), incl. an index used only as subs bounds ±1 and an index that reaches arithmetic (must take the ASCII arm or refuse) | probe-pair |
| F4-2a the scan | existing callable form: `$lf_find` :23746 — 8-byte SWAR (has-zero-byte), loads bounded inside `[a, a+n)`, byte tail, lowest set bit extracted **without ctz** (:23761: "the DSL has none"). Emitter precedent: jit_wasm.vs:4886-4887 emits `i64.ctz` for `Long/numberOfTrailingZeros` | PLAN gives the fused loop an **inline** scan "8 bytes at a time with SWAR, using the ctz op" (brief §2.2: "an inline scan"; PLAN :63 puts "SWAR inside F4's scans" in the **emitter** row, jit_wasm.vs + wasm/backend.vs twin). The change list's §1b has no scan row — OP68 is the only F4-adjacent emitter row. Which of the two sites the fused arm gets, and who owns the codegen, is D2; the final-word discipline (mask vs lf_find's bound) is D3. The string-leaf window needs no short-read masking of the file-range kind (that staleness is U2.4's source, brief §2.2); it needs loads that never decide on bytes past `we`. | `bytewin_test`: needle at the window's last byte, needle past `we` that occurs later in the leaf (must not be found), empty window, window of length < 8 | probe-pair |
| F4-3 WINDOW PHI | vanilla's shape: `vs/bench/1brc/vanilla_1brc.vs:19-20` — `s (if neg (subs s 1) s)` (brief §2.4 step 3: "a WINDOW PHI for the sign") | An `if` whose arms are windows is itself a window: the merge is a phi over `ws`/`we` (base is arm-invariant — both arms window the same leaf; an `if` whose arms window *different* leaves is not a window and keeps the unfused form). This is what lets `parse-tenths`' sign handling stay fused. | `bytewin_test`: the vanilla sign shape fused (assert no materialisation: the probe pair's why/arm checks), `"+5"` and `"-5"` rows | probe-pair |
| F4-4 `rt-text-ascii-base` (new export) | INDEX WORD section :86469-87033: states comment :86481-86490 (0 unclassified · 1 all-ASCII · (c<<2)\|2 non-ASCII, c chars · 3 building · ≥65536 a 'cpix' table); `six_leafp` :86493; `six_class` :86498 (atomic load first: `kernel/ks_atomic_load32 (wasm/+ s 20)`); its read-path callers gate on size: `str_ccount` :22101-22102 calls it only past 10,216 B; the builder-side publisher (V17) :86864-86883. New export lands beside the rt-text rows :22176-22184 or in this section — D5 | **Read-only** (PLAN :350-353): an atomic load of the word @+20 and nothing else — never classify, never CAS, never write. Word = 1 → answer the byte base (leaf + 24): the leaf is proven ASCII, so `count` = length and indices are byte indices. Any other word (0, (c<<2)\|2, 3, a table) → answer 0 and the door falls back to the generic path. For a big leaf it reads the INDEX WORD with an atomic load and never writes it; a leaf of 10,216 B or less is always scanned and its word never read (PLAN :353; string.vs:19-24 is why 10,216: the largest sized class is 10240 − 24). It exists so the fused path can take the ASCII arm without paying for — or publishing — a classification. Contrast `six_class`, which *computes* a classification on a 0 word: ascii-base must not. | `bytewin_test`: ascii-base on a classified-ASCII big leaf (answers base), on an unclassified big leaf (answers 0 **and the word is still 0 after the call** — the read-only pin), on a non-ASCII-classified leaf (0), on a small leaf (per D5's answer); PLAN C-1.3's deftest (:403) — a reused small block whose stale word is 1 over non-ASCII bytes (the hazard the INDEX WORD header names at :86478-86480: a reused block's stale word "would read as a count") must not be admitted by the door; `scripts/dsl-port-gate program-runtime` prints EMITTED with `rt-text-ascii-base` among the exports (TUP-1's gate shape) | both |
| F4-5 the slow paths | precedent in the port: `rt-text-subs3` :22180-22183 throws the JDK NPE class (`cls_npe`) on a nil end; scope machinery: `kernel/tally_scope_open` import :514, `pg_scope_open` export `leg:r.so` :27750 ("the form's scope opens") | (i) **The nil index.** `index-of` not-found passes `nil` to the slow call, so the exception is an NPE (PLAN :356) — the rewrite must pass the nil through to the unfused call, never clamp it, trap early, or answer -1-as-index. (ii) **The scoped slow arm.** The slow arm that *continues* the loop (inputs like `"+5"` or leading zeros, PLAN :357) is wrapped in an explicit scope open and close, so the loop's scope elision (F3a) stays sound: the pre-pass emits the explicit scope pair around that arm rather than letting the arm's allocations ride the elided loop scope. | `bytewin_test`: subs over a not-found index throws NPE (the class, as printed); PLAN C-1.4's deftest — `"+5"` rows through an elided loop, counting allocator events | probe-pair |
| F4-6 F5's key reads on a window | PLAN :358: "F5's key reads go through two primitives, `key-base` and `key-len`. F4 lowers them on a window; otherwise they read the leaf." F5's rows: §1a F5a (`agg-walk-form`, macros.vs), §1c F5p (`vs.ThreadUnsafePscr/*`, the FRAME check) | bw_root recognises `key-base` / `key-len` over a window source and lowers them to `ws` / `we - ws`; over any other source they keep their leaf read. This is the seam that lets the F5 probe hash the name window without materialising it (brief §2.4 step 5: "The name window is hashed, then ctrl, h32 and length are compared"). The primitives' definition site is not named in any F4/F5 row — D4. | `pscr_agg_test` (F5's test, per §1a/§1c): a fused aggregation whose key is a window; the same key materialised answers the same table | probe-pair |
| OP68 (byte-window part only) | port half exists: `pm_addr` :27918, export `prog:vs.core/rt-addr`, body `(cbox_i32 x)` — "x's slab offset as a number (a raw scalar answers itself)" :27916. Its window use today: macros.vs:3081 (Unit 1's arm-1 comment) — "the leaf's byte base computed once at loop entry, `(long (+ (vs.core/rt-addr leaf) 24))`", and the emitted call at macros.vs:3196. JIT op table at HEAD: recognition jit_wasm.vs:3521 (ops 65/66) / :3522 (op 67), static type fold :3673-3674, emitter dispatch :4959-4960, `w5-emit-rung-length` :5130; twin: wasm/backend.vs:1239 (`d-rung-length`) | Op 68 makes `rt-addr` a rung op: an unboxed i64 address with no call and no box — the window's `base` in the fused loop, where today arm 1 pays a boxed port call per defn entry. Work: recognition + type fold (an address is always a long, the op-67 shape) + emitter in jit_wasm.vs mirroring op 67's three sites, and the same three in the backend.vs twin, kept form-for-form (PLAN :63). The row's other two items are not F4's: `int?` of a guarded parameter folds to true (F3f's family) and `VS_F5_TRACE` (F5's switch) — named here so the planner does not strand them. | `bytewin_test` (the change list names it for OP68), `pscr_agg_test` | probe-pair |

## Collisions (for the planner)

- **C1 — `clobox` (program_runtime.vs:15991) is one form with three owners.** F3e's IR half (§1b),
  F2's `sr_root` (§1c) and F4's `bw_root` (§1c) all insert pre-passes into it, in PLAN's fixed order
  (inliner → F3e → F2 → F4, PLAN :62). No two of these lanes can edit clobox concurrently; the
  planner must sequence the three insertions or give clobox to one lane. `iltmpl` :15984 shares
  `il_root` and is explicitly inliner-only.
- **C2 — ARM arm (a) (macros.vs, the CF/ARM reader's row) ⇄ bw_root: the recognition contract.**
  ARM replaces `auto-walk-fold`'s three arms with the source-arm table; arm (a) is "byte window
  (string leaf, line view; U2.4's file range)". The shapes ARM emits over a byte source are exactly
  the shapes bw_root must rewrite (F4-2's set) — if ARM emits a spelling outside that set, the fused
  defn silently keeps a call or a materialisation. Unit 1's before-state is concrete: the arm-1
  helper comment (macros.vs:3078-3088) and its `bw-view` call (macros.vs:3196) are what F4 removes.
  The two readers' rows must freeze one shared list of arm-(a) spellings.
- **C3 — the line view (LV/LVp/SPL) shares the leaf and the line rule.** Inside arm (a), a line
  view's lines *are* F4 windows `[base lo hi]` over the same STRING_LEAF (brief §2.2:
  "`split-lines` inside a fused arm is a byte-window transducer… Output: line windows
  `[base lo hi]`"). The line rule itself is core's: `line-range-eol` :16292 / `line-range-line`
  :16296 walk the leaf through `rt-str-find`, which lands on the port's `cs_find`/`$lf_find`
  (F4-2a's callable form) — LV's SPL row and F4's scan must agree on where one line ends
  (cs_split, crlf 1, over [lo, lim), per the LV plan). LVp's port sites (seqkind kind 5) sit in the
  same port file as F4's text rows but on disjoint forms; both areas add exports the port gate
  checks. LV-0's representation decision (frame vs slab struct) decides what LVp's `seqat` reads;
  it does not change F4's window, which is over the leaf, not over the view.
- **C4 — F5 (F5a/F5p): `key-base`/`key-len` (F4-6) and OP68's `VS_F5_TRACE`.** F4 lowers F5's key
  primitives on a window; F5's table is what the fused arm exists to feed. Probe pair 1 reads
  `VS_RUNG=why` on arm (a) and expects F5's missing table to be the *only* remaining reason
  (build order §2.3) — so F4's landing is gated on that read naming nothing else.
- **C5 — F2 scalar replacement runs before F4 in the pipeline and touches the same locals.**
  Brief §2.4 step 4-5: `[name t]` is scalar-replaced (F2) and *name* is an F4 window hashed by
  F5's probe. bw_root's window locals must survive sr_root's scalar replacement as three i64
  locals, not be re-boxed into a vector — the two designs meet on the fused defn's local set.
- **C6 — the emitter (jit_wasm.vs + wasm/backend.vs) has no scan row.** PLAN :63 assigns "SWAR
  inside F4's scans" to the emitter; U2.2-CHANGES §1b lists only F2/F3e/F3r'/OP68/WHY for that
  file pair. If D2 answers "inline", a row exists that the frozen list does not name (a rule-22
  miss to record, per the TUP plan's freeze discipline). OP68's twin work (both files, three
  sites each) is in the same files.
- **C7 — tooling (§1e, not this area): `VS_F4` in `GUEST_SWITCHES`** (vs/scripts/vs-wasm-leg:1557)
  and the cache key's switches line (:2512). The brief's warning stands: without it every new
  switch reaches no guest (Unit 1 measured exactly that defect). F4's probe-pair reads depend on
  the switch arriving.
- **C8 — TUP (same port file, disjoint forms, shared gates).** TUP's rows are the sst/seqkind
  region; F4's are clobox + the text/INDEX-WORD regions. No form is shared, but both add port
  exports verified by `scripts/dsl-port-gate`, both mint with the port records (build order §2.2),
  and F4 rides probe pair 1 while TUP rides probe pair 2 — a port breakage found in pair 1 is
  F4's to name before TUP's pair starts.

## Open decisions (named, not decided)

- **D1 — what gates `bw_root`: where does `VS_F4` act?** Options: (a) the pre-pass is
  unconditional, like THE INLINER beside it (no switch is read anywhere in program_runtime.vs at
  HEAD — zero `VS_` strings in the file; `il_root` is unconditional); (b) the switch is read on
  the compiler side (jit_wasm's `w5-f3-read-mask` pattern, jit_wasm.vs:2164-2185, `System/getenv`)
  and the port pass is always on, with the *rewrites'* products gated by the shapes ARM emits;
  (c) a new in-kernel env read in the port (no precedent found in the file). Evidence: PLAN :738
  lists `VS_F4` among the guest switches and §1e plumbs it through vs-wasm-leg; the §1c F4 row
  names no switch. The done bar's A/B reads (`VS_F4=0` shape) need *some* off position.
- **D2 — the fused scan: port call or emitter inline?** Options: (a) bw_root rewrites index-of
  to a call on the existing `$lf_find` (:23746; bounded loads, no-ctz bit extraction at :23761) —
  no emitter work, but a call per scan inside the fused loop, against the brief's "one call-free
  loop" (§2.4 step 4); (b) the emitter inlines the scan with `i64.ctz` (an emitted op the JIT
  already has, jit_wasm.vs:4886-4887) per PLAN :63 and the brief's "inline scan… using the ctz
  op" — needs the unlisted emitter row of C6. Evidence: PLAN assigns the scans' SWAR to the
  emitter; the change list, which governs, names no such row.
- **D3 — the inline scan's final-word discipline.** Options: (a) mask the last word to the
  valid length (PLAN's rule, stated at :347 for the file-range source: "Every SWAR load is
  masked to the window's valid length"); (b) `$lf_find`'s bound discipline (load only when
  `i + 8 ≤ n`, byte tail) — never loads past the end at all. For a leaf window both are sound;
  they differ in code size and in which existing proof a reviewer re-checks. PLAN's sentence is
  in the U2.4 source's paragraph; the leaf source's own paragraph does not restate it.
- **D4 — where do `key-base` and `key-len` live?** PLAN :358 names the primitives; no row in
  §1a/§1c names their definition site (core.vs beside `bw-view`? a port export? a macros-side
  recognition with no definition at all — pure rewrite targets?). F4-6's lowering differs by the
  answer: a port export is recognised in bw_root like the rt-text rows; a core defn is recognised
  at the ARM/CF layer instead.
- **D5 — `rt-text-ascii-base`: placement and the small-leaf arm.** Placement options: beside the
  rt-text rows (:22176) or inside the INDEX WORD section (:86469, where its subject lives — the
  section header notes it was "appended after every function the module had, so no function index
  moves", which argues for the section). Small-leaf arm: PLAN says a leaf ≤ 10,216 B "is always
  scanned, and its word is never read" — and C-1.3 (:403) names why: a reused small block can
  carry a **stale word** (a stale 1 over non-ASCII bytes would falsely prove ASCII; the INDEX
  WORD header at :86478-86480 records the same hazard). Options: (a) ascii-base itself scans
  small leaves (a scan writes nothing, so read-only still holds) and answers base-or-0;
  (b) ascii-base answers
  0 for small leaves and the door's small-leaf path scans inline, as `six_class`'s callers do
  today (gate at :22101). The bytewin_test rows differ by the answer.
- **D6 — does the fused door reuse `leaf_addr`'s pin discipline?** `leaf_addr` (:23738) admits a
  leaf with one guarded read, and `cs_find` reads under one pin (`pm_enter`/`pm_unpin`). The
  fused loop computes its base once at entry (macros.vs:3081) and then reads bytes directly for
  the whole slice. Options: (a) the door *is* `leaf_addr` — the fused defn calls it (or its IR
  equivalent) at entry and holds the pin across the loop, the port's existing discipline;
  (b) bw_root emits its own admission (CID + length checks inline) under the frame's existing
  pin, since the F5 frame already pins its region. Evidence: the arm-1 comment names the base
  computation but no pin; PLAN's rule-12 notes (brief §2.2) forbid naming the window in any
  slot, which is about escape, not pinning. A reviewer will ask; the plan should not guess.
