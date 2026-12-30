(ns vs.cost.axioms
  "vs.cost.axioms — the axiom table of the cost rules (type-system unit 7, docs/type-system/U7-cost-certificates.md
   §2.5): what ONE call of a primitive, one that returns, may allocate. The inference (vs.cost.infer) and the checker
   (vs.cost.check) read the same table; a certificate names it by `axioms-id`, so a bound proved under one table
   checks under no other.

   A row is keyed [op reps], reps the representation of each argument (\"raw\" an in-flight scalar, \"box\" a number in
   a handle, \"any\" anything else: §2.3). Its fields:

     :blocks    blocks of classes 0-14 the call allocates, at most (what vs.memstat/lap! counts)
     :size      per argument, a coefficient on that argument's size added to :blocks (absent: none)
     :c15       class-15 BYTES the call grows, at most; ABSENT means not bounded, and a definition using the row then
                has no class-15 bound (it can prove an :alloc bound in blocks, never :no-alloc)
     :c15-size  per argument, as :size, for :c15
     :kept      of the blocks the call allocates, how many its result may hold
     :holds     true when the result may also hold what its ARGUMENTS hold (a collection shares the one it was built
                from); absent for a result that holds nothing of them (a number, a boolean)
     :of        the receiver the row was read for: the op dispatches on its first argument, and the row bounds it for
                that kind alone. vs.cost.infer/cir-of writes the op only where unit 1 types the receiver so (any other
                receiver is an :any node); a hand-written CIR asserts it
     :answers   \"number\" or \"boolean\" for an op whose result is a scalar; absent for one that answers a heap value
     :fresh     true for an op whose result no one else holds (the analyzer's A1 drops it at a let's last use)
     :sigma     σ v1's count (docs/metering.md) the row charges in the definition's own module: 0 but for `sigma/…`
     :pin       the deftest that measures the row (test/vs/u7_axiom_pins_test.vs)
     :why       the code the numbers were read from

   Values are integers or [num den]. A number here is read from the code :why names and confirmed by the row's pin; a
   pin that measures more than its row fails, and the row is corrected, never the pin (§2.5). A pin measures ONE MORE
   call of the primitive (vs.cost.pin/marginal, or n more trips of a loop of it): :blocks and :c15. :kept is read from
   the code and not measured — the live census cannot tell one call's blocks from none (vs.cost.pin/resolution).

   The `sigma/…` rows are σ's, the instructions the definition's own module runs (U7 §3 step 9, §7 Q1): `sigma/node`
   charged at every node and once more a counted loop's trip, `sigma/entry` once a call; every other row's :sigma is 0,
   since an op's work is a kernel's or a core fn's, which no meter counts (σ v1 is over the definition's module).

   The `scope/…` rows are not ops a CIR names: they are what the runtime allocates FOR a call beside the values it
   makes (gap TS-U7.9, §2.4b), and the rules S1-S6 charge them where the construct that makes them runs — a value
   kept into the open scope, a loop's carry scope, the analyzer's in-place builder, its last-use drop and supersession,
   a raw number boxed in the body where it meets a branch that answers a heap value. Their pins measure the
   construct compiled.

   What no row covers, measured 2026-12-11 on the shipped pair and so outside every bound until it has a row or a rule:
   - a `loop` that conj's grows class 15 while it runs (a conj loop of 100,000: 1,560,688 B, released at a later
     flush; one persistent conj alone: 0) — which is why the conj rows carry no :c15;
   - THE TALLY's log chunks and frame segments: a scope that materializes takes its log chunk from its thread's
     stage (tally.vs:806 tl_chunk_take; :824 tl_chunk_give puts it back at the close, up to TALLY_CSTK_CAP 31 a
     class), so a call allocates none once a call of the same shape has run — the steady state vs.cost.pin measures
     (a warm call before each window). More than 31 scopes materialized at once inside one call take chunks the
     stage cannot serve;
   - a raw number passed as an argument to a call through the callee's generic entry is boxed (not read: unit 2's
     ground, U7 §7 Q10);
   - the call's own shape, a claim covering the body only (U7 §7 Q10, the coordinator's ruling (ii)): a number a
     definition answers raw is boxed by the generic entry a caller through a fn value goes in by — the harness's
     row, vs.cost.pin/call-shape, measured with each pin and subtracted, never charged by a rule; and a defn that
     calls its parameter, or `apply`, allocates 4 blocks of class 3 around the call (not read). vs.cost.pin calls
     (f a …) from a closure that holds f, which reads only the box: that call is what a bound is of, less its box."
  (:require [vs.meter.schedule :as sched]
            [vs.toolchain.sha256 :as sha256]))

(defn- pin [nm] (str "u7_axiom_pins_test/" nm))

(defn raw
  "a row for an op the rung emits as wasm instructions over in-flight scalars: no kernel call, nothing allocated"
  [nm answers why]
  {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers answers :pin (pin nm) :why why})

(def ^:private compare-why
  "src/vs/wasm/backend.vs:2863 d-emit-compare: one wasm compare of two in-flight operands (jit_wasm.vs:7776 w5-compare?)")
(def ^:private arith-why
  "src/vs/wasm/backend.vs:867 d-rung-fold: an i64 or f64 instruction per operand, a long's overflow checked in line (backend.vs:843 d-long-checked); jit_wasm.vs:7777 w5-arith?")
(def ^:private step-why
  "src/vs/wasm/backend.vs:897 d-rung-step: add or subtract the constant 1 on an in-flight operand")
(def ^:private bit-why
  "src/vs/wasm/backend.vs:916 d-rung-bit: one i64 instruction on in-flight operands (jit_wasm.vs:7778 w5-bitwise?)")
(def ^:private divmod-why
  "src/vs/wasm/backend.vs:1621 d-rung-divmod: i64 division on two in-flight longs; a zero divisor does not return")
;; an op in value position (U7 §2.3: a call's argument, a collection item) whose operands the walk does not read raw:
;; the generic num-* row of the program runtime over handles, its answer in one — and what the emitter does around that
;; row in a rung frame, which the walk does not see: an operand it holds raw boxed for the call, the op taken raw and its
;; answer boxed (K8), a bit op's operand read through the bit door. Each row's bound is the most those paths allocate
;; together, read from the code its :why names; the pins measure under it (U7 §2.4b). Long or Double operands only, as
;; every number row: a BigInt, Ratio or BigDecimal operand takes the rows' other arms, which allocate by its size, and is
;; outside this table (U7 §2.5)
(def ^:private box-result
  "the answer through src/vs/kernel/wasm/program_runtime.vs:3109 mk_lng (an INT32 box, :21876 cbox_i32; to 2^53 the LONG cache, :3466 lng_box; past it :3100 mk_lngm) or :3093 mk_dbl, one block either way; Long or Double operands, as every number row (a BigInt, Ratio or BigDecimal operand allocates by its size: outside this table)")
(def ^:private box-around
  "In a rung frame an operand the emitter holds raw (a rung local, a nested rung op) is boxed for the row's call as src/vs/jit_wasm.vs:5260 w5-emit-box-local-raw boxes it, the scope/box row's box: a long r.bi, or past i32 vs.core/rt-lng-bits (program_runtime.vs:3531, mk_lng) over r.bi of its two words, 3 blocks at most; a double r.bf and vs.core/num-double (:4379), 2 at most. Where every operand is a rung value and the class is long or Double the op is taken raw instead and its answer boxed once (jit_wasm.vs:7612 K8, :7643 w5-emit-box-rung, the same box: 3 at most)")
(def ^:private arith-box-why
  (str "src/vs/kernel/wasm/program_runtime.vs:4336-4338 and :4346-4347, the num-add num-sub num-mul num-inc num-dec rows -> :3938 n_arith: " box-result ". " box-around ". So two operands boxed and the answer, 3 + 3 + 1 = 7; one operand, 3 + 1 = 4"))
(def ^:private divmod-box-why
  (str "src/vs/kernel/wasm/program_runtime.vs:4359-4360, the num-quot and num-rem rows -> :4018 n_qr (a zero divisor throws, :4021 nr_div0): " box-result ". " box-around ". So 3 + 3 + 1 = 7"))
(def ^:private bit-box-why
  (str "src/vs/kernel/wasm/program_runtime.vs:4735-4737, the num-band num-bor num-bxor rows -> :4719 n_bitop (a Long's bits; any other operand throws): " box-result ", outside a rung frame. In one the op is always taken raw (src/vs/jit_wasm.vs:6512 THE BIT DOOR): an operand the rung classes long raw, any other read through the num-bnot row (program_runtime.vs:4745 fa5bnot, mk_lng of its complement: 1 block for a Long past i32, none for one in i32, a throw for anything else) and complemented back; in value position the answer is boxed once (jit_wasm.vs:7612 K8, :7643 w5-emit-box-rung: 3 at most). So 1 + 1 + 3 = 5. MEASURED (#19's pair, u7 boxp2): two operand Longs past i32, 2 blocks, the two doors' complements, the answer read raw by the inlined callee"))
(def ^:private compare-box-why
  (str "src/vs/kernel/wasm/program_runtime.vs:4693-4696, the num-lt num-gt num-le num-ge rows -> :24725 pcmpf: the operands compared in place (the INT32 fast path, else ncmp), the answer :21834 box_bool, one of the two cached BOOL boxes: nothing allocated. "
       "In a rung frame two rung operands are a fused test, a raw 0/1 (src/vs/jit_wasm.vs:4012 w5-rung-test?), and an operand held raw beside one that is not is boxed for the row's call as jit_wasm.vs:5260 w5-emit-box-local-raw boxes it, 3 blocks at most (2 for a double). So 3 + 3 = 6"))

;; one persistent conj onto a vector, read from the kernel:
;;   program_runtime.vs:29994 rt-vconj -> :22759 vj! -> kernel vec_conj_off (vec.vs:863): one staging slot (:864),
;;   freed before it returns (:870), around vec_conj (vec.vs:711), which allocates
;;     the tail leaf      1   (:730 empty · :743 room in the tail · :756 a full tail)
;;     trie nodes       <= 6   a full tail pushed down: push_tail (:456) one node a level, or the tree grown a level,
;;                             one new root node (:791) and new_path's one a level below it; a level is 5 bits of
;;                             shift and shift is at most 30 for a count under 2^30
;;     the root           1   (write_vec_root, :498)
;;   so 9 blocks, 8 of them in the result. meta_carry (program_runtime.vs:27047) allocates nothing.
;; A raw number is boxed to be stored: at most one more block (program_runtime.vs:21809 cbox_i32: a permanent box per
;; value in -1024..65535, made at the value's first boxing; any other value a fresh 32 B box), held by the result.
(def ^:private conj-why
  "src/vs/kernel/wasm/vec.vs:863 vec_conj_off: 1 staging slot, freed at :870; vec.vs:711 vec_conj: 1 tail leaf, at most 6 trie nodes (push_tail :456, or a grown level :791 with new_path), 1 root (:498)")

;; ── what the runtime allocates FOR a call (gap TS-U7.9, U7 §2.4b), read from the code each :why names ──────────────
;; A builder seeded by s items (the S3 rule's second row): accnew's 2 blocks; the seed's copy, pushed one by one into
;; 10 slots that grow to max(10, 2(n+1)) when full — G(s) copies, G(s) <= s/10 (G is 0 to s = 10, and the cap more
;; than doubles: the (k+1)th copy needs s > 10·2^k); persistent!'s vector of s items, V(s) <= 2 + s/16 (the root and
;; the tail; a leaf a 32 items past the first 32; interior nodes, one a 32 leaves and at most 6 levels, <= s/992 + 6,
;; which is under s/170 where they exist, s > 1,056); and the two values the scopes keep, ½ each. 2 + 1 + 2 = 5, and
;; s/10 + s/16 = 13s/80.
(def ^:private builder-why
  "src/vs/analyzer.vs:12318 ZH/P9: a loop accumulator seeded by an empty collection literal, or by a local bound outside the loop, is rewritten to its transient twin behind a (vector? v) test. core.vs:14618 prog--transient--1 -> program_runtime.vs:20759 accnew: a 32-B handle (class 3) and a data block of 10 slots (class 4); each push writes in place, else one doubling copy (program_runtime.vs:20733 acc_append, :20684 acc_cap_for), which the conj row's blocks cover; at the exit core.vs:14633 persistent! -> program_runtime.vs:23786 accvec -> vec.vs:1713 vec_from_offs builds the vector: of an empty builder its root alone. transient and persistent! answer through scopes that keep their values (S1, one half each)")

;; THE SUM SITE (U7 2.8, the walks unit): the analyzer's stage-less + sum, read back as one op over [COLL ACC] by
;; vs.cost.infer sum-site, its row the most every arm allocates for COLL's kind. No sigma: the rerun's loops are the
;; definition's own module's instructions, as many as the collection's count, and no row here bounds them yet
(def ^:private sum-site-why
  "src/vs/analyzer.vs f6-c9-emit's (reduce + ACC c) and sc-fold-ask's (loop [s (seq c) a ACC] (if s (recur (next s) (+ a (first s))) a)) ask src/vs/core.vs:19839 prog-h-c9-vsum first, then on :vs.fold/rerun run the rerun the analyzer wrote over c (vs.cost.infer sum-site reads only that rerun: core calls, the site's locals, its own fn and loops). Long or Double elements and ACC, as every number row: a BigInt, Ratio or BigDecimal allocates by its size (U7 2.5); any other element throws, and a call that returns is what a row bounds. The answer is a number, its box held by no argument (:kept 1). sigma: not bounded (the rerun's loops run in the definition's module, by the count)")
(def ^:private sum-vector-why
  (str sum-site-why ". A kernel vector: under two slices of the floor (core.vs prog-h-vsum-floor, 32,768) or on one processor, prog-h-vd-sum-range in place, nothing allocated but the answer; from 65,536 elements with a second processor, the fold over ranges of the parent (prog-h-fold-site over prog-h-vd-los, at most n/32768 + 1 slices), each worker's blocks its own instance's (vs.memstat/lap! counts the calling instance's, src/vs/kernel/wasm/alloc.vs:489 per-instance tracking). Anything else - a Double, a partial past 2^62, a seed no small Long - is the rerun: the spine's vector arm (count, nth, a + an element in a handle), C9's prog-h-c9-site-e (its slice fn and env, deopting at the first such element) then F1's loop by index (f6-c9-walk-f1, prog-h-c9-loop-src? true). An element: at most 3 below 65,536 (MEASURED: the answer's box and the rerun's handles, C9's over Longs whose partial passes 2^62 the most), and past 65,535 one more, the index's box (the rerun's index is no raw long, as scope/builder's seeding read): 4. Once: the answer's box, a raw ACC boxed for the call (box-around), the slice fn, its env and the fold's join: 9 (MEASURED). Class 15: none (no builder on any arm). Outside the kind: a subvector or any other Indexed, whose count and nth are its own. MEASURED (pair 69b9c0351eaaff28, .work/st/st16.vs and st17.vs, 2026-12-17): one more trip at 0 to 140,000 elements, Longs, Doubles and Longs of 2^61, ACC raw, a literal and a parameter (a Long or a Double), at most 9 + 4n; at 140,000 the most 481,010 (C9, Longs of 2^61) and 354,779 (the spine, Doubles); class 15: 0"))
(def ^:private sum-list-why
  (str sum-site-why ". A kernel LIST root: src/vs/core.vs:19612 prog-h-ld-sum over its nodes where they lie, nothing allocated but the answer, when every element is an INT32 box and every partial inside 2^62; else the rerun: the spine's kernel-list arm walks the nodes once into a builder (src/vs/kernel/wasm/program_runtime.vs:23815 lix, accnew and accpush) and reads it by index (rt-seqat), a + an element in a handle; C9's site-e, then the reduce as written (prog-h-c9-loop-src? false: core's reduce over the nodes). An element: the answer's box, and past 65,535 the spine's index's box: 2. The builder: its handle and its data blocks, 24 + 4 cap bytes, cap 10 then 2(n + 1) as it fills (program_runtime.vs acc_cap_for), a replaced block freed by the tally, not within the call: the caps sum to at most 4n and there are at most 29 blocks under 2^31 elements, so class 15 grows at most 16n + 24 x 29 = 16n + 696 bytes; the blocks under class 15 are among the 2 an element. Once: the answer's box, a raw ACC boxed for the call (box-around), the builder's handle, C9's slice fn and env: 13 (MEASURED). Outside the kind: a list another type implements (IPersistentList), whose seq is its own. MEASURED (pair 69b9c0351eaaff28, .work/st/st16.vs and st17.vs, 2026-12-17): one more trip at 0 to 140,000 elements, Longs, Doubles and Longs of 2^61, a list and a list built by into, ACC raw, a literal and a parameter, at most 13 + 2n; at 140,000 the most 214,481 (the spine, Doubles), class 15 1,560,688 bytes (under 16n + 696 = 2,240,696)"))

;; A program that requires this namespace reads its value defs alone, in front of it (vs.main.compose/carried-data: the
;; pair carries the fns, not the values), and an init form is a root of the core (C, 2:30 PM ET 2026-12-14: a callee
;; it names stays in every program). So `rows` calls no fn of this file: each `raw` row is written out.
(def rows
  {["vector" []] {:sigma 0 :blocks 1 :c15 0 :kept 1 :fresh true :pin "u7_axiom_pins_test/vector-empty"
                  :why "src/vs/kernel/wasm/vec.vs:137 vec_create: one root block (alloc_vec_root, vec.vs:131, class 7)"}
   ["conj" ["any" "raw"]] {:sigma 0 :blocks 10 :kept 9 :holds true :of "vector" :pin "u7_axiom_pins_test/conj-any-raw"
                           :why (str conj-why "; and 1 box for the raw number (program_runtime.vs:21809 cbox_i32)")}
   ["conj" ["any" "box"]] {:sigma 0 :blocks 9 :kept 8 :holds true :of "vector" :pin "u7_axiom_pins_test/conj-any-box" :why conj-why}
   ["conj" ["any" "any"]] {:sigma 0 :blocks 9 :kept 8 :holds true :of "vector" :pin "u7_axiom_pins_test/conj-any-any" :why conj-why}
   ["count" ["any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :of "vector" :pin "u7_axiom_pins_test/count-any"
                      :why "src/vs/kernel/wasm/vec.vs:712 vec_count: the root's count field, read"}
   ["fn" []] {:sigma 0 :blocks 1 :kept 1 :pin "u7_axiom_pins_test/fn-closure"
              :why "src/vs/kernel/wasm/closures.vs:438 clo_new: one block of 24 + 4 B a capture (alloc_sized, closures.vs:427)"}
   ["<" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/lt-raw" :why compare-why}
   [">" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/gt-raw" :why compare-why}
   ["<=" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/le-raw" :why compare-why}
   [">=" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/ge-raw" :why compare-why}
   ["+" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/add-raw" :why arith-why}
   ["-" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/sub-raw" :why arith-why}
   ["*" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/mul-raw" :why arith-why}
   ["inc" ["raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/inc-raw" :why step-why}
   ["dec" ["raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/dec-raw" :why step-why}
   ["quot" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/quot-raw" :why divmod-why}
   ["rem" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/rem-raw" :why divmod-why}
   ["bit-and" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/bit-and-raw" :why bit-why}
   ["bit-or" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/bit-or-raw" :why bit-why}
   ["bit-xor" ["raw" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/bit-xor-raw" :why bit-why}
   ;; an op in value position: the generic row, its answer in a handle (box-result above)
   ["+" ["box" "box"]] {:sigma 0 :blocks 7 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/add-box" :why arith-box-why}
   ["-" ["box" "box"]] {:sigma 0 :blocks 7 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/sub-box" :why arith-box-why}
   ["*" ["box" "box"]] {:sigma 0 :blocks 7 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/mul-box" :why arith-box-why}
   ["inc" ["box"]] {:sigma 0 :blocks 4 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/inc-box" :why arith-box-why}
   ["dec" ["box"]] {:sigma 0 :blocks 4 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/dec-box" :why arith-box-why}
   ["quot" ["box" "box"]] {:sigma 0 :blocks 7 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/quot-box" :why divmod-box-why}
   ["rem" ["box" "box"]] {:sigma 0 :blocks 7 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/rem-box" :why divmod-box-why}
   ["bit-and" ["box" "box"]] {:sigma 0 :blocks 5 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/bit-and-box" :why bit-box-why}
   ["bit-or" ["box" "box"]] {:sigma 0 :blocks 5 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/bit-or-box" :why bit-box-why}
   ["bit-xor" ["box" "box"]] {:sigma 0 :blocks 5 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/bit-xor-box" :why bit-box-why}
   ["<" ["box" "box"]] {:sigma 0 :blocks 6 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/lt-box" :why compare-box-why}
   [">" ["box" "box"]] {:sigma 0 :blocks 6 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/gt-box" :why compare-box-why}
   ["<=" ["box" "box"]] {:sigma 0 :blocks 6 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/le-box" :why compare-box-why}
   [">=" ["box" "box"]] {:sigma 0 :blocks 6 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/ge-box" :why compare-box-why}
   ;; one word against another, and a long's parity: tests that dispatch on no receiver, so they cover every operand
   ;; their reps admit (the scoreboard's kw-eq and protocol-bi, U7 §2.8)
   ["identical?" ["any" "any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/identical-any"
                                 :why "src/vs/kernel/wasm/program_runtime.vs:13501 f600, prog:identical?: :13493 ident_raw compares the two words (a scalar by value, a block by its offset) and :21834 box_bool answers one of the two cached BOOL boxes; nothing allocated. In a uni frame src/vs/jit_wasm.vs:12128 w5-ident-test? compares a local or a keyword literal inline, no call. Both operands are handles: one in flight is a number, which the walk gives no row (vs.cost.infer cir-walk)"}
   ["even?" ["raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/even-raw"
                      :why "src/vs/jit_wasm.vs:7716: i64.and 1 and i64.eqz on the in-flight long, the rung's op 20 (taken for a long operand, :4030; src/vs/wasm/backend.vs:2114 its DSL twin)"}
   ["even?" ["box"]] {:sigma 0 :blocks 3 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/even-box"
                      :why (str "src/vs/kernel/wasm/program_runtime.vs:4368 fa3evenp, the num-even? row -> :4096 n_parity: the operand's category (a Long or a BigInt, else :4099 nr_notint throws), its low bit, and :21834 box_bool, a cached BOOL box: nothing allocated. " box-around ". So 3")}
   ;; a text and a number in flight, THE STR DOOR AT THE CALL as the walk reads it back (vs.cost.infer sd-door), and a
   ;; text's count (the scoreboard's str-concat, U7 §2.8). Their size is a text's: a result past class 14 is class-15
   ;; bytes, which no row bounds (:c15 absent on str)
   ["str" ["any" "raw"]] {:sigma 0 :blocks 8 :kept 1 :fresh true :of "text" :pin "u7_axiom_pins_test/str-text-raw"
                          :why (str "src/vs/jit_wasm.vs:16312 w5-str2-long?: a long the rung holds raw goes to src/vs/kernel/wasm/program_runtime.vs:96506 pm_str2_door_l, which for a text that is not empty writes one leaf of its bytes and the long's digits (leaf_new) and answers it: 1. For an empty text it answers a, and the site's miss calls src/vs/core.vs:13502 prog--str--2 with the long boxed (" box-around "): its first arm, program_runtime.vs:33578 rk_scat_int, which for an empty text or a number that is no INT32 box is :9160 scat over :29736 pstr1's text (a Long's through :3390 mnum_text), MEASURED 5 at most (pmt6, a Long past i32 and the empty text: 1 of class 3, 4 of class 4). A long not held raw is boxed for the generic door (:96019 pm_str2_door), whose hit is the same rk_scat_int. So 3 + 5 = 8; the result, a leaf, the one block kept")}
   ;; the empty map literal, the transient map's write as THE TRANSIENT WRITE DOOR runs it over a loop accumulator ZH
   ;; bound to (transient {}) (vs.cost.infer zh-door), and a map's count: the scoreboard's map-assoc, U7 §2.8
   ["map" []] {:sigma 0 :blocks 1 :c15 0 :kept 1 :fresh true :pin "u7_axiom_pins_test/map-empty"
               :why "src/vs/analyzer.vs:27156 C3: {} is (vs.core/rt-kvmap-own nil); src/vs/kernel/wasm/program_runtime.vs:31002 rk_kvmapown answers nil with :21655 khm0: src/vs/kernel/wasm/hamt.vs:314 hm_create's one root block (class 7), marked an array map in place (aord_on)"}
   ["assoc!" ["any" "raw" "raw"]] {:sigma 0 :blocks 36 :kept 28 :holds true :of "transient map" :pin "u7_axiom_pins_test/assoc-map-raw"
                                   :why (str box-around ": the key and the value, for the door's call, 3 + 3. src/vs/kernel/wasm/program_runtime.vs:95988 pm_assoc_door -> :30766 tr_assoc on the live transient (the door never misses it): an integer key of a hash map is written in this thread's key scratch (:96038 tk_assoc), any other key minted (:10092 k7tokey; a number's kmap.vs tkn: one staging block and its leaf, string_create, both freed: 2); src/vs/kernel/wasm/hamt.vs:2697 hm_assoc_mut_off's one call-local block (:2713), freed; :2511 node_assoc_mut down the 26 levels of 5 hash bits (:89 SHIFT_STEP, :90 MAX_SHIFT 125): one node a level at most (a copy of a node the transient does not own, the rebuild where the entry lands, or a split's chain below it: :1399 make_two_entry_node) and a collision bucket at the end (:1242 collision_assoc), 27; :23599 aord_tadd writes the order in place. So 6 + 2 + 1 + 27 = 36, of which the nodes and the value's box stay in the map: 28")}
   ["count-map" ["any"]] {:sigma 0 :blocks 1 :c15 0 :kept 1 :answers "number" :of "map" :pin "u7_axiom_pins_test/count-map"
                          :why "src/vs/core.vs:13772 char-count's last arm, (count x) -> src/vs/kernel/wasm/program_runtime.vs:30066 f1074, (cbox_i32 (kernel/cnt x)): the root's count field, its box none to 65,535 and else 1 (:21876 cbox_i32). In a rung the count is read raw (src/vs/jit_wasm.vs:6432 w5-emit-rung-length -> program_runtime.vs:96553 pm_count_raw: no box)"}
   ["count-text" ["any"]] {:sigma 0 :blocks 1 :c15 0 :kept 1 :answers "number" :of "text" :pin "u7_axiom_pins_test/count-text"
                           :why "src/vs/core.vs:13772 char-count's first arm for a text: src/vs/kernel/wasm/program_runtime.vs:26051 f1103j, (cbox_i32 (str_ccount x)): the count's box, none to 65,535 and else 1 (:21876 cbox_i32). In a rung the count is read raw (src/vs/jit_wasm.vs:6432 w5-emit-rung-length -> program_runtime.vs:96553 pm_count_raw: no box)"}
   ;; the vec-assoc and char-scan unit (U7 §2.8): two type predicates a stated kind decides (:true-of, :false-of: what
   ;; the row answers for a receiver of that kind, so vs.cost.infer and vs.cost.check cost only the arm it takes), the
   ;; write door on a vector's builder, and THE TEXT CURSOR's reads (analyzer.vs tc-loop-site, tc-read) over a text.
   ;; MEASURED on pmt9 (b557bbcbbca3e1eb), .work/st st9-st11, 2026-12-17 1:15-1:55 AM ET, allocations only
   ["vector?" ["any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :true-of ["vector"] :pin "u7_axiom_pins_test/vector-pred"
                        :why "src/vs/core.vs:5769 prog--vector?--1: prog-h-implements? of IPersistentVector, else prog-h-pred-uvec?; a test that answers one of the two cached BOOL boxes, nothing allocated. True of the kind vector (a kernel VEC or a tuple, nth-vector's). MEASURED (st11): 0 blocks over a tuple, an empty vector and vectors of 3, 1,000 and 40,000 items, each true"}
   ["rt-map?" ["any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :false-of ["text"] :pin "u7_axiom_pins_test/rt-map-pred"
                        :why "src/vs/kernel/wasm/program_runtime.vs:30027 f1069, prog:vs.core/rt-map?: (box_bool (mapp x)), a cached BOOL box, nothing allocated; a text is no map, so false of the kind text. MEASURED (st10): 0 blocks and false over an ASCII text, a text of e-acute and the empty text"}
   ["assoc!-vector" ["any" "raw" "raw"]] {:sigma 0 :blocks 8 :kept 5 :holds true :of "transient vector" :pin "u7_axiom_pins_test/assoc-vector-raw"
                                          :why (str box-around ": the index and the value, for the door's call, 3 + 3. src/vs/kernel/wasm/program_runtime.vs:95988 pm_assoc_door, else src/vs/core.vs:14748 prog--assoc!--3 -> :14736 prog-h-assoc!: on the builder (rt-acc?) an index below its count is rt-acc-set in place, the old value dropped; an index at its count is rt-accpush, in place or one doubling copy of the data block (program_runtime.vs:30091 f1086), 1; past it, a throw (a call that returns only). A push also makes the persistent! at the exit one item longer, at most 1 block of its trie (accvec -> vec.vs vec_from_offs: a leaf per 32 items and their interior). So 3 + 3 + 1 + 1 = 8, the value's box, the copy and the trie's share held: 5. MEASURED (st10, a 1,000-item vector): 0 a trip at an index below the count and a value to 65,535, 1 for a value past it, 2 for a double (one freed), 0 a push from 10 to 1,000 items beyond the vector the exit builds")}
   ["text-ascii-base" ["any"]] {:sigma 0 :blocks 1 :c15 0 :kept 1 :answers "number" :of "text" :dom true :pin "u7_axiom_pins_test/text-ascii-base"
                                :why "src/vs/kernel/wasm/program_runtime.vs:92350 rt_text_ascii_base: a text whose bytes are all ASCII answers (cbox_i32 (+ x 24)), the address of its bytes, a box past 65,535; any other text (and a non-text) answers 0, no box. MEASURED (st11): 1 over a 1,000-char ASCII text, 0 over a text of e-acute"}
   ["text-miss" ["any" "raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :of "text" :dom true :pin "u7_axiom_pins_test/text-miss"
                                :why "src/vs/core.vs:6928 prog-h-text-miss!: (prog--nth--2 s i), whose index outside the text throws, then a throw of its own; it returns on no path (jit_wasm.vs w5-ah-noreturn-callee? names it), and a row bounds a call that returns only, so 0"}
   ["ch-code" ["any"]] {:sigma 0 :blocks 1 :c15 0 :kept 1 :answers "number" :pin "u7_axiom_pins_test/ch-code"
                        :why "src/vs/kernel/wasm/program_runtime.vs:30198 f1103g, prog:vs.core/rt-ch-code: a char's code, (cbox_i32 (i32-load c 20)), a box past 65,535 (:21876 cbox_i32); not a char, unreachable (a call that returns only)"}
   ["long" ["raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/long-raw"
                     :why "vs.core/num-long in a position the rung consumes (U7 2.3): the rung reads its operand as a long (src/vs/core.vs:3516, num-long's door is the rung's inline read; jit_wasm.vs w5-rung-test?), a handle's number unboxed in place; the call (program_runtime.vs:4370 fa3long) is not taken. MEASURED (st10): char-scan's ASCII arm, three num-long a trip, 0 a trip"}
   ["int?" ["raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/int-raw"
                     :why "vs.core/num-int? (src/vs/core.vs:5872, (= (rt-nkind x) 0)) of an operand the rung holds raw: under a long it is the constant it folds to (analyzer.vs tc-read's note, jit_wasm.vs w5-rung-intfold?), nothing allocated"}
   ["u8" ["raw"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :answers "number" :pin "u7_axiom_pins_test/u8-raw"
                   :why "a byte read through mmap/u8 at an address the rung holds raw: src/vs/kernel/wasm/program_runtime.vs:25355 mm_u8, one byte loaded, 0 to 255, no box (in the rung the load itself). MEASURED (st10): char-scan's ASCII arm 0 a trip"}
   ["=" ["raw" "raw"]] {:sigma 0 :blocks 6 :c15 0 :kept 0 :answers "boolean" :pin "u7_axiom_pins_test/eq-raw"
                        :why (str "vs.core/num-equals of two numbers or chars (vs.cost.infer num-or-char?: never a deftype instance, whose = runs its own equiv through jdt_p's hook): two longs in the rung are one fused compare, else src/vs/kernel/wasm/program_runtime.vs:28240 fa5eq, (box_bool (eqv_m a b 1)), a cached BOOL box. " box-around ": each operand held raw, boxed for the call, 3 + 3 = 6. MEASURED (st10): char-scan's compare of a byte and 97 (ASCII) and of a char and a char (a text of e-acute), 0 a trip")}
   ["nth-text" ["any" "box"]] {:sigma 0 :blocks 2 :c15 0 :kept 2 :of "text" :dom true :pin "u7_axiom_pins_test/nth-text-box"
                               :why "src/vs/core.vs:5345 prog--nth--2, its text arm (an INT32 index): rt-str-char-at, the char at that UTF-16 index, else String.charAt's throw (a call that returns only); the index a handle already, its row's. An ASCII char is interned, nothing allocated; another char of the basic plane 1 block, a surrogate half 2 (class 4), held by the char. MEASURED (st10): char-scan's other arm (a text not all ASCII), 1 a trip over e-acute and 2 over an astral char's halves"}
   ["nth-text" ["any" "raw"]] {:sigma 0 :blocks 5 :c15 0 :kept 2 :of "text" :dom true :pin "u7_axiom_pins_test/nth-text-raw"
                               :why (str "nth-text's row of a boxed index (2) through THE NTH DOOR at the call (analyzer.vs gd-nth-form, program_runtime.vs:95803 pm_nth_door), its index held raw. " box-around ": the index, boxed for the door's call, 3. So 2 + 3 = 5")}
   ;; a receiver of a STATED kind (U7 §2.8 (B), the claim's `:vs.cost/dom`): the row bounds the op for that kind alone
   ;; (:dom), and vs.cost.check re-derives the receiver's kind from the domain lines. The door at the call and its miss
   ;; arm, as vs.cost.infer door-read reads them back
   ["get-map" ["any" "any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :holds true :of "map" :dom true :key :kw :pin "u7_axiom_pins_test/get-map-kw"
                              :why "src/vs/kernel/wasm/program_runtime.vs:95679 pm_get_door, its keyword arm (the key a keyword literal, :key :kw): over a MAP root that is no set and of typed kind below 2 (the kind map, :mm_rcv's 1), a keyword of at most 2,000 B is read by :30732 pg_hm_get_kw in this thread's key scratch, a hit and a miss alike, nothing allocated; the answer is the map's value or nil, held by the map. Outside the kind: a sorted map (mm_rcv 2: :30658 pm_hm_get3, two key mints), a typed map (kind 2 or more: the door answers c and src/vs/core.vs:5480 prog--get--2 asks :15368 prog-h-iface-method), a map with a page table or a tier policy (pg_hm_get_kw's pm_enter / pm_serve paths). A keyword past 2,000 B (pm_hm_get3's mint) is no :kw: vs.cost.infer kw-lit? takes a keyword literal whose printed form is at most 62 B (the analyzer's core writes its length). Any other key is minted (:10092 k7tokey), a Long past 2^53 or a Double interned for the run (:2926 xnum_key, :4663 num_key, :3603 nintern): no row. MEASURED (pmt8, u7 bp): (:b m) over a 3-entry, a 40-entry and a 1,000-entry map, hit and miss, 0"}
   ["get-map" ["any" "box"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :holds true :of "map" :dom true :key :int :pin "u7_axiom_pins_test/get-map-int"
                              :why "src/vs/kernel/wasm/program_runtime.vs:95679 pm_get_door, its integer arm (the key an integer within 32 bits, :key :int: a literal, or a rem by a nonzero literal of at most 2^31, so its box is a raw scalar or an INT32 block, :30460 ksw_iv): over a MAP root that is no set and of typed kind below 2 (the kind map, mm_rcv's 1), :95630 pg_hm_get_num reads the key's double through THE OPEN READ (open_probe, no page table and no tier policy), nothing allocated; the answer is the map's value or nil, held by the map. The key's own box is its rem's row. Outside the kind, as get-map's keyword row: a sorted map or a set (pm_hm_get3, its key mints), a typed map (src/vs/core.vs:5480 prog--get--2's long path), a map with a page table or a tier policy. A key past 32 bits is no :int: a Long box is no INT32 (ksw_iv), so the door answers c and prog--get--2 reaches :3370 -c2-get3's rt-hm-get3, a key mint. MEASURED (pmt8, .work/st st5 MGI): (get m (rem i 1000)) over a 1,000-entry map, 0 a trip at n 1,000 and 70,000"}
   ["nth-vector" ["any" "box"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :holds true :of "vector" :dom true :pin "u7_axiom_pins_test/nth-vector"
                                 :why "src/vs/kernel/wasm/program_runtime.vs:95803 pm_nth_door: a kernel VEC (kvecp) at a raw or INT32 index reads :96089 vnth_fast or :10569 k7nthv in place, at a FLOAT64 index k7nthv (its truncation, in range); a tuple (C11, a small vector as one block) or a Long past i32 answers c, and src/vs/core.vs:5345 prog--nth--2 takes the tuple's field (core.vs:3362 tuple-nth, or the ladder's tuple arm) or k7nthv's refusal; nothing allocated, the element held by the vector. A call that returns only: an index out of range or not a number throws. Outside the kind: a subvector or any other Indexed (the ladder's line-view, lazy and deftype arms). MEASURED (pmt8, u7 bp): a 1,000-item vector at 0, 5 and 999, a 2-item tuple at 0 and 1, 0"}
   ["deref-atom" ["any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :holds true :of "atom" :dom true :pin "u7_axiom_pins_test/deref-atom"
                           :why "src/vs/core.vs:1140 deref: an ATOM block (-atom-or-volatile?) outside a transaction (rt-txn nil) is js/kr.runtime_deref, the slot's value read in place, held by the atom; nothing allocated. Outside: a deref inside dosync (prog-h-txn-deref) and any other IDeref. MEASURED (pmt8, u7 bp): @a of an atom holding a record, 0"}
   ["aget-longs" ["any" "box"]] {:sigma 0 :blocks 1 :c15 0 :kept 1 :answers "number" :of "longs" :dom true :pin "u7_axiom_pins_test/aget-longs"
                                 :why (str "src/vs/core.vs:10062 prog--aget--2 -> src/vs/kernel/wasm/program_runtime.vs:96325 pm_aget_door: a builder (acc_is) at a raw or INT32 index inside its length reads :95258 acc_get, whose long array (raw kind 1, the eight bytes a slot) answers " box-result "; an index the door does not read (a Double, a Long past i32) takes core's own arm, rt-aget1 -> :12230 aget1, the same acc_get, or prog-h-aget-nil's cast and its throw. The emitter's inline aget (src/vs/jit_wasm.vs:6758 THE ARRAY READ) calls the row for a long array. So 1, the answer's box, kept. Outside the kind: an eventually-linear array (prog-h-ea?)")}
   ["aset-longs" ["any" "box" "raw"]] {:sigma 0 :blocks 4 :c15 0 :kept 1 :answers "number" :of "longs" :dom true :pin "u7_axiom_pins_test/aset-longs"
                                       :why (str box-around ": the value, for the call (an index is a handle already, its row's). src/vs/core.vs:10312 prog--aset--3 -> src/vs/kernel/wasm/program_runtime.vs:96296 pm_aset_door: a long array (kind 4) at a raw or INT32 index inside its length and a Long value: store_bump and :30335 f1131, the eight bytes written in place, nothing held or released, the value answered. A Double value or an index the door does not read: core's arm, rt-store!, rt-acc-set over prog-h-aset-coerce's cast, " box-result ". So 3 + 1 = 4, the answer kept. Outside the kind: an eventually-linear array (prog-h-ea-aset)")}
   ;; a store into an atom a domain states (U7 §2.8 (B), stored-map2 and stored-vec2), and the literals it stores. A
   ;; store keeps its value past the call: a row :stores, and vs.cost.check takes S8 (what such a body keeps is all it
   ;; allocates). Each literal row is the most of the paths its emitters and kernel rows take, MEASURED (pmt8 84d843e7bb4b9a9b,
   ;; .work/st st2-st4, 2026-12-16/17, allocations only, five windows alike at 1,000 and 70,000 trips)
   ["reset-atom" ["any" "any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :holds true :stores true :of "atom" :dom true :pin "u7_axiom_pins_test/reset-atom"
                                 :why "src/vs/kernel/wasm/program_runtime.vs:96264 pm_reset_door (analyzer.vs rd-reset-form, the door at the call): an ATOM block (the 0xD6 CID word) or a volatile with no meta atom ($amload) takes the epoch pin (rk_ep_pin), writes the slot ($kwrite), runs the gated flush ($aretire: it frees what the write superseded, never allocates for the caller) and keeps v in the open scope ($f1173), answering v; nothing allocated. The value is the atom's now, held past the call: :stores, S8. Outside the kind: a meta atom, an IAtom deftype or a non-atom (the door answers a and src/vs/core.vs prog--reset!--2 runs its scope, its validators and watches). MEASURED: (reset! a k) of a keyword, 0 a trip; of a vector or map literal, the literal's blocks and no more"}
   ["vector" ["any" "any"]] {:sigma 0 :blocks 2 :c15 0 :kept 2 :holds true :fresh true :pin "u7_axiom_pins_test/vector-two-any"
                             :why "a vector literal of two items none of which is a temporary (a local or a literal, vs.cost.infer): in a host-call frame src/vs/jit_wasm.vs:14620 THE VECTOR LITERAL IN ONE CALL, src/vs/kernel/wasm/program_runtime.vs:96141 rk_vlit2 -> vec_from_offs (its side block the thread's CAS scratch, no allocation), a root and a tail, 2; in a frame without it (jit_wasm.vs:8363 w5-emit-vector, the coll and w5k frames) vec_create and a vec_conj_off an item, the same 2. The items are passed as they are and held by the vector. MEASURED: 2 a trip on both paths (one to three items; six items, 2 in one call and 3 by the chain: no row past two items here)"}
   ["vector" ["raw" "raw"]] {:sigma 0 :blocks 8 :c15 0 :kept 8 :holds true :fresh true :pin "u7_axiom_pins_test/vector-two-raw"
                             :why (str "the vector row of two items (2) and each item a number in flight, boxed for it (jit_wasm.vs w6-emit-host-operand). " box-around ". So 2 + 3 + 3 = 8, all held by the vector. MEASURED: [i i] 2 a trip to i of 65,535 and 4 past it, the box 1 of class 3")}
   ["map" ["any" "any" "any" "any"]] {:sigma 0 :blocks 19 :c15 0 :kept 19 :holds true :fresh true :key :kw :at [0 2] :pin "u7_axiom_pins_test/map-two-any"
                                      :why "a map literal of two pairs, each key a keyword literal of at most 62 B printed (:key :kw at 0 and 2, vs.cost.infer kw-lit?), no value a temporary: src/vs/kernel/wasm/program_runtime.vs:95821 THE ARGUMENT LITERAL, rk_kvlit2 (jit_wasm.vs:14790 w5-kvlit-k): each key's leaf and fingerprint from THE KEYWORD'S KEY MEMO (:96206 kkl_ent, 256 direct-mapped slots) or, its slot another's, minted (k7tokey, 2 blocks, freed); one pg_hm_build of the pairs, 2. Two keys whose 24-bit FNV-1a fingerprints (:23519 kfp) are equal end the one-shot after both mints and build by the chain (khm0, a mint, pg_hm_assoc_off and aord_w a pair, each superseded root freed). Without the argument path, rk_kvmapown over the vector of the items: the vector's blocks and the same build. The most of these, 19, the vector path's chain. MEASURED: 2 a trip with the memo's keys, 6 with each minted, 15 by the chain (:q2478 and :q12842, whose fingerprints are equal), 10 by the vector path, 19 by the vector path's chain. Outside: other arities (no row here), a key that is no keyword literal of at most 62 B, a duplicate key (it throws)"}
   ["map" ["any" "raw" "any" "raw"]] {:sigma 0 :blocks 25 :c15 0 :kept 25 :holds true :fresh true :key :kw :at [0 2] :pin "u7_axiom_pins_test/map-two-raw"
                                      :why (str "the map row of two pairs (19) and each value a number in flight, boxed for the call (jit_wasm.vs w6-emit-host-operand). " box-around ". So 19 + 3 + 3 = 25. MEASURED: {:a i :b i} 2 a trip to i of 65,535 and 4 past it; by the chain 15 below 65,536")}
   ;; a record of a type a domain names (U7 §2.8 (B), the record unit; vs.cost.infer note-record-type!, the analyzer's
   ;; cost-note-record!): a declared field's read and the constructor. MEASURED (pair 69b9c0351eaaff28, .work/st st15,
   ;; 2026-12-17 2:16-2:18 PM ET, allocations only, five windows alike at 1,000 and 70,000 trips)
   ["get-record" ["any" "any"]] {:sigma 0 :blocks 0 :c15 0 :kept 0 :holds true :of "record" :dom true :key :kw :pin "u7_axiom_pins_test/get-record"
                                 :why "src/vs/kernel/wasm/program_runtime.vs:95679 pm_get_door, its record arm (the key a keyword literal of at most 62 B printed naming one of the record type's declared fields: :key :kw, and vs.cost.check reads the names from the certificate's `cost fields` line): over a RECORD struct (recp's tests, the tag 0x1A @+256 and the record flag 0x20 @+257, which every defrecord's constructor sets: macros.vs expand-deftype-leg-kh*, -leg-slab?) :27717 rt_rec_kw_get reads the field in place, a value the struct holds; a field holding nil answers its nil at :95690, :96779 rec_kw_field's walk of the shape, not through prog--get--2's long path. Nothing allocated. MEASURED: (:a r) holding 5, 70000, 2^33 or :k read 0 blocks a trip; holding nil 3 a trip (class 3) on that pair, before rec_kw_field. A key naming no field takes the long path, which no row bounds, and a record map (an assoc of another key, core.vs:18321 prog-h-rec-assoc) is no RECORD struct"}
   ["record" ["any" "raw" "any"]] {:sigma 0 :blocks 6 :c15 0 :kept 6 :holds true :fresh true :pin "u7_axiom_pins_test/record-two-raw"
                                   :why (str "a record's constructor (R. a b), (R--vs-new a b) of a type of two declared fields (its first operand the type's name, a constant), no field a temporary (a local or a literal, vs.cost.infer new-type): macros.vs expand-deftype-leg-kh* T--vs-new, one struct block (rt-struct-alloc, then rt-struct-set-mut a field; every field of a record a ref slot) holding each field: 1. The first field a number in flight, boxed for the call: " box-around ": 3. The second passed as it is: a local or a literal within 16 bits, nothing; a literal past 65,535 boxed at each use, 1; a double literal, 2. So 1 + 3 + 2 = 6, all held by the record. MEASURED: (R. i 2) and (R. i k), k a keyword, 2 a trip to i of 65,535, 3 past; (R. i 70000) and (R. i 2^33) 3 and 4; (R. i 2.5) 4 and 5")}
   ["sum-vector" ["any" "raw"]] {:blocks 9 :size [[4 1] [0 1]] :c15 0 :kept 1 :answers "number" :of "vector" :dom true :pin "u7_axiom_pins_test/sum-vector-raw" :why sum-vector-why}
   ["sum-vector" ["any" "box"]] {:blocks 9 :size [[4 1] [0 1]] :c15 0 :kept 1 :answers "number" :of "vector" :dom true :pin "u7_axiom_pins_test/sum-vector-box" :why sum-vector-why}
   ["sum-vector" ["any" "any"]] {:blocks 9 :size [[4 1] [0 1]] :c15 0 :kept 1 :answers "number" :of "vector" :dom true :pin "u7_axiom_pins_test/sum-vector-any" :why sum-vector-why}
   ["sum-list" ["any" "raw"]] {:blocks 13 :size [[2 1] [0 1]] :c15 696 :c15-size [[16 1] [0 1]] :kept 1 :answers "number" :of "list" :dom true :pin "u7_axiom_pins_test/sum-list-raw" :why sum-list-why}
   ["sum-list" ["any" "box"]] {:blocks 13 :size [[2 1] [0 1]] :c15 696 :c15-size [[16 1] [0 1]] :kept 1 :answers "number" :of "list" :dom true :pin "u7_axiom_pins_test/sum-list-box" :why sum-list-why}
   ["sum-list" ["any" "any"]] {:blocks 13 :size [[2 1] [0 1]] :c15 696 :c15-size [[16 1] [0 1]] :kept 1 :answers "number" :of "list" :dom true :pin "u7_axiom_pins_test/sum-list-any" :why sum-list-why}
   ;; THE PARAMETER CALL (vs.cost.infer cir-walk :lcall of a parameter): a call through a fn value, beside what the
   ;; callee's own bound charges (@g, filled by the caller). The count is the applied patch's (C, 2026-12-17), read and
   ;; NOT MEASURED: its pin is test/xfail/type-system/u7/u7_new_rows_pins_test.vs call-value (U7 2.8, st18)
   ["call/value" []] {:blocks 1 :c15 0 :sigma 0 :kept 1 :pin "u7_axiom_pins_test/call-value"
                      :why "src/vs/cost/infer.vs cir-walk :lcall: a parameter g called, (g x), is the call through a fn value (the analyzer's lcall of a local that is no inlined fn literal), which answers a handle: where g's own body answers a raw number (its certificate's result position, vs.cost.infer cir-of-in) the answer is boxed for the caller, 1 block, the scope/box row's reading of a call by name as through a fn value (U7 5 probe 14: 1 block, class 3, at 70,001); g's own blocks are @g, which the caller fills from the definition it passes. READ, NOT MEASURED (U7 2.8, 2026-12-18): the measurement is st18, a loop of (g x) over a ^:balanced g at n and 2n trips, n 1,000 and 70,000, which the pin call-value takes"}
   ;; THE MULTIMETHOD CALL (vs.cost.infer multi-cir): the door's own cost at a call of a multimethod with a reader
   ;; keyword over one argument, a map (the first operand; the second is the method's answer, whose cost is its body's).
   ;; READ, NOT MEASURED: its pin is test/xfail/type-system/u7/u7_new_rows_pins_test.vs call-multi (U7 2.8)
   ["call/multi" ["any" "any"]] {:blocks 0 :c15 0 :sigma 0 :kept 0 :holds true :of "map" :dom true :pin "u7_axiom_pins_test/call-multi"
                                 :why "src/vs/kernel/wasm/program_runtime.vs:26744 mfn_call, for a multimethod made with a reader keyword (src/vs/core.vs prog-h-defmulti-kwr: the state's slot 6), one argument a plain unsorted map (:96027 mm_rcv) and this thread's method cache holding the state's entry and the dispatch value's (:95645 mmc_fill): the table's base (tmemo 7), the state's entry (:96022 ptc_at), the atom's word (tally_atom_now), the keyword read off the map (:96038 mm_kwget -> pg_hm_get_kw, the get-map keyword row's probe: nothing allocated), the method's entry, the method called (:26795 clo-invoke1): no block of the door's own, and the answer is the method's. NOT THIS ROW'S: a call that finds an entry absent or another's (a thread's first call for a dispatch value, a multimethod written since the fill, an entry of the 512 that another name's fill took) reads the state by kderef (:21334, the open scope keeps the version), looks the method up by the corpus get (:95604 mfn_door -> :25647 vs1_get3) and fills the entry; a dispatch value that is no canonical keyword, a preference, a hierarchy's answer and :default take that door at every call (vs.cost.infer multi-sig! reads back no multimethod with a method of such a dispatch value). READ, NOT MEASURED (U7 2.8, 2026-12-18)"}
   ;; the same door where a method may answer a number its module boxes as it returns (vs.cost.infer multi-cir box?)
   ["call/multi-box" ["any" "any"]] {:blocks 3 :c15 0 :sigma 0 :kept 1 :holds true :of "map" :dom true :pin "u7_axiom_pins_test/call-multi-box"
                                     :why "the call/multi row's door, nothing of its own, and the answer's box: a method is called through its fn value (src/vs/kernel/wasm/program_runtime.vs:26795 clo-invoke1), which answers a handle, so a method whose body answers a raw number boxes it as it returns, by the scope/box row's reading (src/vs/jit_wasm.vs:5283 w5-emit-box-local): none for a long in -1024..65535, 1 block for a long of 32 bits, 3 at most for a wider one, 2 at most for a double. READ, NOT MEASURED (U7 2.8, 2026-12-18)"}
   ;; S1-S6 (U7 §2.4b)
   ["scope/keep" []] {:sigma 0 :blocks [1 2] :c15 0 :pin "u7_axiom_pins_test/scope-keep"
                      :why "src/vs/kernel/wasm/tally.vs:4126 tally_scope_close keeps a closing scope's heap value into the open scope (:4206 -> :3624 tl_keep_in_owned): the first in the frame's inline word, the second a class-5 keep block of 26 slots (:3640 -> :3154 tl_keep_block, :328-329), a full block a chained class-14 block of 2,553 more (:3655); so k values kept into one scope make 0 blocks at k = 1 and 1 + ceil((k - 26) / 2553) past it, at most k/2. Freed at the scope's toss (:3964)"}
   ["scope/carry" []] {:sigma 0 :blocks 1 :c15 0 :pin "u7_axiom_pins_test/scope-carry"
                       :why "src/vs/jit_wasm.vs:12499 w5-emit-loop-at2: a loop with a held local opens a carry scope and keeps each carried local in it (:11819 w5-emit-cx-keep-ps -> leg r.cy, program_runtime.vs:33159 -> tally.vs:3672 tally_keep_set), whose slots live in the scope's one keep block (:3267 tl_scope_keepblk -> :3154 tl_keep_block, class 5: at most 24 carried locals, jit_wasm.vs:11788 w5-cx-carry?, and the loop's value in its 26 slots), freed when the loop exits (tally.vs:3964 tally_scope_toss)"}
   ["scope/builder" []] {:sigma 0 :blocks 4 :c15 0 :pin "u7_axiom_pins_test/scope-builder-empty" :why builder-why}
   ["scope/builder" ["any"]] {:sigma 0 :blocks 16 :size [[1 28]] :pin "u7_axiom_pins_test/scope-builder-seeded"
                              :why (str builder-why ". Seeded by a vector of s items: src/vs/core.vs:5116 prog-h-cat copies them by rt-acc-cat (src/vs/kernel/wasm/program_runtime.vs:30589, $pcat at :24081, its index an i32), no block an item; persistent! builds the trie, s/32 leaves and a node a 32 below them, under s/31, and a rounding node a level; the builder's handle and its storage as the copy fills it, a block or so a size class. So s/31 and a part that grows a block a level and a class, under 16 + s/28. MEASURED (pmt10 less the index box the fix removes, docs/type-system/U7-cost-certificates.md 2.8, st14, 2026-12-17), blocks less the carry's 1 at 0 to 200,000 items: 3 at 0, 7 at 33, 47 at 1,057 (the row 53.75), 1,083 at 33,000, 3,243 at 100,000, 6,469 at 200,000; that less s/31 at most 18.45 (33,000). The row before, 5 + 32s/31, bounded the index box prog-h-cat's own loop made past 65,535: 37,709 blocks at 100,000 items")}
   ["scope/drop" []] {:sigma 0 :blocks 1 :c15 0 :pin "u7_axiom_pins_test/scope-drop"
                      :why "src/vs/analyzer.vs:23195 A1: a let binding a fresh value (a collection literal that is empty or holds a non-constant, a call of a fn with the fresh bit) whose later uses are reads is dropped at its last use, (vs.core/rt-drop-own x): program_runtime.vs:30864 rk_dropown -> retire.vs:827 retire_drop_nodes -> :779 rt_run -> :785 rt_run_body, one sink of class 4 (:791; retire.vs:212 RT_SINK_CLASS, :884 rt_alloc_manual), freed before it returns"}
   ["scope/map-builder" []] {:sigma 0 :blocks 2 :c15 0 :pin "u7_axiom_pins_test/scope-map-builder"
                             :why "src/vs/analyzer.vs:17291 zh-walk-top (ZH): a loop accumulator seeded by {} is rewritten to its transient (vs.cost.infer zh-seed). src/vs/core.vs:14674 prog--transient--1 -> src/vs/kernel/wasm/program_runtime.vs:30639 tr_new -> src/vs/kernel/wasm/hamt.vs:2462 hm_transient: one root block (class 7) over the seed's child; at the exit core.vs:14689 prog--persistent!--1 -> program_runtime.vs:30844 tr_persist -> hamt.vs:2874 hm_persistent seals the owned nodes and the root in place, nothing allocated. transient and persistent! answer through scopes that keep their values (S1, one half each). 1 + 1 = 2"}
   ["scope/supersede" []] {:sigma 0 :blocks 1 :c15 0 :pin "u7_axiom_pins_test/scope-supersede"
                           :why "src/vs/analyzer.vs:23203 A2: a loop local whose init is fresh and whose recur argument updates it (assoc conj dissoc disj pop) has that argument rewritten to (vs.core/rt-supersede x <arg>): program_runtime.vs:30867 rk_supersede -> retire.vs:835 retire_supersede_nodes -> :779 rt_run, the same one sink, freed; none when old = new or old is no block"}
   ["scope/box" []] {:sigma 0 :blocks 3 :c15 0 :pin "u7_axiom_pins_test/scope-box"
                     :why "src/vs/jit_wasm.vs:5283 w5-emit-box-local: a raw number one result answers, where another result answers a heap value (a parameter, a vector), is boxed in the body where the branches meet, called by name as through a fn value (U7 5 probe 14: 1 block, class 3, at 70,001). A long that fits 32 bits is r.bi (program_runtime.vs:21809 cbox_i32), none in -1024..65535 and else 1 block; a wider long is vs.core/rt-lng-bits over r.bi of its two words, 1 block and 1 more, freed, for each word outside -1024..65535, 3 at most; a double is r.bf (:21849 box-f64, cached when integral in [0, 4096)) and vs.core/num-double, 2 at most (U7 5 probes 15-16). A definition every result of which is raw (vs.cost.check raw?) is boxed by the call shape instead, the harness's row vs.cost.pin/call-shape, which no rule charges"}
   ;; sigma (U7 3 step 9, 7 Q1): the instructions a definition's OWN module runs, as vs.toolchain.meter counts them
   ["sigma/node" []] {:sigma 8 :blocks 0 :c15 0 :pin "u7_axiom_pins_test/sigma-node"
                      :why "src/vs/toolchain/meter.vs inject: sigma v1 (docs/metering.md) charges each block of a metered module, at its start, the S0 weights of its instructions (1 each; 0 for nop drop block loop unreachable return else end): a CIR node's own instructions in the definition's module, at most 8 a node, and a counted loop's trip one node more (its test and its branch back). An op's or a call's work in another module (a core fn reached by name, a callee) is not this module's: an op row's :sigma is 0, a callee's is its certificate's. MEASURED (pair P1 of ts/unit-7, 2026-12-14, vs.toolchain.meter/profile of a counted long loop's module): a trip 29, over its 10 charges"}
   ["sigma/entry" []] {:sigma 128 :blocks 0 :c15 0 :pin "u7_axiom_pins_test/sigma-entry"
                       :why "src/vs/toolchain/meter.vs inject: the S2 entry fee (1 a function entered) and what the module runs around the body's nodes once a call (its generic entry and the arguments' reads, the frame's scopes opened and closed, the answer), at most 128. MEASURED (pair P1, the same profile): the entry's blocks 36, the exit's 13 and 2"}})

(defn row
  "the row of op at these argument representations, or nil"
  [op reps]
  (get rows [op reps]))

;; ── the table's id ──────────────────────────────────────────────────────────────────────────────────────────────
;; vs.meter.schedule/canonical writes a value in σ's alphabet (letters, digits and _ . - / :), which an op's name
;; (`<`, `+`) and a row's :why are not written in. So a string is escaped first, one to one: a character of that
;; alphabet other than `_` stands for itself, and any other printable ASCII character is `_` and its two hex digits.
;; plain is a string searched, not a set: builder code reads this file (vs.cost.infer/in? says why)
(def ^:private plain "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-/:")
(def ^:private ascii " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~")
(def ^:private hex "0123456789abcdef")

(defn- index-in "the index of the one-character string ch in s, or nil" [s ch]
  (let [n (count s)] (loop [i 0] (cond (>= i n) nil (= ch (subs s i (inc i))) i :else (recur (inc i))))))

;; esc and escaped are builder code (vs.cost.infer's kit header says why): a loop over the string's indices, a reduce
;; into the map or the vector, no core fn as a value, no lazy seq, no clojure.string
(defn- esc [s]
  (let [n (count s)]
    (loop [i 0 out ""]
      (if (< i n)
        (let [ch (subs s i (inc i))]
          (recur (inc i)
                 (if (some? (index-in plain ch))
                   (str out ch)
                   (let [j (index-in ascii ch)]
                     (when (nil? j)
                       (throw (ex-info (str "vs.cost.axioms: a character outside printable ASCII in " (pr-str s)) {:in s})))
                     (let [c (+ 32 j) hi (vs.core/num-quot c 16) lo (vs.core/num-rem c 16)]
                       (str out "_" (subs hex hi (inc hi)) (subs hex lo (inc lo))))))))
        out))))

(defn- escaped [x]
  (cond (string? x) (esc x)
        (map? x) (reduce (fn [m [k v]] (assoc m (escaped k) (escaped v))) {} x)
        (vector? x) (reduce (fn [acc y] (conj acc (escaped y))) [] x)
        :else x))

(defn id-of
  "the id of an axiom table: \"sha256:\" and the SHA-256 of its canonical text, strings escaped as above"
  [table]
  (str "sha256:" (sha256/hex (sched/canonical (escaped table)))))

(def ^:private id (atom nil))

(defn axioms-id
  "the id of `rows`, the table this build's inference and checker read"
  []
  (or @id (reset! id (id-of rows))))
