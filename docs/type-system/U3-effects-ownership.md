# Unit 3 — effects and ownership

Written 2026-12-11, 10–11 AM ET, from valuescript main `73cc31ba0f2` (branch `claude/brave-babbage-fnyrq0`). Every
file:line below was read at that commit. The shipped pair's manifest names source `eab63e12d4e`
(`src/vs/kernel/wasm/valuescript.manifest.json`, `sourceCommit`); `git merge-base --is-ancestor 869cd8364c7
eab63e12d4e` succeeds, so ESC's remediation G1–G3 is in the shipped pair (VERIFIED). Unit 1's spec
(`docs/type-system/U1-types-as-facts.md`) was not present when this was written; §6 names exactly what this unit
needs from it.

**Amended 2026-12-11, 2:30–3:15 PM ET, on main `118cc688a50`, before any source edit** (step 1): §5 now holds the rows
measured on the shipped pair and the expected delta of each, from `docs/receipts/2026-12-11-type-system-u3/`. Four
things changed with them. Step 8's THE STATE VECTOR is replaced by THE OWNED CELL: written by hand as specified, the
state vector allocates 18 times what modi's shape allocates today (receipt §3). The frame-local rows v1 / v7 / mb7 and
the scoreboard's vec-conj / map-assoc / vec-assoc are already in place on the shipped pair, so they are rows to hold,
not rows to move. Step 6 has no red row: its two deftests pass on the shipped pair. And §2.2's bottom result is "no
result yet", not `:fresh` (the fixed point the u3 test pins needs it). The effect row's and the summary's names are
unchanged.

**Amended 2026-12-11, 3:50–5:00 PM ET, with steps 2 and 3's source** (branch `ts/unit-3`): the U3 section is in
`src/vs/analyzer.vs` at lines 7550–9504, after F1's gate. Every analyzer.vs line this spec cites past :7549 was read
before the section went in and now sits 1,955 lines lower. §2.6 says how the section reads a body, §3 steps 2 to 5
say what is in the source and what waits, §5 has the inference's measured cost, and receipt §9 to §13 hold the runs.
Three things changed from the text as first written. `eo-note-def!` is not yet called from `vs-def-core`: the call
joins the probe pair's change list with step 4 (§3 step 2 says why). The purity table of `u3_effect_rows_test.vs`
is compared with F1's gate, `f1-purity`, not with `vs.macros/inferPurity`, which traps on the shipped pair (receipt
§9); its deftest is `the-gates-answers-are-reproduced`. And the intrinsic roster starts with twelve rows (§3 step 2).
The effect row's and the summary's names are unchanged.

**Amended 2026-12-11, 6:40–6:50 PM ET** (branch `ts/unit-3`, source only: the coordinator's 6:20 PM ET order holds
`vs build` until main carries `4329607cdf1`): the intrinsic roster has 43 rows, not twelve (§3 step 2). The 31 new
rows are the builders (`reader-accum-new` / `-push`, `make-list`, `make-vector`), the symbol constructors, the string
leaves that answer a block, `js-nth` / `polymorphic-nth` / `js-length` and the list / vector / set tests, each
declared from the kernel body its row names (receipt §14 has the table). `eo-intrinsic-call` is gone: a rostered leaf
is read by `eo-class-call`, the code a core fn of that class takes, and a bare call is read through its own
namespace's spelling (`eo-bare-class`). The section is analyzer.vs:7550-9524, so a line this spec cites past :7549
now sits 1,975 lines lower. `the-intrinsic-roster` has 13 assertions; the three files' 175 pass in the dev-image
session (receipt §14). §5's cost table is re-measured, and the cost question §5 left open is answered: in the
session 77% of the edited analyzer.vs's wall was the byte compare's stand-in. The effect row's and the summary's
names are unchanged.

**Amended 2026-12-11, 6:50–7:00 PM ET** (source only, as above): two additions to step 2. A rostered qualified leaf
passed as a fn value (`(mapv vs.form-runtime/formCount fs)`) is read by its row (`eo-call-unk`), as a bare one
already was; and the bare spelling is pinned by a deftest of its own, `a-bare-leaf-reads-its-namespaces-row`, which
notes a definition in `vs.analyzer` through `eo-note-top!` and reads it back through `eo-summary-of`. The section is
analyzer.vs:7550-9530, so a line this spec cites past :7549 now sits 1,981 lines lower. With them the three test
files' 181 assertions pass in the dev-image session (receipt §15), and the scans of §5 read the same.

**Amended 2026-12-11, 8:55 PM ET**: the coordinator's harvest fix is merged into `ts/unit-3` (56be4a53352, pair
f4717ea8c7e38ecb), and the harvest of the section's 210 records is red for a reason outside this unit: on that pair
the harvest session runs out of its 2 GiB slab partway through `analyzer.vs`, and main's own `analyzer.vs` with one
form touched fails the same way (receipt §16). The cause is boot.vs's (`ses_span_ins` claims a 1 MiB region at
every bare defn); the coordinator's fix 9b5183930c2 lands in a pair, and this branch does not harvest analyzer.vs
until it has. No record of the section is committed; §3 step 2's status is otherwise unchanged.

**Amended 2026-12-11, 9:05 PM ET** (source only; no harvest, as above): core.vs's kernel rows join the intrinsic
roster, which has 67 rows, not 43 (§3 step 2). The 24 new rows are `vs.core/` spellings, each the body of the
kernel's `prog:vs.core/` export of that name, and a new class appears in the roster: 17, `apply`'s reading, for
`rt-call1` / `-2` / `-3`. Expected before the run, from the scan's per-name counts of core.vs (receipt §14's run,
13,902 unknown calls, 1,030 names): the 24 names account for 6,607 of those calls, so core.vs's unknown calls fall
by up to that many when the file is scanned in its own namespace (the 43-row scans read it as `on.core`, where a
bare `rt-nil` finds no `vs.core/` row; the before figure is re-measured as `vs.core`). Measured in the dev-image
session (receipt §17, 9:09:46–9:27:46 PM ET): 13,894 → 7,284, a fall of 6,610 — the bound ran low by three, since
it counted only the 23 names in the printed top 30 (`rt-call3` was the 24th); entries holding `any` 2,730 → 2,622 of
2,837, projecting "pure" 106 → 203; the three test files' 192 assertions pass. The section is analyzer.vs:7550-9551,
so a line this spec cites past :7549 now sits 2,002 lines lower.

**Amended 2026-12-11, 9:30 PM ET** (source only; no harvest): reader.vs's cursor leaves join the roster, which has
79 rows (§3 step 2). The cursor's position, line and column are moved in place (`runtime_cursor_advance`: "MUTATES
pos/line/col IN PLACE"), which is §2.1's "a `^:mutable` field's `set!`": a cursor leaf reads or writes the cell its
first argument is. Five readings join `eo-class-call` for them (intrinsic rows only: 23–26, the cell read or moved
with a scalar or a new block out; 27, an error built and thrown), and `make-reader` is class 16, a cell, so a reader
a frame makes and keeps masks its moves (§2.1). Expected before the run, from §14's reader.vs scan (417 unknown
calls; its top 14 printed): the calls fall by at least 247, the seven of these names it prints (`cursor-pos` 62,
`cursor-peek-byte` 55, `cursor-advance-byte` 54, `reader-error!` 41, `cursor-slice` 22, `cursor-advance` 7,
`cursor-at-end?` 6), plus the unprinted calls of the other five; the entries those calls made `any` become impure
(a cell read or write), not pure, so "pure" is not expected to rise with them. Measured in the dev-image session
(receipt §18, 9:33:13–9:40:23 PM ET): 417 → 160, a fall of 257, inside the bound (all twelve names left the list);
entries holding `any` 77 → 57 of 115, "pure" 24 → 24; analyzer.vs 4,460 → 4,438 and macros.vs 173 → 172 by their own
`vs.reader/` calls, core.vs unchanged; the three test files' 199 assertions pass. The section is
analyzer.vs:7550-9588, so a line this spec cites past :7549 now sits 2,039 lines lower.

**Amended 2026-12-11, 9:43 PM ET** (source only; no harvest): a second batch of core.vs's kernel rows, 17 more, so
the roster has 96 rows (§3 step 2): the top of core.vs's remaining list, each from its `prog:vs.core/` export.
Expected before the run, from receipt §17's after list (core.vs read as `vs.core`, 7,284 unknown calls): the 17
names account for 1,052 of them (`num-mul` 77, `rt-seqkind` 76, `rt-hof-len` 75, `rt-seqn` 74, `rt-accvec` 70,
`rt-str?` 69, `rt-num` 66, `rt-str-find` 66, `rt-num?` 63, `rt-mksym2` 57, `num-lt` 56, `rt-text?` 54, `num-band` 54,
`rt-floor-div` 51, `rt-call0` 49, `num-sub` 48, `rt-lazy?` 47), so the calls fall by about that many, net of what
the new readings walk. Three names of that list are not rows, by the rule `num-equals` set: a body that can run
program code (`rt-str1`, `rt-write`, `rt-items`). Measured in the dev-image session (receipt §19, 9:44:12–9:52:28
PM ET): 7,284 → 6,228, a fall of 1,056 (the 17 names' 1,052 and a net 4 elsewhere); entries holding `any` 2,622 →
2,554 of 2,837, "pure" 203 → 267; the other three files unchanged; the three test files' 203 assertions pass. The
section is analyzer.vs:7550-9602, so a line this spec cites past :7549 now sits 2,053 lines lower.

**Amended 2026-12-11, 10:00 PM ET** (source only; no harvest; main `7624616a919` merged as `f3e87b710`): a third
batch, 9 rows, so the roster has 105 (§3 step 2). The order slipped once: the rows and their pins were written a few
minutes before this paragraph, but before any run. Expected before the run, from receipt §19's after list (core.vs
read as `vs.core`, 6,228 unknown calls): the 9 names account for 460 of them (`__vs-strConcat` 133, `rt-sym?` 46,
`rt-set?` 43, `num-ge` 43, `rt-atom-new` 41, `rt-seq-from` 40, `rt-char-of-code` 39, `rt-kw?` 38, `rt-list0` 37), so
about 5,768 remain, net of what the new readings walk. reader.vs's 160 falls by its 9 `vs.core/rt-char-of-code`
calls to about 151. macros.vs (172) and analyzer.vs (4,438) name none of the 9 in their printed lists, which the
session cuts at the smallest count shown (3 and 47), so they move by at most what sits below the cut. Two names of
the list are left out: `rt-struct-set-mut` (39) and `rt-acc-set` (42) write a field of their first argument in place
and store a value there, a reading no class has (§3 step 2). Measured in the dev-image session (receipt §20,
10:02:09–10:10:18 PM ET): core.vs fell by less than expected, 6,228 → 5,806, a fall of 422 against about 460. The 9
names left and account for the 460; other names rose by a net 38, which receipt §20 reads from the source as a loop's
fixed point taking more turns once a value is known (not isolated by a run). reader.vs 160 → 151, as expected;
macros.vs and analyzer.vs unchanged. Entries holding `any` 2,554 → 2,537 of 2,837, "pure" 267 → 284; the three test
files' 206 assertions pass. `__vs-strConcat` was listed below as a spelling with no binding until this batch; a
ground row binds it to `$scat` (receipt §20 has the correction). The section is analyzer.vs:7550-9608, so a line this
spec cites past :7549 now sits 2,059 lines lower.

**Amended 2026-12-11, 10:21 PM ET, before the source edit** (source only; no harvest): a fourth batch, 7 rows, so the
roster has 112 (§3 step 2). Expected before the run, from receipt §20's after list (core.vs read as `vs.core`, 5,806
unknown calls): six of the names account for 208 of them (`rt-cell-rest` 37, `rt-atom-peek` 36, `js-typeof` 34,
`rt-var?` 34, `rt-lix` 34, `num-addp` 33); the seventh, `rt-cell-first`, is below the printed cut (32), so it adds at
most 32 more. The fall is therefore about 208 to 240, less what other names rise as their loops take more turns
(receipt §20 measured a net 38 for the last batch); so about 5,566 to 5,600 remain. reader.vs (151), macros.vs (172)
and analyzer.vs (4,438) name none of the 7 in their printed lists; each moves by at most what sits below its cut. Not
rows: `rt-epoch-unpin` (33) leaves the thread's reader pin, a cell this vocabulary has no name for; `prog-h-class-name`
(41), `prog-h-iface-method` (33) and `prog-h-tuple?` (32) are core.vs `defn`s, most of whose calls stand above their
definitions (34, 28 and 26 by a text count; forward references, §2.1). Measured in the dev-image session (receipt
§21, 10:22:10–10:30:43 PM ET): 5,806 → 5,575, a fall of 231, inside the band; all 7 names left the list; the other
three files unchanged; entries holding `any` 2,537 → 2,530 of 2,837, "pure" 284 → 291; the three test files' 211
assertions pass. The section is analyzer.vs:7550-9616, so a line this spec cites past :7549 now sits 2,067 lines lower.

**Amended 2026-12-11, 10:33 PM ET, before the source edit** (source only; no harvest): a fifth batch, 35 rows, so the
roster has 147 (§3 step 2): 32 type tests and number operations that answer a scalar (class 1), `rt-acclist` (3),
`rt-ssub-r` and `rt-jstype` (6). Four of the names are in receipt §21's printed after list (`rt-ident?`, `num-subp`,
`num-mulp`, `num-shr`, 31 each: 124); the other 31 are below its cut, so at most 31 each. Their core.vs text calls sum
to 729; over the 19 names of batches 3 to 5 whose scan count is printed, the scan reads 1.156 calls per text call
(792 / 685). So the expected fall is about 833 (each unprinted name's text count × 1.156, capped at 31), at least
748 (the text counts, capped) and at most 1,085 (31 a name), less what other names rise: core.vs about 5,575 →
4,742 (4,490 to 4,827). analyzer.vs (4,438) calls `vs.core/rt-char?` 6, `vs.core/rt-nkind` 2 and
`vs.core/rt-text-count` 1 time by text, so it falls by about 9. macros.vs (172) calls `vs.core/rt-kvec?`, `rt-char?`
and `rt-str-byte-at` once each, so it falls by about 3. reader.vs (151) calls none of them. This run also counts each
of the 35 names in the before scan, so the receipt can give their exact counts. Left out:
`rt-atom-meta-get` (31) reads an atom's metadata map, a part of the atom that no class reads (class 12's `@` is its
value). Measured in the dev-image session (receipt §22, 10:34:26–10:43:33 PM ET): core.vs 5,575 → 4,753, a fall
of 822, inside the band and 11 under the point estimate. The 35 names, counted one by one in the same scan, read 820
calls before and 0 after. analyzer.vs 4,438 → 4,429 (9, as expected); macros.vs 172 → 170 (2, against 3); reader.vs
unchanged. Entries holding `any` 2,530 → 2,436 of 2,837, "pure" 291 → 385; the three test files' 215 assertions
pass. The section is analyzer.vs:7550-9633, so a line this spec cites past :7549 now sits 2,084 lines lower.

**Amended 2026-12-11, 10:47 PM ET, before the source edit** (source only; no harvest): a sixth batch, 5 rows and two
readings, so the roster has 152 (§3 step 2). `rt-struct-set-mut` and `rt-acc-set`, left out since §20, write a slot
of their first argument in place and store their third there. §2.2 counts a slot so written, on an argument the
callee does not return, as a cell reached from it: a write, with the stored value shared unless the block is one the
frame built. Two classes read them, with one arm in `eo-class-call`: class 28 answers the first argument
(`rt-struct-set-mut` answers the struct), class 29 the stored value (`rt-acc-set` answers it). Each is a cell write of
argument 1 (`eo-cell!` "w") and the value stored there (`eo-store!`, as `reset!` stores). With them come the struct
allocators `rt-struct-alloc` and `rt-struct-alloc-t` (class 6) and `rt-struct-shape` (class 1). A generated
constructor, `(let [s (rt-struct-alloc-t …)] (rt-struct-set-mut s 0 f0) … s)`, then reads as F1's gate reads it
(analyzer.vs:7131-7137, "pure"): an allocation, the writes masked because the struct is the frame's own and is
answered, the fields consumed into a fresh result. Expected before the run, from receipt §22's after list (4,753): the
two writes account for 81 (`rt-acc-set` 42, `rt-struct-set-mut` 39); `rt-struct-alloc-t` and `rt-struct-shape` are
below the cut, with 7 and 6 text calls (about 8 and 7 at §22's 1.156). So the fall is about 96 (at least 94, at most
145), less what other names rise: core.vs about 4,753 → 4,657. reader.vs, macros.vs and analyzer.vs make no call to
the five (macros.vs's two mentions are in comments), so they do not move. The effect row's and the summary's names
are unchanged. Measured in the dev-image session (receipt §23, 10:49:22–10:57:48 PM ET): core.vs 4,753 → 4,666, a
fall of 87, under the stated floor (the expectation was high by 9). The two writes read 81 → 0 and `rt-struct-shape`
6 → 0. `rt-struct-alloc-t` read 0 before: the scan driver registers a `declare`'s first name only, so its calls
resolved through F1's verdict roster, not as unknown calls (receipt §23). The other three files unchanged; entries
holding `any` 2,436 → 2,431, "pure" 385 → 386; the three test files' 218 assertions pass, the constructor's
`effect 2 alloc` · `own 2 c,c -> fresh` among them. The section is analyzer.vs:7550-9652, so a line this spec cites
past :7549 now sits 2,103 lines lower.

**Amended 2026-12-11, 11:05 PM ET, before the run** (step 3; source only): u5's report, routed by C (stamped 11:05 PM ET),
is fixed in `eo-bind` (`a6bd5c1aa`, §2.6 "A destructured name is a part"). Expected before the run, which loads HEAD's
`eo-bind` first and probes `param-use` on five shapes, then the fixed one:
- with HEAD's, if the report holds: `(fn [[k x]] x)` and `(fn [{:keys [a]}] a)` answer `:escapes`;
- with the fix: those two answer `:borrowed-read`, and `(fn [[k x :as all]] all)`, `(fn [{:keys [a] :as m}] m)` and
  `(fn [[k & r]] r)` answer `:escapes` both times.

The three test files' 223 assertions pass (218 and the five new). The four scans' figures do not move from receipt
§23's (a binding's value changes no callee's resolution).

**Amended 2026-12-11, 11:15 PM ET, before the second run** (step 3; source only): the first run (11:05:59–11:13:02 PM
ET, 425 s) measured HEAD's `eo-bind` answering `:escapes` on all five shapes, so the report holds. The fix answered
`(fn [[k x]] x)` `:borrowed-read` and `(fn [[k & r]] r)` `:escapes` as expected, and threw on the other three
(`name: not a string, symbol or keyword: #object[]`): `eo-pat-as` called `name` on a reader keyword, which the session
refuses; the section reads one with `.-name` (`eo-key-step`). Fixed in `62c9633ae`. Expected of the second run, which
loads the tree's section (analyzer.vs:7550-9688) with no old `eo-bind`: the fix's five answers above; 223 assertions
pass; the four scans as in §23 (core 4,666, reader 151, macros 170, analyzer 4,429), since the first run's scans
already went through the fixed `eo-bind` without reaching a keyword in a pattern. Measured (11:16:23–11:23:25 PM ET,
422 s; receipt §24): as expected on every line — `(fn [[k x]] x)` and `(fn [{:keys [a]}] a)` `:borrowed-read`, the
three others `:escapes`; 223 passed, 0 failed; the four scans equal §23's. The section is analyzer.vs:7550-9688.

**Amended 2026-12-11, 11:30 PM ET, before the source edit** (step 2; source only): a seventh batch of 35 rows, so the
roster has 187 (§3 step 2), each declared from the kernel body its export or ground row names (receipt §25). It
corrects this spec's "Not rows": `aget`, `alength` and `type-byte` were called spellings with no `prog:` export, but
ground rows bind them (`"aget"` → `$aget1`, `"alength"` → `$alen`, `"type-byte"` → `$k7tb`), the discriminator §20
used for `__vs-strConcat`. `aget` and `alength` are keyed `vs.core/`, since a program's `aget` is core.vs's
`prog--aget--2`, not the ground row; `type-byte` is an intern-table leaf and is keyed bare, as `form-count` is.
Expected before the run, from r13's scan (`aget` 123, `alength` 84, `type-byte` 44 readings) and the other 32 names'
169 text calls at §17's 1.156 readings a call, excluding the five whose calls read 0 already (`rt-int32?`, `rt-ns?`,
`rt-bin?`, `rt-array-map?`, `rt-fc`, the first names of their `declare`s, §23): core.vs's unknown calls fall by about
446, from 4,666 to about 4,220, and by no less than 400 (batch 3's other names rose); each of the 35 names counts 0
after. Entries holding `any` fall (2,431 now); reader.vs, macros.vs and analyzer.vs change by a few calls at most
(macros.vs reads `aget` 6 times, keyed bare there, so unchanged). Five new pins in `the-intrinsic-roster` (53): an
element (`alias:0.*`), a map entry and a volatile (new blocks holding their arguments), an empty sorted map
(`effect 0 alloc`), and the bare `type-byte` (a scalar). 228 assertions pass. Measured (11:40:49–11:49:08 PM ET,
499 s; receipt §25): core.vs 4,666 → 4,202, a fall of 464, exactly the 35 names' readings before. That is inside the
band and 18 above the point estimate: the five first names of `declare`s read 24, not 0, since `f1-qverdict` answers
"pure" for four `vs.core/` names only and these are not among them. `any` 2,431 → 2,395, "pure" 386 → 419; macros.vs
170 → 166 and analyzer.vs 4,429 → 4,428 (`vs.core/rt-int32?` and `vs.core/rt-ch-code` calls there); reader.vs
unchanged; 228 passed, 0 failed. A first attempt was void (a scratch request file missing a line; 475 s lost). The
section is analyzer.vs:7550-9711.

**Amended 2026-12-11, 11:53 PM ET, before the source edit** (step 2; source only): an eighth batch, the slab frame
family, 8 rows, so the roster has 195. They are compiler intrinsics with no `prog:` export: the emitter lowers them in
place in any namespace (backend.vs:4407-4445; jit_wasm.vs `w5-intrinsic-callee?`), and `frame-create` reaches `$fcre`.
So the lowering is the body each row is declared from, and each is keyed bare. A frame's slots are written after it
is built: core.vs:1460-1487 overwrites a lazy seq's thunk slots in place. So a slot is a cell, not a part, unlike a
struct field, which only a generated constructor writes. The classes: 12 — `frame-slot-offset`, `frame-slot-string`
(the cell read, its content out, as `deref`); 23 — `frame-slot-int` (the cell read, a scalar out); 28 —
`frame-set-slot-int`, `-offset`, `-string` (a slot written in place, the value stored, the frame answered); 6 —
`frame-create` (`$fcre`: a new block, its header written and every slot nil); 1 — `frame-count` (the header's count).
Expected before the run, from r15's scan (`frame-slot-offset` 79, `frame-set-slot-int` 39, `frame-slot-int` 38,
`frame-set-slot-offset` 37) and `frame-create` / `frame-count`'s 30 text calls at r15's 1.12 a call: core.vs's
unknown calls fall by about 227, from 4,202 to about 3,975, and by no less than 200; each of the 8 names counts 0
after. The other three files call none of them (0 text calls each), so they do not move. Entries holding `any` fall;
entries projecting "pure" move little, since a slot read of a parameter is now a cell read (`r:p0`), not `any`. Three
new pins (56): a slot read through a parameter (`effect 2 read-cell r:p0` · `own 2 b,b -> alias:0.@`), a slot write
through one (`effect 3 write-cell w:p0` · `own 3 c,b,s -> alias:0`), and a frame the leaf builds, writes and answers
(its write masked, as the constructor pin's: `effect 1 alloc` · `own 1 c -> fresh`). 231 assertions pass. Measured
(11:54:32 PM–12:02:44 AM ET, 492 s; receipt §26): core.vs 4,202 → 3,992, a fall of 210, inside the band and 17 under
the point estimate (`frame-create` and `frame-count` read 27, not 34; other names rose by 10, as in §20); the 8 names
220 → 0; `any` 2,395 → 2,386, "pure" 419 → 427; the other three files unchanged; 231 passed, 0 failed. (This
amendment's and the seventh's headers said 11:59 and 11:31 PM, misread; their commits are 11:53:22 and 11:30:28 PM.)
The section is analyzer.vs:7550-9721.

**Amended 2026-12-12, 12:11 AM ET, before the source edit** (step 2; source only): a ninth batch, 16 rows, so the
roster has 211. Each is a name the corpus calls bare and no corpus file defines: an intern-table leaf (intern.vs's
rows; analyzer.vs names them "a runtime leaf of the intern table") or one of the emitter's heap-class tests
(jit_wasm.vs `w5-intrinsic-callee?`, :19318). Each is keyed bare and declared from its lowering in backend.vs. Class
1 — `polymorphic-count` (the form's count, the form-count arm, :3242); `js-string?` (a type-key test, :3136);
`quote-not-object?` (a type-key test over the scalar set, :3142); `js-array?`, `quote-array?`, `reader-array?` (the
type-key test LIST|VEC|MAP|SET, :3161); `object-or-form?` (`d-w6k-emit-is-object`, :3158); `ref-instance?`
(`d-w6k-emit-is-ref`, the memory.size guard, :3528); `cons-instance?`, `lazy-seq-instance?`, `eof-sentinel?`,
`skip-sentinel?`, `splice-marker?` (`d-emit-heapclass-pred-x`, :3530-3538); `string-ends-with?`
(`runtime_ends_with_p`, a boolean, :3684); `js-nan?` (`f64.ne` of the value with itself, :3773). Class 6 —
`string-concat-3` (a right fold of `runtime_str_flat`, :3679, whose result is "a fresh STRING_LEAF holding a's
bytes followed by b's bytes", runtime.vs:1571-1580). Expected before the run, from r16's scans and the text calls:
core.vs (`ref-instance?` read 24; `js-array?` 3 and `quote-not-object?` 4 text calls at 1.12 a call, about 8) falls by
about 32, from 3,992 to about 3,960, and by no less than 24. reader.vs (`skip-sentinel?` 8, `reader-array?` 8,
`eof-sentinel?` 6; `js-string?` 3, `js-nan?` 2, `splice-marker?` 2 text calls at that file's 22/14 = 1.57 a call,
about 11) falls by about 33, from 151 to about 118, and by no less than 22. The analyzer.vs the scans read (the
copy every run since §20 has read, fixed for comparability; the tree's has 69) has 65 text calls (`polymorphic-count`
25, `js-string?` 18, `string-ends-with?` 9, `string-concat-3` 7, `js-array?` 3, `object-or-form?` 3), none in r16's
top 12 (the twelfth read 47); at 1.0–1.6 a call it falls by 65 to 104, from 4,428 to between 4,324 and 4,363
(corrected before the run, 12:13 AM: the first count, 69, was of the tree's copy). macros.vs calls none: 166, unchanged. `cons-instance?`, `lazy-seq-instance?` and `quote-array?` have no
corpus call, so no scan moves for them. Each of the 16 names counts 0 after. The run counts each file's batch names
under the 195-row roster first, then under the 211-row one. Four new pins (60): `ref-instance?`, `polymorphic-count`
and `eof-sentinel?` of a parameter (`effect 1 -` · `own 1 b -> scalar`), and `string-concat-3` of three
(`effect 3 alloc` · `own 3 b,b,b -> fresh`). 235 assertions pass. Measured (12:14:08–12:24:10 AM ET, 602 s; receipt
§27): core.vs 3,992 → 3,961, a fall of 31, inside the band and 1 under the point estimate (`js-array?` and
`quote-not-object?` read 7 for their 7 text calls); reader.vs 151 → 121, a fall of 30, inside the band and 3 under
(its 7 text calls read 8, not 11); analyzer.vs 4,428 → 4,358, a fall of 70, inside the band, at 1.08 a call;
macros.vs 166, unchanged. The 16 names 131 → 0, and each file's fall is exactly its names' count: no other name
moved. `any` 2,386 → 2,381 (core), 54 → 52 (reader), 1,006 → 997 (analyzer); "pure" 427 → 432, 24 → 26, 446 → 455.
235 passed, 0 failed. (This amendment's header first said 12:12 AM; its commit is 12:11:55 AM.)

**Amended 2026-12-12, 12:53 AM ET, before the source edit** (step 2; source only): a tenth batch, 31 `vs.core/` rows
read from their kernel bodies, so the roster has 242, and one change to class 2. The names come from r18's ranked
slices of core.vs's unknown callees (ranks 31–130, 12:46–12:51 AM ET, the tree as at `95e2b29ec`), kept to those
with no corpus definition and a `prog:` export or ground row in program_runtime.vs; each is classed as the core fn
of the same shape. Class 1 — `num-gt`, `num-le` (`pcmpf`, as `num-lt`), `num-bor`, `num-shl` (`n_bitop`, as
`num-band`), `rt-addr` (a number), `rt-int` (as `int`), `rt-state-fcount` (`$fc`, as `rt-fc`), `rt-map-has?` (as
`contains?`), `rt-blob-off` (a number), `vector-count` (ground row `k7cnt`). Class 2 — `vector-nth-arm` (`k7vnth2` /
`k7vnth3`: an element, or the not-found argument), `rt-hm-get3` and `hash-map-get-arm` (`k7_hmget`: a value, or `nf`
on a miss), `rt-clo-name` (a closure's name slot), `rt-aget1` (an element, nil past the end). Class 3 — `rt-xf-new`
(a new block holding its argument), `rt-vfn` (a new fn object holding its fn), `rt-setof` (as `set`), `rt-vslice` (as
`subvec`). Class 4 — `rt-map-assoc`, `rt-map-dissoc`, `rt-set-assoc`, `rt-vconj-lin`, `rt-lconj`, `rt-transient` (as
`assoc`, `dissoc`, `conj`, `transient`). Class 6 — `rt-xf-new-n`, `rt-cs-split`, `rt-byte`, `rt-acc-sized` (new
blocks from reads). Class 13 — `rt-atom-write!` (`kwrite`: the atom's cell written, the new value held; it answers
the displaced value, which no call site reads, and class 13's answer is read through the cell). Class 29 —
`rt-stream-set!` (a slot written under the store rule, the value answered). The class 2 change: its third-argument
default joins the result for `get`, `nth` and `get-in` alone (analyzer.vs:8913); `vs.core/vector-nth-arm`,
`vs.core/rt-hm-get3` and `vs.core/hash-map-get-arm` answer their third argument on a miss, so they join it too —
without that, a row would say the result is only a part of argument 0. Not rows, with the reason: `js/kr.runtime_deref`
(host interop, `any` by the resolution rule), `cons-cell` (a host stub of `.unresolved-callees`, core.vs:2148), the
tally's own `rt-atom-mark!`, `rt-atom-retire!`, `rt-kstat-free` and `rt-epoch-pin` (ownership describes the tally's
holds and drops, it does not restate them), the var table's `rt-var-named`, `rt-var-get`, `rt-var-root`, `rt-dyn`,
`rt-var-flags` (as `rt-var-find`), `rt-bytes` (it answers an argument or a new string by the other's length),
`rt-root-with-meta` (no core class for `with-meta` to match), `rt-try0` (a caught call, which class 17 does not
read), `strict-equal?` and core.vs's other `defn`s below their callers (forward references). Expected before the run,
from r17's and r18's counts of these names in the same scan: the 31 names read 369 in core.vs, plus `rt-xf-new-n`'s
(2 text calls, below r18's cut of 6); core.vs falls by about 371, from 3,961 to about 3,590, and by no less than 359
(§20 and §26 saw other names rise by up to 10). macros.vs calls `rt-addr` twice and `rt-map-assoc` once: 166 to
about 163. reader.vs and analyzer.vs call none: 121 and 4,358, unchanged. Five new pins (65): `num-gt` (`effect 2 -`
· `own 2 b,b -> scalar`), `rt-map-assoc` (`effect 3 alloc` · `own 3 c,c,c -> reuse:0`, as `rt-passoc`),
`rt-stream-set!` (`effect 3 write-cell w:p0` · `own 3 b,b,s -> alias:2`, as `rt-acc-set`), `rt-atom-write!`
(`effect 2 write-cell w:p0` · `own 2 b,s -> alias:0.@`), and `vector-nth-arm` with a default (`effect 3 -` · `own 3
b,b,b -> shared`: a part of argument 0 joined with argument 2). 240 assertions pass. Measured (r19, 12:56:00–1:02:47
AM ET, 407 s; receipt §28): core.vs 3,961 → 3,592, a fall of 369, inside the band and 2 under the point estimate (the
31 names read the 371 expected; other names rose by 2 net); macros.vs 166 → 165, over by 2 (its `rt-addr` calls were
never unknown); reader.vs and analyzer.vs unchanged. `any` 2,381 → 2,338 and "pure" 432 → 474 in core.vs. 239 passed,
1 failed: the `vn3` pin's expectation was wrong in its default's mode. A parameter the answer may be whole is consumed
(`eo-fate!`), as `ident`'s pin holds, so the line is `own 3 b,b,c -> shared`; the result, `shared`, is the class 2
change. The pin was corrected (`05317b7af`) and the tests re-run alone (r20, 1:03:48–1:05:55 AM ET): 240 passed, 0
failed.

**Amended 2026-12-12, 1:21 AM ET, before the source edit** (step 2; source only): an eleventh batch, 15 rows, so the
roster has 257, with two changes beside the rows. It corrects my 1:18 AM check-in, which said core.vs's roster was at
its end with only leaves of about 7 calls left: that understated what remained. r18's ranks 31–130 still held leaves I
had skipped unread, with 10 to 17 readings, and a 61-reading name I had put out of reach. (1) `eo-call` reads a `js/`
head whose name has no Clojure resolution as interop, `any` (analyzer.vs:9268). program_runtime.vs's ground rows bind
some `js/kr.*` names to kernel leaves by name, the discriminator §25 used for `vs.core/` names. So a `js/` head whose
spelling has a roster row reads that row; every other `js/` head stays `any`. The rows: 12 — `js/kr.runtime_deref`
(ground row `kderef`: the atom's version read and kept by the open scope, `deref`'s reading); 1 —
`js/kr.runtime_atom_p`, `js/kr.runtime_volatile_p` (`katomp` / `kvolp`: a tag test), `js/kr.runtime_box_i32`
(`kboxi`: a number). `js/kr.runtime_cas_BANG` (`kcas`: the cell written, its third argument held, a boolean answered)
has no class of that shape and stays out. (2) A class 30 for a leaf that throws its argument: the code `throw`'s own
arm runs (analyzer.vs:9191: the throw label, the argument escapes, no answer); `vs.core/rt-rethrow` (`(wasm/throw f1gap
e)`). The other rows: 24 — `vs.core/rt-strput` (`rt_strput`: `c`'s bytes copied into `r`'s buffer, a count
answered); 28 — `vs.core/rt-arr-kind!`, `vs.core/rt-cons-mark!` (a word of the first argument written in place, the
argument answered); 2 — `vs.core/list-peek-arm` (`lpeek`, as `peek`), `vs.core/__vs-amGetArm` (`k7amget`: a value or
nil); 3 — `vs.core/__vs-hmKeysArm`, `vs.core/__vs-amKeysArm` (`k7keys`, as `keys`), `vs.core/__vs-setSeqArm`,
`vs.core/__vs-listSeqArm` (`setseq` / `listseq`: a new vector of the items, as `seq`); 1 — `vs.core/__vs-amContains`
(`k7kp`, as `contains?`). Not rows, read: `rt-lzv` (realizes a lazy seq's head: program code, as `rt-items`),
`rt-ns-of` (interns into the intern table, a cell this vocabulary cannot name), `rt-afn` (`$pitems`, as `rt-items`),
`rt-str-char-at` (a scalar or its third argument: no class answers that), `cons-rest`, `conj-slab-arm`, `u8`,
`path-read`, `close`, `ir-type-key` (no body in the tree; the first two are `.unresolved-callees` rows), and core.vs's
own `defn`s among ranks 31–130 (`line-view-vec`, `coll-node?`, `flat-map->map`, `-atom?`, … : forward references).
Expected before the run, from r18's and r19's counts in the same scans: `kr.runtime_deref` 61, `__vs-amGetArm` 16,
`rt-rethrow` 17, `rt-arr-kind!` 11, `rt-strput` 10, `__vs-hmKeysArm` 10, `__vs-setSeqArm` 9, `__vs-amKeysArm` 8,
`__vs-amContains` 8, `rt-cons-mark!` 7, `__vs-listSeqArm` 7, `list-peek-arm` 6, and the three small `js/kr` names'
4 text calls at about 1.0 a call: core.vs falls by about 174, from 3,592 to about 3,418, and by no less than 160 (r18's
counts were read under the 211-row roster). The other three files call none of them: unchanged. Four new pins (69):
`js/kr.runtime_deref` of a parameter (`effect 1 read-cell r:p0` · `own 1 b -> alias:0.@`, as `rt-atom-peek`'s);
`rt-strput` (`effect 3 write-cell w:p0` · `own 3 b,b,b -> scalar`); `__vs-hmKeysArm` (`effect 1 alloc` · `own 1 c ->
fresh`, as `rt-lix`'s); `rt-rethrow` (its effect line `effect 1 throw`, its parameter `:shared`). 245 assertions pass.
Measured (r21, 1:22:45–1:28:59 AM ET, 376 s; receipt §29): core.vs 3,592 → 3,417, a fall of 175, inside the band and
1 over the point estimate (the 15 names read the 174 expected; other names fell by 1 net, below the answer's cut);
reader.vs, macros.vs and analyzer.vs unchanged. `any` 2,338 → 2,333 and "pure" 474 → 476 in core.vs. 245 passed, 0
failed. The "(69)" above counted pins: `rt-rethrow`'s pin is two assertions, so the roster test has 70.

**Amended 2026-12-12, 1:36 AM ET, before the source edit** (step 2; source only): a twelfth batch, 9 rows, so the roster
has 266. Read from program_runtime.vs's `js/` ground rows that §29 left (every one the corpus calls) and r21's
macros.vs answer. 1 — `js/Array.isArray` (`isarr`, :5449: a tag test), `js/Number.isFinite`, `js/Number.isNaN`
(`isfin`, `isnan`, :9236, :9258: a BOOL box), `js/Object.is` (`k7objis`, :9685: a BOOL box), `js/Math.trunc`,
`js/Math.abs` (`mtrunc`, `mabs`, :9263, :9294: a number, the argument or a new one, as `rt-int`),
`vs.form-runtime/isNumberForm` (`isnumf`, ground row :96753: a tag test); 2 — `aget`, bare: an intern.vs leaf (:278,
`0x0058`) whose ground row binds the bare spelling (`aget1`, :96807: an element, or nil), and the emitter reads `aget`,
`clojure.core/aget` and `vs.core/aget` as one (jit_wasm.vs:6105). The `vs.core/aget` row holds only in `vs.core`,
where `eo-bare-class` adds the namespace, so a bare `aget` in any other namespace reads `any` today; 6 —
`vs.reader-host/keyword` (`kw2`, ground row :96763: a new keyword block of the name's bytes, or of the namespace's and
the name's; nothing interned). Not rows, read: `vs.core/rt-reader-meta-form` (`rdmf`, :5199: the reader's meta table,
slot 460, a cell this vocabulary cannot name); `vs.reader/keyword-ns` (a reader.vs `defn`: a required namespace's name,
step 5's transport). Expected before the run: core.vs — `Array.isArray` 18 (r21), `Number.isFinite` and `Math.trunc`
one text call each: about 20, from 3,417 to about 3,397, and by no less than 18; its 86 `aget` calls already read the
`vs.core/aget` row. macros.vs — `aget` 6, `Object.is` 4, `isNumberForm` 4, `keyword` 3, `Number.isFinite` 3 (r21),
and `Math.abs` 2, `Math.trunc`, `Number.isNaN`, `Array.isArray` one text call each: about 25, from 165 to about 140,
and by no less than 20. analyzer.vs (the scanned copy) — `vs.reader-host/keyword` 8 text calls, `aget` 1: about 9,
from 4,358 to about 4,349; none was in r21's answer (cut at 12 names), so the band is 0 to 9, and the run counts them
before and after. reader.vs calls none: 121, unchanged. Three new pins (73): a bare `(aget a i)` in `u3.leaf` (`effect
2 -` · `own 2 b,b -> alias:0.*`, as the `vs.core/aget` pin `el`); `js/Array.isArray` (`effect 1 -` · `own 1 b ->
scalar`); `vs.reader-host/keyword` (`effect 2 alloc` · `own 2 b,b -> fresh`). 248 assertions pass. The same run ranks
core.vs's unknown callees 31–130 under the 266-row roster, for the next batch.
Measured (r22, 1:46:16–1:55:17 AM ET, 541 s; receipt §30): every file on its point estimate — core.vs 3,417 → 3,397
(20), macros.vs 165 → 140 (25), analyzer.vs 4,358 → 4,349 (9), reader.vs unchanged; each fall is exactly the named
calls, the other names 0 net. macros.vs's entries holding `any` 434 → 202 of 633 and "pure" 198 → 394: its
`-strict-eq` is written over four of these `js/` heads, and 938 of its lines call `-val-eq`, which calls it. 248
passed, 0 failed.

**Amended 2026-12-12, 2:00 AM ET, before the source edit** (step 2; source only): a thirteenth batch, 15 `vs.core/` rows from
r22's ranks 31–130, so the roster has 281, and a rule the rows already followed, written down. **The rule: a comparison
is a read.** A sorted root's lookup goes through `scanon` (program_runtime.vs:23344), whose index descent calls the
root's comparator (`ucmp` → `pcall2`, :23318), which can be a program fn. The core class table reads every such
lookup as a read — `compare` and `contains?` class 1, `get` 2, `assoc`, `dissoc` and `conj` 4: F1's verdicts, which
`the-gates-answers-are-reproduced` holds — and eight roster rows already read their leaves so: `rt-map-has?` and
`__vs-amContains` (`k7kp`, :10254), `hash-map-get-arm` (`k7hmget` → `k7_hmget`, :10417, :10400), `rt-hm-get3`
(`pm_hm_get3`, :30547: a sorted root's key through `skey`, :23422, the same descent), `rt-passoc` (`passoc`, :25407),
`rt-set-assoc`, `rt-map-assoc`, `rt-map-dissoc` (:30000, :30013, :31580). But the spec said only that a body
that can run program code is not a row (`rt-str1`, `rt-write`, `rt-items`, `rt-lzv`, `rt-afn`). I found the comparator
path reading this batch's bodies. The rule now says what the rows do: a comparator a sorted root holds is read as
`compare` is, and the program-code rule is about a value's own code a leaf runs — printing it, realizing it, a hook
called by name. A comparator's effects are not in any row; a consumer that needs them (unit 4's capabilities) reads
this line. The rows: 1 — `num-cast` (`fa3cast`, :4319: its argument, or a not-a-number error), `num-bxor`,
`num-bandn` (`n_bitop`, :4700-4701, as `num-band`), `rt-extcid-core` (:33346, a constant), `rt-persisted?` (:30652,
a flag bit of a map), `char-code-at-0` (ground row `cc0`, :96664, a char code), `rt-coll-map-has?` (:30501, as
`contains?`, by the rule above); 3 — `rt-map-keys` (`k7keys`, :30472, as `keys`), `rt-array-zipmap`,
`rt-hash-zipmap` (`zipmap_o`, :91908-91909, as `zipmap`), `rt-fobj-jxt` (:30276, a new block holding its argument);
4 — `rt-coll-map-dissoc` (:30488, as `dissoc`); 6 — `rt-scatn` (:33517, a new string of its arguments' text:
`coerce_str` takes strings, nil, numbers and booleans and traps on anything else, so it runs no program code, as
`__vs-strConcat`); 7 — `rt-nano-time` (:24932, a clock read, as `rand`); 17 — `rt-calln` (`calln`, :26442: it calls
its first argument with the items of its second, as `apply`). Not rows, read: `rt-trap` (:29901, a trap: it never
returns, and no class says that); `rt-txn`, `rt-txn!` (:92206-92207, the thread's transaction cell, a cell this
vocabulary cannot name); `rt-win-fresh?` (:31565, the store window's clock stamp); `rt-u1-lazy-off` (:31647, a global
word); `rt-var-name` (:92228, a var's own word, as `rt-var-flags`); `rt-bin-of` (:94748, its argument or a new block,
as `rt-bytes`); `rt-first-char` (:23639, a scalar after a rope's copy, an allocation no class pairs with a scalar);
`rt-sorted-by` (:91923, it builds the index by calling its comparator argument now, a higher-order call no class
here reads); `js/Error.`, `js/TypeError.` (no ground row: the emitter rewrites the constructor, core.vs:1150, and that
rewrite is not read here); `js/Array.of`, `host-lazy-realize`, `conj-slab-arm` (`.unresolved-callees` rows); and
core.vs's own `defn`s among the ranks (forward references). Expected before the run, from r22's counts in the same
scan: `rt-coll-map-has?` 12, `rt-map-keys` 7, and 6 each for `rt-extcid-core`, `num-cast`, `num-bxor`, `num-bandn`,
`rt-calln`, `rt-array-zipmap`, `rt-hash-zipmap`, `rt-coll-map-dissoc`, `rt-nano-time`, `rt-scatn`, `rt-persisted?`,
and 5 each for `char-code-at-0`, `rt-fobj-jxt`: 95. core.vs falls by about 95, from 3,397 to about 3,302, and by no
less than 85. The other three files call none of them: unchanged. Four new pins (77), each that the leaf reads as the
core fn named: `rt-coll-map-has?` as `contains?`, `rt-coll-map-dissoc` as `dissoc`, `rt-nano-time` as `rand`,
`rt-calln` as `apply` (the two definitions' summary lines equal). 252 assertions pass.
Measured (r23, 2:10:06–2:18:12 AM ET, 486 s; receipt §31): core.vs 3,397 → 3,302, the 95 named calls exactly, `any`
2,332 → 2,302, "pure" 476 → 505; reader.vs and analyzer.vs unchanged. macros.vs 140 → 139: "the other three files
call none of them" was wrong by one call. I counted bare spellings only, and macros.vs:2097 calls
`(vs.core/rt-extcid-core)`. 252 passed, 0 failed; each pinned pair reads alike, and none reads as an unknown callee.

**Amended 2026-12-12, 2:20 AM ET, before the source edit** (step 2; source only): a fourteenth batch, 5 `vs.core/` rows
from r23's ranks 31–130, so the roster has 286. They are the names there §29–§31 had not read. 1 — `rt-str-hash32`
(`tw_hash_row`, :91644: a string's hash, as `hash`); 2 — `rt-thrown-value` (:33420: a caught marker's payload slot,
a part of its argument); 3 — `rt-map-vals` (`map_vals`, :30473, as `vals`); 4 — `rt-transient-assoc` (`tr_assoc`,
:30655: the transient written in place, as `assoc!`; its key lookup is a comparison, so a read); 12 — `rt-stream-ref`
(:92191: a stream's slot, which `rt-stream-set!` writes in place, read as a cell, as `frame-slot-offset`). Not rows,
read: `rt-store!` (:31571, `store_bump`: the store window's global counter); `rt-acc-cat` (`pcat`, :24007, walks its
seqable through `pitems`, which can realize a lazy seq: program code, as `rt-items`); `rt-try2` (:33401, a caught call,
as `rt-try0`); `rt-atom-cas-id!` (:31512, a CAS: the cell written, a boolean answered, as `js/kr.runtime_cas_BANG`);
`rt-atom-meta-set!` (:31510, the atom's metadata, the part `rt-atom-meta-get` reads and no class names); `rt-typed`
(:91410, a root copied with new metadata, as `rt-root-with-meta`). Expected before the run, counted in the text in
every spelling this time, bare and qualified: core.vs — 5 calls of each, 25, so 3,302 → about 3,277, and by no less
than 23 (r23 read each name 5); macros.vs:2105 and analyzer.vs (the scanned copy, :21934) call `rt-str-hash32` once
each, so about 139 → 138 and 4,349 → 4,348, by 0 or 1 each (neither was in r23's answer; the run counts both before
and after); reader.vs none, 121 unchanged. Three new pins (80): `rt-str-hash32` as `hash`, `rt-map-vals` as `vals`,
`rt-transient-assoc` as `assoc!` (the summary lines equal). 255 assertions pass.
Measured (r24, 2:33:40–2:44:37 AM ET, 657 s; receipt §32): 255 passed, 0 failed, the three pairs alike. core.vs 3,302
→ 3,277, the 25 named calls exactly, `any` 2,302 → 2,300; analyzer.vs 4,349 → 4,348, in its band. **macros.vs fell
by 2, 139 → 137, one over its band of 0 to 1**: the text has one call, at macros.vs:2105, but it sits in
`-leg-layout`'s `loop`, and `eo-loop` (analyzer.vs:9153) walks a loop's body once per round until its values cover,
here twice. An unknown-call count counts walks, not call sites. Bands are now set from a measured count where one
exists, and widened for a call inside a `loop`. reader.vs 121, unchanged.

**Amended 2026-12-12, 2:50 AM ET, before the source edit** (step 2; source only): a fifteenth batch, 11 `vs.core/` rows
from r24's ranks 130–179, so the roster has 297. 1 — `list-count` (ground row `k7cnt`, :10030, as `count`),
`rt-form-tag?` and `rt-form-in?` (:33599–33601, a form's tag byte and count read); 2 — `vector-nth2` (ground row
`k7nthv`, :10532, as `nth`); 3 — `__vs-hmValsArm` (ground row `k7vals` → `k7_enum`, :10645, a fresh vector of the
values, as `vals` and `rt-map-vals`), `rt-seq-from-raw` (`seq_from_raw`, :27235: the list's tail or a fresh list of
its items, as `rt-seq-from`); 5 — `rt-mfn-new` (:31661, a new 'mfn ' block holding its arguments); 6 — `rt-kw-str`
(`kw_str`, :25750: a fresh string of the keyword's text, as `name`), `rt-text-subs2` (`str_csub`, :25944, a fresh
slice, as `subs`), `rt-strleaf` (`leaf_big`, :33612, a fresh leaf); 7 — `rt-thread-id` (:31639, the host's thread id,
read as host state, as `rand`). Not rows, read: `rt-read-mark` (:3561, sets the thread's read mark, a cell this
vocabulary has no name for); `rt-var-root!`, `rt-var-flags-swap!` (the var table); `rt-thread-base!` (:92217, the
thread's base); `rt-sort` (:34020, `psort`: its fns are arguments 2 and 3, and the higher-order rule reads a core fn's
fn positions by its name, so it is not `sort`'s row); `am-dissoc-arm` (no body: `.unresolved-callees` HOST DEAD);
`load-i32`, `u16`, `u8` (`mmap/` emitter spellings, as `i32`); and core.vs `defn`s below their first call (forward
references): `vs-equal`, `-atom-check!`, `-c2-hash-map0`, `seq-from`, `coll-first-rest`, `struct-get-arm`,
`line-view-nth`, `deferred-text?`, `materialise-text!`, `coll-count-rest`, `coll-keys-heap`, `coll-vals-heap`,
`fr-materialise-lines`, and from ranks 30–129, `lazy-unpin`, `flat-promote`, `coll-lazy?`, `coll-node-first`,
`line-range?`, `-c2-nth3`, `line-view-count`, `coll-nth-oob`, `file-range?`, `flat-map-pr`, `coll-nth-total`,
`coll-vector-nonstorable`, `lazy-force`, `-c2-vector2`, `coll-print-str-rest`, `line-view-nth-d`. Expected before
the run, from r24's measured counts (§32: a count counts walks): core.vs — 4 of each and 3 of `rt-strleaf`, 43, so
3,277 → 3,234 exactly; macros.vs, analyzer.vs and reader.vs spell none of the eleven (every spelling counted in the
text), so 137, 4,348 and 121 unchanged. Four new pins (84): `rt-kw-str` as `name`, `__vs-hmValsArm` as `vals`,
`vector-nth2` as `nth`, `rt-thread-id` as `rand` (the summary lines equal). 259 assertions pass.
Measured (r25, 2:52:35–3:06:23 AM ET, 828 s; receipt §33): 259 passed, 0 failed, the four pairs alike. macros.vs,
analyzer.vs and reader.vs unchanged. **core.vs fell by 44, one more than the 43 written as exact**: 3,277 → 3,233,
`any` 2,300 → 2,299. The 43 named calls went. The 44th is `vs-equal` (4 → 3). `equal-seqs`'s loop bound comes from
`seq-count`, which answers `list-count`. A scalar there lets the loop cover itself a round sooner, so the `vs-equal`
call in its body (core.vs:2847) is walked once fewer. A row can lower the count of a name it does not name. An expected
fall for named calls is a floor where a removed call feeds a loop's values.

**Amended 2026-12-12, 3:09 AM ET, before the source edit** (step 2; source only): a sixteenth batch, 21 rows from r25's
ranks 150–299, so the roster has 318. 1 — `hash-map-count` and `__vs-amCount` (ground row `k7cnt`, as `count`);
`hash-map-has-arm` and `set-has-arm` (ground row `k7kp`, as `contains?` and `__vs-amContains`'s row: a comparison is a
read); `num-int`, `num-double`, `num-zero?`, `num-neg?`, `num-quot` (`prog:vs.core/num-…/n` exports, :4322–4342, as
`int`, `double`, `zero?`, `neg?`, `quot`, the way `num-cast/1` is `num-cast`'s row); `rt-class-block-size` (:31307, a
class's block size from the kernel's fixed table); `rt-xnum?`, `rt-ratio?`, `rt-bigdec?` (:3065–3067, a number's
kind); `rt-vecform?` (:30129, as `rt-acc?`); `rt-state-acc-has?` (:33454, a builder's length compared, as
`rt-text-count` reads a length); `rt-xf-argn` (:30220, `rt-xf-arg`'s field boxed as a number); `rt-kw-of` and
`rt-kw-find` (:30049–30056, the canonical keyword of a text, made or found, as `keyword`, which the core table reads
as class 1). 6 — `rt-text-subs3` (:25984, as `subs`). 7 — `num-rand` (:4727, as `rand`). 12 — `rt-stream-kind`
(:92190: the stream's word at offset 24, which is slot 0 of `rt-stream-ref` and `rt-stream-set!`, so read as a cell).
Not rows, read: `rt-get-door` (:95562, a get whose third argument can be the answer; class 2 joins a default only for
the names `eo-class-call` lists, so it is not a row until that list names it); `rt-seal-eq` (:28194,
`kernel/eve_seal_eq`, not read through); `rt-str-all` (`pstr_all`, not read through); `rt-meta-carry` and
`rt-untyped` (a root copied with metadata, as `rt-root-with-meta`); `rt-atom-meta` (the atom's metadata, as
`rt-atom-meta-get`); `rt-thread-base` (the thread's base, which `rt-thread-base!` writes); `rt-memory-pages`,
`rt-kstat-classes`, `rt-kstat-c15` (the allocator's state); `rt-var-meta!`, `rt-var-text`, `rt-var-row?`, `rt-ns-cur`
(the var table); `rt-bind-push`, `rt-bind-pop`, `rt-bind-stack` (the thread's binding stack); `rt-try3` (a caught
call); `rt-reduce-str`, `rt-reduce-list`, `rt-map-reduce-kv` (they call fns at positions no class reads by name);
`__vs-eveHashMapRawArr` (`.unresolved-callees`); `Array.` (interop with no ground row); and core.vs `defn`s below
their first call (forward references): `coll-rest-empty`, `line-view-first`, `coll-hash-set-nonstorable`,
`-atom-or-volatile?`, `lazy-run`, `lazy-cas!`, `vs-seq`, `flat-map-first`, `vs-lazy-seq`, `js-truthy`,
`print-seq-items`, `line-view-pr`, `coll-equal-rest`, `flat-map-n`, `flat-map-contains?`, `flat-map-items`,
`flat-map-reduce`. Expected before the run, from r25's measured counts: core.vs — 2 each of `hash-map-count`,
`__vs-amCount`, `hash-map-has-arm`, `set-has-arm`, `rt-xnum?`, `rt-ratio?`, `rt-bigdec?`, `rt-vecform?`,
`rt-xf-argn`, and 3 each of the other twelve, 54, so 3,233 → 3,179 or lower (§33: a floor); reader.vs spells
`vs.core/rt-ratio?` and `vs.core/rt-xnum?` once each, in `ratio-integral` (no loop), so 121 → 119; macros.vs and
analyzer.vs spell none, 137 and 4,348 unchanged. Four new pins (88): `hash-map-count` as `count`, `num-quot` as
`quot`, `rt-kw-of` as `keyword`, `num-rand` as `rand`. 263 assertions pass.
Measured (r26, 3:10:43–3:31:38 AM ET, 1,255 s; receipt §34): 263 passed, 0 failed, and the four pairs read alike.
- core.vs: 3,233 → 3,179, the 54 named calls exactly, and no other name moved. `any` 2,299 → 2,281, "pure" 506 → 521.
- reader.vs: 121 → 119.
- macros.vs and analyzer.vs: unchanged.

**Amended 2026-12-12, 3:34 AM ET, before the source edit** (step 2; source and one class rule): a seventeenth batch, 23
rows from r26's ranks 270–419, so the roster has 341. 1 — `num-equiv`, `num-ushr`, `num-rem` (`prog:vs.core/num-…/2`,
:4388, :4704, :4323, as `==`, `unsigned-bit-shift-right`, `rem`); `set-count` (ground row `k7cnt`, as `count`);
`vector-has-index-arm` (ground row `k7vhi`, an index test); `rt-struct-index` (:91464, a field's index in the struct's
shape); `rt-type-word` (:91641, a string's type key); `rt-extcid-version`, `rt-extcid-inner-off`,
`rt-extcid-version-off`, `rt-extcid-flags-off`, `rt-extcid-f-active` (:33347–33353, constants); `rt-mnum?` (:3569, a
number's kind); `rt-bin-ubyte` (:94767, a byte of a binary; no row writes a binary in place). 2 — `rt-root-meta`
(:91391, the root's metadata, a part of it); `rt-get-door` (:95562, a get whose third argument is the answer on a miss:
**`eo-class-call`'s class 2 joins argument 3 for it**, as it does for `get`, `rt-hm-get3` and `hash-map-get-arm`). 3 —
`__vs-amValsArm` (ground row `k7vals`, as `vals`), `rt-zipmap` (:30469, as `zipmap`). 4 — `rt-transient-dissoc`
(:30711, as `dissoc!`; its key lookup a comparison). 6 — `rt-xnum-pr`, `rt-mnum-pr` (a number's text), `rt-ch-pr`
(`ch_rd`, :25880, a char's reader text, a fresh literal), `rt-re-pattern` (:90988, as `re-pattern`). Not rows, read:
`rt-map-find` (:91943) answers a fresh entry that can hold its key argument; core `find` reads class 2 with the step
`?` by its name, so the leaf would not read as `find` and is left until that is settled; `rt-stored-key` (a fresh
decode or its argument, and class 2 carries no `alloc`); `rt-acc-pop!` (it writes the builder in place and answers a
slot, which no class says); `rt-hash-unordered` (`pitems`, which can realize a lazy seq, as `rt-items`);
`println-cap` (prints its arguments: program code, as `rt-write`); `rt-ns-text`, `rt-var-meta`, `rt-var-cas-meta!`,
`rt-thread-bound?`, `rt-bind-fid` (the var and namespace tables, the binding stack); `rt-sym-copy`, `rt-fn-copy` (as
`rt-root-with-meta`); `rt-unit-begin`, `rt-unit-end`, `rt-take`, `rt-mesh-hold`, `rt-alloc-track-start`,
`rt-alloc-track-stop`, `rt-kstat-slot` (the tally's and the allocator's own); `rt-win-open`, `rt-win-q1`, `rt-win-q2`
(the store window); `rt-gensym-next` (a global counter); `rt-stream-new`, `rt-stream-std` (a stream's slots are
written in place, and the standard seats are global); `rt-re-seq-from`, `rt-shape-register` (not read through, and a
global table); interop and host spellings with no ground row (`currentTimeMillis`, `sleep`, `open`, `fd-filetype`,
`path-readdir`, `read-string-all`, `set-read-mode!`, `kr.atom_peek`, `Array.from`, the `mmap/` writers `u8!`, `u16!`,
`i32!`, `i64!`); the `.unresolved-callees` names; and core.vs forward references. Expected before the run, from r26's
measured counts: core.vs — 2 each of `num-equiv`, `num-ushr`, `num-rem`, `rt-struct-index`, `rt-type-word`,
`rt-bin-ubyte`, `rt-root-meta`, `rt-zipmap`, `rt-transient-dissoc`, `rt-re-pattern`, 1 each of the other twelve, and
r25's 2 of `rt-get-door`, 34, so 3,179 → 3,145 or lower; macros.vs spells `vs.core/rt-type-word` once
(`expand-deftype-leg-kh*`, no loop), so 137 → 136; analyzer.vs spells `vs.core/rt-ch-pr` once (`vs-form-to-string`,
no loop), so 4,348 → 4,347; reader.vs none, 119. Four new pins (92): `rt-get-door` as `get` with a default, `num-rem`
as `rem`, `rt-zipmap` as `zipmap`, `rt-transient-dissoc` as `dissoc!`. 267 assertions pass.
Measured (r27, 3:35:41–4:02:55 AM ET, 1,634 s; receipt §35): 267 passed, 0 failed, and the four pairs read alike.
- core.vs: 3,179 → 3,145, the 34 named calls, and no other name moved. `any` 2,281 → 2,270, "pure" 521 → 532.
- macros.vs: 137 → 136.
- analyzer.vs: 4,348 → 4,347.
- reader.vs: 119, unchanged.

**Amended 2026-12-12, 4:04 AM ET, before the source edit** (step 2; source and one class rule): an eighteenth batch, 12
rows from r27's ranks 395–544, so the roster has 353. Every name left there is called once. 1 — `host-type-of`
(ground row `k7typeof`, a type byte as a number); `rt-int-key?` (:30397), `rt-ktag` (:29924), `num-pos?` (:4329, as
`pos?`), `num-float` (:4343, as `double`), `rt-range-n` (:30759, a count from three numbers), `rt-compare` (:23645,
`pcompare`, as `compare`: a comparison is a read, §31), `rt-acc-empty?` (:30770, as `rt-state-acc-has?`),
`rt-parse-dbl` (:24218, as `parse-double`). 2 — `__vs-setGetArm` (ground row `k7hmget` at three operands, as
`hash-map-get-arm`: **class 2 joins its third argument**, as it does `hash-map-get-arm`'s), `rt-sorted-cmp` (:91925,
the sorted root's comparator, a part of it). 11 — `rt-fobj-cst` (:30271, a fn object holding its argument, as
`constantly`). Not rows, read: `rt-rec-kw-get` and `rt-lconj-carry` and `rt-bytes-all` (not read through);
`rt-set-flag` (writes a flag byte of its argument in place); `rt-aset-door` (writes an array in place, with arms no
class reads); `rt-seq-mark` (writes its argument's header); `rt-apply`, `rt-vfn-call`, `rt-xf-callable` (they call or
build fns at positions no class reads by name); `num-mc-set`, `num-mc-restore` (the math context, global);
`rt-kstat-retire`, `rt-kstat-retire-count`, `rt-kstat-epoch`, `rt-kstat-ledger`, `rt-ks-enable`, `rt-ks-enabled`,
`rt-ks-disable`, `rt-ks-sync` (the allocator's and the tally's own); `M:set!` (a host spelling). Expected before the
run: core.vs — 1 each, 12, so 3,145 → 3,133 or lower; macros.vs, analyzer.vs and reader.vs spell none, so 136, 4,347
and 119 unchanged. Four new pins (96): `rt-compare` as `compare`, `__vs-setGetArm` as `get` with a default,
`rt-fobj-cst` as `constantly`, `num-pos?` as `pos?`. 271 assertions pass. The check lists ranks 520–794, the rest of
the open names, so that one more batch can read them all.

Measured (r28, 4:37:17–4:45:03 AM ET, 466 s; receipt §36): **270 passed, 1 failed**. The failure is the pin
`rt-fobj-cst` as `constantly`: `fc` reads `effect 1 alloc latent=0` · `own 1 c -> fresh`, `constantly` reads
`effect 1 alloc` · `own 1 s -> fresh`. `eo-hof-fn-at?` names `constantly` but not `vs.core/rt-fobj-cst`, so its
`:else` took argument 1 as a fn. The counts moved as expected: core.vs 3,145 → 3,133, the floor (`any` 2,270 →
2,266, "pure" 532 → 535); macros.vs 136, analyzer.vs 4,347 and reader.vs 119 unchanged. The list ends at rank 752
(753 names). A first run under the slice instrument `eo7.vs` stopped at the 30-minute limit of a background task
(its slices cost about the square of their rank, each); `eo8.vs` ranks once per scan, and the re-run took 466 s.

**Amended 2026-12-12, 4:50 AM ET, before the source edit** (step 2; source and one class rule): the fix of r28's
failed pin, and a nineteenth batch, the roster's last: 25 rows from r28's ranks 520–752, so the roster has 378.
- **The fix.** `eo-hof-fn-at?` names `vs.core/rt-fobj-cst` beside `constantly`: none of its arguments is a fn it
  calls. It is the roster's only class 9 or 11 row. Expected: the pin `fc` / `fc0` passes; `fc` reads `effect 1
  alloc` · `own 1 s -> fresh`. core.vs's one call is in `prog--constantly--1` (core.vs:9376), whose row changes the
  same way. The fix moves no unknown-call count; whether it moves the `any`, "pure" or "top" columns is not
  predicted, and the check measures it.
- **The batch** (program_runtime.vs, each called once in core.vs).
  - 1 — `num-bigint` (:4344, as `bigint`), `num-byte` (:4336), `num-ubyte` (:4340), `num-ushort` (:4339),
    `num-uint` (:4338), `num-ulong` (:4337), `num-numerator` (:4347), `num-denominator` (:4348), `num-mod` (:4324,
    as `mod`), `rt-litkind` (:3500, a literal's kind as a number), `rt-f32` (:25317, a number rounded to binary32),
    `rt-kwblk?` (:33594), `rt-form?` (:33598), `rt-stream?` (:92189), `rt-mix-coll-hash` (:91902),
    `rt-hash-combine` (:91904), `rt-sorted-compare` (:91926, the root's comparator called on two keys: a comparison
    is a read, §31), `rt-sorted-seek` (:91931, an index from the comparator's walk: a read), `rt-kw-text` (:33597,
    the keyword of a keyword's text, as `keyword`), `rt-extcid-sha-off` (:33351, a constant), `rt-xlit` (:3064),
    `rt-pint` (:33627, as `parse-long`).
  - 2 — `rt-bigf-bign` (:3510, a load from its argument: a part of it).
  - 6 — `rt-bin-str` (:94760, a new string from a binary's bytes; a non-binary throws a cast error, which no class 6
    row labels, as `subs`'s is not: class 6 labels `alloc` alone), `rt-rgxl` (:33625, a new literal).
- Not rows, read: the allocator's and the tally's own (`rt-kstat-*`, `rt-alloc-*`, the epoch, sweep, region, side,
  floor, hold and `eek` ops); the var and namespace tables (`rt-var-of`, `rt-var-dynamic!`, `rt-var-set-binding!`,
  `rt-var-cas-root!`, `rt-ns-find`, `rt-roster`, `rt-core-var?`); `rt-try1` (a caught call); the swap helpers and
  `rt-atom-cas-meta!` (a CAS); `rt-clo-mk0`…`rt-clo-mk4`, `rt-bfn-new` (they build fns over program code at
  positions no class reads); `rt-volatile-new-meta`; `rt-mfn-methods`; `rt-ptab-put!`; `rt-write-line` (program
  code, as `rt-write`); `rt-defer-seal!`, `rt-strleaf-done` (seal their argument in place); `rt-child-image`;
  `rt-unit-end-hold`; the regex matcher's rows; `rt-str-cidx`, `rt-scat-int` (not read through); `rt-struct-with`;
  `rt-transient-persist`; `rt-hash-ordered` (through `pitems`, as `rt-hash-unordered`); the interop, host and mmap
  spellings (`fd-read`, `read-form-text`, `nanoTime`, `replace`, `aset`, `fd-filestat`, `file-size`, `reserve!`,
  `f32`, `f32!`, `f64`, `f64!`); and core's forward references.
- Expected before the run:
  - core.vs: 1 each, 25, so 3,133 → 3,108 or lower.
  - macros.vs spells `vs.core/rt-litkind` once (`f6-long-lit`, no loop): 136 → 135.
  - analyzer.vs spells `vs.core/rt-litkind` twice (`num-literal-node`, `quote-num-kind`) and `vs.core/rt-bigf-bign`
    once (`num-literal-node`), none in a loop: 4,347 → 4,344.
  - reader.vs spells `vs.core/rt-kw-text` once (`keyword-ns`, no loop): 119 → 118.
  - Three new pins (99 in the roster's deftest): `num-mod` as `mod`, `rt-pint` as `parse-long`, `rt-kw-text` as
    `keyword`. With the fix, **274 passed, 0 failed**.

Measured (r29, 4:53:04–5:01:51 AM ET, 527 s; receipt §37): **274 passed, 0 failed**, and the four pairs read alike.
Every count fell by exactly its floor: core.vs 3,133 → 3,108 (`any` 2,266 → 2,259, "pure" 535 → 541), macros.vs
136 → 135 (`any` 201 → 194), analyzer.vs 4,347 → 4,344, reader.vs 119 → 118. But the fix did not reach core.vs:
`vs.core/prog--constantly--1`, which calls the leaf bare, still reads `effect 1 alloc latent=0` · `own 1 c -> fresh`.
`eo-core-call` takes a bare leaf's class from this namespace's spelling and hands `eo-class-call` the bare name;
`eo-hof-fn-at?` names the qualified spelling. Class 2's join of a default names five qualified spellings the same way
(`vector-nth-arm`, `rt-hm-get3`, `hash-map-get-arm`, `rt-get-door`, `__vs-setGetArm`), which core.vs calls bare.

**Amended 2026-12-12, 5:04 AM ET, before the source edit** (step 2; source): `eo-core-call` hands `eo-class-call` the
spelling its class came from. A new `eo-bare-name` answers the bare name when it has a row (or nothing has one), and
this namespace's spelling when only that one has a row; `eo-bare-class` is the class of `eo-bare-name`, unchanged in
value. No row and no class changes. The names this changes in `eo-class-call` are the six leaf spellings above; its
other name tests (`get`, `nth`, `get-in`, `find`, `ex-data`, `ex-message`, `trampoline`) are core fns, which never
take this path. Expected before the run:
- `vs.core/prog--constantly--1` reads `effect 1 alloc` · `own 1 s -> fresh`.
- core.vs's bare three-operand calls of the five joined leaves get their default joined. That can move their
  callers' ownership results; it moves no unknown-call count, so core.vs stays at 3,108. Whether the `any`, "pure" or
  "top" columns move is not predicted; the check measures them. macros.vs, analyzer.vs and reader.vs spell these
  leaves qualified or not at all: their counts and columns stay as r29 measured them.
- Two new pins in `a-bare-core-leaf-reads-vs-cores-row`, noted in `vs.core` as its first one is: a bare
  `rt-fobj-cst` reads as `constantly` (`effect 1 alloc` · `own 1 s -> fresh`), and a bare `rt-get-door` with a default
  reads as `get` with one (`effect 3 -` · `own 3 b,b,c -> shared`). **276 passed, 0 failed.**

Measured (r30, 5:06:19–5:13:31 AM ET, 431 s; receipt §38): **276 passed, 0 failed**. `vs.core/prog--constantly--1`
reads `effect 1 alloc` · `own 1 s -> fresh`. In the same session, r29's `eo-core-call` redefined reads r29's numbers
again (`latent=0`, "pure" 541), so the change is the fix's. On core.vs it moves "pure" 541 → 542 and nothing else:
unknown calls 3,108, `any` 2,259, "top" 301. macros.vs, analyzer.vs and reader.vs read as r29 measured them.

**Amended 2026-12-12, 6:54 AM ET, before the source edit** (steps 2 and 3; source; the coordinator's 6:39 AM note,
out/u3.md). The section runs as compiler member code in unit 5's pair, the first linked compiler to run it. There, the note says, an
`assoc` onto a vector or onto a hash map traps: core.vs's `-c2-assoc3` takes its own arm only for an array map (type
byte 22) and otherwise evaluates `(js/Array.)`, an unarmed `host.construct-0` (unit 5 measured the vector case on its
probe-only pair `f7bd4353f8022b45`, U5 §8). Two changes:
- Unit 5's `0aa0a5327`, taken byte for byte as `8c3511e49` (its U5 doc hunk is left to unit 5's branch): a new
  `eo-vset` rebuilds a vector with `conj`, and the section's thirteen assocs onto vectors call it.
- The two assocs onto maps, in `eo-infer-source` (one entry for each definition of the source) and
  `eo-binding-classes` (one for each binding), are built from `{}` with the kernel's map assoc,
  `vs.core/rt-passoc` (program_runtime.vs:30470, `$passoc` :25407: an array or hash map, the key minted canonical;
  core.vs's own map writes use it). The section already calls 39 `vs.core/rt-*` leaves by that spelling. The result
  is the same map.
- Not changed here: the `(hash-set)` of `eo-labels-set`, `eo-cells-set` and `eo-latent-set`. The coordinator fixes
  `(hash-set)` and `(vector)` at their producer in core.vs, in the re-stamp landing.

Expected before the run, in a session (the dev image runs the section as session code, where neither assoc traps, so
the change shows as no change): every answer as r30's. 276 passed, 0 failed, and one new assertion in
`binding-classes`: a body of ten `let` bindings gives a map of ten classes, past the eight an array map holds. **277
passed, 0 failed.** The scans: core.vs 3,108 (`any` 2,259, "pure" 542, "top" 301), macros.vs 135, analyzer.vs 4,344,
reader.vs 118, as r30. Whether the trap is gone as member code is measured only in a linked pair: it goes on the probe
pair's change list. The records of `6fc9adf12` go stale for the forms changed here, so one harvest follows the check.

Measured (r31, 6:55:31–7:03:33 AM ET, 482 s; receipt §40): **277 passed, 0 failed**, `binding-classes` 10 with the
ten-binding pin. Every scan reads as r30 (core.vs 3,108, `any` 2,259, "pure" 542, "top" 301; macros.vs 135;
analyzer.vs 4,344; reader.vs 118), and the four core.vs summaries are r30's, character for character.

**Amended 2026-12-12, 8:10–8:45 PM ET** (branch `ts/unit-3`, source only; main `3298335813a` merged as `81e814fb5`):
steps 4 and 6–9 are written in `analyzer.vs` for the one probe pair (rule 22), none of it run yet — it is the analyzer's
own member code, measured only on a linked pair. What is in the source, and where it differs from §3:
- Step 4: `vs-def-core` calls `eo-note-def-site!` beside `lu-note-def!` (not for a walk's rewrite of the def it walks,
  F1's `f1-walk-q` rule); `f1-qverdict` answers `eo-qverdict` for a name F1 never noted; `^:pure` / `^:impure` marks
  are noted as `[q -2 "pure"|"impure"]` and trusted (§7 Q4; `eo-mark-find`, and `eo-kind-find` skips them).
  `f1-core-verdict` is unchanged: the corpus table it would read is unit 1's transport (§6 (c)).
- Step 6: `lu-use-call` reads `eo-borrowed-at?` beside `lu-noret?` (corpus callees, as C4); `lu-fresh-callee?` reads
  `eo-fresh-result?` for corpus callees (§7 Q2). **Not done:** A2's supersession of a `[:reuse i]` call — `rt-supersede`
  frees the old version, and a reuse callee may answer that same block; it waits on reading `rt-supersede`'s identity case.
- Step 7: `zh-lin` takes `(h … acc …)` at `[:reuse i]` through `h__zhr<i>` (zh-lin over h's body, four deep, guarded on
  h's var); THE OWNED LOOP ACCUMULATOR (first binding) and the reduce seed admit a `:fresh` call, bound once in front of
  the site and taken in place only when `zh-seed-test` holds (`(transient v)` copies v either way, so no freshness is
  trusted for correctness). **Not done:** `zh-read-ok?` admitting the accumulator at a callee's `:borrowed` position —
  the accumulator is a transient there, and a borrowing callee's reads (`first`, `seq`, `=`) need not accept one.
- Step 8: THE CONSTRUCTOR SEEN and THE OWNED CELL in `eo-walk-top` (between F5 and ZH). THE OWNED CELL's borrow reads
  are `count` / `nth` / `get` / `peek` (not `contains?`: not checked on a transient here); a linear update must be in
  statement position (its value would be the transient); the let's own final read (c) is not taken yet, so a key read
  whole keeps its cell. THE CONSTRUCTOR SEEN refuses a merge past eight entries and an assoc of a key the literal has.
- Step 9: every site that copies a body (ZH's copies, THE CONSTRUCTOR SEEN, THE OWNED CELL's instances) is guarded on
  the copied defn's var by `zh-guard`.
- Pins added: `f1-reads-the-projection` (u3_effect_rows_test), `l21-reads-the-summaries` (u3_ownership_test).

**Amended 2026-12-14, 11:09 AM ET, before the source edit** (steps 8 and 9; source; `ts/unit-3` after the merge of the base
`9fdefce30cc`, C's 10:57 AM ET note): two producer fixes for probe pair 3's change list (rule 22), each a red that pair
2's successor measured (`98f2144d`, in/u3.md 9:15 AM ET 2026-12-13: cell_map 51 passed / 5 failed):
- Step 8, THE OWNED CELL: `eo-oc-check` reads `(vreset! (:k F) v)`. When k is not a candidate key, the form reads F by
  key and v is checked as a value. When k is a candidate, its cell is replaced whole, which no rule here takes, so k
  alone is refused and the other keys stay owned. Before, `vreset!` (a builtin macro) reached the macro rule and refused
  every key, so modi's `grew`, `(vreset! (:depth F) …)`, kept every cell of the state. This is `3c353acde`, written on
  the other box on 2026-12-13 and never pushed, re-applied from its description. Expected on the pair: an "owned cell"
  trace line for the modi shape; `the-modi-shape-leaves-the-heap` green (93,521 allocations against its captured twin's
  87,606 on `98f2144d`; the pin is under half); and the three `shared-state-keeps-its-cells` assertions, which compare
  against the modi shape's count, green with it.
- Step 9, THE SEEN CALLEE guarded (ESC), C's ruling (a) of 2026-12-13 (out/u3.md). ESC inlines a helper where it
  analyzes the let, which is after the root form's helpers are spliced, so the guard's caps cannot be made there. They
  are made before the splice: `esc-cap-top` (in `auto-walk-analyze`, after ZH, under `java-lowering?` as ESC is) gives
  each call `(h … c …)` of the root form its cap (`zh-cap!`), where c is a bare name that one of the form's lets binds
  to a keyword-keyed map literal and h is a unit defn of this namespace (`agg-defs`, not dynamic / macro / twice defined
  / `--vs-redef`). It does the same for the calls in h's body that hand on one of h's parameters, four deep.
  `esc-inline-call` then inlines only a callee whose cap is made. `esc-sra-let` puts a candidate whose rewrite inlined a
  callee under `zh-guard`'s test, on each inlined callee's var. The fallback is the let as written, with the
  candidate's init written `(do init)` so that ESC does not read the fallback again. Expected:
  `a-redefined-helper-runs-as-written` green (`uses-tag-op` answers `[0 10 20]` under the redef, as `r-uses-tag-op`
  does, and `[0 1 2]` without it). The cell map pins (`the-frame-local-rows-hold`, escape_analysis_test's `< 100`) are
  unchanged: the guard runs once each time the let is entered, outside its loops. A cap that ESC does not use is one def
  of the var's value, read by nothing. The root form's own def gets no cap (its var is read before it is defined),
  and a form auto-walk does not walk (one `opt-allow-unresolved` does not mark, a `vs.` namespace, where ESC is off
  anyway by `java-lowering?`) gets none, so ESC inlines nothing there: a lost rewrite, never a wrong answer.
Expected on probe pair 3: cell_map 56 passed / 0 failed; effect_rows, in_place and ownership pass as on `98f2144d`
(244, 14, 47) plus any pin the merge added. Step 10's `VS_OWN=0` leg cannot run through the front: `guest-env-args`
(src/vs/main/build.vs) still forwards no `VS_OWN` (in/u3.md 5:58 AM ET 2026-12-13; the base unchanged there), so that
leg runs the builder under wasmtime with `--env VS_OWN=0`, as the 12-13 repro did.

**Amended 2026-12-14, 12:30 PM ET, before the source edit** (a producer fix in the base, outside U3's own code; C's 10:57
AM ET order, "fix each red at its producer"). Probe pair 3 (`0d074b4530809dab`, tree `f8ea299d286`): effect_rows 244/0
and in_place 14/0 pass; ownership and cell_map exit 72 because the test module each compiles is invalid wasm.
wasm-validate reads `type mismatch in call, expected [i32, i32] but got [i32, i64]` at a call to `vs.core/num-lt/2`.
The smallest repro is `(defn f [n] (let [g (fn [] 1)] (dotimes [i n] (println i)) (g)))`. The module is byte-identical
with `VS_OWN=0`, `VS_ZH=0`, `VS_F5=0` and `VS_TYPES=0`; ts/unit-3 differs from the base only in `analyzer.vs`. So the
defect is not U3's. `VS_RUNG=why` reads `LB-ON fn/1 slot=2`, then `SCOPE-OPEN fn/1 loop first-impure=call:vs.core/num-lt`
for both copies of the loop.
- The producer is U2's THE BOUND EDGE (`jit_wasm.vs`, U2 §5.1 above), and both routes are affected: `d-emit-lb-loop`
  calls the same `w5-lb-env`. `w5-lb-env` gives the bound b its rung long with `w5-env-put`, which appends.
  `w5-env-get` answers the first match, and `w5-lb-cmp-local` takes only a b already in the env as host (0xF0). So the
  appended 0xF2 is never read. In the bound copy the compare stays the generic num-lt and b is emitted as a host local,
  but `w5-t1-remap-on` has moved b's local to the T1 carry. The call is then passed the raw i64. `w5-rng-env-replace`'s
  note ("narrowing must replace, not append — w5-env-get answers FIRST") is the same rule.
- The fix: `w5-env-set` (new), which replaces a slot's entry and appends it only when the slot is absent. `w5-lb-env`
  sets b through it. Nothing else changes. `w5-lb-plan` already compares the loop's joined types under both envs, and
  now reads b's real type there, so a loop whose types would move under the bound copy goes back to the plain loop.
- Pin: `test/vs/u2_bound_edge_fn_frame_test.vs`, with the repro's shapes (a let-bound bound and a parameter bound, each
  in a frame with a fn literal, the bound a Long, a Double and a negative long). The file compiles to a valid module
  and answers each sum. U2's `u2_loop_bound_test` runs on the same pair.
- Expected on probe pair 4 (the RECORDS-CHANGED set is `w5-env-set`, `w5-lb-env` and every record whose code an LB-ON
  loop changes). The repro compiles to a valid module, and `VS_RUNG=why` reads LB-ON with one SCOPE-OPEN at most (the
  boxed copy), the bound copy's compare being a rung op. ownership and cell_map compile and run. Their counts are what
  the `VS_T1=0` runs on pair 3 measure (no T1 carry, so no bound edge), and cell_map 56/0 stays the expectation.

**Amended 2026-12-14, 12:34 PM ET, before the source edit** (step 8, THE OWNED CELL; source). The `VS_T1=0` runs on
pair 3 measured ownership 47/0 and cell_map 50/6. Running the cell_map module directly names the 6. q-vol (9,865
allocations) and q-cellmap (9,651) fail `< 100` only because `VS_T1=0` also turns off the raw accumulator carry; both
passed on `98f2144d`. The other four are a U3 red: the-modi-shape-leaves-the-heap (modi-shape 93,515 allocations
against captured's 87,608, as on `98f2144d`) and the three shared-state-keeps-its-cells assertions that compare
against that count. a-redefined-helper-runs-as-written is green, so step 9's guard holds.
- The producer is `eo-oc-parts`. It reads a helper's `[params body]` with `f6-row-defn-parts`, which takes a defn with
  exactly one body form. modi's `push*`, `(defn- push* [F k] (vswap! (:sk F) conj k) (grew F))`, has two, so its parts
  are nil and the check refuses the whole state (`eo-oc-bad! "*"`). The vreset! clause in `grew` is never reached.
  `VS_OWN_TRACE` / `VS_ESC_TRACE` on the modi source (pair 3) read "constructor seen in modi-shape" and no owned-cell
  line; ESC's trace has "inline push*: cap none … parts none".
- The fix: `eo-defn-parts` (new) answers `f6-row-defn-parts`'s parts, else, for a defn whose body has more than one
  form, `[params (do body…)]`, since a defn's body is an implicit do. `eo-oc-parts` reads it. The owned cell's check
  reads `do` as a body (`eo-oc-body`), and its rewrite walks `do`'s kids, so an instance of `push*`
  (`eo-oc-instance`) is a defn whose one body form is that `do`, rewritten. `f6-row-defn-parts` stays as F1, ZH and ESC read it. ESC's own inline is
  single-form by design (THE SEEN CALLEE), so `esc-cap-callee!` is unchanged: a helper ESC cannot inline needs no cap.
- Expected on probe pair 4: the modi shape's "owned cell" trace line; the-modi-shape-leaves-the-heap green (modi-shape
  under half of captured's ~87,600 allocations); shared-state-keeps-its-cells green. So cell_map is 56/0, with T1 on and
  the bound edge fixed. effect_rows 244/0, in_place 14/0 and ownership 47/0 are unchanged (no `eo-oc-*` row is in
  their summaries).

**Amended 2026-12-14, 1:45 PM ET, before the source edit** (step 8, THE OWNED CELL; source). Pair 4
(`c4419bcbe4001629`, tree `7be88e29f`, T1 on, the bound edge fixed) measured cell_map 50/6 with the same six numbers as
pair 3 under `VS_T1=0`, so the 12:34 delta did not happen. `eo-defn-parts` was needed but not enough. Two corrections:
- The 12:34 note was wrong that q-vol and q-cellmap fail only because of `VS_T1=0`. On pair 4, with T1 on, they read
  9,865 and 9,651 again. They are a boxing defect in pair 4's builder, outside U3's switches.
  - A plain `(loop [i 0 v 0] (if (< i n) (recur (inc i) (+ v i)) v))` allocates 9,647 per 10,000 iterations on pair 4.
    It allocates 9 on the shipped pair (`4be8653ef7c`).
  - The pair-4 count is about the same under `VS_OWN=0`, `VS_TYPES=0`, `VS_T1=0`, and with all of VS_TYPES, VS_OWN,
    VS_ZH, VS_F5 and VS_T1 off (9,642).
  - Its function body has no i64 op. Each iteration it calls num-lt/2, num-inc/1, num-add/2, runtime.box-i32 and
    r.so / r.sc.
  - Pair 4 also takes the base's coarse fallback in every program link (`E 874 13614 33687841 0`), which the
    coordinator traced to a bare `"vs.core/rt-var-of-fn"` in U1's ty-redef-name. This defect is re-derived on a pair
    without it.
- modi's producer, measured with a probe program on pair 4. The probe runs the modi source through vs.analyzer
  (`eo-source-run!`, then `agg-note-def!` per defn), calls `eo-oc-check` on each piece, and reads `eo-oc-bad`.
  - `(grew F)` refuses `"*"`, and so do `push*` and `step` through it.
  - `ssize`, `spop`, `emit` and the let's final vector pass, and every helper's parts read (`eo-defn-parts`).
  - The refusal is grew's test `(> (ssize F) @(:depth F))`. `>` is a builtin macro name (the comparison family,
    vs.macros `-cmp-name?`), and `eo-oc-check` refuses every key at any builtin macro head. But a two-operand
    comparison is not an expansion: `vs.macros/builtin-macro-form?` answers false ("the two-operand form is the legs'
    own and is NOT an expansion"), and the analyzer reads it as a call.
- The fix: `eo-oc-check`'s macro clause refuses a builtin macro head only when `builtin-macro-form?` says the form
  expands.
  - A two-operand comparison falls to the call clause. F bare as an operand refuses every key, since `>` has no parts.
    Any other operand is checked as a value.
  - The rewrite is unchanged: `eo-oc-rw` already rewrites a macro-headed form's kids, which is the call clause's
    rewrite when F is not bare.
  - step's `(when (> (ssize F) 0) (spop F))` is the same shape.
- Expected on the next pair, which carries this fix and the base's ty-redef-name cut:
  - The modi shape's "owned cell F [sk code]" trace line.
  - the-modi-shape-leaves-the-heap green, with modi-shape under half of captured's ~87,600 allocations, and the three
    shared-state-keeps-its-cells assertions green.
  - So cell_map reads 54/2, the two being q-vol and q-cellmap, until the boxing defect above is fixed at its producer.
  - effect_rows, in_place and ownership are unchanged.
- The same commit applies the coordinator's 1:36 PM ET rule to U3's own code: in builder code, never write a string
  literal equal to the name of a row that mints a fn from its argument.
  - U3's intrinsic table (`eo-intrinsic-class`, analyzer.vs :8660, :8663, :8697) wrote `(= nm "vs.core/rt-xf-new")`,
    `"vs.core/rt-vfn"`, `"vs.core/rt-xf-new-n"` and `"vs.core/rt-mfn-new"`, the shape ty-redef-name's
    `"vs.core/rt-var-of-fn"` has.
  - Each is cut as `(subs "<name> " 0 <length>)`: the same string at run time, and no bare leaf in the record.
  - Pair 4 cannot show whether these keyed an arm: its walk stops at the first cause, rt-var-of-fn.
  - Expected on the next pair: a 3-line program reads `E … 0 0`, as the base will once its cut lands.

**Amended 2026-12-14, 2:25 PM ET, before the source edit** (step 8, THE OWNED CELL; a producer in F5's def noting,
outside U3's own code). Pair 5 (`539ea10656b49b46`, tree `c9c9ddf6c7c`) has a precise walk: the 3-line program reads
`E 10539 408162 0 0`. It measured cell_map 50/6 with pair 4's six numbers again, so the 1:45 delta missed a second
time.
- **Why the 1:45 fix was not enough.** A probe program on pair 5 (`/var/tmp/u3/probe5/pr.vs`) shows the 1:45 fix
  working:
  - every helper's check reads `[]` (pair 4 read `[*]`);
  - `eo-oc-let` answers owned;
  - `eo-walk-top` writes `ssize__own0_sk_code` and `step__own0_sk_code`.

  But compiling `m.vs` still reads "constructor seen" and no owned cell, with `VS_F5=0`, `VS_KSR=0` or both. The probe
  noted only each helper's SOURCE form. A compile notes each defn twice, as THE DEFN'S OWN EXPANSION says: once as the
  defn, then as the `(def name (fn name …))` its expansion analyzes at the root scope. A second probe notes both
  (`/var/tmp/u3/probe7/p7.vs`, pair 5): push*'s entry reads `["u3.cm/push*" nil [:twice-defined] "unknown"]`, while
  ssize, grew and step keep their forms. The shipped pair reads the same, so the gap is old.
- **The producer is `agg-defn-expansion?`.** It wants the fn's tail to equal the defn's arity tail exactly. But
  expand-defn writes a one-arity body of other than one form as one `(do …)` (`/var/tmp/u3/probe7/p8.vs`, pair 5):
  - `(defn- f1 [a] (inc a) a)` expands to `(def f1 (fn f1 [a] (do (inc a) a)))`;
  - `(defn f4 [a])` expands to `(fn f4 [a] (do))`;
  - a pre/post map's assert joins that do;
  - multi-arity bodies are left as written.

  So in every compile, every one-arity defn whose body has two or more forms, or none, is marked `:twice-defined` and
  its form is dropped. The 2026-11-09 measurement behind that comment covered one-form bodies only.
  - modi's push* is such a defn. eo-oc-parts refuses it, and that refuses the whole state.
  - ESC's cap rule and inline refuse it too (`inline push*: cap none … entry none`).
- **The fix.** `agg-defn-expansion?` also accepts the fn tail `" <params> (do<body tail>)"` when the defn is one-arity
  (its params a vector) and its body is not one form.
  - The match stays exact: the same name, the same params, the same body forms in order, inside the do the expander
    writes. A real redefinition is still refused, and so is a pre/post map's assert.
  - `agg-census-expansion?` reads the same function.
  - What changes for other readers:
    - Readers that need a defn's parts read `f6-row-defn-parts`, which stays single-form, so they still refuse such a
      defn at its parts: F6 direct at :15442, :15507 and :15814, ESC's inline, and the splices.
    - F1's site check (:10877, `f1-defn-shape-ok?`) and F6U's merge check (:11030) read the form itself. A multi-form
      one-arity defn can now pass them, which is the 2026-11-09 design: a defn is noted once.
  - It is not U3's code. It goes as one commit on `ts/unit-3-defn` off the base `697bfb3208f`, merged into ts/unit-3,
    for the coordinator to take into the base as with the bound edge.
- **Pin:** `test/vs/agg_defn_expansion_test.vs`.
  - Accepted: the expansion of a two-form, a zero-form and a one-form body.
  - Refused: a changed body form, a changed name, changed params, and a do that wraps a different body.
- **Expected on the next pair:**
  - modi's trace reads "owned cell F [sk code]", and the-modi-shape-leaves-the-heap and the three
    shared-state-keeps-its-cells assertions go green. cell_map reads 54/2; the two are q-vol and q-cellmap, the boxing
    (§44 of the receipts; a base pair discriminates it).
  - ESC's trace reads `inline push*: cap made … entry found, parts none`.
  - effect_rows, in_place and ownership are unchanged.

**Amended 2026-12-14, 2:40 PM ET, before the source edit** (the summary as data, §2.1–§2.2; source). The coordinator
forwarded unit 4's defect (2:36 PM ET). Builder code that calls `(hash-set)` imports the bare leaf "hash-set". That
reaches `-c2-hash-map4` and `vs.core/__vs-eveHashMapRawArr`, which the builder does not serve, so unit 4's tests wall
when they read U3's summaries as data (u4_labels `X 2 0 5121`).
- **Re-derived at ts/unit-3 `ae5d98a11`.** The records of `eo-labels-set`, `eo-cells-set` and `eo-latent-set` each
  import "hash-set" (deps and fn.wasm). `eo-ent-summary`'s fn.wasm carries it too; it most likely inlined one of the
  three, which this pair's records confirm. `eo-parse-lines` imports only `vs.core/rt-kvmap-own`.
  - U3's own files pass on pair 5 because they run these functions in a program, where the host serves the raw-array
    import.
  - Unit 4 runs them in the builder.
- **The fix is the base's own idiom.** Each `(hash-set)` becomes `#{}`, which lowers to `vs.core/rt-setof-own`. Elements
  are still added with `vs.core/rt-set-assoc`. The map literals already lower to `vs.core/rt-kvmap-own` and stay.
- **Expected on the next pair:**
  - No U3 record imports "hash-set" or "hash-map". Measured by grepping `records/vs.analyzer/eo-*/deps` and `fn.wasm`
    after the harvest.
  - effect_rows reads 244/0 as before, since its summaries-as-data assertions read the same sets.
- **The literal cut stays held.** The coordinator's 2:15 PM ET ruling holds it until the base-only pair's 3-line row is
  posted. If made, it binds `(let [k (str nm " ")] …)` once per call.

> Corrected at 3:25 PM ET (the next amendment): the producer named here is wrong, and the cut it made is reverted.

**Amended 2026-12-14, 2:55 PM ET, before the source edit** (the class tables, §2.1; source). The coordinator's
2:15 PM ET ruling held the literal cut until a 3-line size showed the arms were the doubling.
That size is now measured, so the cut is made.
- **Measured on pair 5 against the shipped pair.** I compiled the q-plain 3-line program on both and summed code
  bytes per function, using the names file and `wasm-objdump -x -j Code`.
  - Code section: shipped 1,846,352 B; pair 5 3,648,355 B.
  - 1,060,550 B is one run of 364 functions between `program/rx:study` and `program/rx:stepat`: the regex engine. On
    the shipped pair its 18 `rx:` rows are stubs (54 B in all); on pair 5 they are 6,857 B, plus that run.
  - invoke grew from 11,057 to 29,913 B, and ROW from 4,320 to 10,923 B. U3's eo- functions are stubs (1,332 B).
- **The producer is U3's.** `(= nm "vs.core/rt-re-pattern")` in `eo-intrinsic-class` has the text of rt-re-pattern's
  row. THE LINK turns a constant whose text keys a closure row into the row, so every program keeps that row and the
  regex compiler it reaches. The literal is not in the base (`git grep` at 697bfb3208f: 0).
  - The same holds, at smaller cost, for every row-named literal U3 added: 332 qualified names. 331 are in
    `eo-intrinsic-class`, 5 in `eo-class-call` and 1 in `eo-hof-fn-at?` (some texts repeat).
- **The cut, in the form the coordinator gave (1:36 and 2:15 PM ET).**
  - `eo-intrinsic-class` and `eo-core-class` become `<name>-sp`, called once a call by a one-line `<name>` with
    `(str nm " ")`. Every compare in them reads `(= nm "<name> ")`, and the four `(subs "<name> " 0 n)` cuts read the
    same way.
  - In `eo-class-call`'s default arm, the key is built once (`(let [k (str nm " ")] …)`) and compared against
    `"<name> "`.
  - `eo-hof-fn-at?`'s one compare becomes `(subs "vs.core/rt-fobj-cst " 0 19)`.
  - The answer is the same for every string nm: `(= (str nm " ") "X ")` holds exactly when nm is "X", and no literal is
    empty. Every caller passes a string (`reader-symbol-name`, `eo-bare-name`, the q of `eo-qual`).
- **Expected on pair 6:**
  - The q-plain 3-line program has no regex engine run, and its code section shrinks by about 1.06 MB.
  - No analyzer literal of U3's equals a row's name. Measured by grepping the added lines for `(= <sym> "<ns>/<name>")`.
  - effect_rows reads 244/0, ownership 47/0 and in_place 14/0, unchanged: the classes are the same.
  - The 3-line E row reads 0 in fields 3 and 4.
- **The boxing is not changed by this cut.** q-plain on pair 5 allocates 9,647 under VS_OWN=0, VS_ZH=0 and VS_F1=0
  alike. VS_RUNG=why prints no rung line on pair 5, where the shipped pair prints `T1-OFF fn/1 no-acc`. It waits on the
  coordinator's base-only count.

**Amended 2026-12-14, 3:25 PM ET, before the source edit: a CORRECTION of the 2:55 PM ET amendment** (the class
tables, §2.1; source). The 2:55 amendment named the wrong producer for the size, and the cut it made is reverted.
- **Measured on pair 6** (8b55842160b76355, built from 2d929505850, which carries the cut). The 364-function rx run is
  still in the q program, and the `rx:` rows are still 18 functions, 6,857 B. Walking the call graph from the rx
  functions up to the first named callers gives: rx ← `prog:vs.core/rt-re-matches` and `prog:clojure.string/split`
  (/3) ← `vs.cost.infer/lf-of` and `vs.cost.infer/claim-of`. That is unit 7's cost code. The coordinator measured,
  at 3:05 PM ET, that boot.vs `lk_compiler_key` roots it (fixed in the base, cb8901739ac). The 2:55 amendment
  attributed the run to the `"vs.core/rt-re-pattern"` literal because the literal is only on this branch. It did not
  trace the callers. That step was skipped, and the error is charged to this unit.
- **The cut is size-neutral** (the same qv program on pairs 5 and 6):
  - code section: 3,770,472 B → 3,770,356 B;
  - invoke: 32,053 B → 31,921 B;
  - ROW: 877 functions / 11,199 B on both.
  The coordinator's 2:15 PM ET rule makes the cut only if the 3-line size shows the arms are the doubling. It does not.
- **The edit:** `eo-intrinsic-class`, `eo-core-class`, `eo-class-call`'s default arm and `eo-hof-fn-at?` return to
  their form at 3a83be17f. Their answers are the same either way.
- **Expected on the next pair:**
  - the class answers are unchanged, so effect_rows stays 244/0;
  - the size is within a few hundred bytes of pair 6's;
  - the rx run goes only with the base's lk_compiler_key fix, merged from cb8901739ac.

**Amended 2026-12-14, 5:11 PM ET, before the source edit: eo-source-run! opens an ns form with its parsed context** (the
summaries' source walk, §2.3; source). The coordinator ordered it (5:15 PM ET); the fix is unit 4's `4072c740b93`.
- **The defect, re-derived here at ts/unit-3 4284c53d7:**
  - `analyzer.vs:10123` opens each `(ns name …)` with `(vs.analyzer-scope/nsc-new name)`, a bare context.
  - So a later form that calls through one of the ns form's `:require` aliases refuses at analysis.
  - Unit 4 measured it on probe pair 5 with `test/xfail/type-system/u4/u4_labels_test.vs` and VS_SOURCEMAP=0: "No
    such namespace: cap" (analyzer.vs:215-217).
  - I have not watched it fail at this pin; the reading is from the source.
  - `eo-infer-source` and `eo-binding-classes` walk a source through it. Unit 4 reads the effect rows through
    `eo-infer-source`.
- **The edit** (one line): it threads `(parse-ns-form form)` (analyzer.vs:3394), the analyzer's wrapper over
  `vs.analyzer-scope/parse-ns-form`. The compile driver and `ty-infer-src` open an ns form with the same call.
  `eo-ns-form-name` answers a name only for `(ns <symbol> …)`, so the wrapper's throw on a non-ns form cannot
  fire here.
- **Expected on the next pair:**
  - u4_labels_test's source analyzes past its `cap/…` calls (unit 4's measure).
  - effect_rows stays 244/0, ownership 47/0 and cell_map 54/2. The five sources they walk open with a bare
    `(ns u3.…)`, with no `:require` (grep of the three test files), so they thread no alias either way.

**Amended 2026-12-15, 10:47 PM ET, before the source edit: a root form ESC would cap is one auto-walk walks** (step 9,
THE SEEN CALLEE guarded; source). The 12-14 11:09 AM ET amendment said that a form auto-walk does not walk gets no cap
and so no inline: "a lost rewrite, never a wrong answer". It named only an `opt-allow-unresolved` that does not mark
and a `vs.` namespace. It missed the main case. `auto-walk-eligible?` (analyzer.vs:19131) walks a root form only when
it holds an arrow, F1, ZH, F5 / C9 or KSR site. A function whose let hands a map cell to a helper, with none of those,
never reaches `esc-cap-top`. Its callee gets no cap, so step 9's guard refuses the inline that ESC made before step 9.
- **Measured on #16's pair `beae6c991ce1ad03`** (the base `4fcc07a6a26`, which holds ts/unit-3 `acc8975f0`; vs-aot
  direct compile, a fresh directory per run):
  - escape_analysis_test is 90/1. The one failure is `a-callee-param-named-as-the-cell-inlines`: q-param-named-cell
    10000 allocates 9,655 against its `< 100`.
  - Probe `/var/tmp/u3/qpn/t.vs`, shipped pair `427bca2a` (no unit 3): q-param-named-cell 9 allocations, the same with
    the callee's param named G 9, the vswap! written in place 9.
  - The same probe on #16's pair: 15,783, 9,655 and 9.
  - `VS_ESC_TRACE=1` on #16's pair: `inline bump-at: cap none, defs kept, entry none, parts none`.
  - Probe `/var/tmp/u3/qel2/t.vs` on #16's pair puts the same body behind a `(do (reduce + 0 (range 1)) …)`, which
    makes the root form eligible. The trace reads `cap made … guarded on 1 var(s)`, and the run allocates 60 (param F)
    and 59 (param G). The unwalked twin in the same module allocates 15,783. The ~50 above the shipped 9 are the
    reduce site's own.
- **The edit:**
  - `esc-cap-wants?` (new, after `esc-cap-top`) answers whether `esc-cap-top` would make a cap at depth 0: a call
    `(h … c …)` in the form, where c is a name from `esc-map-names` handed on bare and h is a unit defn of this
    namespace.
  - The test on h is the one `esc-cap-callee!` makes: an `agg-defs` entry, not dynamic / macro / twice defined /
    `--vs-redef`, and not the root form's own def (`f1-top-name`, which `auto-walk-analyze` puts in `f1-walk-q`). It
    makes no cap and changes no state.
  - `auto-walk-eligible?` takes `(if (java-lowering? ns) (esc-cap-wants? form ns) false)` as one more site in its
    `or`, behind the same busy and `auto-walk-off?` tests. `java-lowering?` is ESC's own gate and `esc-cap-top`'s.
  - No `vs.` namespace is eligible, so no corpus form changes.
  - A program form that becomes eligible runs the walks `auto-walk-analyze` always runs. Each rewrites only its own
    sites; the form has no arrow, F1, ZH, F5 or KSR site, or it would have been eligible already. That includes step
    8's `eo-walk-top`: THE CONSTRUCTOR SEEN and THE OWNED CELL now also see such forms.
- **Expected on the next pair:**
  - `VS_ESC_TRACE=1` reads `cap made` for q-param-named-cell's bump-at;
  - escape_analysis_test is 91/0, with q-param-named-cell near the shipped pair's 9;
  - a-redefined-helper-runs-as-written stays green (the same guard);
  - effect_rows 244/0, ownership 47/0, in_place 14/0 and cell_map 56/0 as on #16's pair.
- **Not in #17** (C's 10:31 PM ET change list is frozen). It rides the build after #17.

**Amended 2026-12-16, 3:34 AM ET (the second part 3:45 AM ET), before the source edit: the owned loop accumulator is
one the loop updates, and a hoisted seed stays fresh for A2** (step 7, THE OWNED LOOP ACCUMULATOR; source). C's 3:30 AM
ET report from landing #18: unit 7's pin
`u7_axiom_pins_test/scope-carry` reads 5 blocks on main and 9 on #18. Its x is 5 where the row is 1: 4 more blocks a
call, a class-3 handle not freed, a class 4 and two class 7. Its loop is
`(loop [i 0 s (kv a)] (if (< i n) (recur (inc i) s) (count s)))`. It carries s and never updates it.
- **Re-derived at the pin** (vs-aot direct compile, a fresh directory, probe `/var/tmp/u3/qcar/t.vs`: kv, carry, and
  grows, the same loop with `(conj s i)`):

  | probe | shipped pair `427bca2a` (no unit 3) | #16's pair `beae6c99` (unit 3) |
  | --- | --- | --- |
  | carry, n 0 / 1 / 1000 | 13 / 13 / 13 allocations | 17 / 17 / 17 |
  | grows, n 1000 | 3,043 | 56 |

  `VS_ESC_TRACE=1` on #16's pair shows carry's loop as `(let [zh__seed1 (kv a)] (if … (loop [i 0 s (transient
  zh__seed1)] …`.
- **The cause.** `zh-lin` answers x itself when x is the bare accumulator. So `zh-recur` takes `(recur (inc i) s)` as
  linear, `zh-exit` takes `(count s)`, and every tail qualifies with no update in it. Before unit 3 this loop was never
  a candidate: `zh-init-ok?` takes an empty literal or a local, and `(kv a)` is a call. Step 7 admits the `:fresh`
  call, so the loop now gets a `(transient …)` it never writes and a `persistent!` at its exit. The same waste already
  held for an empty literal or a local seed the loop never updates. That shape is rarer, and this fix covers it too.
- **The edit:**
  - `zh-upd` (new): a count. Every rewrite into an in-place update adds one: `zh-lin-mut`, `zh-lin-update` and
    `zh-lin-in`, on success.
  - `zh-lin-user`: a copy `h__zhr<i>` updates when building its body raised the count (its own sites added to it).
    `zh-upd-helpers` (new) holds the names of the copies that update. It is emptied wherever `zh-helpers` is, so a
    call to a copy made earlier in the root form (`had`) adds one only if that copy updates.
  - `zh-step` needs no record: it builds a bare defn's body on every call, so the body's own sites count.
  - `zh-loop-site-at` takes binding p only when `zh-tail-body`'s rewrite raised the count. Otherwise it tries the next
    binding, as for a tail that does not qualify. So when a later binding is the one the loop updates, that binding
    gets the builder. Before, the first linear binding won.
  - `zh-site` (the reduce seed) is unchanged. A reduce whose step never updates its accumulator answers its seed. No
    pin measures that shape, and C's report names the loop.
  - A seed that is bound once in front of the loop (step 7's hoist) stays bound there when the builder goes to another
    binding. The binding is one local and allocates nothing.
- **The deftest**, `scope-carry-opens-no-builder`, beside scope-carry in `test/vs/u7_axiom_pins_test.vs`. carry's class-3
  count equals kv's alone at n 0, 1 and 1000: no builder handle. grows at n 1 is one more than kv's, the builder its
  `conj` writes into. That second check pins step 7's win, so a later edit cannot take it back by refusing every fresh
  seed.
- **Expected on the next pair:** scope-carry's x is 1 again (5 blocks), carry reads 13 allocations as on the shipped
  pair, grows 1000 stays near 56, and u3_in_place, zh_local_seed and escape_analysis are unchanged.
- **The same step's second effect** (C, 3:41 AM ET, from u7's 3:40 AM reading of class-4 blocks per 1,000 trips, main
  `427bca2a` against #18's probe pair). Step 7 binds a `:fresh` seed once, in front of the site:
  `(let [zh__seedN (f)] (if (zh-seed-test zh__seedN) FAST AS-WRITTEN))`. In AS-WRITTEN, the loop binding's init is the
  local `zh__seedN`, not the call. A2 (`lu-loop-form`, THE SUPERSESSION) takes only a fresh init (`lu-fresh-form?`: a
  literal, or a call of a fn with the fresh bit), so it writes no `rt-supersede` there:
  - vector seed: 2,000 → 1. The builder takes it.
  - set seed: 3,000 → 2,000. `zh-seed-test` sends a set down AS-WRITTEN, and the supersession is lost. Frees are equal,
    so nothing leaks; the supersede path is what is gone.
- **The edit, second part:**
  - `zh-seed-syms` (new): the seed symbols `zh-loop-site` hoisted, pushed when it takes the hoisted loop. It is emptied
    with `zh-helpers` where a root form's walk starts. A2 runs in that root form's analysis, after the walk.
  - `lu-loop-form` takes a binding whose init is `identical?` to one of those symbols as fresh, beside `lu-fresh-at?`.
    The test is identity, not the name, so no user local named `zh__seed…` is taken. Where a pass rebuilds the symbol,
    A2 just stays off.
  - Why it is sound:
    - The seed is the value of a call whose summary answers `:fresh`.
    - Between its let and the loop, only `zh-seed-test` reads it (`vector?`, `map?`, `record?`, `meta`).
    - In AS-WRITTEN, and in the guard's fallback, which is the same form, the loop binding is its last use.
    - So the loop local owns it alone, as it owned the call's value on main.
    - A1 does not drop the let binding: its uses are a bare loop init and `(transient …)`, both escapes.
- **The deftest**, `scope-supersede-set-seed`, beside scope-supersede. A set seeded from a direct call is measured
  against the same loop seeded from a parameter, which A2 never supersedes. Each is taken as class-4 blocks at n 1000
  less n 0. The difference is the supersession's sink, one class-4 block a trip: n, or n − 1 if the first trip's old
  set is no block.

**Amended 2026-12-18, 11:18 AM ET (the unit read against its done bar, from the code at `97c8a4f76d7`; nothing here
was built or run).** DISPATCH's bar for the row is "effect rows replace `f1-purity`; modi's state takes the in-place
path". Per step, as the tree stands:

- **`f1-purity` (PLAN §8 row 3, §2.4, step 4).** Still defined (`analyzer.vs` `f1-purity`) and still called by
  `f1-kids-purity`, `f1-let-purity`, `f1-tl-coll-purity`, `f1-tl-purity` (four calls), `f1-hof-kids-purity`,
  `f1-arg-purity` (two), `f1-note-def!`, unit 5's `f1-step-pure?`, and two `(= (f1-purity rhs bound ns) "pure")` sites
  in the let-chain walk; no other file under `src/` names it. What this spec has the rows replace is the gate's
  lookup of a *user callee*: `f1-qverdict`'s last arm answers `eo-qverdict` (in tree). The gate's own walk is not
  replaced here and was **not rewired or removed** in this pass: (1) its retirement is unit 8's §1.2 row 12 / step 3f
  ("`f1-step-pure?` keeps its name and answers U3's `eo-purity` of `row-of`"), with `TS-U8.6`; (2)
  `u3_effect_rows_test.vs` `the-gates-answers-are-reproduced` and `the-deliberate-differences` call
  `vs.analyzer/f1-purity` and assert where the projection must differ from it (a masked frame-local cell, reduce over
  data: §2.1), so removing the name fails a test this unit landed; (3) the two answers differ on those sites, and
  which sites then fuse is unmeasured. PLAN §8's wording ("replace `f1-purity`") and §2.4's ("at its live consumer")
  disagree; the tree follows §2.4.
- **Step 2, 3 (the rows, the summaries):** in tree (`eo-` section; `row-of`, `own-of`, `param-use`,
  `eo-binding-classes`). `own-of`'s last use of a `:local` / `:read-sink` binding as `:owned` (§2.6) is not read: no
  caller holds L21's last-use fact at walk time. Not written.
- **Step 4 (the purity projection, F1):** in tree for a user callee (`eo-purity`, `eo-qverdict`, `f1-qverdict`).
  `f1-core-verdict` still reads `vs.macros/purity-sym` and `f1-core-extra-pure?`. Not written: there is no table of
  corpus summaries in a user compile (step 5's reader), and a corpus row that holds `any` would turn a roster "pure"
  into "unknown".
- **Step 5 (the record lines).** The texts were in tree (`eo-effect-line`, `eo-own-line`, `eo-lines`,
  `eo-parse-lines`); no session row and no record carried them. **The write half: written 2026-12-18, NOT BUILT, NOT
  TESTED** — `analyzer.vs` `eo-cert-lines`, `eo-cert-order`, `eo-record-lines`, `eo-record-note!` (called in
  `vs-def-core` beside `caps-record-note!`), `eo-dump-onto` (the last link of `ty-dump-rows`); `records.vs` `units-of`
  (an `effect ` / `own ` row is the name's `:eol`), `unit-facts!` (`:eo`), `record-text` (a fifth member of `tc`,
  written after the caps lines and before `overflow` / `layout`) and its call. An arity is a pair, `effect` then `own`,
  oldest arity first; a value, a cell or a declare has no line. Every record minted after it differs from the tree's
  (§2.5: the lines are inside the digest), so it lands with a universe re-mint; `records.vs` is a front source. The
  analyzer half and the `records.vs` half move together: a front without the `effect ` / `own ` arm reads such a row
  as the name's type. **The read half is not written**: `eo-summary-of` answers this compile's table only. It needs a
  bundle tag or a second use of tag 11 in `boot.vs` `ses_install` (a kernel port), the bundle writer and its key in
  `session.vs`, a record reader, and the pair's table of corpus summaries; none can be exercised without a build, and a
  wrong byte fails every harvest's install.
- **Step 6 (L21):** in tree (`lu-use-call` asks `eo-borrowed-at?`; `lu-fresh-callee?` asks `eo-fresh-result?`). A2
  through a `[:reuse i]` call is not written. Its named blocker is answered by the code — `retire_supersede_nodes`
  (`kernel/wasm/retire.vs`) returns 0 when old is new — but the diff is positional, and `[:reuse i]` is also granted to
  a class-4 roster callee and to a join with an unchanged alias, with nothing showing that every such result keeps
  old's blocks in position; a wrong one frees a held block, and no row is red for it.
- **Step 7 (ZH), with the 2026-12-16 amendment:** in tree (`zh-lin-user` asks `eo-reuse-at?`; `zh-upd`,
  `zh-upd-helpers`, `zh-seed-syms`; `u7_axiom_pins_test.vs` `scope-carry-opens-no-builder`, `scope-supersede-set-seed`).
  `zh-read-ok?` at a callee's `:borrowed` position is not written, for the reason above: the accumulator is a
  transient there.
- **Step 8 (THE CONSTRUCTOR SEEN, THE OWNED CELL):** in tree (`eo-ctor-seen`, `eo-oc-check`, `eo-oc-rw`, `eo-oc-let`,
  `eo-walk-top`). **(c), the let's own final read: written 2026-12-18, NOT BUILT, NOT TESTED** — `eo-oc-let`'s `fk`:
  only when the let's last body form is exactly `@(:k F)`; it becomes `(persistent! @(:k F))`, and every other whole
  read is refused as before. Its deftests are `test/xfail/type-system/u3/u3_final_read_test.vs`
  (`the-final-read-answers-clojures`, `the-final-read-is-sealed`, `a-whole-read-elsewhere-answers-clojures`,
  `the-final-read-builds-in-place`). A let that ends in such a read was left as written before and is rewritten now,
  so an allocation pin over one may move. `contains?` as a borrow read is not written: what a VS transient answers to
  it is unmeasured.
- **The done bar's second half, on the real modi.** The bar is pinned on the modi *shape* (`u3_cell_map_test.vs`
  `the-modi-shape-leaves-the-heap`; §4's 56 / 0 is landing #19's, not re-run). Read from the source,
  `src/engine/emit-c/modc-vs/modi.vs` itself does not take the path: `new-fn` is a 20-entry literal and the site is
  `(assoc (new-fn M idx ty locs) :writes …)`, a key the literal has, and `eo-ctor-seen` refuses a merge past eight
  entries and an assoc of a key the literal has; the site and its helpers also reach F under `doseq` (`modi.vs:626`
  `(doseq [k (:results c)] (push-canon F k))`, and the site's own `doseq`s over `@(:scratch F)`, `@(:csigs F)` and
  `@(:code F)`), a macro head at which `eo-oc-check` refuses every key. §5 lists the whole-modi measure as "not
  measured now". Not written: widening either refusal changes which lets are rewritten in every program, and nothing
  here can measure one.
- **Step 9, with the 2026-12-15 amendment:** in tree (`esc-cap-top`, `esc-cap-wants?` read by `auto-walk-eligible?`,
  `zh-guard` on each copied body).
- **Steps 10, 11:** the four files are in `test/vs/` (34 deftests); none was run in this pass.

**Amended 2026-12-18, 1:10 PM ET (a second pass over the entry above, from the code; nothing here was built or
run).** Three readings of step 8 were written, and the real modi was read against them. It still does not take the
in-place path, and the reason is a refusal this spec states, so it is a decision and not a missing clause.

- **THE CONSTRUCTOR SEEN, the assoc's pairs against the literal: written 2026-12-18, NOT BUILT, NOT TESTED** —
  `analyzer.vs` `eo-ctor-atom?`, `eo-ctor-inert?`, `eo-ctor-key-at`, `eo-ctor-plan`, `eo-ctor-over`, and
  `eo-ctor-seen`'s `plan` / `keys-ok` / `lit2`. Before, a merge past eight entries was refused whether or not the
  assoc added a key, and so was an assoc of a key the literal has. Now: (1) with no new key the literal is h's own,
  the same keys at the same places, at any size; (2) a new key is appended as before, and the eight-entry bound is on
  a literal the appended keys grow; (3) a key the literal has takes its place in the literal, with the assoc's value,
  only when moving that value in front of what is written after it cannot be seen — the literal's own value at that
  key and every literal value written after the first such key are inert (a constant, an empty collection literal, or
  `volatile!` of one), such keys come in the literal's order, and each comes before every new key of the assoc. Step
  8's order (h's arguments, h's body, the assoc's values) is kept for what a program can observe; the key keeps the
  place the literal gave it, as `assoc` keeps it. modi's site, `(assoc (new-fn M idx ty locs) :writes …)`, is (3):
  `:writes nil` is followed only by `:ins-at (volatile! 0)`.
  **A defect in the code as it stood, fixed with it:** `eo-ctor-seen` checked each assoc key against the literal and
  not against the assoc's other keys, so `(assoc (h) :k 1 :k 2)` became a literal holding `:k` twice, which
  `literal-dup-node` compiles to a `Duplicate key` throw where `assoc` answers the later value. `eo-ctor-plan`
  refuses an assoc that names a key twice.
  Kept as it was: past eight entries a NEW key is refused. Whether a map grown past eight by `assoc` iterates in the
  order of the literal one entry longer is not read here, for any key set.
  What this changes outside modi: every let binding `F (h a…)` whose constructor's literal has more than eight
  entries, and every `(assoc (h a…) …)` of a key the literal has under rule (3), is now rewritten and guarded. The
  hand gates (receipt §3, §5 below) measured ESC taking the literal after THE CONSTRUCTOR SEEN alone at 29% more blocks on the modi shape;
  which lets of the corpus newly take the rewrite, and what each then allocates, is unmeasured.
- **THE OWNED CELL under `doseq`: written 2026-12-18, NOT BUILT, NOT TESTED** — `analyzer.vs` `eo-oc-doseq-ok?` and
  `eo-oc-check`'s `doseq` clause. A doseq's colls, `:let` inits and `:when` / `:while` tests are values; its body
  forms are statements, as `dotimes`' are; a pattern or `:let` name that binds F refuses every key, and any other
  keyword in the vector does. A candidate's cell read whole as a coll, `(doseq [x @(:k F)] …)`, refuses that key
  alone. `eo-oc-rw` needed no change: it already rewrites the forms under a macro head.
- **`contains?` as a borrow read: written 2026-12-18, NOT BUILT, NOT TESTED, for a map or set cell only** —
  `analyzer.vs` `eo-oc-keyed`, `eo-oc-keyed-of`, `eo-oc-check`'s `contains?` clause, one `reset!` in `eo-oc-let`.
  `(contains? @(:k F) x)` is a borrow read when k's cell starts as `(volatile! {})` or `(volatile! #{})`:
  `test/vs/transients_test.vs` asserts `contains?` on a map transient (`a-map-transient-is-edited-in-place`) and on a
  set transient (`a-set-transient`); neither was run in this pass. A vector cell, and a cell that starts as a fresh
  call, stay refused. The measurement that would admit a vector cell:
  `bin/vs -e '(let [t (conj! (transient []) 7)] [(contains? t 0) (contains? t 1)])'`, which Clojure 1.12 answers
  `[true false]`.
- **Their parked deftests:** `test/xfail/type-system/u3/u3_ctor_merge_test.vs` —
  `an-assoc-of-a-literals-key-answers-clojures`, `the-refused-merges-answer-clojures`, `a-doseq-answers-clojures`,
  `contains-on-a-cell-answers-clojures`, `a-doseq-builds-in-place` (the one allocation pin, `u3_final_read_test`'s
  form; its factor is that file's, not a measurement).
- **The real modi, read again from `src/engine/emit-c/modc-vs/modi.vs` with the three above in mind: it still does
  not take the path.** Thirty-eight defns take F. `step` (modi.vs:731-924) holds
  `(mapv (fn [q] (use! F (- n 1 q))) (range n))` three times (:811, :822, and :857 with `v` for `q`): a fn literal
  that names F. `fn` is a
  special form, `eo-oc-check` refuses every key at it, and that is this step's own refusal ("F captured"). **The
  decision needed, which this spec does not make:** whether a fn literal that names F, handed in place to a core
  function that calls it before it returns and keeps nothing (`mapv` here), is read as a borrow of F — its body checked
  as a helper's body is, and rewritten with the let — and for which functions. §2 reads such a literal for effect rows
  (`eo-hof-call`, `eo-inline-fn`); §3 step 8 names no rule for it under THE OWNED CELL. Not written.
  And by key, read the same way: `code` is refused by `emit`'s `(vswap! (:code F) (fn [c] (into (conj c opc)
  operands)))` (modi.vs:506; `into` is not one of (a)'s update ops), by :534's fn, and by the site's
  `(doseq [x @(:code F)] …)` (:961), a whole read that is not the let's last form; `sk` by
  `(vswap! (:sk F) (fn [v] (assoc v (- (count v) 1) "i")))` (:897-900); `scratch` and `csigs` by the site's doseqs
  over their contents (:956, :959). So the two cells the modi shape's trace names, `sk` and `code`, stay cells in the
  real modi whatever the decision above is.
- **Step 8 (a), a fn literal whose body is a linear update of its parameter: not in the tree, not written.** The
  step's text has it; `eo-oc-lin-op` answers nil for a fn literal, so such a `vswap!` refuses its key (modi's `sk`,
  above). Its reader is ZH's `zh-lin` (the body rewritten over a transient parameter). Not written: `zh-lin` pushes
  helper instances and reads ZH's own locals, and what it requires of its caller was not read through in this pass.
- **Unchanged, not written; what each waits on, as exactly as the code shows it:**
  - `own-of`'s last use as `:owned` (step 3). A decision: which pass gives `own-of` the last-use fact. L21 reads last
    uses when it rewrites a let (`lu-use`), after the definition's walk has answered its classes; §2.6 names the class
    and not the order, so either `own-of` takes a last-use reading of its own or L21 assigns the class when it runs.
  - `f1-core-verdict` on corpus rows (step 4). Waits on the read half below: a user compile holds no corpus summary.
  - The record lines' read half (step 5). A decision and a kernel port: a new bundle tag, or a second use of tag 11,
    in `boot.vs` `ses_install`; then the bundle writer's key in `session.vs` and the pair's table. A wrong byte fails
    every harvest's install, so it is written with a pair to install into.
  - A2 through `[:reuse i]` (step 6). Something that shows every `[:reuse i]` result keeps old's blocks in position —
    the class-4 roster callees and the joins with an unchanged alias included. No row is red for a wrong one.
  - `zh-read-ok?` at a `:borrowed` position (step 7). A measurement of what a borrowing callee's reads answer on a
    transient: `bin/vs -e '(let [t (conj! (transient []) 1)] [(first t) (seq t) (= t t)])'` beside Clojure's.
- **Step 5's write half, read against every reader of a record's text (nothing changed).** A record without the
  lines reads as it did: `records.vs` `read-record`, `read-head`, `record-digest` and `provenance-cuts`, `check*`,
  `stamp-digest` / `stamps` / `stamp-all*`, `leaf-table`, `parse-module`, `minter-line`, `layout`, `with-minter`;
  `session.vs` `record-digest`, `read-record-header`; `caps.vs` `record-row`; `release.vs` `record-name`,
  `record-leaves`, `record-boot-rows`, `boot-rows`, `record-calls`; `serving.vs`; `vs.vsm.translate/read-record`;
  `toolchain/vs-prove.vs` `record-entry`; `toolchain/vs-build.vs` `record-sources`; `src/engine/aot/vs-boot.c` — each
  reads the lines it names by their whole prefix and steps over any other, and none requires an `effect` or `own`
  line. `record-text` with no lines writes the bytes it wrote before. No existing prefix begins `effect ` or `own `
  (`order ` and `overflow ` differ at the second byte, and every reader tests the whole word). Nothing reads the two
  lines back yet, so "round-trips" means written, inside the digest, and stepped over. Two things the write half
  rests on: `units-of` appends a name's `effect` / `own` rows without a restart (the `cost v1` and `caps` rows
  restart), so it relies on `eo-dump-onto` sending each name once a dump and on a rows file holding one dump —
  `session-start.vs` `write-tail!` and `vs-build.vs`'s eve mint hand `records/write` one session's output, and its
  four other call sites (`vs-build.vs` three, `main/run.vs` one) were not read past their argument; and `unit-facts!` gives a rest arm's record
  (`va<q>`) its definition's lines, as it gives it the definition's `cost` lines.

## 0. The unit

Every definition gets two facts beside its type: an **effect row** (what evaluating or calling it can do: allocate,
read or write a cell, throw, do I/O, start a thread, and in unit 4 each capability) and an **ownership summary** (for
each parameter, whether the callee only borrows it, consumes it into its result, or lets it escape; for the result,
whether it is fresh, an update of a parameter, a part of one, a scalar, or shared). Both are inferred per definition,
bottom-up over the call graph, stored in the definition's record, and read by callers instead of inlining them. The
effect row replaces `purity-infer` and is what F1 and unit 5 read for fusion legality. Ownership is a static account
of THE TALLY's holds and drops (Perceus / FBIP, PLAN §9 point 1): ESC's LOCAL / READ-SINK / SHARED become ownership
classes, ZH's linearity becomes "an owned value consumed once", L21's last-use reads become "passed to a borrowed
parameter". The shape passes stay and become clients (they consult the summaries where they used to stop); unit 8
retires them. The new rewrite the unit adds is the interprocedural one the archaeology names as never built (row 14):
a map of cells that only its own frame and borrowing callees touch keeps its cells, and each cell whose every write
is a linear update owns its collection, so the frame and every borrowing callee update it in place (THE OWNED CELL).

The plan's row, verbatim (`docs/type-system/PLAN.md` §8):

> | 3 | **Effects and ownership.** The effect rows replace `purity-infer`. Ownership replaces ESC's classes, ZH's linearity and L21's last uses, interprocedurally, from summaries | modi's map of volatiles and the cell-holding-a-collection case fire (the archaeology's two misses) | q-vol 9.94 → 1.84 s, cell map 17.48 → 0.81 s (archaeology, probe-pair hand results); `v1` / `mb7` modi rows, which did not move |

**What "fire" means on this tree.** Both misses, in their frame-local form, have been closed by the shape passes since
the archaeology was written: `esc-zh-loop` (`src/vs/analyzer.vs:6618-6645`, "THE CELL'S COLLECTION IS ZH'S") hands
ESC's carried loop to ZH, and `test/vs/escape_analysis_test.vs` pins `q-vdot`, `q-mb7` and `q-mb7-direct` under 20,000
allocations for 10,000 conj (`a-collection-cell-is-a-transient`, `a-let-exit-is-local`). What still misses is modi as
it is written (`src/engine/emit-c/modc-vs/modi.vs`, namespace `modvs.modi`): its per-function state is built by a
constructor call, `F (assoc (new-fn M idx ty locs) :writes …)` (modi.vs:939, `new-fn` at :472), not a map literal in the
let (THE CELL MAP requires a map literal, `(if (form-map? v)` at analyzer.vs:6583). It is threaded through the 34
helpers whose parameter vector starts `[F` (grep of modi.vs) and a `step` of 194 lines (modi.vs:731-924), which THE
SEEN CALLEE cannot inline (depth < 4 at analyzer.vs:6520; no recur in the callee's body, :6464). So the done bar here is: **the modi shape — state from a constructor, threaded through helpers and a large
step fn — classes LOCAL and its cells' collections are updated in place** (the plan's "takes the in-place path"), with
the frame-local cases kept. The cells themselves leave the heap only where ESC's own inlining reaches every helper;
§5 gives the measured row for each case.

## 1. What exists today

**The two purity inferences.**

- `vs.macros/purity-infer` (`src/vs/macros.vs:8837`, its dispatch `purity-infer2` :8780, `purity-join` :5382, rosters
  `-pure-builtin?` :5125 and `-impure-builtin?` :5338, public `inferPurity` :8849). Answers "pure" / "impure" /
  "unknown" from head names; a local call head is "pure" (`purity-sym` :8698, locals first). VERIFIED by grep: nothing
  in `src/` calls `purity-infer` or `inferPurity` except its own recursion (the archaeology's row 13 says "used by the
  fold/par gates"; on this tree it is not — the gates use F1). Its roster is still read, through `purity-sym`, by
  F1's `f1-core-verdict` (analyzer.vs:7096).
- F1's gate (`src/vs/analyzer.vs` 6975-7560): `f1-purity` :7346 (a form in value position), `f1-arg-purity` :7376 (a fn
  where it is called), `f1-call-purity` :7315, `f1-qverdict` :7127, `f1-core-verdict` :7096 (macros' roster plus
  `f1-core-extra-pure?`), the per-unit table `f1-verdicts` :7000 filled by `f1-note-def!` :7514 and `f1-verdict!`
  :7113. A local call head is "unknown"; a self call reads no verdict yet; a `:dynamic` / `:redef` name or a
  with-redefs'd one (`f1-meta-rebind?` :7394, `mark-redef-vars!` :4885) is "unknown". The table lives in an atom for
  one compile; nothing crosses records.

**ESC and THE UNSHARED CELL** (analyzer.vs 5897-6830). `ua-let-form` :6668 is tried by `vs-analyze-list` :6798 at
:6824 (before THE VIEW, IN FLIGHT `rv-form` :3826 and THE COUNTED RANGE). The header :6378-6398 states the three
classes: (a) LOCAL, (b) READ-SINK, (c) SHARED. THE CELL MAP `esc-sra-let` :6568, THE SEEN CALLEE `esc-inline-call`
:6444 / `esc-inline` :6505 (unit defns of this namespace from `agg-defs` :8920 via `f6-direct-def-ent` :9733, depth
< 4, no recur, hygienic), THE CARRIED LOOP `ua-carry-loop` :6358, `esc-zh-loop` :6630, THE TRY in `ua-exit`, the
read-through heads :5966. User namespaces only (`java-lowering?` :20142). `VS_ESC_TRACE=1` traces refusals
(`esc-trace!` :5926).

**ZH** (analyzer.vs 12318-14065). Header :12318-12339; `zh-init-ok?` :12341 (seed: an empty literal, or a local
bound outside the loop — P9); `zh-on?` :12351 (`VS_ZH=0` off); `zh-capture-head?` :12385; `zh-read-ok?` :12404 (a
read is the first argument of core `get` / `count` / `nth`); `zh-lin` :12655; THE OWNED LOOP ACCUMULATOR :12737,
`zh-loop-site` :12830, `zh-site` :12884; THE LAZY SPINE :12907; `zh-var-check` :12446 and `zh-guard` :12451 (the
with-redefs guard: a site runs as written when a guarded var no longer holds the fn it was made from); `zh-walk-top`
:14060; `zh-splice` :14065; named steps copied once per root form as `NAME__zh`.

**L21 / EM7 last-use frees** (analyzer.vs 23185-23850). Header :23185-23220 (A1 drop, A2 supersession, A3 fresh bit,
C2–C4). `lu-fresh` :23224 with `lu-fresh-name?` :23226 and `lu-add-fresh!` :23239; `lu-noret` :23390, `lu-noret?`
:23397, `lu-arity-notes!`, `lu-note-noret!` :23451, `lu-note-def!` :23474 (called at :1917 for every def); the use
classifier `lu-use` :23564 and `lu-use-call` :23542, which reads a callee's notes **only for a corpus callee (`vs.*`)**:
"a session is a REPL, and a caller framed under a user callee's summary would run against a later redefinition"
(:23548-23551). Hooks: `lu-let-form` :1302, `lu-loop-form` :1348.

**Where the passes run.** `auto-walk-eligible?` :16245 (root scope, program namespaces only — not `vs.*`, :16249) notes
every root def (`f1-note-def!`, `agg-note-def!`, …, :16258); `auto-walk-analyze` :16324 runs KSR, F5, ZH
(`zh-walk-top`), F1, then splices ZH's helper defs (`zh-splice`) in front of the root form. ESC and L21 run later,
inside `vs-analyze-list` and the let / loop analysis. ESC's own note (:6618-6622, and the G3 hoist note :12481-12484)
records that a def cannot be added from inside ESC because the root's splice has already run.

**Records** (`src/vs/toolchain/records.vs`). `record-text` :1886 writes `vs-record 1`, name, source, span, order,
module lines, leaf lines, `inline` lines (from the session dump's J rows, parsed at :1569 inside `units-of` :1557;
written by `boot.vs` `ses_unit`, boot.vs:230 and :15422), then `layout`; `with-minter` adds `minter`. `record-digest`
:216 leaves out only the provenance lines `layout ` `minter ` `order ` (:197): any other line is in the digest a
dependent's `built/` stamp names, so a changed summary line re-stamps and recompiles every caller built against it
(`docs/procedure.md` §1 step 5, the provenance rule).

**The memory model it describes.** THE TALLY (`docs/memory-model.md` §THE TALLY): the writer holds what it stores and
drops what it lets go; a count reaching zero queues the block under the epoch; a lost CAS frees its own log; a frame's
own last-use frees skip a block a holder counts. "What the model does not contain" (memory-model.md :124-143): no
reachability scan, no collector, no arena or scratch beyond rule 12's four clauses. Ownership here adds no mechanism:
it decides, at compile time, which of the existing operations (an in-place transient write, `rt-drop-own`,
`rt-supersede`, no cell at all) a site may use. Volatiles are ephemeral atoms and `vswap!` is a swap
(`docs/semantics.md` §Volatiles, :304-317); a plain-write `vswap!` was dropped by ruling (archaeology row 9) — this unit
does not reopen it: the sound form is no cell at all.

**The capability registry** (`src/vs/cap.vs:14`, `vs.cap/capabilities`, 35 names: `"wasi:…"`, `"vsx:eval"`,
`"vsx:threads"`, `"vsx:host"`). Unit 4 turns each into an effect label; this unit reserves the place.

**Pins that must stay green** (they pin the shape passes this unit leaves as clients): `test/vs/escape_analysis_test.vs`,
`test/vs/unshared_atom_test.vs`, `test/vs/zh_local_seed_test.vs`, `test/vs/zh_with_redefs_test.vs`,
`test/vs/zh_bare_source_test.vs`, `test/vs/transient_owner_test.vs`, `test/vs/transients_test.vs`,
`test/vs/lu_noret_test.vs`, `test/vs/fold_fusion_test.vs`, `test/vs/canonical_form_test.vs`; and
`test/xfail/vs-temporaries/lu_frees_test.vs` (red on the committed builder by its own docstring).

## 2. Interfaces

Owner of everything here: unit 3, in a new section of `src/vs/analyzer.vs`, **"EFFECTS AND OWNERSHIP (U3)"**, placed
after F1's gate (it reads `f1-qname` :7056, `f1-core-head?`, `f1-local?`, `f1-meta-rebind?`) and before ESC
(analyzer.vs:5897 is earlier in the file; the section is reached through `declare`, as ESC already declares ZH's
names at :6398). Internal names are prefixed `eo-`. Three public names are the ones unit 5 already wrote against
(`U5-fused-pipelines.md` §2.1): `row-of`, `own-of`, `param-use`. Open question 1 is whether this belongs in unit 1's
file instead.

### 2.1 The effect row

```clojure
{:labels #{:alloc :read-cell :write-cell :throw :io :spawn :any}   ; any subset; #{} is pure
 :cells  #{[:r [:p 0 :code]] [:w [:g "my.ns/counter"]]}            ; cell effects that leave the frame
 :latent #{0}}                                                     ; params this fn CALLS (their rows join at a call)
```

- Labels: `:alloc` (builds a block), `:read-cell` / `:write-cell` (deref / swap!, reset!, vswap!, vreset!,
  compare-and-set!, a `^:mutable` field's `set!`), `:throw` (an explicit `throw`, or `ex-info` thrown), `:io` (a
  host-bound Var, the `-impure-builtin?` I/O names, `rand*`, clocks), `:spawn` (`future`, `pmap`, `send`, `agent`
  work, `thread`), `:any` (an unknown callee was reached: a local call head, a forward reference, a `:dynamic` /
  `:redef` / with-redefs'd var, interop, `apply` over an unknown fn, `eval`). **Unit 4** adds one label per name of
  `vs.cap/capabilities` (strings, e.g. `"wasi:cli/stdout"`) and refines `:io` into them; nothing here reads `:io`
  except the purity projection, so the refinement changes no answer of this unit.
- Partiality of a builtin (`nth` out of range, integer `/` by zero) is not `:throw`: both existing inferences call
  those pure, and unit 5's rule 3 (`U5-fused-pipelines.md` §2.5) is written for explicit throws.
- Cell targets: `[:p i k…]` the cell reached from parameter i through keyword keys k…; `[:g "ns/var"]` a cell held by
  a var; `[:free "name"]` a free symbol (only from `eo-effect-of-form`). A cell created in the frame whose binding
  class is `:local` (§2.3) contributes **no** cell effect and no `:read-cell` / `:write-cell` label: its effects are
  masked (PLAN §6: "The unshared atom is a cell whose effect row stays in its frame").
- Calling a fn value: a call of parameter i adds i to `:latent`; at a call site `(h a0 … an)` the callee's `:latent`
  indices are instantiated with the arguments' latent rows (a fn literal's body row, a var's summary row, `:any` for
  anything else). `(mapv inc xs)` is `#{:alloc}`; `(mapv f xs)` with f a parameter puts f's index in `:latent`.
- The row is of the source as written: an allocation a rewrite later removes still reads `:alloc` here (unit 7's
  claims are about the rewritten code). `:alloc` means the program builds a block: a collection, a closure, a cell, a
  string, a record, a lazy seq. A number's box is not counted: whether a number is boxed is unit 2's representation
  choice, and both existing inferences call arithmetic pure.
- A lazy result's deferred effects are charged where it is built: `(map println xs)` carries `:io` though nothing
  prints until it is realized. That is conservative, and it is `purity-infer`'s answer.
- **Which summaries a caller reads.** Only those of definitions that precede the caller in its file, or that live in
  a namespace its file requires (their records), or the corpus. A forward reference (`declare` then a later `defn`)
  is `:any`, whatever the session or the records tree happens to hold, so a record's summary never depends on build
  history (CLAUDE.md, "build-twice"; F1's same rule for a self call, analyzer.vs:7511-7513).

**Purity projection** (`eo-purity [effect] → "pure" | "impure" | "unknown"`): "impure" when the labels meet
`#{:write-cell :throw :io :spawn}` or any unit-4 capability label; else "unknown" when they hold `:any` or
`:read-cell`, or `:latent` is non-empty; else "pure". `^:pure` / `^:impure` marks (`readFusionFlags`, macros.vs:8838)
override as they do today (NOT YET READ by the section: no client reads the projection of a marked definition before
step 4, which adds it). `eo-purity-of-form [form]` answers the gate's convention (`f1-purity`'s, and `inferPurity`'s):
for a fn literal, the row of calling it; for any other form, the row of evaluating it, free symbols unknown.

**Deliberate differences from the gate** (`f1-purity`, measured row by row in the dev-image session 2026-12-11,
receipt §9), each pinned by `the-deliberate-differences`: a frame-local cell's writes are masked, so
`(let [v (volatile! 0)] (vswap! v inc) @v)` is "pure" where the gate says "impure"; and `(reduce + 0 (range 10))` is
"pure" where the gate says "unknown" (F1 does not read `reduce`'s fn argument; the row instantiates it). On the other
seventeen rows of the test's table the projection equals the gate, the local call head included: F1 already answers
"unknown" for `(fn [g] (g 1))`. The one place masking can differ at a fused site is a step fn that creates and writes
its own cell, which F1 calls impure and the projection pure; whether any fused site's step does so is NOT VERIFIED,
and step 4 re-runs `fold_fusion_test.vs` and `canonical_form_test.vs` to pin it. `vs.macros/purity-infer` is no
reference: `inferPurity` called from a user program traps on the shipped pair (`wasm trap: unreachable` in
`vs.macros/readFusionFlags`, receipt §9), so the spec's first comparison could never have run.

### 2.2 The ownership summary

```clojure
{:params [:borrowed :consumed :shared]   ; one per fixed param; a rest param is :shared
 :result :fresh}                         ; :fresh | [:reuse i] | [:alias i path] | :scalar | :shared
```

- `:borrowed` — the callee neither keeps the argument nor any block of it past the call, and does not return it whole:
  it reads it, derefs it, writes cells reached from it, passes it to borrowed parameters. A part may be returned
  (`[:alias i path]` with a non-empty path): the argument's own top block stays the caller's.
- `:consumed` — the argument, whole, may flow into the result (returned, stored in a value the callee returns, or
  updated by path copy or in place into the result) and nowhere else.
- `:shared` — it may reach anything else: a cell (an atom, a volatile, a var — a value written into a cell is
  shared even when the cell is reached from a borrowed parameter), a collection the callee does not return, a closure or lazy
  body (`zh-capture-head?`'s list, analyzer.vs:12385-12397, is the capture set), another thread, a thrown exception's
  data, an unknown callee, a rest param.
- Result: `:fresh` (a block no one else holds: a literal, a constructor, a fresh callee's result); `[:reuse i]`
  (param i updated — unique exactly when the argument was; FBIP: an owned argument may be updated in place);
  `[:alias i path]` (param i or a part of it, unchanged; path elements are keywords for `(:k x)` / `(get x :k)`, `"@"`
  for a cell's content, `"*"` for an element); `:scalar` (a number, boolean, nil, keyword, char — from unit 1's type,
  or a literal); `:shared` (anything else). Joining two paths' results: `[:alias i []]` and `[:reuse i]` join to
  `[:reuse i]` (unchanged is the trivial update); any other two different results join to `:shared`.
- A recursive group is solved by fixed point from the optimistic bottom (`:borrowed`, no result yet, empty row)
  upward; each lattice is finite (`:borrowed < :consumed < :shared`; result to `:shared`; labels a finite set over the
  definition's names), so the iteration ends. "No result yet" is the join's identity: a call of a definition whose
  summary is still the bottom contributes nothing to its caller's result (it has not returned on any path read so
  far). `:fresh` cannot be the bottom: `:fresh` joined with `[:alias 0 []]` is `:shared`, and `put-all`
  (`u3_ownership_test.vs`) would never reach the `[:reuse 0]` its test pins. A definition that never returns (every
  path throws or recurs) is written `shared`.
- Unknown callee (§2.1 `:any`): every argument `:shared`, the call's result `:shared`.

### 2.3 Binding classes (ESC's classes, from ownership)

`eo-binding-classes [src qname] → {"name" class}` for every let / loop binding in the body of `qname` (the test
surface; the analyzer computes the same per let as it analyzes it). Classes:

- `:read-sink` — the value is fresh, and every use is a read or a borrowed argument (L21 A1's "every use is a READ",
  extended to user callees through their summaries). L21 drops it at its last use; THE IN-FRAME VIEW may never build
  it.
- `:local` — the value is fresh (a literal, `(atom x)` / `(volatile! x)`, a `:fresh` call, a map whose values are such),
  and every use is a read, a borrowed argument, a cell write's target, or a consumed position whose result rebinds the
  same name linearly (ZH's rule); it is never captured, stored, returned, sent to a thread, or passed to `:shared`.
- `:shared` — anything else (ESC's (c)).
- `:scalar` — an immediate (unit 1's type); no class applies.

`own-of [form env] → :owned | :borrowed | :shared` (unit 5's contract, `U5-fused-pipelines.md` §2.1): `:owned` when the
form is a fresh value or the last use of a `:local` / `:read-sink` binding; `:borrowed` when it reads a binding another
holder keeps; else `:shared`. `param-use [fn-form i] → :borrowed-read | :escapes`: `:borrowed-read` when the fn
literal's own summary has param i `:borrowed` and no cell effect through it. `row-of [form env] → labels`: the label
set of `form` (for a fn literal, of calling it), `:latent` folded to `:any`. `env` is `{:locals <F1's locals vector>
:ns <nsc> :classes <binding classes in scope>}` — F1's locals shape (`f1-locals0` :7007).

### 2.4 The query and plumbing functions (analyzer.vs, the U3 section)

| function | what | hooks into |
| --- | --- | --- |
| `eo-on?` | `VS_OWN=0` turns every U3 rewrite off (the passes run exactly as today); unset or other, on | read once, as `zh-on?` :12351 |
| `eo-trace!` | `VS_OWN_TRACE=1` prints each summary, class and refusal with its reason | as `esc-trace!` :5926 |
| `eo-note-def!` [qualified name-sym dmeta init ns] | infers the def's summary (one per arity), stores it in this compile's table `eo-table` (an atom, newest last, the `f1-verdicts` idiom); handing it to unit 1's record channel is step 5. The arguments are the ones `vs-def-core` has in hand where it calls `lu-note-def!` | to be called beside `lu-note-def!` at :1917, which every def reaches — corpus namespaces too, where `auto-walk-eligible?` (and so `f1-note-def!`) does not run. NOT CALLED YET: the call is on the probe pair's change list (§3 step 2) |
| `eo-note-top!` [form ns] | notes a `(defn …)` / `(defn- …)` / `(def …)` from its source form: what `eo-infer-source` calls after analyzing each form | test surface |
| `eo-intrinsic-class` [name] | the intrinsic roster (§3 step 2): a kernel leaf's class, 0 for a leaf with no row | read where a callee has no definition and no core class |
| `eo-summary-of` [qname argc] | this compile's table; then the loaded-record summary (unit 1's reader); then the pair's corpus table (unit 1); else `nil` (= unknown) | — |
| `eo-infer-source` [src] | reads and analyzes a source string in a fresh compile and answers `{qname [summary …]}`, each summary `{:arity n :rest bool :effect … :own …}` | test surface; drives `vs.reader/read-string-all` and `vs-analyze` as `test/vs/source_loc_test.vs` does |
| `eo-summary` [sums qname] / `eo-summary-arity` [sums qname n] | the one fixed arity's summary / arity n's | test surface |
| `eo-effect-of-form` [form] | the row of evaluating one form in namespace `user`, free symbols unknown | test surface |
| `eo-purity`, `eo-purity-of-form` | §2.1 | F1: `f1-qverdict` :7127 answers `(eo-purity …)` of a user callee's summary when `f1-verdict-find` has none; `f1-core-verdict` :7096 answers the corpus summary's projection when there is one, the roster otherwise |
| `eo-lines` [summary] / `eo-parse-lines` [lines] | the record text of §2.5 and back | unit 1's channel |
| `eo-binding-classes`, `row-of`, `own-of`, `param-use` | §2.3 | ESC, ZH, L21, unit 5 |
| `eo-walk-top` [form ns] | the root-form rewrites of §3 step 8 (THE CONSTRUCTOR SEEN, THE OWNED CELL) | `auto-walk-analyze` :16324: `ow (if (eo-on?) (eo-walk-top f5 ns) f5)` between F5 and ZH, its instance defs pushed onto `zh-helpers` so `zh-splice` puts them in front of the root form |

"The effect rows replace `purity-infer`" is done at its live consumer: F1's gate is the only reader of purity on this
tree (`purity-infer` / `inferPurity` have no caller in `src/` but their own recursion, VERIFIED by grep), so F1 reads
the projection (step 4) and `vs.macros/purity-infer` is left as it is until unit 8 deletes it in a commit that says
why. The u3 test compares the projection with F1's gate (§2.1). No call from macros.vs into the analyzer is added
(macros.vs is compiled first).

### 2.6 How the section reads a body (as built, 2026-12-11)

- **No analysis, no expansion.** The inference walks the source form. `->` and `->>` are read as the nested calls they
  write; the structural heads (`let`, `loop`, `if`, `cond`, `case`, `try`, `doseq`, `for`, `future`, `lazy-seq`, …,
  `eo-struct?`) each have their own rule; any other macro — a user macro or a core macro with no rule — is `any`, and
  every name of the frame it mentions escapes. An expansion's gensyms are the compile's own, so a summary read through
  one would depend on the compile.
- **Callees.** A local call head is `any` plus a latent index when the local is a parameter. A name of this compile
  reads its summary from `eo-table` (the definition before the caller; a later one, a `^:dynamic` or `^:redef` var, a
  var holding a value, and a name a `with-redefs` of the namespace marks are `any`). `clojure.core` is read by class
  (`eo-core-class`: 20 classes over 252 names), then by the intrinsic roster (`eo-bare-class`: the bare name's own
  row, an intern leaf, else the row of its namespace's spelling, `vs.analyzer/make-list` for a bare `make-list` in
  analyzer.vs), then by F1's roster (`f1-core-verdict`); a qualified name with no summary by the intrinsic roster,
  then `clojure.string/` and `vs.core/` names by `f1-qverdict`. Everything else is `any`.
- **A fresh table per source.** `eo-infer-source` and `eo-binding-classes` empty `eo-table` for their run and put the
  caller's back, and an `(ns name …)` form opens its namespace, so a summary never depends on what an earlier source
  noted.
- **Recursion and loops.** A self call reads the definition's current entries and the arities are re-inferred until
  they repeat (at most 8 rounds, then the unknown callee's summary); a loop body is re-walked until its carried values
  repeat (at most 5 turns); each arity has a budget of 40,000 walk steps, past which it gets the unknown callee's
  summary. Mutual recursion across definitions is read in file order, so the first of a group sees the others as
  forward references (`any`); unit 1's call-graph order (§6) is what lifts that.
- **Views hold their argument.** `seq`, `rest`, `vals`, `subvec`, `take` … answer a new block that holds the argument
  (class 3), so a binding read only through a view is still `:read-sink` and one whose view is returned is not.
- **A destructured name is a part.** A name a vector or map pattern binds is a part of the value (`eo-bind`): its
  return borrows the argument, so `(fn [[k x]] x)` is `:borrowed-read` for unit 5. Two names are the value whole:
  the pattern's own `:as` name (`eo-pat-as`) is the value itself, and a vector pattern's `& name` (`eo-pat-rest`) is a
  view that holds it, as `nthnext`'s is. A nested pattern's `:as` is a part (it names an element). Until `a6bd5c1aa`
  every destructured name was read as both, so a returned part consumed its argument (u5's report via C,
  receipt §24).
- **A constructor-built state is `:local` and its cell labels stay.** In the modi shape the state comes from a
  constructor's `:fresh` result, so the frame owns it (`:local`, `own 1 c -> fresh`), but the row keeps `read-cell` and
  `write-cell` with no target (`effect 1 alloc,read-cell,write-cell`): the cells were made in the callee's frame, and
  masking is only for a cell the frame itself made. THE CONSTRUCTOR SEEN (step 8) is what brings them into the frame.
- **Not yet read:** liveness, and the marks. `own-of` answers `:owned` for a fresh value and `:borrowed` for a
  binding of the frame; §2.3's "the last use of a `:local` / `:read-sink` binding is `:owned`" needs L21's last-use
  facts, which step 6 joins, and until then such a use answers `:borrowed` (the weaker answer: a client copies where
  it could have taken). The `^:pure` / `^:impure` marks are read by no part of the section (§2.1).
- **Bytes.** `cell` entries are sorted by bytes through the reader's cursor (`vs.reader/make-reader`,
  `cursor-peek-byte`, as `wm-cursor` does): no host string method is called (THE LINK's DROP_HC rule).
- **State.** The frame's state is plain atoms reset per frame, the `f1-verdicts` idiom: the analyzer runs on one
  thread at compile time (`f1-mode`'s note). Nothing here allocates outside the writer's rules, frees, counts or
  scans.

### 2.5 The record lines

One `effect` and one `own` line per arity, after unit 1's summary line(s) and before `layout` (record-text,
records.vs:1886-1900). Both are inside the record digest (they are not provenance, records.vs:197): a summary that
changes re-stamps every dependent, which is what makes a caller built against a summary recompile when it changes.

```
effect <arity> <labels> [<cell> …] [latent=<i>,<j>…]
own <arity> <modes> -> <result>

arity   := <n> | <n>+          ; n fixed params, + a rest param
labels  := - | <label>(,<label>)*   ; canonical order: alloc read-cell write-cell throw io spawn any, then unit 4's names sorted by bytes
cell    := r:<target> | w:<target>  ; sorted by bytes
target  := p<i>(.<kw-name>)* | g:<ns>/<name>
modes   := - | <m>(,<m>)*      ; m: b (borrowed) c (consumed) s (shared)
result  := fresh | scalar | shared | reuse:<i> | alias:<i>(.<step>)*   ; step: a keyword name, @, *
```

Examples (from the u3 tests): `(defn emit! [F x] (vswap! (:code F) conj x))` →

```
effect 2 alloc,write-cell w:p0.code
own 2 b,s -> alias:0.code.@
```

`(defn hof [f xs] (mapv f xs))` → `effect 2 alloc latent=0` / `own 2 b,b -> fresh`.

## 3. The work, in dependency order

Steps 2, 3 and 5's parse / print functions are callable code: they go green on THE FAST LOOP (an `eval` of the form
into the dev image, its test called directly) — provided a session-compiled fn can call the analyzer's own entries,
most of which take four arguments (`vs-analyze form scope ns opts`): `docs/escape-analysis-ARCHAEOLOGY.md:57-60`
records `ArityException (4)` for a session fn calling a ≥4-argument fn (VERIFIED there 4:00 PM ET), and that a
redefined analyzer fn is not reached by the session's own compile, so the analyzer's own use of the new passes needs a
probe pair; and `docs/dynamic-link-abi.md` §3's `u.d0-8` row says the four-to-eight-argument members
"ride the next cut". Whether they are in the current dev image is NOT VERIFIED; if not, steps 2, 3 and 5 are gated on
the same probe pair as the rest. Everything that changes what the analyzer emits — steps 4, 6, 7, 8, 9
— is the analyzer's own compile, which THE SESSION does not reach (archaeology, "Notes from building on it", VERIFIED
2026-12-06): those need **one probe pair** (`vs build --link <work>`, [price:probe-pair], `docs/procedure.md` §1 step
7). Per rule 22 the probe pair is linked **once**, after steps 2–9 are all written and their fast-loop parts gated;
step 5's kernel half (the summary transport) needs a **landing** and is shared with unit 1.

1. **Measure** (rule 18). On the shipped pair: the allocation pins of `escape_analysis_test.vs` and the museum c16 rows
   (§5); `VS_ESC_TRACE=1` over `src/engine/emit-c/modc-vs/modi.vs` to record which lets ESC refuses and why (the
   census this unit must move); whether the q-vol / cell-map / v1 / v7 / mb7 probe files still exist anywhere (the
   archaeology's are not in this tree — NOT VERIFIED where they live). No code. Output: rows in
   `docs/receipts/2026-12-11-type-system-phase0/` (the coordinator's) or this unit's own receipt.
2. **Effect rows.** `eo-note-def!`, `eo-summary-of`, `eo-infer-source`, `eo-effect-of-form`, `eo-purity`,
   `eo-purity-of-form`, `row-of`; the intrinsic roster (kernel and host members a corpus def calls, e.g. `vs.core/rt-*`,
   `prog-h-*`, declared by hand with the label each carries — F1's `f1-qverdict` :7127-7140 is the precedent for
   `rt-typed-t` / `rt-struct-*`); masking for `:local` cells (needs step 3's classes). Files: analyzer.vs.
   Green: `u3_effect_rows_test.vs` deftests `representative-rows`, `cells-through-params-and-vars`,
   `latent-rows-instantiate-at-the-call`, `unknown-callees-are-any`, `a-frame-local-cell-is-masked`,
   `multi-arity-rows-are-per-arity`, `the-intrinsic-roster`.

   **IN THE SOURCE 2026-12-11** (analyzer.vs:7550-9530; every deftest named here passes with the section loaded into
   the dev-image session, receipt §10, §14 and §15; under `vs test` they stay red until a pair is linked from records that
   carry the section). Two parts wait, each for a stated reason:
   - **The call from `vs-def-core`** is not installed. It has no reader before step 4; it is the analyzer's own
     compile, which THE SESSION does not reach, so it cannot be gated on the fast loop; and its cost is measured
     (§5): the inference over analyzer.vs's 1,599 definitions took 40.5 s in the session. It goes on the probe pair's
     change list with step 4's readers, where its cost is measured on compiled code before it is kept.
   - **The intrinsic roster has 378 rows** (`eo-intrinsic-class`; receipt §14 names the kernel body each of the
     first 43 was read from, §17 the next 24, §18 the next 12, §19 the next 17, §20 the next 9, §21 the next 7, §22
     the next 35, §23 the next 5, §25 the next 35, §26 the next 8, §27 the next 16, §28 the next 31, §29 the next 15, §30 the next 9, §31 the next 15, §32 the next 5, §33 the next 11, §34 the next 21, §35 the next 23, §36 the next 12, §37 the last 25). A bare row is an `src/vs/intern.vs` leaf, the same body in every namespace; a qualified row is a spelling
     `program_runtime.vs` binds by a ground row or a `prog:` export, and holds for that spelling alone. By class
     (`eo-core-class`'s numbers, and the same code as a core fn of the class):
     - 1, reads its arguments and answers a scalar — `form-count`, `scope-form-count`, `js-length`, `form-list?`,
       `form-vector?`, `form-map?`, `reader-symbol?`, `reader-keyword?`, `analyzer-string?`, `string-length`,
       `string-starts-with?`, `vs.form-runtime/formCount`, `isList` / `isVector` of `vs.reader-host/` and
       `vs.form-runtime/`, `vs.reader-host/isSet`, `vs.analyzer/form-set?`;
     - 2, answers a part of its first argument — `form-nth`, `js-nth`, `polymorphic-nth`,
       `vs.form-runtime/formNth`, `vs.reader/aget-slab`;
     - 4, updates its first argument and stores the others in it, as `conj!` and `persistent!` do —
       `reader-accum-push` (of `vs.analyzer/`, `vs.reader/`, `vs.ir/`, and `vs.kernel-collections/reader_accum_push`),
       `make-list` / `make-vector` (of `vs.analyzer/`, `vs.reader/`, and `vs.form-runtime/makeList` / `makeVector`);
     - 6, builds a new block from reads, as `str` and `name` do — `reader-accum-new` (the same four spellings),
       `vs.analyzer/reader-symbol`, `vs.reader/reader-symbol`, `vs.reader-host/sym`, `reader-symbol-name`,
       `reader-symbol-ns`, `substring-from`.

     core.vs calls the kernel's `prog:vs.core/` exports by bare name; each row below is the export's body, and a bare
     call in `vs.core` reads it through `eo-bare-class` as a bare builder in `vs.analyzer` does:
     - 1 — `rt-nil`, `rt-nil?`, `rt-map?`, `rt-truthy?`, `rt-str-byte?`, `rt-strlen`, `rt-vcount`, `rt-kstat-at`,
       `num-add`, `num-long` (a number in every arm of `$n_arith` / `$n_icast`; a number's box is not `:alloc`, §2.1);
     - 2 — `rt-seqat`, `rt-hof-at` (`$seqat`), `rt-struct-get` (`$sst_at`);
     - 4 — `rt-accpush` (`$accpush`; it answers the builder), `rt-vconj` (`$vj!`), `rt-passoc` (`$passoc`, `assoc`'s
       body on a map: a cast refused is partiality, not `:throw`, §2.1);
     - 6 — `rt-accnew`, `rt-map0`, `rt-vec0`, `rt-scat`, `rt-ssub`;
     - 17 — `rt-call1`, `rt-call2`, `rt-call3` (`$pcall<k>`: the fn argument called with the others). `apply`'s
       reading hands the fn each argument or a part of it, which holds what the call hands it, so the fn's row
       instantiates there (`:latent` for a parameter) instead of `any`.

     reader.vs calls its cursor leaves by bare name; each `vs.reader/` row is the leaf its ground row binds. The
     cursor's position, line and column are moved in place, so the cursor is a cell of its first argument, and five
     readings that exist for these rows alone sit in `eo-class-call`:
     - 16 — `make-reader` (a new cursor holding its input: a cell the frame made, masked while it stays there);
     - 23 — `cursor-pos`, `cursor-peek-byte`, `cursor-at-end?`: the cell read, a scalar out;
     - 24 — `cursor-advance-byte`: the cell moved (a write, as `swap!` is), the byte out;
     - 25 — `cursor-peek`, `cursor-loc`: the cell read, a new string or `[line col]` out;
     - 26 — `cursor-advance`: the cell moved, a new one-character string out;
     - 27 — `reader-error!`, `eof-error!`, `eof-error-after-hash!`: an ex-info built from the message and the
       reader's line and column, thrown (`:alloc`, `:throw`, the reader read, the message kept by the thrown value);
     - 6 — `cursor-slice`: a new string of the input's bytes.

     A second batch of core.vs rows (receipt §19): 1 — `num-sub`, `num-mul` (`$n_arith`), `num-lt` (`$pcmpf`),
     `num-band` (`$n_bitop`), `rt-floor-div`, `rt-num`, `rt-num?`, `rt-str?`, `rt-text?`, `rt-lazy?`, `rt-seqkind`,
     `rt-seqn`, `rt-hof-len`, `rt-str-find`; 3 — `rt-accvec` (a new vector of the builder's items, which holds
     them); 6 — `rt-mksym2`; 17 — `rt-call0`.

     A third batch (receipt §20): 1 — `rt-sym?`, `rt-set?`, `rt-kw?` (`$box_bool`), `num-ge` (`$pcmpf`, as
     `num-lt`), `rt-char-of-code` (`$ch_of_cp`: a char, read as `char` is; a cast refused is partiality); 3 —
     `rt-seq-from` (`$seq_from`: the seq itself from 0, else a view of it or a copy of its items, read as `seq` and
     `drop` are); 6 — `__vs-strConcat` (no `prog:` export, but its ground row binds `$scat`, `rt-scat`'s body: a new
     string from the two arguments' texts; a class it cannot render traps, which is partiality), `rt-list0`
     (`$pg_list_create`); 16 — `rt-atom-new` (`$katom`: a new atom holding its argument, as `atom`). Left out:
     `rt-struct-set-mut` (`$sst_put`) and `rt-acc-set` write a field of their first argument in place and store a
     value there; class 4 reads an update that answers a new or reused block, and no class reads a field written in
     place, so they stay unknown until one does (§20; the sixth batch reads them, classes 28 and 29).

     A fourth batch (receipt §21): 1 — `rt-var?` (`$box_bool` of `$varp`), `num-addp` (`$n_arith`, as `num-add`);
     2 — `rt-cell-first`, `rt-cell-rest` (a CONS cell's two slots); 3 — `rt-lix` (`$lix`: its argument itself, or a
     new builder holding a list's items, read as `rt-seq-from` is); 6 — `js-typeof` (no `prog:` export; its ground
     row binds `$jstype`, which answers a new string); 12 — `rt-atom-peek` (the atom's value handed out under a read
     epoch, as `deref`).

     A fifth batch (receipt §22): 1 — `num-subp`, `num-mulp` (`$n_arith`), `num-min`, `num-max` (`$n_maxmin`: one of
     the two numbers), `num-div` (`$n_div`; by zero it is refused, which is partiality, as for `/`), `num-shr`
     (`$n_bitop`); the `$box_bool` tests `rt-sorted?`, `rt-ident?`, `rt-thrown?`, `rt-raw?`, `rt-char?`,
     `rt-rec-struct?`, `rt-klist?`, `rt-vec?`, `rt-strlen-gt?`, `rt-nan?`, `rt-transient?`, `rt-fn?`, `rt-cell?`,
     `rt-kvec?`, `rt-kroot?`, `rt-bigint?`, `rt-acc?`; and the readers of a count, a kind, a byte or a number:
     `rt-count`, `rt-trunc`, `rt-idx`, `rt-nkind`, `rt-typed-kind`, `rt-arr-kind`, `rt-str-byte-at`, `rt-text-count`,
     `rt-char-code` (a refused cast is partiality). 3 — `rt-acclist` (`$plist_acc`: a new list holding the builder's
     items, as `rt-accvec`). 6 — `rt-ssub-r` (`$ssub`, as `rt-ssub`), `rt-jstype` (`$jstype`, as `js-typeof`).

     A sixth batch (receipt §23), with two readings that exist for these rows alone: 1 — `rt-struct-shape`; 6 —
     `rt-struct-alloc`, `rt-struct-alloc-t` (a new struct, its header written); 28 — `rt-struct-set-mut` (`$sst_put`):
     a slot of the first argument written in place (a cell write, §2.2), the third argument stored there (the
     block's when the frame built it, else shared, as `reset!` stores), the first argument answered; 29 —
     `rt-acc-set`: the same write, the stored value answered. A generated constructor (an allocation, a set per
     field, the struct answered) reads as F1's gate reads it: the frame's own block, its writes masked, its fields
     consumed into a fresh result.

     A seventh batch (receipt §25): 1 — the `box_bool` tests `rt-vec-in?`, `rt-finite?`, `rt-bool?`, `rt-float?`,
     `rt-int32?`, `rt-mfn?`, `rt-regex?`, `rt-ns?`, `rt-xf?`, `rt-seqview?`, `rt-map-entry?`, `rt-bin?`, `rt-long?`,
     `rt-cons?`, `rt-vfn?`, `rt-tuple?`, `rt-array-map?`, `rt-same?`, `rt-isint?`; the readers `rt-ch-code`,
     `rt-bin-len`, `rt-xf-kind`, `rt-trunc-div`, `rt-str-find-last`, `rt-fc`; the bare intern-table leaf `type-byte`
     (its ground row binds `$k7tb`) and `vs.core/alength` (`$alen`, a count, refused as `count`'s) · 2 —
     `vs.core/aget` (`$aget1`, an element, nil past the end), `rt-fnth`, `rt-xf-arg`, `rt-ns-name` · 3 —
     `rt-map-entry` (a new entry holding k and v) · 6 — `rt-sorted-map0`, `rt-sorted-set0` · 16 — `rt-volatile-new`.
     `aget` and `alength` are keyed `vs.core/`: a program's `aget` is core.vs's `prog--aget--2`, not the ground row.

     An eighth batch (receipt §26), the slab frame family, compiler intrinsics the emitter lowers in place in every
     namespace (so the lowering is their body, and they are keyed bare). A frame's slots are written after it is built
     (core.vs's lazy seqs), so a slot is a cell: 12 — `frame-slot-offset`, `frame-slot-string`; 23 —
     `frame-slot-int`; 28 — `frame-set-slot-int`, `-offset`, `-string`; 6 — `frame-create` (`$fcre`); 1 —
     `frame-count`.
     A ninth batch (receipt §27): names the corpus calls bare and no corpus file defines, intern-table leaves and
     the emitter's heap-class tests, each declared from its backend.vs lowering and keyed bare. 1 —
     `polymorphic-count`, `js-string?`, `quote-not-object?`, `js-array?`, `quote-array?`, `reader-array?`,
     `object-or-form?`, `ref-instance?`, `cons-instance?`, `lazy-seq-instance?`, `eof-sentinel?`, `skip-sentinel?`,
     `splice-marker?`, `string-ends-with?`, `js-nan?`; 6 — `string-concat-3` (a fresh leaf per `runtime_str_flat`
     step).
     A tenth batch (receipt §28): 31 `vs.core/` leaves ranked 31–130 among core.vs's unknown callees, each classed as
     the core fn of the same shape. 1 — `num-gt`, `num-le`, `num-bor`, `num-shl`, `rt-addr`, `rt-int`,
     `rt-state-fcount`, `rt-map-has?`, `rt-blob-off`, `vector-count`; 2 — `vector-nth-arm`, `rt-hm-get3`,
     `hash-map-get-arm`, `rt-clo-name`, `rt-aget1`; 3 — `rt-xf-new`, `rt-vfn`, `rt-setof`, `rt-vslice`; 4 —
     `rt-map-assoc`, `rt-map-dissoc`, `rt-set-assoc`, `rt-vconj-lin`, `rt-lconj`, `rt-transient`; 6 — `rt-xf-new-n`,
     `rt-cs-split`, `rt-byte`, `rt-acc-sized`; 13 — `rt-atom-write!`; 29 — `rt-stream-set!`. Class 2 joins the third
     argument of `vector-nth-arm`, `rt-hm-get3` and `hash-map-get-arm` into the result, as `get`'s default.
     An eleventh batch (receipt §29). A `js/` head with no Clojure resolution is interop, `any`, unless its spelling
     has a roster row, which a ground row in program_runtime.vs binds to a kernel leaf by name: 12 —
     `js/kr.runtime_deref`; 1 — `js/kr.runtime_atom_p`, `js/kr.runtime_volatile_p`, `js/kr.runtime_box_i32`. A class
     30 reads a leaf that throws its argument as `throw`'s arm does: `vs.core/rt-rethrow`. And `vs.core/` leaves: 1 —
     `__vs-amContains`; 2 — `list-peek-arm`, `__vs-amGetArm`; 3 — `__vs-hmKeysArm`, `__vs-amKeysArm`,
     `__vs-setSeqArm`, `__vs-listSeqArm`; 24 — `rt-strput`; 28 — `rt-arr-kind!`, `rt-cons-mark!`.
     A twelfth batch (receipt §30): the corpus's other `js/` heads a ground row binds, 1 — `js/Array.isArray`,
     `js/Number.isFinite`, `js/Number.isNaN`, `js/Object.is`, `js/Math.trunc`, `js/Math.abs`; and 1 —
     `vs.form-runtime/isNumberForm`; 2 — `aget`, bare: an intern.vs leaf whose ground row binds the bare spelling (a
     bare name no namespace defines resolves through `clojure.core/`, and the `vs.core/aget` row met it only in
     `vs.core`); 6 — `vs.reader-host/keyword` (a new keyword block, nothing interned).
     A thirteenth batch (receipt §31): 15 `vs.core/` leaves from r22's ranks 31–130. 1 — `num-cast`, `num-bxor`,
     `num-bandn`, `rt-extcid-core`, `rt-persisted?`, `char-code-at-0`, `rt-coll-map-has?`; 3 — `rt-map-keys`,
     `rt-array-zipmap`, `rt-hash-zipmap`, `rt-fobj-jxt`; 4 — `rt-coll-map-dissoc`; 6 — `rt-scatn`; 7 —
     `rt-nano-time` (as `rand`); 17 — `rt-calln` (as `apply`).
     A fourteenth batch (receipt §32): 5 `vs.core/` leaves from r23's ranks 31–130. 1 — `rt-str-hash32` (as `hash`);
     2 — `rt-thrown-value`; 3 — `rt-map-vals` (as `vals`); 4 — `rt-transient-assoc` (as `assoc!`); 12 —
     `rt-stream-ref` (a stream's slot, as `frame-slot-offset`). Not rows, read in the same batch: `rt-store!` (the store
     window's global counter), `rt-acc-cat` (realizes a lazy seq through `pitems`), `rt-try2` (a caught call),
     `rt-atom-cas-id!` (a CAS), `rt-atom-meta-set!` (the atom's metadata), `rt-typed` (as `rt-root-with-meta`).
     A fifteenth batch (receipt §33): 11 `vs.core/` leaves from r24's ranks 130–179. 1 — `list-count` (as `count`),
     `rt-form-tag?`, `rt-form-in?`; 2 — `vector-nth2` (as `nth`); 3 — `__vs-hmValsArm` (as `vals`), `rt-seq-from-raw`
     (as `rt-seq-from`); 5 — `rt-mfn-new`; 6 — `rt-kw-str` (as `name`), `rt-text-subs2` (as `subs`), `rt-strleaf`; 7 —
     `rt-thread-id` (as `rand`). Not rows, read in the same batch: `rt-read-mark` (the thread's read mark), `rt-var-root!`
     and `rt-var-flags-swap!` (the var table), `rt-thread-base!`, `rt-sort` (its fns are arguments 2 and 3, and
     `eo-hof-fn-at?` reads a core fn's fn positions by its name), `am-dissoc-arm` (no body), `mmap/` spellings (as
     `i32`).
     A sixteenth batch (receipt §34): 21 `vs.core/` leaves from r25's ranks 150–299.
     - Class 1:
       - `hash-map-count` and `__vs-amCount` (as `count`);
       - `hash-map-has-arm` and `set-has-arm` (as `contains?`);
       - `num-int`, `num-double`, `num-zero?`, `num-neg?` and `num-quot`;
       - `rt-class-block-size`, `rt-xnum?`, `rt-ratio?`, `rt-bigdec?`, `rt-vecform?`, `rt-state-acc-has?` and
         `rt-xf-argn`;
       - `rt-kw-of` and `rt-kw-find` (as `keyword`).
     - Class 6: `rt-text-subs3` (as `subs`).
     - Class 7: `num-rand` (as `rand`).
     - Class 12: `rt-stream-kind` (the stream's slot 0).
     A seventeenth batch (receipt §35): 23 rows from r26's ranks 270–419.
     - Class 1: `num-equiv`, `num-ushr`, `num-rem`, `set-count`, `vector-has-index-arm`, `rt-struct-index`,
       `rt-type-word`, the five `rt-extcid-*` constants, `rt-mnum?` and `rt-bin-ubyte`.
     - Class 2: `rt-root-meta`, and `rt-get-door`. Class 2 joins `rt-get-door`'s third argument, as it joins `get`'s
       default.
     - Class 3: `__vs-amValsArm` and `rt-zipmap`.
     - Class 4: `rt-transient-dissoc`.
     - Class 6: `rt-xnum-pr`, `rt-mnum-pr`, `rt-ch-pr` and `rt-re-pattern`.
     `rt-map-find` is not a row. It answers a fresh entry that can hold its key argument, and core `find` reads class 2
     with the step `?` by its name.
     An eighteenth batch (receipt §36): 12 rows from r27's ranks 395–544.
     - Class 1: `host-type-of`, `rt-int-key?`, `rt-ktag`, `num-pos?`, `num-float`, `rt-range-n`, `rt-compare` (a
       comparison is a read), `rt-acc-empty?` and `rt-parse-dbl`.
     - Class 2: `__vs-setGetArm`, its third argument joined as `rt-get-door`'s is, and `rt-sorted-cmp`.
     - Class 11: `rt-fobj-cst` (as `constantly`). Its check failed: `eo-hof-fn-at?` did not name it, so its argument
       read as a fn it calls (receipt §36).
     A nineteenth batch, the last (receipt §37): 25 rows from r28's ranks 520–752, the end of its list.
     - Class 1: `num-bigint`, `num-byte`, `num-ubyte`, `num-ushort`, `num-uint`, `num-ulong`, `num-numerator`,
       `num-denominator`, `num-mod`, `rt-litkind`, `rt-f32`, `rt-kwblk?`, `rt-form?`, `rt-stream?`,
       `rt-mix-coll-hash`, `rt-hash-combine`, `rt-sorted-compare` and `rt-sorted-seek` (comparisons are reads),
       `rt-kw-text`, `rt-extcid-sha-off`, `rt-xlit` and `rt-pint`.
     - Class 2: `rt-bigf-bign`.
     - Class 6: `rt-bin-str` and `rt-rgxl`.
     **A row's name tests read the spelling its class came from** (receipt §37, §38). core.vs calls its leaves bare,
     and a bare leaf takes its class from this namespace's spelling (`eo-bare-class`). `eo-core-call` hands that
     spelling on, so `eo-hof-fn-at?` and class 2's join of a default, which name qualified spellings, hold for
     core.vs's bare calls too.

     **A comparison is a read** (receipt §31). A sorted root's lookup (`scanon`, `skey`) calls the root's
     comparator, which can be a program fn. A leaf on that path is read as the core fn it matches — `contains?`,
     `get`, `assoc`, `dissoc` — as the core class table reads them (F1's verdicts). The rows that do so are
     `rt-map-has?`, `__vs-amContains`, `rt-hm-get3`, `hash-map-get-arm`, `rt-passoc`, `rt-set-assoc`, `rt-map-assoc`,
     `rt-map-dissoc`, `rt-coll-map-has?` and `rt-coll-map-dissoc`. No row carries a comparator's effects. The rule
     below that a body that can run program code is not a row is about a value's own code a leaf runs: printing it,
     realizing it, a hook called by name.

     **This is an assumption, not a measured fact** (the coordinator's ruling, 2026-12-12 2:19 AM ET, out/u3.md).
     It covers equality and hash as well as order: a hash map keyed by a deftype runs the program's own `-equiv` and
     `-hash` on every `get` and `contains?`. The rows rest on Clojure's contract that a comparator, a key's equality
     and its hash are pure, as the core table's F1 verdicts do. A comparator, `-equiv` or `-hash` with effects breaks
     every row that calls it, and the type system does not check that.

     **For unit 4.** A comparator's capabilities are charged where the fn value is handed to the root, as any fn
     stored in data escapes, not at the later lookup: `sorted-map-by`, `sorted-set-by`, and `rt-sorted-by`, which
     calls it then.

     Not rows, and why: a body that can run program code is not a row — `rt-str1` and `rt-write` reach `$cv_prstr`,
     which calls the program's `pr-str` closure, and `rt-items` answers its argument, realizes a lazy seq or calls the
     `" vs-jseq"` hook; `rt-var-set!` writes the var table; `make-reader-all` also empties the reader's symbol-meta table (slot 456), a cell this
     vocabulary has no name for; `rt-var-find` reads the var table, a cell this vocabulary has no name for; `num-equals`'s date
     arm calls the `" vs-jequiv"` hook, a callee the walk cannot read; `prog-h-throwable` is a core.vs `defn` below its
     first use (a forward reference, `any` by §2.1); `i32` and `i64` are host and emitter spellings with
     no `prog:` export and no ground row, and `line-view?` is a core.vs `defn` (:19944) below its first call (:483), a
     forward reference (this paragraph called it a host spelling until §29) (this said `__vs-strConcat` too until §20, and `aget`, `alength` and
     `type-byte` until §25: each has no export, but a ground row binds it; and the `frame-*` slot leaves until §26:
     the emitter lowers them in place, and that lowering is their body); `__vs-jsConcat` is
     analyzer.vs's own `defn` below its callers (a forward reference); `rt-epoch-unpin` leaves the thread's reader pin, a
     cell this vocabulary has no name for; `prog-h-class-name`, `prog-h-iface-method` and `prog-h-tuple?` are core.vs
     `defn`s called mostly above their definitions (forward references); `rt-atom-meta-get` reads an atom's metadata
     map, a part of the atom no class reads (class 12's `@` is its value).

     Measured over analyzer.vs at `33b8180c6` (receipt §11 and §14), no roster → twelve rows → 43: calls read as an
     unknown callee 18,260 → 10,586 → 4,460; entries holding `any` 1,435 → 1,311 → 1,019 of 1,519; entries
     projecting "pure" 78 → 181 → 444. macros.vs, twelve → 43: unknown calls 848 → 175, `any` 607 → 435 of 633.
     core.vs read in its own namespace, 43 → 67 (receipt §17): unknown calls 13,894 → 7,284, `any` 2,730 → 2,622
     of 2,837, "pure" 106 → 203; the other three files move by two calls at most (macros.vs 175 → 173). reader.vs,
     67 → 79 (receipt §18): unknown calls 417 → 160, `any` 77 → 57 of 115; analyzer.vs 4,460 → 4,438. core.vs,
     79 → 96 (receipt §19): 7,284 → 6,228, `any` 2,622 → 2,554, "pure" 203 → 267. core.vs, 96 → 105 (receipt
     §20): 6,228 → 5,806, `any` 2,554 → 2,537, "pure" 267 → 284; reader.vs 160 → 151, `any` 57 → 54. core.vs,
     105 → 112 (receipt §21): 5,806 → 5,575, `any` 2,537 → 2,530, "pure" 284 → 291. core.vs, 112 → 147 (receipt
     §22): 5,575 → 4,753, `any` 2,530 → 2,436, "pure" 291 → 385; analyzer.vs 4,438 → 4,429; macros.vs 172 → 170.
     core.vs, 147 → 152 (receipt §23): 4,753 → 4,666, `any` 2,436 → 2,431, "pure" 385 → 386. core.vs, 152 → 187
     (receipt §25): 4,666 → 4,202, `any` 2,431 → 2,395, "pure" 386 → 419; macros.vs 170 → 166; analyzer.vs 4,429 →
     4,428. core.vs, 187 → 195 (receipt §26): 4,202 → 3,992, `any` 2,395 → 2,386, "pure" 419 → 427. 195 → 211
     (receipt §27): core.vs 3,992 → 3,961, `any` 2,386 → 2,381, "pure" 427 → 432; reader.vs 151 → 121, `any` 54 →
     52; analyzer.vs 4,428 → 4,358, `any` 1,006 → 997, "pure" 446 → 455. 211 → 242 (receipt §28): core.vs 3,961 →
     3,592, `any` 2,381 → 2,338, "pure" 432 → 474; macros.vs 166 → 165. 242 → 257 (receipt §29): core.vs 3,592 →
     3,417, `any` 2,338 → 2,333, "pure" 474 → 476. 257 → 266 (receipt §30): core.vs 3,417 → 3,397, `any` 2,333 →
     2,332; macros.vs 165 → 140, `any` 434 → 202, "pure" 198 → 394; analyzer.vs 4,358 → 4,349, `any` 997 → 996,
     "pure" 455 → 456. 266 → 281 (receipt §31): core.vs 3,397 → 3,302, `any` 2,332 → 2,302, "pure" 476 → 505;
     macros.vs 140 → 139. 281 → 286 (receipt §32): core.vs 3,302 → 3,277, `any` 2,302 → 2,300; macros.vs 139 → 137;
     analyzer.vs 4,349 → 4,348. 286 → 297 (receipt §33): core.vs 3,277 → 3,233, `any` 2,300 → 2,299, "pure" 505 →
     506. 297 → 318 (receipt §34): core.vs 3,233 → 3,179, `any` 2,299 → 2,281, "pure" 506 → 521; reader.vs 121 → 119.
     318 → 341 (receipt §35): core.vs 3,179 → 3,145, `any` 2,281 → 2,270, "pure" 521 → 532; macros.vs 137 → 136;
     analyzer.vs 4,348 → 4,347. 341 → 353 (receipt §36): core.vs 3,145 → 3,133, `any` 2,270 → 2,266, "pure" 532 → 535. 353 → 378 (receipt §37): core.vs 3,133 → 3,108, `any` 2,266 → 2,259, "pure" 535 → 541; macros.vs 136 → 135, `any` 201 → 194, "pure" 395 → 402; analyzer.vs 4,347 → 4,344; reader.vs 119 → 118.
     What is left, and why it is not a roster row:
     - analyzer.vs's own helpers defined below their callers — `accumulator-1…7`, `accumulator-push`,
       `accumulator-concat`, `wit-name`, `wit-kind` (:21261-21283), `vs-analyze` (:18344). The eight accumulator
       names are 1,695 of the 4,460. §2.1 reads a forward reference as `any` whatever the records hold, and that
       rule stands: these rows move only when the definitions sit above their callers, which is a corpus edit and a
       landing, not this unit's.
     - names of a required namespace (`nsc-name`, `nsc-defs-has?`): read from records by step 5's transport.
     - reader.vs's names past its cursor leaves (160 calls, 79 names: `reader-keyword`, `rt-char-of-code`,
       `skip-sentinel?`, `reader-array?`, …, and `make-reader-all`; §27 made rows of `skip-sentinel?`, `reader-array?`,
       `eof-sentinel?`, `js-string?`, `js-nan?` and `splice-marker?`, and 121 calls were left; §34 made rows of `vs.core/rt-ratio?` and `vs.core/rt-xnum?`, and 119 were left; §37 made a row of `vs.core/rt-kw-text`, and 118 are left), and core.vs's names past the roster's
       (r29, at 378 rows: 728 distinct names, 3,108 calls; core.vs's entries hold `any` in 2,259 of 2,837). None of
       the 30 most read is an open row: each is a not-row above, a forward reference (`prog-h-throwable`,
       `flat-map?`, `prog-h-reduced?`, `prog-h-cast-error`, `prog--str--2`, `-c2-get3`, `-c2-assoc3`, `-c2-nth2`,
       `vs-pr-str`, `line-view?`, …), a tally op, the var table (`rt-var-put-absent!`), a host stub (`cons-cell`), a
       name with no body (`cons-rest`) or a caught call (`rt-try0`). r29 lists ranks 495–727, the list's end, at 378 rows
       (`session-roster378.txt`); §29–§37 read r23's to r28's ranks to the end of r28's list, and what is left is read one by one. These are open rows; each is declared from its kernel port
       when it is, never from its name (the cursor leaves were: a name says nothing of the cell they move).

     The roster is read only where a compiler file's own definitions are summarized — the pair's table of corpus
     summaries, step 5 — so no user program's row waits on it.
3. **Ownership summaries and classes.** `:own` in `eo-note-def!`; `eo-binding-classes`, `own-of`, `param-use`; the
   fixed point per recursive group. Files: analyzer.vs. Green: `u3_ownership_test.vs` (all deftests: they read
   summaries and classes and run the fns for Clojure's answers, which hold before and after).

   **IN THE SOURCE 2026-12-11** (the same section; the six deftests pass in the dev-image session, 30 assertions,
   and `u3_cell_map_test.vs` `the-modi-state-is-local` passes there too, 9 assertions: receipt §10). The fixed point
   is per definition (a self call); a group of mutually recursive definitions is read in file order until unit 1's
   walk orders it (§2.6).
4. **Purity clients** (probe pair). `f1-qverdict` / `f1-core-verdict` read the projection (§2.4);
   `vs.macros/purity-infer` is not changed (§2.4). Files: analyzer.vs. Green: `u3_effect_rows_test.vs`
   `the-gates-answers-are-reproduced` and `the-deliberate-differences` (they call the projection directly, so they
   pass with step 2: 38 and 4 assertions in the session, receipt §10); the probe pair's part is the call of
   `eo-note-def!` from `vs-def-core` (step 2), the `^:pure` / `^:impure` marks read by the projection, and F1's
   sites, pinned by `fold_fusion_test.vs` and `canonical_form_test.vs` answering as before.
5. **Record storage.** `eo-lines` / `eo-parse-lines` (fast loop; green: `summary-lines-round-trip`,
   `the-line-text-is-fixed`; IN THE SOURCE 2026-12-11, 36 and 4 assertions pass in the session, receipt §10). The transport — the session dump row that carries a definition's summary lines from
   the analyzer to `units-of` (records.vs:1557) and `record-text` (:1886), the reader that serves a loaded record's
   summary to `eo-summary-of`, and the pair's table of corpus summaries for a user compile — is unit 1's (§6); unit 3
   adds its two lines to whatever unit 1 carries. If unit 1 lands without a transport, this step adds it: a kernel
   port (`boot.vs` `ses_unit`, beside the J rows at :15422) and `records.vs`, i.e. a **landing**, and a universe
   re-mint, since every record's digest changes.
6. **L21 as a client** (probe pair). `lu-use-call` :23542: an argument at a `:borrowed` position of a callee's summary
   is a READ (u = 1), for corpus callees always and for user callees outside THE SESSION (open question 2);
   `lu-fresh-name?` :23226 also answers true for a callee whose summary result is `:fresh`; A2's supersession
   (`lu-sup-op?`) also takes a call whose summary result is `[:reuse i]` at the loop local's position. `lu-noret` and
   `lu-fresh` stay as the fallback under `VS_OWN=0`. **This step has no red row** (measured 2026-12-11, receipt §6):
   `u3_in_place_test.vs` `drops-balance-through-a-user-callee` and `a-user-supersession-keeps-one-version` pass on
   the shipped pair, since the tally already balances both. They are this step's regression pins, with
   `lu_noret_test.vs`; the step is done when L21 reads summaries where it reads `lu-noret` notes and the pins hold.
7. **ZH as a client** (probe pair). `zh-init-ok?` :12341 admits a seed that is a call whose summary result is `:fresh`
   (THE OWNED LOOP ACCUMULATOR and the reduce seed); `zh-read-ok?` :12404 admits the accumulator at a `:borrowed`
   position of a summarized callee; `zh-lin` :12655 admits `(h … acc …)` at a `[:reuse i]` position as a linear update,
   copying h once per root form as `h__zh` with that parameter transient (the existing NAME__zh mechanism), guarded by
   `zh-guard` :12451 on h's var. Green: `u3_in_place_test.vs` `an-owned-conj-chain-allocates-once`,
   `an-fbip-helper-updates-in-place`, `a-shared-seed-stays-persistent`.
8. **ESC as a client, interprocedural** (probe pair). Two root-form rewrites in `eo-walk-top`, both before ESC reads
   the let. ESC then reads the rewritten let as it reads any other; the hand gates H7, H-deep, H-loop-helper and H-rec
   (receipt §3) are that composition measured, since each is the rewritten source compiled by the shipped pair:
   - **THE CONSTRUCTOR SEEN.** A let binding `F (h a…)` or `F (assoc (h a…) :k e …)`, h a unit defn of this namespace
     (`agg-defs`, one arity, not dynamic / macro / twice defined / `--vs-redef`) whose body is a map literal and whose
     summary result is `:fresh`, becomes the literal with h's params bound by a let in front (and the `assoc`'s
     keyword pairs merged in, evaluated in Clojure's order: h's arguments, then h's body, then the assoc's values —
     the let binds each in that order). modi's `new-fn` (modi.vs:472) qualifies.
   - **THE OWNED CELL** (replaces THE STATE VECTOR, 2026-12-11: receipt §3 rows H2 and H6). In a let whose binding F
     is a map literal of cells and values and whose class is `:local`, a cell key k is OWNED when its init is a cell
     over an empty collection literal or a `:fresh` value, and every effect on it — in the let's own body and in every
     callee F reaches at a `:borrowed` position, found from the callees' effect rows (`r:p<i>.k` / `w:p<i>.k`) — is
     one of: (a) a linear update, `(vswap! (:k F) op a…)` with op one of ZH's update set (`conj` `pop` `assoc`
     `dissoc` `disj`, `zh-lin` :12655) or a fn literal whose body is a linear update of its parameter; (b) a borrow
     read, `(count | nth | get | peek | contains? @(:k F) …)`; (c) the let's own final read `@(:k F)`, after which no
     write of k runs. Then k's cell holds a transient: its init becomes `(volatile! (transient INIT))`, each (a)
     becomes `(vreset! c (op! @c a…))`, each (b) stays (a transient answers `count` / `nth` / `get`; `peek` is
     written `(nth t (dec (count t)))`), and (c) becomes `(persistent! @(:k F))`. The state stays the map of cells
     the program builds; no cell is added or removed.
     Each callee h that touches an owned key gets an instance `h__own<n>` with the same parameters and the same
     statements in the same order, emitted once per namespace per (h, the owned keys it touches) — the
     `zh-caps-emitted` dedupe of `zh-cap!` :12430; keyed by definition, never by expression — and the calls in the
     let's body and in the instances name the instances. An instance's own callees get theirs the same way
     (recursion closes through the memo key). A helper whose result is an owned cell's content
     (`[:alias i [k "@"]]`, e.g. `emit`'s `vswap!`) gets an instance only if every call of it is a statement or
     itself such a tail; else k is not owned. The decision is per key: a key with any other use (its cell passed
     bare, an escaping read before the last write, a `vreset!` of a value that is not such an update, a callee whose
     row has cell effects without targets or `:any`) keeps its cell as written, and the other keys are still owned.
     The site is guarded by `zh-guard` on every callee var it made an instance of; the fallback is the let as
     written. ESC then reads the rewritten let as it reads any other: where its own inlining reaches every helper the
     cells become locals carrying transients (the hand floor, H1), and where it does not they stay cells (H6).
     Ownership here is the static account of one fact the tally already holds — the cell is the collection's only
     holder — and it adds no free, no count and no scan: a transient's blocks are allocated and dropped by the same
     writer rules as before.
   Refusals (the let stays as written, as ESC's do): F under a try whose catch / finally names F (ESC's THE TRY,
   :6647-6662, `esc-clause?` at :6655); F captured, stored, returned, sent to a thread, or at a `:shared` position; a callee whose source this
   compile does not hold. Green: `u3_cell_map_test.vs` (all deftests); regression: `escape_analysis_test.vs`,
   `unshared_atom_test.vs`.
9. **Redefinition** (probe pair, with step 8). A summary consumed at a site is guarded where the site copies a body
   (ZH, ESC, THE OWNED CELL: `zh-guard`); L21 and F1 read user summaries only outside THE SESSION (open question 2).
   Green: `u3_cell_map_test.vs` `a-redefined-helper-runs-as-written`.
10. **Probe pair, then measure** (rule 22: its change list is steps 4, 6, 7, 8, 9, written before the link). Run the
    u3 tests and every pin of §1 on the probe pair with `VS_OWN` unset and with `VS_OWN=0`; take §5's rows. A row that
    does not move is reported with its named reason (rule 18), never relabelled.
11. **Landing.** The by-form build over the merged tree (CLAUDE.md, "The corpus is pinned to the landing"). Each u3
    test moves to `test/vs/` in the commit that turns it green (`test/xfail/type-system/README.md`).

## 4. The tests (`test/vs/`; in `test/xfail/type-system/u3/` until 2026-12-16)

**Moved, 2026-12-16 (C's order; ts/unit-3, rides #20).** All four files pass on landing #19's pair a0388bd686e1352b
(base 8a26d0e5f3d), so each moved to `test/vs/` under the same file name, in one commit, per step 11 and
`test/xfail/type-system/README.md`. Their `;; gaps:` and `;; vs-test-timeout:` lines are kept, as the moved u4 and u7
files keep theirs. Measured on that pair, passed/failed:
- `u3_effect_rows_test` 244/0;
- `u3_ownership_test` 47/0;
- `u3_in_place_test` 14/0;
- `u3_cell_map_test` 56/0.

`u3_effect_rows_test`'s first run on the pair read `FAIL(timeout 120s)`, 188 s start to end, and its rerun passed in
63 s. The cold-against-warm split is measured separately. Each docstring's "Red today" now reads "Red until landing #19".
The text below is the plan as written while the files were red.

**The suite's run bound times the native build on a cold box (C's order, 2026-12-16, for #20).**

Measured on pair a0388bd686e1352b (4 CPUs, load 0.6–1.9, nothing else running), with
`VS_TEST_TIMEOUT=600 bin/vs test -v u3_effect_rows_test`. "Compile" runs from the start to the module's mtime, which
vs-aot's `.sha` entry records; "run" runs from there to the end.

| run | compile | run |
| --- | --- | --- |
| warm | 52.9 s | 3.1 s |
| cold (only this file's cache entries moved aside) | 60.4 s | 139.5 s |
| warm again | 58.0 s | 3.7 s |

In the cold run the module's native build fell inside the run: 513 C texts, 418 objects and a 27.8 MB `module.so`,
about 136 of the 139.5 s.

The producer is `src/vs/main/test.vs`:
- It chose the run's argv before any build. On the interpreter tier (the default) the argv is
  `vs-interp --promote`, whose background build is timed by the run's bound (`ftmo`).
- The vs-aot branch's pre-build under the compile bound (`ctmo`) ran only when that argv was already vs-aot.
- vs-interp does not wait for its build (`src/engine/aot/vs-interp.c` engine_build: "it outlives a program that ends
  first"). So the 136 s was the interpreted run, starved by the build beside it.

The fix: test.vs builds the module's native object under the compile bound BEFORE the argv is chosen. It does so on
every tier except a file whose marker asks for `interp` (none does today). program-argv's WARM IS NATIVE then runs it
natively from its start, as on a warm box. A build that fails leaves the module unbuilt, and the interpreter tier runs
it as before.

The pin is this table taken again on the fixed front: the cold run's run part under 120 s, the compile unchanged. The
native build becomes a third phase, under the compile bound. `test.vs` is a row of `src/vs/main/front.sources`, so the
fix changes the packs; it is in #20's frozen list.

| file | gaps | deftests (what each asserts) | green at |
| --- | --- | --- | --- |
| `u3_effect_rows_test.vs` | TS-U3.1 TS-U3.2 TS-U3.8 | `representative-rows`: the label sets of arithmetic, `conj`, `println`, `throw`, `future`, a cell read / write through a param; `cells-through-params-and-vars`: `[:w [:p 0 :code]]`, `[:w [:g "u3.eff/counter"]]`; `latent-rows-instantiate-at-the-call`: `(mapv f xs)` latent `#{0}`, `(mapv inc xs)` `#{:alloc}`, a pure user defn's caller is pure; `unknown-callees-are-any`: a forward reference, a `^:dynamic` and a `^:redef` callee, a local call head; `a-frame-local-cell-is-masked`: q-vol's row has no cell label; `multi-arity-rows-are-per-arity`; `the-gates-answers-are-reproduced` (rewritten 2026-12-11 from `purity-infer-answers-are-reproduced`: `inferPurity` traps on the shipped pair, receipt §9): a 19-form table, each row asserting `f1-purity`'s own answer and the projection's equality to it; `the-deliberate-differences`: the reduce over a range and the masked cell; `summary-lines-round-trip`; `the-line-text-is-fixed`: emit!'s two lines exactly; `the-intrinsic-roster`: twenty leaf callers' lines exactly — readers, an element, a new string, a new builder, a push, a seal, a builder pushed and sealed in one frame, a leaf handed to `mapv`, and core.vs's kernel rows (a constant, a test, a sum, an item, an assoc, a concatenation, the bridge's concatenation, a seq from an index, a new atom) — and a call through `vs.core/rt-call1`'s `:latent` `#{0}` with no `:any`; `a-bare-leaf-reads-its-namespaces-row`: a bare `make-vector` noted in `vs.analyzer` reads `vs.analyzer/make-vector`'s row, and in another namespace is `any`; `a-bare-core-leaf-reads-vs-cores-row`: the same for a bare `rt-passoc` in `vs.core` | steps 2, 4, 5 |
| `u3_ownership_test.vs` | TS-U3.3 TS-U3.6 | `param-modes-and-results`: borrowed / consumed / shared and fresh / reuse / alias / scalar on eight small defns; `a-recursive-group-reaches-a-fixed-point`; `binding-classes`: `:local` (a cell), `:read-sink` (a literal read, a map passed to a borrowing user callee), and the negatives `:shared` — captured by a closure, stored in an atom, passed to an unseen (declared, later defined) callee, returned, handed to a future, passed to a `^:dynamic` callee; `a-returned-binding-makes-a-fresh-result`; `own-of-and-param-use` (unit 5's contracts); `every-fn-answers-clojures` | step 3 |
| `u3_in_place_test.vs` | TS-U3.4 TS-U3.7 | `an-owned-conj-chain-allocates-once`: a loop seeded by a `:fresh` user call allocates no more blocks than the hand transient floor (+4); `an-fbip-helper-updates-in-place`: a `[:reuse 0]` helper carried in a loop, the same bound; `a-shared-seed-stays-persistent`: the seed read after the loop is unchanged and the loop allocates more than the floor; `drops-balance-through-a-user-callee` and `a-user-supersession-keeps-one-version`: `vs.memstat` laps, ≤ 64 B kept an iteration (lu_frees_test's bound, its rows' reason); `a-dropped-pairs-element-survives` | steps 6, 7 |
| `u3_cell_map_test.vs` | TS-U3.5 TS-U3.6 TS-U3.9 | `modi-shape-answers-clojures` (all shapes, all negatives); `the-modi-state-is-local`: `eo-binding-classes` gives F `:local` in the constructor-built, helper-threaded shape; `the-modi-shape-leaves-the-heap`: its 10,000 steps allocate under half of the captured twin's; `helpers-past-escs-reach`: a helper with loop / recur, a six-deep chain, a recursive helper, each under half its captured twin; `the-frame-local-rows-hold`: q-vol and the cell map `< 100` allocations for 10,000 writes (escape_analysis_test's own pins, kept); `shared-state-keeps-its-cells`: captured, stored, unseen callee — each allocates more than the local shape (a catch that reads F is pinned by its answer); `a-redefined-helper-runs-as-written`: under with-redefs of a helper, the rewritten site answers what its never-rewritten twin answers (whether with-redefs reaches a directly linked call is the ABI's question, analyzer.vs:23193-23194) | steps 8, 9 |

Each file's `ns` docstring says why it is red today: the shipped pair was linked before the U3 section existed, so
`vs test` resolves none of §2.4's functions, and the analyzer reads no summaries. The allocation pins use the instruments the escape tests use (`vs.core/start-alloc-tracking` /
`stop-alloc-tracking`, core.vs:1333) and lu_frees_test's (`vs.memstat/lap!` / `lap-bytes`, memstat.vs:126, :139).
Relative pins ("under half the captured twin's", "no more than the transient floor + 4") are used where no measured
absolute number exists; the `< 100` pins are copied from `escape_analysis_test.vs`.

## 5. The measurements

Baselines taken 2026-12-11, 2:30–3:05 PM ET, on the shipped pair (builder `53e611a8919c290b`, tree `118cc688a50`,
4 cores), before any source edit: `docs/receipts/2026-12-11-type-system-u3/` holds the probe (`u3_rows.vs`), its logs
and the reading of each row. "blocks" is the blocks allocated over 10,000 operations (`vs.core/start-alloc-tracking`);
it does not depend on load. A wall figure is one run on this box and compares only with a run on the same box. Every
expected value names its basis: a **hand gate** (the form the rewrite emits, written by hand and measured in the same
run), a **floor** row, or the **test's pin** where no hand gate exists. The archaeology's own probe files are in no
tree this checkout reaches, so its rows are cited beside the rebuilt ones, not compared with them.

**Rows to hold** (already in place on the shipped pair):

| row | measured | cited (archaeology / museum) | expected | pinned by |
| --- | --- | --- | --- | --- |
| q-vol, a scalar volatile | 8 blocks; 2 M writes under 1 ms | 9,871 → 9 blocks; 9.94 → 1.84 s | hold, `< 100` blocks | `escape_analysis_test.vs`; `u3_cell_map_test.vs` `the-frame-local-rows-hold` |
| q-cellmap, two scalar volatiles in a map | 12 blocks; 8 ns a write | 9,653 → 14 blocks; 17.48 → 0.81 s | hold, `< 100` blocks | the same |
| v1 / v7, a volatile holding a vector | 345 / 343 blocks; 351 / 350 ns a push | 15.4 → 12.6 s, 13.2 → 11.3 s, "NOT FIRING" | hold: the transient floor is 343 blocks, so `esc-zh-loop` already builds both in place | receipt row |
| mb7, a cell map written through one helper | 345 blocks; 154 ns a push | 11,852 / 12,595 → 11,833 / 16,066 ns/op | hold | receipt row |
| scoreboard vec-conj / map-assoc / vec-assoc | 343 / 11,679 / 51 blocks; 346 / 998 / 409 ns | phase 0 receipt §3 | **delta 0**: each equals its hand transient floor (343 / 11,343 / 51 blocks; 380 / 794 / 406 ns) | receipt §5 |
| scoreboard str-concat, stored-map2 / -record / -vec2 | not re-measured | phase 0 receipt §3 | **delta 0** from this unit: the string is unit 5's to not build, and a stored value must be built and stored | — |
| museum c16 atom_counter / atom_map_accum / atom_vec_conj, blocks a unit | 0.0002 / 9.87 / 1.03 at s, 0.00002 / 9.99 / 1.02 at m | 8.34 / 48.36 / 10.95 and 9.43 / 49.53 / 11.66 (`results.tsv:290-295`, before ESC) | hold: the cell is already gone; no delta claimed | receipt §6, taken again on the probe pair |
| a pair dropped through a user callee; a map superseded through a user helper, bytes kept an iteration | both `≤ 64` (the two deftests pass today) | — | hold | `u3_in_place_test.vs` `drops-balance-through-a-user-callee`, `a-user-supersession-keeps-one-version` |

**Rows to move:**

| row | measured (blocks · ns an op) | expected (blocks · ns an op) | basis | pinned by |
| --- | --- | --- | --- | --- |
| modi's shape: a constructor's map of cells, helpers, a step (10,000 steps) | 88,424 and 93,864 · 14,500; captured twin 87,643 · 14,490 | about 13,050 · 4,900 to 5,700 | hand gates H6b (13,043 · 4,930) and H6 (13,045 · 5,728): THE OWNED CELL | `the-modi-shape-leaves-the-heap`: under half the captured twin |
| a helper holding a loop | 61,233 and 67,141 · 8,963; twin 61,432 | about 10,900 · 2,500 | hand gate H-loop-helper (10,899 · 2,506) | `helpers-past-escs-reach`: under half the twin |
| a chain six deep | 30,805 and 30,609 · 4,577; twin 30,684 | about 425 · 1,270 | hand gate H-deep (425 · 1,265) | the same |
| a recursive helper | 71,305 and 71,233 · 8,834; twin 71,236 | about 10,700 · 2,300 | hand gate H-rec (10,674 · 2,295) | the same |
| build: a loop seeded by a `:fresh` user call | 40,600 · 3,844 | 343 to 347 · about 320 to 340 | floor(transient) 343 · 317; ZH's literal seed 343 · 338 | `an-owned-conj-chain-allocates-once` (its own floor reads 6,250: receipt §6) |
| build3: the update through a `[:reuse 0]` helper | 34,402 · 3,377 | 343 to 347 · about 280 | hand gate build3-hand (343 · 279) | `an-fbip-helper-updates-in-place` |
| vec-conj through a user fn | 30,600 · 3,412 | 343 · about 350 | the scoreboard's own row (343 · 346) | receipt row |
| map-assoc through a user fn | 85,297 · 9,149 | about 11,700 · about 1,000 | the scoreboard's own row (11,679 · 998) | receipt row |
| a map superseded through a user helper, blocks | 77,833 · 4,569 | about 10,100 · about 680 | the same update written in the loop (10,080 · 682) | receipt row |

**Not measured now:**

| row | why | when |
| --- | --- | --- |
| whole modi over a 300-program slice | the archaeology's `core/list-vs.txt` is not in this tree, and a wall row compares only on one box | step 10, before and after in one session, outputs byte-identical |
| which lets of modi.vs ESC refuses | `VS_ESC_TRACE` does not reach the compiler under `bin/vs` (receipt §7); read from the source instead: modi's state is `(assoc (new-fn …) :writes …)`, no map literal, so it is never a candidate | the trace is taken on the probe pair if the switch is passed by then |
| compile cost of the inference, as compiled code | the section is in no pair; the only run is the session's (below) | the probe pair, with the `vs-def-core` call in place |

**The inference's cost, measured in the dev-image session** (2026-12-11, 6:35–6:46 PM ET, receipt §14; §11 holds
the same pass with the twelve-row roster). The section runs there as session code, which is compiled with THE
INLINER off, so these are session costs and compare only with one another. Every top-level definition of a compiler
file noted in file order, no analysis, the table emptied before each file, the 43-row roster in:

| file | definitions | entries | wall | slowest definition | entries holding `any` | entries projecting "pure" |
| --- | --- | --- | --- | --- | --- | --- |
| `reader.vs` | 123 | 115 | 1.08 s | `vs-cond-read-select` 76 ms | 77 | 24 |
| `macros.vs` | 633 | 633 | 12.0 s | `expand-by-name` 397 ms | 435 | 197 |
| `analyzer.vs` at `33b8180c6` | 1,599 | 1,519 | 41.0 s | `vs-analyze` 4.2 s | 1,019 | 444 |
| `core.vs` | 2,840 | 2,837 | 21.6 s | `prog-h-xfc-sum` 194 ms | 2,730 | 106 |
| `analyzer.vs` with the section in it (`0426dcbbfeb`) | 1,809 | 1,699 | 120.5 s | `vs-analyze` 4.1 s | 1,089 | 507 |

No definition trapped or ran out of the session. **Most of that wall is a session stand-in, not the inference.**
A row's cells are kept in byte order by a compare that reads bytes through the reader's cursor, which
session-compiled code cannot call, so the session run puts an ASCII-table scan in its place (receipt §10). With the
compare redefined in the session to answer false and the walk's steps counted (receipt §14):

| file | walk steps | wall, stand-in compare | wall, compare off | compares |
| --- | --- | --- | --- | --- |
| `analyzer.vs` at `33b8180c6` | 118,348 | 41.6 s | 23.9 s | not counted |
| `analyzer.vs` with the section in it | 129,857 | 120.5 s | 27.1 s | at most 29,505 |

The stand-in is 43% of the old file's wall and 77% of the edited file's; every count of the first table is the same
with the compare off. Compare off, the section's own 210 definitions add 3.2 s, 15 ms a definition, the same as the
rest of the file, and the walk is 0.21 ms a step. None of this is a price: the section has not run as compiled
code, and that is measured on the probe pair with the `vs-def-core` call in place. What these rows say about the
compiler's own files: with the builders rostered, about a third of analyzer.vs's entries (500 of 1,519) and of
macros.vs's (198 of 633) do not hold `any`, against 84 and 15 with no roster; what still does is named in §3
step 2. A user program's rows do not depend on them.

What the hand gates rule out and in (receipt §3): THE STATE VECTOR as first specified costs 1,618,080 blocks and
132 µs a step, 18 and 9 times the shape as written; spreading the cells as parameters (59,729 blocks with owned
contents) does not pass the test's pin; ESC taking the literal after THE CONSTRUCTOR SEEN alone raises the blocks 29%
(120,990). Only the owned cell passes. The distance it leaves to the hand-inlined floor (3,022 blocks, 1.1 µs a step)
is the cells and the calls themselves.

No time estimate is given for any step (rule 19).

## 6. Dependencies

- **Unit 1 → unit 3.** (a) The per-definition walk in call-graph order (strongly connected groups), so a callee's
  summary exists before its callers'; this unit's `eo-note-def!` runs in that walk. (b) Each value's type where it
  decides `:scalar` (an immediate holds nothing). (c) The summary transport: the session-dump row and record line
  placement that carry a definition's summary into `record-text`, the reader `eo-summary-of` uses for a loaded record,
  and the pair's table of corpus summaries a user compile reads (unit 2 already reads unit 1's table under the
  placeholder `vs.type-table`, `U2-unboxing.md:132`). Unit 3 adds two lines per arity to it (§2.5).
- **Unit 3 → unit 4.** The effect map of §2.1: unit 4 adds `vs.cap/capabilities` names to `:labels`, replaces `:io`
  with them, and reads `:latent` for `eval`'s ceiling. The line grammar admits a capability name as a label (no space
  or comma in any of the 35 names, cap.vs:18-55).
- **Unit 3 → unit 5.** `row-of`, `own-of`, `param-use` with unit 5's contracts (`U5-fused-pipelines.md` §2.1); the
  silent row is `#{:alloc}` or `#{}`; a `:fresh` sink seed is `:owned`.
- **Unit 3 → unit 6.** The meaning of `:borrowed` / `:consumed` / `:shared`, of `[:reuse i]`, and of masking, as
  definitions for ownership soundness (PLAN §6 theorem 2); THE OWNED CELL and THE CONSTRUCTOR SEEN as rewrite rules
  for theorem 3.
- **Unit 3 → unit 7.** `:alloc` and the ownership summary feed the allocation bounds and the "balanced" claim.
- **Unit 3 → unit 8.** ESC's refusal walk, THE SEEN CALLEE's depth-4 inlining, ZH's `zh-read-ok?` / `zh-init-ok?`
  shapes, L21's `lu-noret` / `lu-fresh` tables and `purity-infer`'s roster walk are what unit 8 retires once the
  ownership rewrites carry their pins.
- **Outside the plan.** PLAN §9 point 5's `lk_dredef` fix: a session fn of four or more arguments has no row and its
  redefinition reaches no caller (`docs/dynamic-link-abi.md` §3, the `u.d0-8` row). THE OWNED CELL keeps each
  instance's parameters equal to its definition's, so it adds no call past three arguments that the source did not
  have.

## 7. Open questions

1. **Where the code lives.** A section of `analyzer.vs` (this spec) or unit 1's file. Recommend the analyzer section:
   all four clients are analyzer sections, and a second new corpus file would be a second corpus addition to land.
   If unit 1 puts its inference in a new file, move the section there in the same landing and keep the public names.
   Measured 2026-12-11, 9:41 PM ET: unit 1's steps 2 and 3 (origin/ts/unit-1 `06cee238505`, `143853eb217`) add their
   code to `analyzer.vs` as well, so the section stays; a trial merge of `ts/unit-1` into `ts/unit-3` is clean.
2. **User summaries in THE SESSION.** L21 today reads only corpus summaries because a session never re-frames an
   installed dependent (analyzer.vs:23548-23551). Recommend: in THE SESSION, read user summaries only at sites that
   copy a body and carry `zh-guard`; L21's drops and F1's verdicts read user summaries only in a whole-program compile
   (`vs run`, `vs build`), where the provenance rule recompiles callers when a summary changes. Revisit when the
   session re-frames dependents.
3. **THE STATE VECTOR's cost when the caller does not carry st in a loop.** ANSWERED 2026-12-11 by the hand gate
   (receipt §3): 1,618,080 blocks and 132 µs a step against 88,424 and 14.5 µs as written. Nothing in the rewrite
   carries st in a loop, so ZH never makes it a transient; spreading the slots as parameters (H3 / H4) answers tuples
   and does not pass the test's pin either. Step 8 is THE OWNED CELL.
4. **`^:pure` / `^:impure` marks.** Recommend honouring them in the projection as today (trusted), and recording an
   inferred row that contradicts a `^:pure` mark in `VS_OWN_TRACE`; units 4 and 7 make declared marks checked
   ceilings.
5. **`:read-cell` of a cell the frame does not own.** Recommend "unknown" in the projection (both existing inferences
   answer so for `deref`), and unit 5's rule 3 already admits it for the reducing fn.
6. **A cell's collection held across a non-loop call.** THE OWNED CELL makes it a transient for as long as the cell is
   owned, loop or no loop; the let's final read seals it. A read that lets the collection escape before the last
   write refuses the key (step 8), so no transient is ever seen outside the frame and its instances.
