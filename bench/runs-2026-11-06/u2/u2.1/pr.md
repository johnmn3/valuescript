# c-speed U2.1 — lane PR: the kernel ports (report)

_Written 2026-11-06, 9:10 PM ET, on `claude/vs-1brc-o4c` at 1c7cdb622 plus this lane's working-tree edits (nothing
committed: the integrator commits). The frozen list is `u2/U2.1-CHANGES.md` §1b (rows K1, rt-afn, K4p, K3p, K5p); its §0
corrections govern over the brief. Every number below was measured in this session on this 4-CPU box; every time is ET.
`check-wasm-ratchet` before and after: `check-wasm-ratchet OK: 0 JavaScript files and 0 __vs_* bridges under src/vs`
(this lane adds no JavaScript and no bridge: the edits are `.vs` port text and two `.vs` tests)._

## 0. In one paragraph

K1 is in: `acc_append` takes the store rule before it writes the slot, and the K1 rig, run against the module emitted from
this port, reads the first element freed with its builder (x1 `count=-1 freed=True` after the close; it was `count=1
freed=False` for ever). rt-afn is in: `prog:vs.core/rt-afn` exports f940's body. K4p is in: a LineRange equals and hashes
as the seq of its lines, walked natively over its leaf's bytes by `rt-cs-split`'s rule, and its items are its lines; a
kernel-direct probe over the emitted module reads 48/48 (the pre-change module 11/48). K3p and K5p needed no port edit
(every disposition holds by reading; no `eve_region_bind` twin exists). The port gate emitted both modules in one run. The
two new deftests exist; on the shipped pair the K1 test is red exactly on its seven release rows and the custody test is
green. THE SESSION's kernel arm serves a program_runtime.vs defn only when its path avoids `:offset` memory access, other
port defns and keystream loads — so it cannot serve this lane's edits today.

## 1. What changed

All in `vs/src/vs/kernel/wasm/program_runtime.vs` (git diff --stat: +239 / −6; sha256 4b6e1c4369e21a0d… → 98de98222f788728…).
`vs/src/vs/kernel/wasm/closures.vs` is unchanged (sha256 bc05a521a14e8878…). Line numbers are of the edited file.

| row    | form (line)                                                                                                                                                                                                                                 | the change                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| ------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| K1     | `acc_append` (:17164-17172; comment :17157-17163)                                                                                                                                                                                           | `(wasm/drop (kernel/tally_store d 0 x))` moved AHEAD of the two `i32-store`s (slot n, then the fill), as `pstore` orders it; with the fill still n, the K6 publish of a fresh logged data block walks slots 0..n-1 and x is held once. One defn: every builder push (`accpush`, `acc_conj_form`, `lzall`, `lix`, the emitter's `k.vj`) reaches the store through it.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                         |
| rt-afn | `f940a` (:22404-22405; comment :22399-22403), beside `f940` (:22394)                                                                                                                                                                        | `(wasm/defn f940a {:export "prog:vs.core/rt-afn"} [ar] (f940 ar))` — f940's body (by a call, as rt-vfn shares make-variadic-fn's), the same `(count fn count fn …)` list.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                    |
| K4p    | the LineRange block (:23346-23552): `lrp` :23359, `lr_leaf` :23376, `lr_eol` :23387, `lr_tend` :23400, `lr_bytes_eq` :23405, `lr_line_eq` :23422, `lr_eqs` :23439, `lr_eq2` :23461, `wide_line` :23487, `wide_lr` :23513, `lr_items` :23538 | `lrp`: a struct (CID word 0, T_SSTRUCT 26 @+256) holding the word of `vs.core/LineRange` @+4 — 478718277, `$tw_name` of the name, MEASURED as `(vs.core/rt-tw-of (vs.core/line-range-of "a\nb"))` = 478718277 on 3261508d85821993 — over a shape record (tag 0x1d, bounded) of four fields typed 4 1 1 1. The lines: `cs_split`'s rule (crlf 1) over [lo, lim) = core.vs `line-range-eol` / `line-range-line`; bytes read in place under a pin as `cs_find` reads them; a corrupt LineRange (not a STRING_LEAF, lim > hi, hi > length) traps.                                                                                                                                                                                                                                                                                                                                                                                                                                                |
| K4p    | `eqv_m` (:23601): arm :23613-23616, arm :23672-23674                                                                                                                                                                                        | a LineRange against a sequential (vector, list iterated, builder) compares its lines with the items (`lr_eqs`: a line equals an item iff `eq_raw`'s string arm would — a string of the same bytes); two LineRanges line by line (`lr_eq2`). Both `=`s (strict 0 and 1). No line is made.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                     |
| K4p    | `wide_of` (:13542) arm :13600; `coll_hash` (:13604) and its caller `f1301g` rt-hash-ordered (:86054)                                                                                                                                        | `hash` folds the lines as `wide_seq` folds a vector's strings (`wide_line` = the string arm's eve.codec bytes over the line in place; a 0x01-led line, a symbol's marker, goes through `wide_of` of the made line so it hashes as that string does). `hash-ordered-coll` folds in place (f1301g hands the LineRange over instead of `pitems`).                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                               |
| K4p    | `pitems` (:19985) arm :20010                                                                                                                                                                                                                | a LineRange's items: its lines as a fresh kernel vector, built as `cs_split` builds its parts (`vjl`, `slice_str`) — so `into` / `vec` / `set` / `with-meta` / `hash-unordered-coll` no longer throw ISeq.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                   |
| K4p    | `hc_kind` (:13317): comment :13315-13316 only                                                                                                                                                                                               | No code: `hc_kind` answers 0 for a LineRange (no knc root, no builder) by construction — the LineRange gets no seqkind — so its hash is folded every call and never memoised. An explicit arm would add a test to every `hash_raw`.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| K3p    | —                                                                                                                                                                                                                                           | No edit. The 16 program_runtime.vs census rows (`u2/reduced-census.tsv` :64-79) hold by reading: an RDCD frame's typekey 1145259090 matches none of `lzfam_p`, `arr_kind` (`acc_is`), `seqkind`, `mapp`, `ec_nkind`, `xkind`, `pchp`, `pkwp`, `is_sym_marker`, `string_is_string`, the BOOL keys, or the new `lrp` (+0 ≠ 0), so `eqv_m` answers identity (:23603) and `eq_raw` 0 for two frames, `wide_of` takes `wide_ident`, `hc_kind` answers 0, `pitems` throws ISeq, `typed_kind` 0, `jstype` "object", `irtk` 0; `fcre` (f384's body) writes every field before the frame is handed out. The printer and `deref` sites are core.vs's (the corpus lane's K3c / SP rows); the port's `coerce_str` is total ("#object[]"). `_slot_image` is eve.vs's (kernel source). The retire.vs:175 row is conditional ("if a kernel arm names the key"): the working tree's `tally.vs tl_value_form` spells 1145259090 as a literal, so no global is needed — and retire.vs is not this lane's file. |
| K5p    | —                                                                                                                                                                                                                                           | No edit: closures.vs (:407, :448) and program_runtime.vs (:177) IMPORT `kernel/eve_region_bind`; neither re-implements it, so eve.vs's backstop (K5, the kernel lane) covers both.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                           |
| test   | `vs/test/vs/builder_first_push_release_test.vs` (new, 135 lines)                                                                                                                                                                            | p12_pmap.vs's measured shapes (its `pa-new` delayed partitions; rows n-vec-count1, n-vec-count4, n-mapv-direct, e-count, b1, n-pa2-lazy-walk), the doubling copy's first element (rig D's x11) and `(vec (partition-all 4000 lines))`, each measured between top-level forms against the map control (bar: control + 100 blocks); then custody read-backs of four escaping builders after churn. Header: runs on U2.1's probe pair.                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                                          |
| test   | `vs/test/vs/lazy_carrier_custody_long_test.vs` (new, 141 lines)                                                                                                                                                                             | transpile.vs's own `collect-locals` arms and emit :fn's dedup loop over a synthetic body of 669 lets — 10,259 visits, 752 locals, 669 distinct — the lazy walk made outside a unit (`vs.core/prog-h-future-spawn`) and realized inside it, every value read back after the unit's toss and after churn against the eager walk; three shapes (a let's carrier ×3, a def's carrier realized by a later form, a captured carrier ×3). Header: runs on U2.1's probe pair, 3 of 3 (k1-guard.sh's `lazy-carrier-custody-long` item now finds it).                                                                                                                                                                                                                                                                                                                                                                                                                                                  |

## 2. Checks, with their exact output

### 2.1 The port gate — once, at the end of the edits (DSL_PORT_JOBS=2), 8:52:07 – 8:56:07 PM ET

`DSL_PORT_JOBS=2 bash scripts/dsl-port-gate program-runtime closures` (program_runtime.vs sha256 98de98222f788728…):

```
dsl-port-gate: driver compiled in 2 s (3201759 B)
dsl-emit: KERNEL_KEYSTREAM=1 (K1: driver runs with --keystream)
dsl-emit: src/vs/kernel/wasm/program_runtime.vs windows (88 emitted, 2820 of 2820 defns, 0 resumed) 203s (total 226s) (08:55:56 PM ET)
DSL-PORT program-runtime EMITTED 1264096 B sha256=c87c2e5e546e7e3f0f5480f6c3527cc00669963c803a0b833cbfb6ca9125c5e0 exports=1256 declared=802 port=6326969B windows=88 defns=2820/2820 ops=0 generated=CURRENT secs=236
DSL-PORT closures EMITTED 1484 B sha256=603e130b061c1bad5ea40b6f80a2344694eada9b320c9a51556013408ad17a06 exports=17 declared=9 port=40123B windows=2 defns=20/20 ops=0 secs=2
DSL-PORT: 2/2 emitted
real 3m59.922s   rc=0
```

The gate assembles the emitted WAT with bake-cut's own invocation (`wat2wasm --enable-threads --enable-exceptions`, the K1
keystream build bake-cut uses), so `vs/.work/dsl-port-gate/program-runtime/dsl.wasm` is the module the rigs below load.

### 2.2 The K1 rig against the emitted module, 8:56:34 PM ET

`python3 -I vs/bench/runs-2026-11-06/u2/rigs/k1_first_push_rig.py --pr vs/.work/dsl-port-gate/program-runtime/dsl.wasm`
(installed kernel.wasm 66390dd728ff6593…, runtime.wasm e425ed50e309f4ef…):

```
RESULT A-no-log-first-push-U4             PASS  count(x1)=1 count(x2)=1 count(d)=-1 ruleheld(x1)=1 ruleheld(x2)=1 freed-after-ruled-drop=True/True
RESULT B-log-open-first-push-K6           FAIL  scope=1 count(x1)=1 count(x2)=1 count(d)=1 ruleheld(x1)=0 | after close+flush: d-freed=True x1 count=-1 freed=True x2 count=-1 freed=True
RESULT C-held-before-first-push-CNT       PASS  count(d) before push=2 count(x1)=1 | after drop(h)+close+flush: x1 count=-1 freed=True
RESULT D-log-open-growth-K6-again         FAIL  counts after push=[2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1] | after close+flush=[-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1]
K1-RIG: 2/4 PASS
```

**This is the fix, read by a rig whose assertions still pin the red.** B now counts x1 once after the first push (was 2)
and frees it with the builder (was `x1 count=1 freed=False`); D frees all eleven (was x1 and x11 kept: `[1, -1, …, -1,
1]`). The rig's PASS conditions encode the pre-fix readings — `u2/k1-coverage.md` §4: "the rig's expectations flip with
the fix" — so B and D print FAIL until the rig is edited (not this lane's file; open item 1). A and C are unchanged.

The task asks for "x1 count=0 after the close". A scratch copy of cases B and D that also reads the count between
`tally_scope_close` and the flush (the rig's own `Rig` class, imported unchanged) shows the count does not stop at 0: the
close itself frees x1 (its descriptor reclaimed, so `tally_count` reads -1):

```
emitted (this lane's port):
B  after push x1=1 x2=1 | after close x1=-1 x2=-1 | after flush x1=-1 (freed True) x2=-1 (freed True)
D  after push [2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1] | after close [-1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1] | after flush [-1, …] freed-all True
control (vs/.work/bake-cut/wat/program-runtime.wasm, the pre-change module):
B  after push x1=2 x2=1 | after close x1=1 x2=-1 | after flush x1=1 (freed False) x2=-1 (freed True)
D  after push [3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2] | after close [1, -1, …, -1, 1] | after flush [1, -1, …, -1, 1] freed-all False
```

### 2.3 K4p and rt-afn, kernel-direct over the emitted module, 9:07:40 PM ET

A scratch probe (Python, the World/Thread harness the K1 rig loads; not committed) builds each LineRange exactly as core.vs
`line-range-of` does — the shape registered by its signature `vs.core/LineRange|leaf:4|lo:1|hi:1|lim:1`
(`rt-shape-register`), a struct from `rt-struct-alloc-t` with word 478718277, its fields set with `rt-struct-set-mut`
(lo 0, hi the byte length, lim the start of the trailing `\r?\n` run) — over a leaf of its own, and compares it with
`rt-cs-split(s, "\n", 1)` (str/split-lines's vector) over another leaf: `prog:values-equal` both ways, `num-equals/2`
both ways, LineRange vs a second LineRange, `prog:hash` (twice: no memo), `rt-hash-ordered`, `rt-hash-unordered`,
`rt-items`. Texts: line_range_seq_test.vs's thirteen, a 300-byte line (STRING_LONG), two 0x01-led lines.

```
emitted (dsl.wasm c87c2e5e…):        K4P-PROBE: 48/48 PASS
control (bake-cut, pre-change):      K4P-PROBE: 11/48 PASS   (the word check and the ten unequal rows only)
```

Selected lines (emitted): `= / hash / items b'a\nb\nc' PASS = v,lr lr,v strict:1111 lr,lr2:1 | hash -1098147352
-1098147352 -1098147352 | ordered -1098147352 -1098147352 | unordered 1031652458 1031652458 | items=v 1` · `… b'\n\n' PASS
… hash -479163972 …` (the empty LineRange hashes as `[]`) · `a kernel list and a builder against the lines PASS seqkinds
(2, 3) | = list3 1,1 list2 0 builder 1,1 builder-x 0` · `a rope element: the same answer as the lines' vector PASS
lr=[rope cd] 1, [rope cd]=lr 1 | lines=[rope cd] 1, [rope cd]=lines 1` (the rope branch of `lr_line_eq`) · `window lo=3
lim=8 = [ab cd] PASS` · ten `unequal: …` rows `answered 0` · `rt-afn = make-arity-fn's 'afn ' block PASS tk 544106081
544106081 slot 15905712 15905712 ar 15905712`. Control: every `=` row `= answered 0`, every hash row `EXC RuntimeError: stub
reached: closures.clo-is` (pitems' ISeq throw reaching the harness's unloaded closures import), `rt-afn … EXC KeyError:
'prog:vs.core/rt-afn'`.

### 2.4 THE SESSION's kernel arm (dev image 5402ddae60e45ed8, C embedder, 9:00:39 – 9:03:39 PM ET)

A scratch driver mirroring `toolchain/fast-loop`'s kernel-file-edit case (`kecall`: `vs.wasm.encode/emit!` against the
port's `records/vs.kernel.wasm.program-runtime/module-form/context`, 168,359 B, then the kernel row's load and call):

```
KARM vars.vs/vr-find-str            kecall loaded=1 answer=7 want=7 ms=86   D=[D 5 1 78638 1174 25 79838 kecall]          SERVED   (fast-loop's own case, the control)
KARM program_runtime.vs/acc_cap_for kecall loaded=1 answer=7 want=7 ms=1869 D=[D 6 1 1861629 1539 47 1863215 kecall]      SERVED   (edited: an early (return 7) on m = 0)
KARM program_runtime.vs/lrp         kecall loaded=0 answer=- want=0 ms=1915 first-X=[L 7 … ran-trapped thrown Wasm exception … text=vs.jit-wasm/emit-gap row=5468]  NOT-SERVED
EVAL emit-acc_append answer=E:vs.jit-wasm/emit-gap   →   KARM program_runtime.vs/acc_append kload loaded=0 [X 10 0 1048586 … load no-module-file]  NOT-SERVED
KARM program_runtime.vs/k7_tag      kecall loaded=0 … text=vs.jit-wasm/emit-gap                                            NOT-SERVED
KARM program_runtime.vs/k7_handlep  kecall loaded=1 answer=0 want=0                                                          SERVED
KARM program_runtime.vs/nilp        kecall loaded=1 answer=1 want=1                                                          SERVED
KARM program_runtime.vs/lzfam_p     kecall loaded=1 answer=- first-X=[X 9 0 1048593 62584 0 0 kcall LEG!k.vs.kernel.wasm.program-runtime/lzsq_p]  NOT-SERVED
KARM program_runtime.vs/acc_len     kecall loaded=1 answer=- first-X=[X 10 0 1048594 21225 0 0 kcall LEG!kernel.ks_load32]  NOT-SERVED
KARM program_runtime.vs/lcell_p     kecall loaded=1 answer=0 want=0                                                          SERVED   (its early return)
KARM scratch/probe_off   (i32-load x :offset 4)        → emit-gap  NOT-SERVED
KARM scratch/probe_l8    (i32-load8-u x)               → answer 7  SERVED
KARM scratch/probe_l8off (i32-load8-u x :offset 256)   → emit-gap  NOT-SERVED
```

**Verdict: the arm serves this port partly.** It encodes, loads and calls a program_runtime.vs defn (about 1.8 s an edit,
the encode against the 168 KB context; the vars.vs control 86 ms) whose executed path is arithmetic, `memory-size` and
kernel imports. It refuses any memory access written with `:offset` at encode (`vs.jit-wasm/emit-gap`; 754 of the port's
2,819 defns carry one), and at the call a call to another port defn (`LEG!k.vs.kernel.wasm.program-runtime/<name>`: the
image does not name its kernel members — fast-loop's own pending note, A-LINK (i)) and any keystream-lowered load or store
(`LEG!kernel.ks_load32`). Every defn this lane edited calls other port defns, and `acc_append`'s encode also gaps (not
bisected further), so none is servable end to end by the arm today; they are proven by 2.2 and 2.3 on the emitted
module, and for programs on U2.1's probe pair.

### 2.5 The two new deftests, one run each on the INSTALLED pair 3261508d85821993 (not U2.1's), 9:05 – 9:06 PM ET

```
FAIL    vs/builder_first_push_release_test.vs  (23 passed, 7 failed)      VS-TEST: files=1 pass=0 fail=1 walled=0   (15 s)
PASS    vs/lazy_carrier_custody_long_test.vs  (38 passed, 0 failed)       VS-TEST: files=1 pass=1 fail=0 walled=0   (16 s)
```

The builder test's seven failures, read from its run output (the runner discards it; a scratch `WASMTIME_BIN` wrapper teed
it): `vec delta 4523, control 34` · `mapv delta 4526` · `count delta 4535` · `push delta 4535` · `grow delta 1157` ·
`partition-all delta 13538` · `core partition-all delta 4520` — each `expected: (at-control? …) to be truthy`. That is K1's
red on the shipped pair, one 4,000-line partition kept per row (three for partition-all over the lazy seq, one 1,000-line
partition for the doubling copy), against a control of +34; the vec-last control row and all value and custody rows pass.
On U2.1's probe pair the seven should read at or under 134. The custody test passes on the shipped pair, which carries the
2026-10-28 fix; on U2.1's pair it is the guard's 3-of-3 item.

## 3. Untested here, and why

- **The frozen list's gates for these rows** — K1: p12_pmap.vs's rows on a pair, `pmap_release_test` at the tightened
  bound, K1's guard 3 of 3; K4p: `line_range_seq_test` all green (238/15 today); rt-afn and K3p: `step_protocol_test`'s
  rows. Each needs U2.1's probe pair (the port's records minted, then the link), the integrator's step; rt-afn's and K3's
  rows also need the corpus lane's step protocol. A port edit reaches no program before then.
- **The two new deftests' gate runs** (on the probe pair; the custody test 3 of 3 under `k1-guard.sh`).
- **Which tally arm each custody-test store takes.** A program cannot choose it: a carrier made in a form's or fn's scope is
  noted by that scope's open log (the K6 arm), while eval_ir's carrier was unlogged because the frames that made it opened
  no scope; no row reports the arm (`vs.memstat/tally`'s counters are aggregates). The test pins the outcome under whatever
  arm the pair takes; its header says so.
- **The LineRange arms on a paged (tiered) slab.** The kernel-direct World has no page table (`pm_enter` answers -1), so
  only the no-tier arms of the pins and of `leaf_addr`'s guarded read ran.
- **rt-afn's call dispatch at 0 / 1 / 2 args.** The probe compares the block it mints with `make-arity-fn/1`'s (same
  typekey, same arities slot) but makes no fn value to call; the dispatch is `afn_pick`'s, unchanged.

## 4. Open items

1. **`u2/rigs/k1_first_push_rig.py`'s B and D expectations flip with the fix** (k1-coverage §4). Fixed readings: B
   `count(x1)=1` after the push, x1 and x2 freed after the close; D `[2 … 2, 1]` after the pushes, all eleven freed after the
   close. Until the rig is edited its B and D lines print FAIL on a fixed pair. Not this lane's file.
2. **`pmap_release_test.vs`'s `(vec (partition-all …))` bound** (`< 5000`) is to be tightened to the map control's +100
   (U2.1-CHANGES K1 gate). Not this lane's file.
3. **The port records for the probe pair** (the integrator's mint): changed defns `acc_append`, `eqv_m`, `wide_of`,
   `coll_hash`, `pitems`, `f1301g` (and `hc_kind` if its record's span takes the comment above it); new defns `f940a`, `lrp`,
   `lr_leaf`, `lr_eol`, `lr_tend`, `lr_bytes_eq`, `lr_line_eq`, `lr_eqs`, `lr_eq2`, `wide_line`, `wide_lr`, `lr_items`; the
   module-form context changes with the new defns. closures.vs: no change.
4. **Two more write-before-store sites, read and not changed** (outside the frozen K1 row): `map_set_existing` (:8018 writes
   the value slot, :8019 calls `tally_store m n v`) and `sx_store` (:19548-19555, the CAS then `tally_store c old new`).
   Harmless while their containers are counted, as their comments state; a container that is uncounted and logged at the
   store would take K1's double count. Unmeasured; a new unit if a red names it (rule 22).
5. **THE SESSION kernel arm's gaps** (2.4): the `:offset` encode gap, and `LEG!` at the call for port-to-port calls and
   keystream loads. A kernel-port edit cannot be proven in THE SESSION today beyond arithmetic / kernel-import defns. Not
   this lane's files (encode.vs, the image's kernel naming).
6. **The corpus lane's call shape is served:** the working core.vs declares `rt-afn` and calls `(rt-afn [0 (fn …) 1 (fn …)
   2 (fn …)])`; f940's `pitems` answers a vector as itself and `afn_pick` reads any sequential. The dev image predates the
   export, so THE SESSION cannot call `rt-afn` until a pair carries it.

_Expected delta [E] (U2.1-CHANGES §1b, restated on what this lane measured): K1 — the p12 rows to their controls and the
builder test's seven rows from +1,157…+13,538 to ≤ +134 on the probe pair (rig: x1 and x11 freed, measured); K4p —
`line_range_seq_test` 238/15 → all green (probe: 48/48 on the emitted module, measured); rt-afn — the export exists
(measured); K3p, K5p — 0 (no edit, by reading)._
