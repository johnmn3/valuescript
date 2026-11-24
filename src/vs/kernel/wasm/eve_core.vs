;; eve_core.vs — eve's core, down in the kernel: the Clojure semantics eve's code calls, built on the kernel's own
;; basics (alloc_block, eve.vs's CIDs, the region holds), so eve's cljc compiled through the ONE front end can run
;; INSIDE kernel.wasm (core down: docs/port-gap-closure/coordination/reports/vs2wat-cljc-spike-2026-10-18.md §5).
;;
;; WHAT CALLS IT. vs/toolchain/eve-kernel.vs takes the modules `valuescript.wasm compile pair` writes for eve's
;; namespaces (the ONE compiler, stage 4's closure lift included), reads each back as wasm DSL, and rewrites its host
;; legs and direct callees to these functions by name (its leg-table / callee-table). So every function here takes and
;; answers VS VALUES — slab offsets in the representation the compiler's code already speaks — and the same code that
;; THE LINK binds to program-runtime's rows in a program binds to these in the kernel.
;;
;; THE VALUE MODEL is VS's, unchanged (program_runtime.vs i32p / i32x / nkind / lng_v / mk_lng / mk_lngm, runtime.vs
;; runtime_box_*): an integer is a raw scalar (1..65535), an INT32 block (type word -791621423, the i32 @+16), a FLOAT64
;; block (type word -151587082, the f64 @+16) whose value is integral and in a long's range and which carries no `dbl`
;; mark, or a FLOAT64 block marked `lng` (@+8) holding the exact i64 @+24. A result is boxed as mk_lng boxes it: an
;; INT32 block when it fits, a FLOAT64 block up to 2^53, a `lng`-marked one past it. Booleans and nil are eve.vs's BOOL
;; and NIL blocks; the backend's code tests truthiness inline on their CID words, so a fresh block is as good as
;; program-runtime's cached one (its small-int / bool caches are an allocation economy, not semantics).
;;
;; THE SCOPE is what eve's kernel-bound code calls, measured per namespace by the generator, answering as Clojure on the
;; JVM does. Phase 1 (eve.net.xxh3): integers, the kernel's own vectors, closures and fn values with a generated
;; dispatch, iterate's lazy seq and the sequence fns eve calls. Phase 2 (eve.net.codec/encode): text (strings, keywords,
;; symbols, chars), maps over the kernel's own HAMT, the sequence fns over any collection, core fns and keywords called as
;; values, the type predicates, the codec's crypto adapter over the kernel's own sha256 / xxh3_128. KE-1 (eve-core
;; completion) every kind Phases 1–2 trapped on: DOUBLES (VS's DOUBLE, a FLOAT64 marked `dbl`: Clojure's arithmetic,
;; comparison and = over long and double operands, Double.toString's text, ##NaN / ##Inf for pr), LONGS past int32 (they
;; trapped only on the doubles a long's codec image needs), NUMBER KEYS and any key (canonical key bytes over every kind,
;; collections included), SETS (VS's: a map root carrying knc-flag-set), LISTS (the kernel's own: list.vs), SEQS — a
;; vector's, a map's, a set's, a string's — and LAZY SEQS (lazy-seq, cons, and the sequence fns over an infinite or
;; unrealized seq, realized one step at a time), pr-str, and THE THROW PATH (an ex-info raised as the payload of the
;; kernel exception tag ec_exn). What still traps: a ratio, a bigint or a decimal operand; Clojure's runtime errors (a
;; divide by zero, a long's overflow, an index out of bounds, a ClassCastException — the JVM throws a host exception,
;; the kernel writes no message); a call this file does not carry, which the generator refuses by name.
;;
;; eve.int32 (eve/adapters/int32: eve gives each host its 32-bit primitives) is the KERNEL HOST's adapter here: on a
;; wasm kernel i32.mul, i32.rotl, i32.shr_u and i32.popcnt are instructions. Each answers what eve's portable adapter
;; answers (eve/adapters/int32/portable/src/eve/int32.cljc), its operands read through their low 32 bits as u32 does.
;;
;; THE ONE DEFINITION. Where program-runtime (layer 3) kept a line-for-line copy of a basic here, it imports this one
;; from the kernel instead (downward, check-import-dag) and keeps none: ec_i32p, ec_i32x, ec_fmark, ec_nkind, ec_lng_v,
;; ec_i32v, ec_accp, and the bodies of its legs utility.truthy, r.h and r.l (ec_truthy, ec_hold, ec_release) — Phase 3
;; (docs/port-gap-closure/coordination/reports/eve-core-down-2026-10-18.md §3), landed with a chain. Its mk_lng, boxes,
;; vector literal pair and HOFs are not copies (a box cache, the slab-header literal cell, every number and seq kind)
;; and stay its own.
;;
;; Every symbol is `ec_` / `EC_` prefixed for kernel.vs's flat splice namespace.

(ns vs.kernel.wasm.eve-core {:vs/lang true})

(def body
  '[
     ;; the FLOAT64 CID (runtime.vs RT_FLOAT64_TYPE_CID_LO / _HI): its low word is the type word -151587082
     (wasm/global EC_F64_CID_LO :- :i64 -651061555542690058N)   ;; 0xF6F6F6F6F6F6F6F6
     (wasm/global EC_F64_CID_HI :- :i64 -795741901218843404N)   ;; 0xF4F4F4F4F4F4F4F4

     ;; ── the boxes (runtime.vs runtime_box_i32 / _f64 / _bool / _nil, program_runtime.vs mk_lngm) ─────────────────
     (wasm/defn ec_box_i32 [v]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block 3))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (eve_int32_cid r)
         (wasm/i32-store (wasm/+ r 16) v)
         r))
     (wasm/defn ec_box_f64 [v :- :f64]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block 3))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i64-store r (wasm/global-get EC_F64_CID_LO))
         (wasm/i64-store (wasm/+ r 8) (wasm/global-get EC_F64_CID_HI))
         (wasm/f64-store (wasm/+ r 16) v)
         r))
     (wasm/defn ec_box_bool [v]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block 3))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (eve_bool_cid (wasm/not= v 0) r)
         r))
     (wasm/defn ec_box_nil [v]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block 3))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (eve_nil_cid r)
         r))
     ;; a long past 2^53: a FLOAT64 block marked `lng` (@+8) holding the exact i64 (@+24) — mk_lngm
     (wasm/defn ec_box_long [v :- :i64]
       (wasm/let [r 0]
         (wasm/set! r (ec_box_f64 (wasm/f64-convert-i64 v)))
         (wasm/i64-store r (wasm/i64-const "0x20676e6c32415055") :offset 8)
         (wasm/i64-store r v :offset 24)
         r))
     ;; mk_lng: an i64 as VS boxes it
     (wasm/defn ec_mk_lng [v :- :i64]
       (wasm/when (wasm/= (wasm/i64-extend-i32-s (wasm/i32-wrap-i64 v)) v)
         (wasm/return (ec_box_i32 (wasm/i32-wrap-i64 v))))
       (wasm/when (wasm/<=u (wasm/+ v 9007199254740992N) 18014398509481984N)
         (wasm/return (ec_box_f64 (wasm/f64-convert-i64 v))))
       (ec_box_long v))

     ;; ── reading integers (program_runtime.vs i32p / i32x / fmark / nkind / lng_v) ─────────────────────────────
     (wasm/defn ec_i32p [x]
       (wasm/when (wasm/zero? x) (wasm/return 0))
       (wasm/when (wasm/<u x 65536) (wasm/return 1))
       (wasm/when (wasm/>=u x (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
       (wasm/= (wasm/i32-load x) -791621423))
     (wasm/defn ec_i32x {:return :i64} [x]
       (wasm/if (wasm/<u x 65536) (wasm/i64-extend-i32-u x) (wasm/i64-extend-i32-s (wasm/i32-load x :offset 16))))
     (wasm/defn ec_fmark [x :- :i32 m :- :i64]
       (wasm/when (wasm/<u x 65536) (wasm/return 0))
       (wasm/when (wasm/>=u x (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load x) -151587082) (wasm/return 0))
       (wasm/= (wasm/i64-load x :offset 8) m))
     ;; nkind: 0 a long (any integer representation above), 1 a double, 2 bigint, 3 ratio, 4 decimal, -1 not a number
     (wasm/defn ec_nkind [x]
       (wasm/let [tk 0 h :- :i64 0 d :- :f64 0]
         (wasm/when (wasm/zero? x) (wasm/return -1))
         (wasm/when (wasm/<u x 65536) (wasm/return 0))
         (wasm/when (wasm/>=u x (wasm/shl (wasm/memory-size) 16)) (wasm/return -1))
         (wasm/set! tk (wasm/i32-load x))
         (wasm/when (wasm/= tk -791621423) (wasm/return 0))
         (wasm/when (wasm/= tk -151587082)
           (wasm/set! h (wasm/i64-load x :offset 8))
           (wasm/when (wasm/= h (wasm/i64-const "0x206c626432415055")) (wasm/return 1))
           (wasm/when (wasm/= h (wasm/i64-const "0x20676e6c32415055")) (wasm/return 0))
           (wasm/set! d (wasm/f64-load x :offset 16))
           (wasm/when (wasm/bit-and (wasm/= d (wasm/f64-const "0")) (wasm/< (wasm/i64-reinterpret-f64 d) 0N))
             (wasm/return 1))
           (wasm/return (wasm/select 0 1
                          (wasm/bit-and (wasm/= (wasm/f64-trunc d) d)
                                        (wasm/bit-and (wasm/>= d (wasm/f64-const "-9223372036854775808"))
                                                      (wasm/< d (wasm/f64-const "9223372036854775808")))))))
         (wasm/when (wasm/= tk 1651074926) (wasm/return 2))
         (wasm/when (wasm/= tk 1918989423) (wasm/return 3))
         (wasm/when (wasm/= tk 1650746723) (wasm/return 4))
         -1))
     (wasm/defn ec_lng_v {:return :i64} [x]
       (wasm/when (wasm/<u x 65536) (wasm/return (wasm/i64-extend-i32-u x)))
       (wasm/when (wasm/= (wasm/i32-load x) -791621423)
         (wasm/return (wasm/i64-extend-i32-s (wasm/i32-load x :offset 16))))
       (wasm/when (ec_fmark x (wasm/i64-const "0x20676e6c32415055")) (wasm/return (wasm/i64-load x :offset 24)))
       (wasm/i64-trunc-f64 (wasm/f64-load x :offset 16)))
     ;; an integer operand's long; anything else traps (an operation Clojure defines on integers only)
     (wasm/defn ec_lng {:return :i64} [x]
       (wasm/when (wasm/not= (ec_nkind x) 0) (wasm/unreachable))
       (ec_lng_v x))
     ;; ── doubles (KE-1): a DOUBLE is VS's — a FLOAT64 block marked `dbl` @+8 (program_runtime.vs mk_dbl / dblmp: a
     ;; java.lang.Double whatever its value, 1.0 no Long). An operation with a double operand answers as Clojure's
     ;; boxed Numbers do (DoubleOps: the long operand widened); a ratio, a bigint or a decimal operand still traps ─────
     (wasm/defn ec_dbl [v :- :f64]
       (wasm/let [r 0]
         (wasm/set! r (ec_box_f64 v))
         (wasm/i64-store r (wasm/i64-const "0x206c626432415055") :offset 8)
         r))
     (wasm/defn- ec_dblp [x] (wasm/= (ec_nkind x) 1))
     ;; a real number's double: an integer's nearest, a double itself; anything else traps
     (wasm/defn ec_f64v {:return :f64} [x]
       (wasm/let [k 0]
         (wasm/set! k (ec_nkind x))
         (wasm/when (wasm/zero? k) (wasm/return (wasm/f64-convert-i64 (ec_lng_v x))))
         (wasm/when (wasm/= k 1) (wasm/return (wasm/f64-load x :offset 16)))
         (wasm/unreachable)))
     (wasm/defn- ec_either_dbl [a b] (wasm/bit-or (ec_dblp a) (ec_dblp b)))

     ;; ── the binding-site holds (program_runtime.vs pg_hold_bind / pg_hold_release, leg codes r.h / r.l) ───────────
     (wasm/defn ec_hold [x]
       (wasm/let [h 0]
         (wasm/when (wasm/>=u x 65536)
           (wasm/when (wasm/<u (wasm/shr-u (wasm/- x 65536) 20) (wasm/atomic-load :i32 0))
             (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ (wasm/+ 65536 (wasm/shl (wasm/shr-u (wasm/- x 65536) 20) 20)) 44)) 2147483646)
               (wasm/set! h 1)))
           (wasm/when (wasm/zero? h)
             (wasm/when (wasm/zero? (wasm/bit-and x 3))
               (wasm/when (wasm/<=u (wasm/+ x 24) (wasm/shl (wasm/memory-size) 16))
                 (wasm/when (wasm/= (wasm/i32-load x) 1668050720)
                   (wasm/set! h 1))))))
         (wasm/when h (wasm/drop (eve_region_bind x))))
       x)
     (wasm/defn ec_release [v x]
       (wasm/let [h 0]
         (wasm/when (wasm/>=u x 65536)
           (wasm/when (wasm/<u (wasm/shr-u (wasm/- x 65536) 20) (wasm/atomic-load :i32 0))
             (wasm/when (wasm/= (wasm/atomic-load :i32 (wasm/+ (wasm/+ 65536 (wasm/shl (wasm/shr-u (wasm/- x 65536) 20) 20)) 44)) 2147483646)
               (wasm/set! h 1)))
           (wasm/when (wasm/zero? h)
             (wasm/when (wasm/zero? (wasm/bit-and x 3))
               (wasm/when (wasm/<=u (wasm/+ x 24) (wasm/shl (wasm/memory-size) 16))
                 (wasm/when (wasm/= (wasm/i32-load x) 1668050720)
                   (wasm/set! h 1))))))
         (wasm/when h (wasm/drop (eve_region_unbind x))))
       v)
     ;; ── L24 the scope per form (program_runtime.vs pg_hold_bind_sc … pg_keep_set, leg codes r.hs r.ls r.so r.sc r.ss
     ;; r.cy): eve's code compiled by a scoped emitter calls these legs, and inside the kernel they are the tally's own
     ;; calls — the same bodies as the program-runtime legs, which reach the tally through their kernel import ─────────
     (wasm/defn ec_hold_sc [x] (wasm/drop (tally_hold x)) (ec_hold x))
     (wasm/defn ec_release_sc [v x] (wasm/drop (tally_drop x)) (ec_release v x))
     (wasm/defn ec_scope_open [] (tally_scope_open))
     (wasm/defn ec_scope_close [v s] (tally_scope_close s v))
     (wasm/defn ec_frame_store [c old new]
       (wasm/when (wasm/not= old new)
         (wasm/when (wasm/zero? (tally_store c old new))
           (wasm/when (wasm/zero? (tally_reads c))
             (wasm/drop (tally_hold new))
             (wasm/drop (tally_drop old)))))
       new)
     (wasm/defn ec_keep_set [s j v] (tally_keep_set s j v))
     ;; U5.15 THE CARRY HANDOFF (program_runtime.vs pg_num_quiet / pg_keep_flush, leg codes r.nq r.cf): eve's code compiled
     ;; by the scoped emitter calls these legs too. r.nq's quiet window is eve-core's i32 arm alone — two INT32-range
     ;; Longs: ec_addsub / ec_num_mul / ec_num_addp / ec_num_mulp reach ec_mk_lng alone there and cannot trap; every other
     ;; operand runs the op logged, as its callee-table row does. k as program-runtime's (op bits 0-1, mode bits 2-3);
     ;; eve-core carries k 0 (+), 1 (−), 2 (×), 4 (+ promoting), 6 (× promoting) and traps on any other, as the generator
     ;; refuses a row it does not carry
     (wasm/defn ec_num_quiet [a b k]
       (wasm/let [q 0 r 0]
         (wasm/when (wasm/bit-and (wasm/bit-and (wasm/not= k 0) (wasm/not= k 1))
                                  (wasm/bit-and (wasm/bit-and (wasm/not= k 2) (wasm/not= k 4)) (wasm/not= k 6)))
           (wasm/unreachable))
         (wasm/set! q (wasm/bit-and (ec_i32p a) (ec_i32p b)))
         (wasm/when q (wasm/drop (tally_quiet_begin)))
         (wasm/set! r (wasm/if (wasm/= k 0) (ec_addsub a b 0)
                        (wasm/if (wasm/= k 1) (ec_addsub a b 1)
                          (wasm/if (wasm/= k 2) (ec_num_mul a b)
                            (wasm/if (wasm/= k 4) (ec_num_addp a b) (ec_num_mulp a b))))))
         (wasm/when q (wasm/drop (tally_quiet_end)))
         r))
     (wasm/defn ec_keep_flush [s j v] (wasm/drop (tally_keep_set s j v)) (wasm/drop (tally_flush)) v)
     ;; ── L21 the analyzer's last-use frees (program_runtime.vs rk_dropown / rk_supersede, vs.core/rt-drop-own and
     ;; rt-supersede): eve's code compiled by the front end carries them, and inside the kernel they are retire.vs's own ─
     (wasm/defn ec_drop_own [v] (wasm/drop (retire_drop_nodes v)) (ec_box_nil 0))
     (wasm/defn ec_supersede [old new] (wasm/drop (retire_supersede_nodes old new)) new)
     ;; ── clojure.core's atom on the kernel host (eve.hamt-util's adapter slot, `(defonce … (atom nil))`, reset! and @):
     ;; the tally's kernel-level atom (tally.vs tally_atom_new / tally_atom_value / tally_atom_cas, the rigs' entry), the
     ;; read handed out as program_runtime.vs's rt-atom-peek hands it; a reset! is a CAS from the value it read, retried
     ;; when another writer committed between (a foreign-domain refusal, -2, is a caller's defect and traps) ─────────────
     (wasm/defn ec_atom [v] (tally_atom_new v))
     (wasm/defn ec_deref [a] (tally_handout (tally_atom_value a)))
     (wasm/defn ec_reset [a v]
       (wasm/let [r 0]
         (wasm/block d (wasm/loop l
           (wasm/set! r (tally_atom_cas a (tally_atom_value a) v))
           (wasm/when (wasm/< r 0) (wasm/unreachable))
           (wasm/br-if d r)
           (wasm/br l)))
         v))
     ;; (defonce n init): a kernel resident's value def is read through its reader, which runs its init once per instance
     ;; (eve-kernel.vs THE REWRITE) — so defonce's guard is that reader's, and the init is the thunk's call
     (wasm/defn ec_defonce [v f] (ec_apply0 f))
     ;; (var n) on the kernel host: a resident has no var object — every def is read through its reader — so a var is its
     ;; qualified name (the leaf the call carries); defonce above is what takes one, and it reads nothing from it
     (wasm/defn ec_var_of [n] n)
     ;; ── the mmap legs eve's :vs adapters call (slab-io, encoding, the type layer's slab writes): program_runtime.vs's
     ;; prog:mmap/* rows (mm_reserve … mm_bytes_set), the same bodies over the kernel's own functions — an address and a
     ;; value read as integers (ec_lng), a window a foreign run of regions (alloc.vs claim_regions, region_foreign_mark) ──
     (wasm/defn- ec_mm_a [x] (wasm/i32-wrap-i64 (ec_lng x)))
     (wasm/defn ec_mm_reserve [n]
       (wasm/let [k 0 first 0]
         (wasm/set! k (wasm/i32-wrap-i64 (wasm/shr-u (wasm/+ (ec_lng n) 1114111N) 20N)))
         (wasm/when (wasm/< k 1) (wasm/set! k 1))
         (wasm/set! first (claim_regions k))
         (wasm/when (wasm/< first 0) (wasm/return (ec_box_nil 0)))
         (wasm/when (wasm/zero? (region_foreign_mark first k)) (wasm/return (ec_box_nil 0)))
         (wasm/i32-store first k :offset 4)
         (wasm/atomic-store :i32 first 1313296966)
         (ec_box_i32 (wasm/+ first 65536))))
     (wasm/defn ec_mm_u8 [a] (ec_box_i32 (wasm/i32-load8-u (ec_mm_a a))))
     (wasm/defn ec_mm_u8_set [a v] (wasm/i32-store8 (ec_mm_a a) (wasm/i32-wrap-i64 (ec_lng v))) (ec_box_nil 0))
     (wasm/defn ec_mm_i32 [a] (ec_box_i32 (wasm/i32-load (ec_mm_a a))))
     (wasm/defn ec_mm_i32_set [a v] (wasm/i32-store (ec_mm_a a) (wasm/i32-wrap-i64 (ec_lng v))) (ec_box_nil 0))
     ;; ec_mm_aa: the address of the one ATOMIC leg (D9, model-migration Phase 0), held to what program_runtime.vs $mm_aa
     ;; holds the prog:mmap atomics to — a region of a foreign run (region_in_foreign_run: the run's record, no byte of the
     ;; region read) or a page past the slab's last region (the embedder's: the doorbell is the last wasm page). Below that
     ;; and outside every run is the slab itself — the header band, a value block — and the leg traps, as eve-core's other
     ;; runtime errors do (the kernel writes no message). An aligned i32 lies in one region, so its address decides.
     ;; MEASURED before (kernel de99903175e3abf5, 2026-10-30 3:51 PM ET, vs/test-xfail/phase0-guards/kernel_guards.py
     ;; ec-mm-store): ec_mm_store_i32(516, 7) wrote 7 into the Poseidon2 workspace lock word and answered.
     (wasm/defn- ec_mm_aa [x]
       (wasm/let [a 0]
         (wasm/set! a (ec_mm_a x))
         (wasm/when (wasm/bit-and
                      (wasm/<u a (wasm/+ (wasm/global-get HEADER_SIZE)
                                         (wasm/* (wasm/+ (wasm/global-get LAST_SOUND_REGION_SLOT) 1)
                                                 (wasm/global-get REGION_SIZE))))
                      (wasm/zero? (region_in_foreign_run a)))
           (wasm/unreachable))
         a))
     (wasm/defn ec_mm_store_i32 [a v] (wasm/atomic-store :i32 (ec_mm_aa a) (wasm/i32-wrap-i64 (ec_lng v))) (ec_box_nil 0))
     (wasm/defn ec_mm_i64 [a] (ec_mk_lng (wasm/i64-load (ec_mm_a a))))
     (wasm/defn ec_mm_f64_set [a x] (wasm/f64-store (ec_mm_a a) (ec_f64v x)) (ec_box_nil 0))
     (wasm/defn ec_mm_bytes_set [a s]
       (wasm/let [d 0 n 0 i 0 b 0]
         (wasm/when (wasm/zero? (string_is_string s)) (wasm/unreachable))
         (wasm/set! d (ec_mm_a a))
         (wasm/set! n (string_length s))
         (wasm/block done
           (wasm/loop L
             (wasm/br-if done (wasm/>= i n))
             (wasm/set! b (string_byte_at s i))
             (wasm/when (wasm/< b 0) (wasm/unreachable))
             (wasm/i32-store8 (wasm/+ d i) b)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br L)))
         (ec_box_i32 n)))

     ;; ── THE EXACT NUMBERS: a BIGINT, RATIO or BIGDEC operand computes in numtower.vs — the kernel's one definition of
     ;; the tower, which program_runtime.vs's n_arith family dispatches over too. Clojure's categories (program_runtime.vs
     ;; ncat: 0 a long, 1 a BIGINT, 2 a RATIO, 3 a BIGDEC, 4 a double), an operation in the larger one, as n_arith /
     ;; ncmp / n_qr / n_div dispatch. What the kernel cannot answer traps: an exact operand against a double (its
     ;; decimal text to f64 is the program runtime's), BigDecimal's non-terminating expansion or Rounding necessary
     ;; (numtower.vs's sentinels 1 / 2), a zero divisor ──────────────────────────────────────────────────────────────
     (wasm/defn- ec_ncat [x]
       (wasm/let [k 0]
         (wasm/set! k (ec_nkind x))
         (wasm/when (wasm/< k 0) (wasm/unreachable))   ;; not a number: ClassCastException
         (wasm/if (wasm/= k 1) 4 (wasm/if (wasm/>= k 2) (wasm/- k 1) k))))
     (wasm/defn- ec_exactc [c] (wasm/bit-and (wasm/>= c 1) (wasm/<= c 3)))
     ;; the operands' exact category (1-3), 0 when neither is exact
     (wasm/defn- ec_xcat [a b]
       (wasm/let [ca 0 cb 0 c 0]
         (wasm/set! ca (ec_ncat a))
         (wasm/set! cb (ec_ncat b))
         (wasm/set! c (wasm/select ca cb (wasm/> ca cb)))
         (wasm/when (wasm/= c 4)
           (wasm/when (wasm/bit-or (ec_exactc ca) (ec_exactc cb)) (wasm/unreachable))
           (wasm/return 0))
         c))
     (wasm/defn- ec_xok [r] (wasm/when (wasm/<u r 3) (wasm/unreachable)) r)
     ;; a op b in exact category c — op 0 +, 1 -, 2 ×
     (wasm/defn- ec_xarith [a b op c]
       (wasm/when (wasm/= c 1)
         (wasm/return (wasm/if (wasm/= op 2) (bi_mul (bi_of a) (bi_of b)) (bi_addsub (bi_of a) (bi_of b) op))))
       (wasm/when (wasm/= c 2) (wasm/return (rat_op a b op)))
       (ec_xok (bd_mc (wasm/if (wasm/= op 2) (bd_mul (ec_xok (bd_of a)) (ec_xok (bd_of b)))
                                              (bd_addsub (ec_xok (bd_of a)) (ec_xok (bd_of b)) op)))))
     ;; a against b in exact category c: -1 / 0 / 1
     (wasm/defn- ec_xcmp [a b c]
       (wasm/when (wasm/= c 1) (wasm/return (bi_cmp (bi_of a) (bi_of b))))
       (wasm/when (wasm/= c 2) (wasm/return (rat_cmp a b)))
       (bd_cmp (ec_xok (bd_of a)) (ec_xok (bd_of b))))
     ;; an exact number's sign (x of exact category c)
     (wasm/defn- ec_xsign [x c]
       (wasm/let [n 0]
         (wasm/set! n (wasm/cond (wasm/= c 1) x (wasm/= c 2) (rat_n x) :else (bd_u x)))
         (wasm/when (bi_zerop n) (wasm/return 0))
         (wasm/select -1 1 (bi_negp n))))
     ;; quot (which 0) or rem (1) in exact category c, the divisor nonzero (n_qr's exact arms)
     (wasm/defn- ec_xqr [a b which c]
       (wasm/let [t 0]
         (wasm/when (wasm/zero? (ec_sign b)) (wasm/unreachable))   ;; ArithmeticException: Divide by zero
         (wasm/when (wasm/= c 1) (wasm/return (bi_qr (bi_of a) (bi_of b) which)))
         (wasm/when (wasm/= c 2)
           (wasm/set! t (rat_quot a b))
           (wasm/when (wasm/zero? which) (wasm/return t))
           (wasm/return (ec_xarith a (ec_xarith t b 2 (ec_xcat t b)) 1 (ec_xcat a b))))
         (ec_xok (wasm/if which (bd_rem (ec_xok (bd_of a)) (ec_xok (bd_of b))) (bd_quot (ec_xok (bd_of a)) (ec_xok (bd_of b)))))))
     ;; an exact number negated (n_neg's exact arms)
     (wasm/defn- ec_xneg [x c]
       (wasm/when (wasm/= c 1) (wasm/return (bi_negate x)))
       (wasm/when (wasm/= c 2) (wasm/return (rat_make (bi_negate (rat_n x)) (rat_d x))))
       (ec_xok (bd_mc (bd_negate x))))

     ;; ── arithmetic (program_runtime.vs n_arith / l_addsub / l_mul, integer kinds) ─────────────────────────────────
     (wasm/defn- ec_addsub [a b nb]
       (wasm/let [x :- :i64 0 y :- :i64 0 r :- :i64 0 c 0]
         (wasm/when (wasm/bit-and (ec_i32p a) (ec_i32p b))
           (wasm/return (ec_mk_lng (wasm/if :- :i64 nb (wasm/- (ec_i32x a) (ec_i32x b)) (wasm/+ (ec_i32x a) (ec_i32x b))))))
         (wasm/set! c (ec_xcat a b))
         (wasm/when c (wasm/return (ec_xarith a b nb c)))
         (wasm/when (ec_either_dbl a b)
           (wasm/return (ec_dbl (wasm/if :- :f64 nb (wasm/- (ec_f64v a) (ec_f64v b)) (wasm/+ (ec_f64v a) (ec_f64v b))))))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/if nb
           (wasm/do (wasm/set! r (wasm/- x y))
                    (wasm/when (wasm/< (wasm/bit-and (wasm/bit-xor x y) (wasm/bit-xor x r)) 0N) (wasm/unreachable)))
           (wasm/do (wasm/set! r (wasm/+ x y))
                    (wasm/when (wasm/< (wasm/bit-and (wasm/bit-xor x r) (wasm/bit-xor y r)) 0N) (wasm/unreachable))))
         (ec_mk_lng r)))
     (wasm/defn ec_num_add [a b] (ec_addsub a b 0))
     (wasm/defn ec_num_sub [a b] (ec_addsub a b 1))
     (wasm/defn ec_num_inc [x] (ec_addsub x 1 0))
     (wasm/defn ec_num_dec [x] (ec_addsub x 1 1))
     (wasm/defn ec_num_mul [a b]
       (wasm/let [x :- :i64 0 y :- :i64 0 r :- :i64 0 c 0]
         (wasm/when (wasm/bit-and (ec_i32p a) (ec_i32p b))
           (wasm/return (ec_mk_lng (wasm/* (ec_i32x a) (ec_i32x b)))))
         (wasm/set! c (ec_xcat a b))
         (wasm/when c (wasm/return (ec_xarith a b 2 c)))
         (wasm/when (ec_either_dbl a b) (wasm/return (ec_dbl (wasm/* (ec_f64v a) (ec_f64v b)))))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/set! r (wasm/* x y))
         (wasm/if (wasm/= y -1N)
           (wasm/when (wasm/= x (wasm/i64-const "0x8000000000000000")) (wasm/unreachable))
           (wasm/when (wasm/not= y 0N) (wasm/when (wasm/not= (wasm/div r y) x) (wasm/unreachable))))
         (ec_mk_lng r)))

     ;; ── bit operations (program_runtime.vs n_bitop, integer kinds): i64, the shift count masked as the JVM's ──────
     (wasm/defn- ec_bitop [a b op]
       (wasm/let [x :- :i64 0 y :- :i64 0]
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (ec_mk_lng
           (wasm/cond (wasm/zero? op) (wasm/bit-and x y)
                      (wasm/= op 1) (wasm/bit-or x y)
                      (wasm/= op 2) (wasm/bit-xor x y)
                      (wasm/= op 4) (wasm/shl x y)
                      (wasm/= op 5) (wasm/shr x y)
                      :else (wasm/shr-u x y)))))
     (wasm/defn ec_num_band [a b] (ec_bitop a b 0))
     (wasm/defn ec_num_bor [a b] (ec_bitop a b 1))
     (wasm/defn ec_num_bxor [a b] (ec_bitop a b 2))
     (wasm/defn ec_num_shl [a b] (ec_bitop a b 4))
     (wasm/defn ec_num_shr [a b] (ec_bitop a b 5))
     (wasm/defn ec_num_ushr [a b] (ec_bitop a b 6))

     ;; ── comparison, sign, equality (program_runtime.vs pcmpf / nsign / num-equiv) ───────────────────────────────
     ;; ec_cmp: -1 / 0 / 1 as a <, ==, > b, and 2 when they are unordered (a NaN operand: every comparison is false)
     (wasm/defn- ec_cmp [a b]
       (wasm/let [x :- :i64 0 y :- :i64 0 p :- :f64 0 q :- :f64 0 c 0]
         (wasm/set! c (ec_xcat a b))
         (wasm/when c (wasm/return (ec_xcmp a b c)))
         (wasm/when (ec_either_dbl a b)
           (wasm/set! p (ec_f64v a))
           (wasm/set! q (ec_f64v b))
           (wasm/when (wasm/< p q) (wasm/return -1))
           (wasm/when (wasm/> p q) (wasm/return 1))
           (wasm/return (wasm/select 0 2 (wasm/= p q))))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/select -1 (wasm/select 1 0 (wasm/> x y)) (wasm/< x y))))
     (wasm/defn ec_num_lt [a b] (ec_box_bool (wasm/= (ec_cmp a b) -1)))
     (wasm/defn ec_num_gt [a b] (ec_box_bool (wasm/= (ec_cmp a b) 1)))
     (wasm/defn ec_num_le [a b] (ec_box_bool (wasm/<= (ec_cmp a b) 0)))
     (wasm/defn ec_num_ge [a b] (ec_box_bool (wasm/<=u (ec_cmp a b) 1)))
     (wasm/defn ec_num_equiv [a b] (ec_box_bool (wasm/zero? (ec_cmp a b))))
     ;; the sign of a real number: -1 / 0 / 1, 2 for NaN (zero?, pos? and neg? are all false of it); -0.0 is 0
     (wasm/defn- ec_sign [x]
       (wasm/let [d :- :f64 0 v :- :i64 0 c 0]
         (wasm/set! c (ec_ncat x))
         (wasm/when (ec_exactc c) (wasm/return (ec_xsign x c)))
         (wasm/when (ec_dblp x)
           (wasm/set! d (ec_f64v x))
           (wasm/when (wasm/< d (wasm/f64-const "0")) (wasm/return -1))
           (wasm/when (wasm/> d (wasm/f64-const "0")) (wasm/return 1))
           (wasm/return (wasm/select 0 2 (wasm/= d (wasm/f64-const "0")))))
         (wasm/set! v (ec_lng x))
         (wasm/select -1 (wasm/select 1 0 (wasm/> v 0N)) (wasm/< v 0N))))
     (wasm/defn ec_num_zerop [x] (ec_box_bool (wasm/zero? (ec_sign x))))
     (wasm/defn ec_num_posp [x] (ec_box_bool (wasm/= (ec_sign x) 1)))
     (wasm/defn ec_num_negp [x] (ec_box_bool (wasm/= (ec_sign x) -1)))

     ;; (vs.core/rt-lng-bits hi lo): the long whose high and low words are hi and lo — program_runtime.vs fa2lngbits /
     ;; bits64 / i32v (a hex literal past an int, as the emitter spells it)
     (wasm/defn ec_i32v [x]
       (wasm/when (wasm/<u x 65536) (wasm/return x))
       (wasm/when (wasm/= (wasm/i32-load x) -151587082)
         (wasm/return (wasm/i32-wrap-i64 (wasm/i64-trunc-f64 (wasm/f64-load x :offset 16)))))
       (wasm/i32-load x :offset 16))
     (wasm/defn ec_lng_bits [hi lo]
       (ec_mk_lng (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u (ec_i32v hi)) 32N)
                               (wasm/i64-extend-i32-u (ec_i32v lo)))))

     ;; ── arrays (core.vs prog--aget--2 / prog--alength--1 over program-runtime's accumulator, program_runtime.vs
     ;; acc_is / acc_data / acc_len / acc_slot: type word 1111704385, data @+24, length @+28; the data block's slots
     ;; @+24, one value each). Another operand traps; an index out of bounds traps (Clojure's
     ;; ArrayIndexOutOfBoundsException). ────────────────────────────────────────────────────────────────────────
     (wasm/defn ec_accp [x]
       (wasm/when (wasm/<u x 65536) (wasm/return 0))
       (wasm/when (wasm/>=u x (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
       (wasm/= (wasm/i32-load x) 1111704385))
     ;; THE RAW ARRAY (program_runtime.vs, THE SLAB VECTOR BUILDER): a handle whose class word @+4 is 1 holds i64
     ;; elements, 2 f64 elements, 8 B each @+24 of its data, its length @+8 and 0 @+28; any other word there is a
     ;; handle of value slots (0, or a frame-made handle's FORM mark)
     (wasm/defn- ec_acc_rawp [x] (wasm/<u (wasm/- (wasm/i32-load x :offset 4) 1) 2))
     (wasm/defn- ec_acc_len [x]
       (wasm/if :- :i32 (ec_acc_rawp x) (wasm/i32-load x :offset 8) (wasm/i32-load (wasm/+ x 28))))
     (wasm/defn- ec_acc_raw [x i]   ;; raw element i of the raw handle x, a fresh box
       (wasm/let [a 0]
         (wasm/set! a (wasm/+ (wasm/+ (wasm/i32-load (wasm/+ x 24)) 24) (wasm/shl i 3)))
         (wasm/if :- :i32 (wasm/= (wasm/i32-load x :offset 4) 1) (ec_mk_lng (wasm/i64-load a)) (ec_dbl (wasm/f64-load a)))))
     (wasm/defn ec_aget [x k]
       (wasm/let [i :- :i64 0 n 0]
         (wasm/when (wasm/zero? (ec_accp x)) (wasm/unreachable))
         (wasm/set! i (ec_lng k))
         (wasm/set! n (ec_acc_len x))
         (wasm/when (wasm/bit-or (wasm/< i 0N) (wasm/>= i (wasm/i64-extend-i32-u n))) (wasm/unreachable))
         (wasm/when (ec_acc_rawp x) (wasm/return (ec_acc_raw x (wasm/i32-wrap-i64 i))))
         ;; THE READ FLOOR (tally.vs): a builder's slot handed out uncounted — its depth marked inline (same module: no call)
         (wasm/global-set ThreadUnsafe_TALLY_RMASK
           (wasm/bit-or (wasm/global-get ThreadUnsafe_TALLY_RMASK)
                        (wasm/shl 1 (wasm/select (wasm/global-get ThreadUnsafe_TALLY_DEPTH) 31
                                                 (wasm/<u (wasm/global-get ThreadUnsafe_TALLY_DEPTH) 31)))))
         (wasm/i32-load (wasm/+ (wasm/+ (wasm/i32-load (wasm/+ x 24)) 24) (wasm/shl (wasm/i32-wrap-i64 i) 2)))))
     (wasm/defn ec_alength [x]
       (wasm/when (wasm/zero? (ec_accp x)) (wasm/unreachable))
       (ec_box_i32 (ec_acc_len x)))

     ;; ── eve.int32: the kernel host's adapter (eve/adapters/int32), one instruction each ──────────────────────────
     (wasm/defn- ec_u32 [x] (wasm/i32-wrap-i64 (ec_lng x)))   ;; x's low 32 bits (the portable adapter's u32, as a pattern)
     (wasm/defn ec_i32_i32 [x] (ec_box_i32 (ec_u32 x)))
     (wasm/defn ec_i32_imul [a b] (ec_box_i32 (wasm/* (ec_u32 a) (ec_u32 b))))
     (wasm/defn ec_i32_rotl [x r] (ec_box_i32 (wasm/rotl (ec_u32 x) (ec_u32 r))))
     (wasm/defn ec_i32_ushr [x n]
       (wasm/let [s 0]
         (wasm/set! s (ec_u32 n))
         (wasm/when (wasm/>=u s 32) (wasm/return (ec_mk_lng 0N)))   ;; the portable adapter's (quot u 2^32) for n = 32
         (ec_mk_lng (wasm/i64-extend-i32-u (wasm/shr-u (ec_u32 x) s)))))
     (wasm/defn ec_i32_popcount [x] (ec_box_i32 (wasm/i32-popcnt (ec_u32 x))))

     ;; ── integer quot / mod / n-ary + (vs.core num-quot / num-mod: Clojure's quot truncates, mod floors) ─────────
     (wasm/defn ec_num_add3 [a b c] (ec_num_add (ec_num_add a b) c))
     (wasm/defn ec_num_add4 [a b c d] (ec_num_add (ec_num_add (ec_num_add a b) c) d))
     (wasm/defn ec_num_sub3 [a b c] (ec_num_sub (ec_num_sub a b) c))
     ;; a double quotient's integral part, truncated (Numbers.quotient(double, double); a zero divisor and a non-finite
     ;; quotient — Java's BigDecimal of it — throw on the JVM, and trap here)
     (wasm/defn- ec_dquot {:return :f64} [p :- :f64 q :- :f64]
       (wasm/let [t :- :f64 0]
         (wasm/when (wasm/= q (wasm/f64-const "0")) (wasm/unreachable))
         (wasm/set! t (wasm/div p q))
         (wasm/when (wasm/not= (wasm/- t t) (wasm/f64-const "0")) (wasm/unreachable))
         (wasm/+ (wasm/f64-trunc t) (wasm/f64-const "0"))))   ;; Java's (double)(long) q: a zero quotient is +0.0
     ;; (rem p q) of doubles: p - trunc(p/q)·q (Numbers.remainder(double, double))
     (wasm/defn- ec_drem {:return :f64} [p :- :f64 q :- :f64]
       (wasm/- p (wasm/* (ec_dquot p q) q)))
     (wasm/defn ec_num_quot [a b]
       (wasm/let [x :- :i64 0 y :- :i64 0 c 0]
         (wasm/set! c (ec_xcat a b))
         (wasm/when c (wasm/return (ec_xqr a b 0 c)))
         (wasm/when (ec_either_dbl a b) (wasm/return (ec_dbl (ec_dquot (ec_f64v a) (ec_f64v b)))))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/when (wasm/= y 0N) (wasm/unreachable))   ;; ArithmeticException: Divide by zero
         (wasm/when (wasm/bit-and (wasm/= x (wasm/i64-const "0x8000000000000000")) (wasm/= y -1N)) (wasm/unreachable))   ;; overflow
         (ec_mk_lng (wasm/div x y))))
     (wasm/defn ec_num_mod [a b]
       (wasm/let [x :- :i64 0 y :- :i64 0 m :- :i64 0 p :- :f64 0 q :- :f64 0 r :- :f64 0 c 0 xm 0]
         (wasm/set! c (ec_xcat a b))
         (wasm/when c   ;; (let [m (rem n d)] (if (or (zero? m) (= (pos? n) (pos? d))) m (+ m d)))
           (wasm/set! xm (ec_xqr a b 1 c))
           (wasm/when (wasm/zero? (ec_sign xm)) (wasm/return xm))
           (wasm/when (wasm/= (wasm/= (ec_sign a) 1) (wasm/= (ec_sign b) 1)) (wasm/return xm))
           (wasm/return (ec_num_add xm b)))
         ;; clojure.core/mod over doubles: (let [m (rem num div)] (if (or (zero? m) (= (pos? num) (pos? div))) m (+ m div)))
         (wasm/when (ec_either_dbl a b)
           (wasm/set! p (ec_f64v a))
           (wasm/set! q (ec_f64v b))
           (wasm/set! r (ec_drem p q))
           (wasm/when (wasm/bit-and (wasm/not= r (wasm/f64-const "0"))
                                    (wasm/not= (wasm/> p (wasm/f64-const "0")) (wasm/> q (wasm/f64-const "0"))))
             (wasm/set! r (wasm/+ r q)))
           (wasm/return (ec_dbl r)))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/when (wasm/= y 0N) (wasm/unreachable))
         (wasm/when (wasm/= y -1N) (wasm/return (ec_mk_lng 0N)))
         (wasm/set! m (wasm/rem x y))
         (wasm/when (wasm/bit-and (wasm/not= m 0N) (wasm/not= (wasm/< x 0N) (wasm/< y 0N)))
           (wasm/set! m (wasm/+ m y)))
         (ec_mk_lng m)))

     ;; ── truthiness (leg utility.truthy: program_runtime.vs leg_tr) — raw 0 / 1, only nil and false are false ──
     (wasm/defn ec_truthy [x]
       (wasm/when (wasm/zero? x) (wasm/return 0))
       (wasm/when (wasm/< x 0) (wasm/unreachable))
       (wasm/when (wasm/<u x 65536) (wasm/return 1))
       (wasm/when (eve_is_nil x) (wasm/return 0))
       (wasm/when (wasm/= (wasm/i32-load x) -2004318072) (wasm/return 0))   ;; BOOL_FALSE
       1)
     (wasm/defn- ec_nilp [x]
       (wasm/when (wasm/zero? x) (wasm/return 1))
       (wasm/when (wasm/<u x 65536) (wasm/return 0))
       (eve_is_nil x))
     (wasm/defn ec_identity [x] x)

     ;; ── closures and fn values (the u.C<n> mint, make-fn-value; the link's invoke.d<k> chain) ──────────────────
     ;; THE CLOSURE BLOCK — closures.wat's 'clo ' block [capc · cid · caps] with the cid a DISPATCH INDEX: +0 the type
     ;; word EC_CLO ("eclo"), +4 the index, +8 capc, +12… the captures, 4 B each. A lifted closure's function takes its
     ;; captures first, then the args (program_runtime.vs clolift: §C3's member signature); a def taken as a value is a
     ;; closure of no captures over the def. ec_dispatch<k> — GENERATED with the eve modules (toolchain/eve-kernel.vs),
     ;; one arm a closure of argc k — calls index i's function, the captures read by ec_clo_cap.
     (wasm/global EC_CLO 1869374309)   ;; 0x6F6C6365 "eclo"
     (wasm/defn- ec_clo_new [i capc]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class (wasm/+ 12 (wasm/shl capc 2)))))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_CLO))
         (wasm/i32-store (wasm/+ r 4) i)
         (wasm/i32-store (wasm/+ r 8) capc)
         r))
     (wasm/defn ec_clo0 [i] (ec_clo_new i 0))
     (wasm/defn ec_clo1 [i a]
       (wasm/let [r 0] (wasm/set! r (ec_clo_new i 1)) (wasm/i32-store (wasm/+ r 12) a) r))
     (wasm/defn ec_clo2 [i a b]
       (wasm/let [r 0] (wasm/set! r (ec_clo_new i 2)) (wasm/i32-store (wasm/+ r 12) a) (wasm/i32-store (wasm/+ r 16) b) r))
     (wasm/defn ec_clo3 [i a b c]
       (wasm/let [r 0]
         (wasm/set! r (ec_clo_new i 3))
         (wasm/i32-store (wasm/+ r 12) a) (wasm/i32-store (wasm/+ r 16) b) (wasm/i32-store (wasm/+ r 20) c)
         r))
     (wasm/defn ec_clo4 [i a b c d]
       (wasm/let [r 0]
         (wasm/set! r (ec_clo_new i 4))
         (wasm/i32-store (wasm/+ r 12) a) (wasm/i32-store (wasm/+ r 16) b) (wasm/i32-store (wasm/+ r 20) c)
         (wasm/i32-store (wasm/+ r 24) d)
         r))
     (wasm/defn ec_clop [f]
       (wasm/when (wasm/<u f 65536) (wasm/return 0))
       (wasm/when (wasm/>=u (wasm/+ f 12) (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
       (wasm/= (wasm/i32-load f) (wasm/global-get EC_CLO)))
     (wasm/defn ec_clo_idx [f]
       (wasm/when (wasm/zero? (ec_clop f)) (wasm/unreachable))   ;; not a fn (Clojure's ClassCastException)
       (wasm/i32-load (wasm/+ f 4)))
     (wasm/defn ec_clo_cap [f c] (wasm/i32-load (wasm/+ (wasm/+ f 12) (wasm/shl c 2))))
     ;; a core-fn value (ec_cfn, below) is called by arity; a keyword called as a fn is a lookup ((:k m), (:k m nf))
     (wasm/defn ec_apply0 [f]
       (wasm/when (ec_cfnp f) (wasm/return (ec_cfn_call0 (wasm/i32-load (wasm/+ f 4)))))
       (wasm/when (ec_nfnp f) (wasm/return (ec_nfn_call f 0 0 0 0)))
       (wasm/when (ec_vfnp f) (wasm/return (ec_vfn_call f 0 0 0 0)))
       (ec_dispatch0 f))
     ;; a map or a set called as a fn is a lookup too ((m k), (s x)), a vector an index ((v i): nth)
     (wasm/defn ec_apply1 [f a]
       (wasm/when (ec_cfnp f) (wasm/return (ec_cfn_call1 (wasm/i32-load (wasm/+ f 4)) a)))
       (wasm/when (ec_nfnp f) (wasm/return (ec_nfn_call f 1 a 0 0)))
       (wasm/when (ec_vfnp f) (wasm/return (ec_vfn_call f 1 a 0 0)))
       (wasm/when (ec_keywordp f) (wasm/return (ec_get3 a f (ec_box_nil 0))))
       (wasm/when (ec_maprootp f) (wasm/return (ec_get3 f a (ec_box_nil 0))))
       (wasm/when (ec_vecp f) (wasm/return (ec_nth f a)))
       (ec_dispatch1 f a))
     (wasm/defn ec_apply2 [f a b]
       (wasm/when (ec_cfnp f) (wasm/return (ec_cfn_call2 (wasm/i32-load (wasm/+ f 4)) a b)))
       (wasm/when (ec_nfnp f) (wasm/return (ec_nfn_call f 2 a b 0)))
       (wasm/when (ec_vfnp f) (wasm/return (ec_vfn_call f 2 a b 0)))
       (wasm/when (ec_keywordp f) (wasm/return (ec_get3 a f b)))
       (wasm/when (ec_maprootp f) (wasm/return (ec_get3 f a b)))
       (ec_dispatch2 f a b))
     (wasm/defn ec_apply3 [f a b c]
       (wasm/when (ec_cfnp f) (wasm/return (ec_cfn_call3 (wasm/i32-load (wasm/+ f 4)) a b c)))
       (wasm/when (ec_nfnp f) (wasm/return (ec_nfn_call f 3 a b c)))
       (wasm/when (ec_vfnp f) (wasm/return (ec_vfn_call f 3 a b c)))
       (ec_dispatch3 f a b c))

     ;; ── vectors: the kernel's own persistent vector (vec.vs), VS's vector rep ─────────────────────────────────
     ;; A vector LITERAL (k.vc / k.vj: program_runtime.vs f775 / f776) conjes in place onto the root the chain last
     ;; answered — sound because every k.vj site starts from its own k.vc and holds the root only on the stack; any
     ;; other receiver takes the persistent conj. A per-instance global holds the chain's root (program-runtime keeps it in
     ;; slab-header cell 65520; the kernel has globals). Every other vector eve-core builds is a FRESH root it owns
     ;; (vec_create, then vec_conj_lin: vec.vs's contract — sound where no one else holds the root).
     (wasm/global ThreadUnsafe_EC_VLAST {:mut :i32} 0)
     (wasm/defn ec_vc []
       (wasm/let [v 0]
         (wasm/set! v (vec_create))
         (wasm/when (wasm/< v 0) (wasm/unreachable))
         (wasm/global-set ThreadUnsafe_EC_VLAST v)
         v))
     (wasm/defn ec_vj [v x]
       (wasm/let [r 0]
         (wasm/if (wasm/bit-and (wasm/> v 0) (wasm/= v (wasm/global-get ThreadUnsafe_EC_VLAST)))
           (wasm/set! r (vec_conj_lin v x))
           (wasm/set! r (vec_conj_off v x)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/global-set ThreadUnsafe_EC_VLAST r)
         r))
     ;; a kernel vector ROOT: its type CID @+0 and its tag byte @+256 (program_runtime.vs k7_kncrootp's vec arm)
     (wasm/defn ec_vecp [x]
       (wasm/when (wasm/<u x 65536) (wasm/return 0))
       (wasm/when (wasm/>u (wasm/+ x 264) (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ x 256)) 18) (wasm/return 0))
       (wasm/= (wasm/i64-load x) (wasm/i64-const "0x5555555555555555")))
     (wasm/defn- ec_vfresh []
       (wasm/let [v 0]
         (wasm/set! v (vec_create))
         (wasm/when (wasm/< v 0) (wasm/unreachable))
         v))
     (wasm/defn- ec_vpush [v x]
       (wasm/let [r 0]
         (wasm/set! r (vec_conj_lin v x))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         r))

     ;; ── the one lazy seq Phase 1 made, iterate's: +0 EC_ITER ("eitr"), +4 f, +8 x — an infinite seq whose first is
     ;; x and whose rest is iterate's of (f x) ─────────────────────────────────────────────────────────────────────
     (wasm/global EC_ITER 1920231781)   ;; 0x72746965 "eitr"
     (wasm/defn ec_iterate [f x]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 12)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_ITER))
         (wasm/i32-store (wasm/+ r 4) f)
         (wasm/i32-store (wasm/+ r 8) x)
         r))
     (wasm/defn- ec_iterp [x]
       (wasm/when (wasm/zero? (ec_blockp x 12)) (wasm/return 0))
       (wasm/= (wasm/i32-load x) (wasm/global-get EC_ITER)))

     ;; ══ KE-1 — the kinds eve-core trapped on: sets, lists, seqs and lazy seqs (beside doubles and the throw above) ══

     ;; ── SEQS. A seq is a list (the kernel's own: list.vs), or one of eve-core's seq blocks:
     ;;   VSEQ ("esq ") +4 a vector, +8 a start index — the seq of the vector's elements from start: what `seq` of a
     ;;        vector, a map (its entries [k v]), a set (its elements) or a string (its chars) answers, and what the
     ;;        sequence fns answer over finite collections, realized at once (eve's fns are pure, so when their calls run
     ;;        is not observable: program_runtime.vs's native HOFs, "eagerly");
     ;;   CONS ("econ") +4 first, +8 more (a seq, a lazy seq, never nil: (cons x nil) is a list);
     ;;   LAZY ("elzy") +4 op, +8 a, +12 b, +16 a CELL block, its +0 the realized seq (0 while unrealized, a NIL block
     ;;        when it realized empty) — a lazy-seq's thunk (op 0: a closure, called once) or a sequence fn over a lazy
     ;;        source (map 1, filter 2, take 3, take-while 4, drop 5, concat 6, mapcat 7), realized one step at a time.
     ;;        Realization is first-writer-wins on the cell (one CAS; a racing realizer reads the winner's), and the cell
     ;;        is its own block, so a copy of the node (a kernel list holds its values inline) shares it;
     ;;   ITER (iterate's, above).
     ;; The sequence fns over a LAZY, a CONS or an ITER (a source that may be infinite) answer a LAZY — map, filter,
     ;; take, take-while, drop, concat, mapcat — so (take 5 (map f (iterate g x))) holds; over anything else they answer
     ;; a VSEQ. Every other fn realizes its operand whole (count, nth, reduce, into, vec, mapv, partition, sort, …), as
     ;; Clojure's own count and reduce do: over an infinite seq it never ends (here: until alloc_block refuses).
     (wasm/global EC_VSEQ 544306021)    ;; 0x20717365 "esq "
     (wasm/global EC_CONS 1852793701)   ;; 0x6e6f6365 "econ"
     (wasm/global EC_LAZY 2038066277)   ;; 0x797a6c65 "elzy"
     (wasm/defn- ec_tagp [x t n]   ;; x is a block of n readable bytes with the type word t
       (wasm/when (wasm/zero? (ec_blockp x n)) (wasm/return 0))
       (wasm/= (wasm/i32-load x) t))
     (wasm/defn- ec_vseqp [x] (ec_tagp x (wasm/global-get EC_VSEQ) 12))
     (wasm/defn- ec_consp [x] (ec_tagp x (wasm/global-get EC_CONS) 12))
     (wasm/defn- ec_lazyp [x] (ec_tagp x (wasm/global-get EC_LAZY) 20))
     (wasm/defn- ec_lazyk [x] (wasm/bit-or (wasm/bit-or (ec_lazyp x) (ec_consp x)) (ec_iterp x)))   ;; maybe infinite
     (wasm/defn- ec_vseq_new [v i]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 12)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_VSEQ))
         (wasm/i32-store (wasm/+ r 4) v)
         (wasm/i32-store (wasm/+ r 8) i)
         r))
     (wasm/defn- ec_cons_new [x m]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 12)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_CONS))
         (wasm/i32-store (wasm/+ r 4) x)
         (wasm/i32-store (wasm/+ r 8) m)
         r))
     ;; a LAZY: tag @0, op @4, a @8, b @12, and @16 its REALIZED word — 0 until $ec_lz_force publishes the seq once (V19,
     ;; D10-8: the word lives in the LAZY itself; it was a separate 8-byte cell block, one more allocation a node)
     (wasm/defn- ec_lazy_new [op a b]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 20)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_LAZY))
         (wasm/i32-store (wasm/+ r 4) op)
         (wasm/i32-store (wasm/+ r 8) a)
         (wasm/i32-store (wasm/+ r 12) b)
         (wasm/i32-store (wasm/+ r 16) 0)
         r))
     ;; a vector's elements as a VSEQ (an empty vector's: an empty VSEQ, as (map f []) is an empty lazy seq)
     (wasm/defn- ec_vs [v] (ec_vseq_new v 0))

     ;; THE SEQ PROTOCOL over raw offsets: ec_sq x — 0 when x has no elements, else a non-empty seq (a list, a VSEQ, a
     ;; CONS, an ITER; a LAZY is realized to one); ec_sq_first / ec_sq_more of a non-empty seq
     (wasm/defn- ec_sq [x]
       (wasm/let [v 0]
         (wasm/when (ec_nilp x) (wasm/return 0))
         (wasm/when (ec_lazyp x) (wasm/return (ec_lz_force x)))
         (wasm/when (wasm/bit-or (ec_consp x) (ec_iterp x)) (wasm/return x))
         (wasm/when (ec_vseqp x)
           (wasm/return (wasm/if :- :i32 (wasm/<u (wasm/i32-load (wasm/+ x 8)) (vec_count (wasm/i32-load (wasm/+ x 4)))) x 0)))
         (wasm/when (ec_listp x) (wasm/return (wasm/if :- :i32 (list_count x) x 0)))
         (wasm/when (ec_vecp x) (wasm/return (wasm/if :- :i32 (vec_count x) (ec_vseq_new x 0) 0)))
         (wasm/set! v (ec_elems x))   ;; a map's entries, a set's elements, a string's chars (another kind traps)
         (wasm/if :- :i32 (vec_count v) (ec_vseq_new v 0) 0)))
     (wasm/defn- ec_sq_first [s]
       (wasm/when (ec_vseqp s) (wasm/return (vec_nth_off (wasm/i32-load (wasm/+ s 4)) (wasm/i32-load (wasm/+ s 8)))))
       (wasm/when (ec_consp s) (wasm/return (wasm/i32-load (wasm/+ s 4))))
       (wasm/when (ec_iterp s) (wasm/return (wasm/i32-load (wasm/+ s 8))))
       ;; the head node's value: the block a reference node names, or — for a node holding an inline COPY — a fresh block
       ;; of the copy's bytes (ec_list_val). Answering the copy's own region (list.vs list_node_val_off) handed out a
       ;; pointer INTO the node: kept in a result (cat's step over a list of numbers), it is no block the tally can hold,
       ;; and the node's unit freed it under the result (perf-1brc 2026-10-25, tools/bisect3.vs N).
       (wasm/when (ec_listp s) (wasm/return (ec_list_val (list_head_off s))))
       (wasm/unreachable))
     (wasm/defn- ec_list_val [nd]
       (wasm/let [r 0 n 0 b 0]
         (wasm/set! r (list_node_ref nd))
         (wasm/when r (wasm/return r))
         (wasm/set! n (list_node_vlen nd))
         (wasm/set! b (alloc_block (size_to_class (wasm/select n 24 (wasm/>u n 24)))))
         (wasm/when (wasm/< b 0) (wasm/return (list_node_val_off nd)))   ;; no block: the copy's region, as before
         (wasm/memory-copy b (list_node_val_off nd) n :memory data)
         b))
     (wasm/defn- ec_sq_more [s]
       (wasm/let [r 0]
         (wasm/when (ec_vseqp s)
           (wasm/return (ec_vseq_new (wasm/i32-load (wasm/+ s 4)) (wasm/+ (wasm/i32-load (wasm/+ s 8)) 1))))
         (wasm/when (ec_consp s) (wasm/return (wasm/i32-load (wasm/+ s 8))))
         (wasm/when (ec_iterp s)
           (wasm/return (ec_iterate (wasm/i32-load (wasm/+ s 4)) (ec_apply1 (wasm/i32-load (wasm/+ s 4)) (wasm/i32-load (wasm/+ s 8))))))
         (wasm/when (ec_listp s)
           (wasm/set! r (list_rest s))
           (wasm/when (wasm/< r 0) (wasm/unreachable))
           (wasm/return r))
         (wasm/unreachable)))
     ;; a LAZY realized: its realized word @+16, or the step's seq published there ONCE, first-writer-wins (a NIL block for
     ;; empty; 0 answered). The word is SET ONCE from ec_lazy_new's construction 0 (census V19 shape (ii), D10-8; eve-core
     ;; blocks are region-held for the run, so the word lives as long as its LAZY): a loser adopts the winner's word. It is
     ;; read and CASed through ks.vs ks_atomic_*, which translate the keystream domain (the LAZY is class (d) under K1:
     ;; P0 D2, 2026-10-30 — raw, it read ciphertext after ks_migrate, and under ON from birth).
     (wasm/defn- ec_lz_force [x]
       (wasm/let [v 0 p 0]
         (wasm/set! v (ks_atomic_load32 (wasm/+ x 16)))
         (wasm/when (wasm/zero? v)
           (wasm/set! v (ec_sq (ec_lz_step x)))
           (wasm/when (wasm/zero? v) (wasm/set! v (ec_box_nil 0)))
           (wasm/set! p (ks_atomic_cas32 (wasm/+ x 16) 0 v))
           (wasm/when p (wasm/set! v p)))
         (wasm/if :- :i32 (ec_nilp v) 0 v)))
     ;; one realization step of a LAZY: a seqable (its ec_sq is the node's seq)
     (wasm/defn- ec_lz_step [x]
       (wasm/let [op 0 a 0 b 0 s 0 y 0 n :- :i64 0 t 0]
         (wasm/set! op (wasm/i32-load (wasm/+ x 4)))
         (wasm/set! a (wasm/i32-load (wasm/+ x 8)))
         (wasm/set! b (wasm/i32-load (wasm/+ x 12)))
         (wasm/when (wasm/zero? op) (wasm/return (ec_apply0 a)))   ;; lazy-seq's thunk
         (wasm/when (wasm/= op 1)   ;; map
           (wasm/set! s (ec_sq b))
           (wasm/when (wasm/zero? s) (wasm/return 0))
           (wasm/return (ec_cons_new (ec_apply1 a (ec_sq_first s)) (ec_lazy_new 1 a (ec_sq_more s)))))
         (wasm/when (wasm/= op 2)   ;; filter
           (wasm/set! s (ec_sq b))
           (wasm/block d (wasm/loop l
             (wasm/br-if d (wasm/zero? s))
             (wasm/set! y (ec_sq_first s))
             (wasm/when (ec_truthy (ec_apply1 a y)) (wasm/return (ec_cons_new y (ec_lazy_new 2 a (ec_sq_more s)))))
             (wasm/set! s (ec_sq (ec_sq_more s)))
             (wasm/br l)))
           (wasm/return 0))
         (wasm/when (wasm/= op 3)   ;; take: a the count left (a long)
           (wasm/set! n (ec_lng a))
           (wasm/when (wasm/<= n 0N) (wasm/return 0))
           (wasm/set! s (ec_sq b))
           (wasm/when (wasm/zero? s) (wasm/return 0))
           (wasm/return (ec_cons_new (ec_sq_first s) (ec_lazy_new 3 (ec_mk_lng (wasm/- n 1N)) (ec_sq_more s)))))
         (wasm/when (wasm/= op 4)   ;; take-while
           (wasm/set! s (ec_sq b))
           (wasm/when (wasm/zero? s) (wasm/return 0))
           (wasm/set! y (ec_sq_first s))
           (wasm/when (wasm/zero? (ec_truthy (ec_apply1 a y))) (wasm/return 0))
           (wasm/return (ec_cons_new y (ec_lazy_new 4 a (ec_sq_more s)))))
         (wasm/when (wasm/= op 5)   ;; drop: a the count (a long)
           (wasm/set! n (ec_lng a))
           (wasm/set! s (ec_sq b))
           (wasm/block d2 (wasm/loop l2
             (wasm/br-if d2 (wasm/bit-or (wasm/<= n 0N) (wasm/zero? s)))
             (wasm/set! s (ec_sq (ec_sq_more s)))
             (wasm/set! n (wasm/- n 1N))
             (wasm/br l2)))
           (wasm/return s))
         (wasm/when (wasm/= op 6)   ;; concat of a and b
           (wasm/set! s (ec_sq a))
           (wasm/when (wasm/zero? s) (wasm/return b))
           (wasm/return (ec_cons_new (ec_sq_first s) (ec_lazy_new 6 (ec_sq_more s) b))))
         (wasm/when (wasm/= op 7)   ;; mapcat: the concat of (f x) over b
           (wasm/set! s (ec_sq b))
           (wasm/block d3 (wasm/loop l3
             (wasm/br-if d3 (wasm/zero? s))
             (wasm/set! t (ec_sq (ec_apply1 a (ec_sq_first s))))
             (wasm/when t
               (wasm/return (ec_cons_new (ec_sq_first t) (ec_lazy_new 6 (ec_sq_more t) (ec_lazy_new 7 a (ec_sq_more s))))))
             (wasm/set! s (ec_sq (ec_sq_more s)))
             (wasm/br l3)))
           (wasm/return 0))
         (wasm/unreachable)))

     ;; ── lists: the kernel's own (list.vs) — a root of count and head, nodes holding their value INLINE (list_conj_off
     ;; copies the value's block; list_first_off answers the copy). A raw scalar or nil is boxed before it is held ──
     (wasm/defn ec_listp [x]
       (wasm/when (wasm/zero? (ec_blockp x 264)) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ x 256)) 19) (wasm/return 0))
       (wasm/= (wasm/i64-load x) (wasm/global-get LIST_ROOT_CID_LO)))
     (wasm/defn- ec_lst_new [] (wasm/let [r 0] (wasm/set! r (list_create)) (wasm/when (wasm/< r 0) (wasm/unreachable)) r))
     (wasm/defn- ec_lst_cons [l x]   ;; x prepended to the list l
       (wasm/let [r 0]
         (wasm/when (ec_nilp x) (wasm/set! x (ec_box_nil 0)))
         (wasm/when (wasm/<u x 65536) (wasm/set! x (ec_box_i32 x)))
         (wasm/set! r (list_conj_off l x))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         r))
     (wasm/defn- ec_lst_of [v]   ;; the list of the vector v's elements, in order
       (wasm/let [r 0 n 0]
         (wasm/set! r (ec_lst_new))
         (wasm/set! n (vec_count v))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/zero? n))
           (wasm/set! n (wasm/- n 1))
           (wasm/set! r (ec_lst_cons r (vec_nth_off v n)))
           (wasm/br l)))
         r))
     (wasm/defn ec_list0 [] (ec_lst_new))
     (wasm/defn ec_list1 [a] (ec_lst_cons (ec_lst_new) a))
     (wasm/defn ec_list2 [a b] (ec_lst_cons (ec_lst_cons (ec_lst_new) b) a))
     (wasm/defn ec_list3 [a b c] (ec_lst_cons (ec_lst_cons (ec_lst_cons (ec_lst_new) c) b) a))
     (wasm/defn ec_list4 [a b c d] (ec_lst_cons (ec_lst_cons (ec_lst_cons (ec_lst_cons (ec_lst_new) d) c) b) a))

     ;; ── the seq fns over every kind ────────────────────────────────────────────────────────────────────────────
     (wasm/defn ec_seq [x]
       (wasm/let [s 0]
         (wasm/set! s (ec_sq x))
         (wasm/if :- :i32 s s (ec_box_nil 0))))
     (wasm/defn ec_first [x]
       (wasm/let [s 0]
         (wasm/set! s (ec_sq x))
         (wasm/if :- :i32 s (ec_sq_first s) (ec_box_nil 0))))
     (wasm/defn ec_next [x]
       (wasm/let [s 0]
         (wasm/set! s (ec_sq x))
         (wasm/when (wasm/zero? s) (wasm/return (ec_box_nil 0)))
         (wasm/set! s (ec_sq (ec_sq_more s)))
         (wasm/if :- :i32 s s (ec_box_nil 0))))
     (wasm/defn ec_rest [x]   ;; always a seq: () past the last
       (wasm/let [s 0 m 0]
         (wasm/set! s (ec_sq x))
         (wasm/when (wasm/zero? s) (wasm/return (ec_lst_new)))
         (wasm/set! m (ec_sq_more s))
         (wasm/if :- :i32 (ec_nilp m) (ec_lst_new) m)))
     (wasm/defn ec_second [x] (ec_first (ec_next x)))
     ;; (cons x coll): a list onto nil, a CONS onto a seq (a lazy one stays unrealized), onto any other collection its seq
     (wasm/defn ec_cons [x c]
       (wasm/let [s 0]
         (wasm/when (ec_nilp c) (wasm/return (ec_lst_cons (ec_lst_new) x)))
         (wasm/when (wasm/bit-or (ec_lazyk c) (wasm/bit-or (ec_vseqp c) (ec_listp c))) (wasm/return (ec_cons_new x c)))
         (wasm/set! s (ec_sq c))
         (wasm/when (wasm/zero? s) (wasm/return (ec_lst_cons (ec_lst_new) x)))
         (ec_cons_new x s)))
     (wasm/defn ec_lazy_seq [f] (ec_lazy_new 0 f 0))   ;; (lazy-seq body) is (lazy-seq* (fn [] body))
     ;; the kind predicates
     (wasm/defn- ec_seqkp [x]   ;; a seq: a list or one of eve-core's seq blocks
       (wasm/bit-or (wasm/bit-or (ec_lazyk x) (ec_vseqp x)) (ec_listp x)))
     (wasm/defn- ec_sequentialp [x] (wasm/bit-or (ec_vecp x) (ec_seqkp x)))
     (wasm/defn ec_seqp [x] (ec_box_bool (ec_seqkp x)))
     (wasm/defn ec_listp_v [x] (ec_box_bool (ec_listp x)))
     (wasm/defn ec_sequentialp_v [x] (ec_box_bool (ec_sequentialp x)))
     (wasm/defn ec_collp [x] (ec_box_bool (wasm/bit-or (ec_sequentialp x) (ec_maprootp x))))
     (wasm/defn ec_emptyp [x] (ec_box_bool (wasm/zero? (ec_sq x))))

     ;; ── count · nth · vec (nil as Clojure reads it; a map's entries, a set's elements, a string's chars) ───────
     (wasm/defn ec_count [x]
       (wasm/when (ec_nilp x) (wasm/return (ec_box_i32 0)))
       (wasm/when (ec_maprootp x) (wasm/return (ec_box_i32 (hm_count x))))
       (wasm/when (ec_stringp x) (wasm/return (ec_box_i32 (ec_units x))))
       (wasm/when (ec_vecp x) (wasm/return (ec_box_i32 (vec_count x))))
       (wasm/when (ec_listp x) (wasm/return (ec_box_i32 (list_count x))))
       (wasm/when (ec_vseqp x)
         (wasm/return (ec_box_i32 (wasm/- (vec_count (wasm/i32-load (wasm/+ x 4))) (wasm/i32-load (wasm/+ x 8))))))
       (ec_box_i32 (vec_count (ec_elems x))))   ;; a lazy seq, a cons: realized (an iterate never ends)
     ;; the element at index i of a seq (i >= 0), or 0 past its end
     (wasm/defn- ec_sq_nth [x :- :i32 i :- :i64]
       (wasm/let [s 0 v 0 j :- :i64 0]
         (wasm/when (ec_vseqp x)   ;; a vector's seq: by index
           (wasm/set! v (wasm/i32-load (wasm/+ x 4)))
           (wasm/set! j (wasm/+ i (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ x 8)))))
           (wasm/return (wasm/if :- :i32 (wasm/< j (wasm/i64-extend-i32-u (vec_count v))) (vec_nth_off v (wasm/i32-wrap-i64 j)) 0)))
         (wasm/set! s (ec_sq x))
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/bit-or (wasm/zero? s) (wasm/<= i 0N)))
           (wasm/set! s (ec_sq (ec_sq_more s)))
           (wasm/set! i (wasm/- i 1N))
           (wasm/br l)))
         (wasm/if :- :i32 s (ec_sq_first s) 0)))
     (wasm/defn ec_nth3 [x k nf]
       (wasm/let [i :- :i64 0 r 0]
         (wasm/when (ec_nilp x) (wasm/return nf))
         (wasm/set! i (ec_lng k))
         (wasm/when (ec_stringp x)
           (wasm/when (wasm/bit-or (wasm/< i 0N) (wasm/>= i (wasm/i64-extend-i32-u (ec_units x)))) (wasm/return nf))
           (wasm/return (ec_char_at x (wasm/i32-wrap-i64 i))))
         (wasm/when (ec_vecp x)
           (wasm/when (wasm/bit-or (wasm/< i 0N) (wasm/>= i (wasm/i64-extend-i32-u (vec_count x)))) (wasm/return nf))
           (wasm/return (vec_nth_off x (wasm/i32-wrap-i64 i))))
         (wasm/when (wasm/zero? (ec_seqkp x)) (wasm/unreachable))   ;; a map, a set: UnsupportedOperationException
         (wasm/when (wasm/< i 0N) (wasm/return nf))
         (wasm/set! r (ec_sq_nth x i))
         (wasm/if :- :i32 r r nf)))
     (wasm/defn ec_nth [x k]
       (wasm/let [i :- :i64 0 r 0]
         (wasm/when (ec_nilp x) (wasm/return (ec_box_nil 0)))
         (wasm/when (ec_stringp x) (wasm/return (ec_char_at x (wasm/i32-wrap-i64 (ec_lng k)))))
         (wasm/set! i (ec_lng k))
         ;; IndexOutOfBoundsException
         (wasm/when (ec_vecp x)
           (wasm/when (wasm/bit-or (wasm/< i 0N) (wasm/>= i (wasm/i64-extend-i32-u (vec_count x)))) (wasm/unreachable))
           (wasm/return (vec_nth_off x (wasm/i32-wrap-i64 i))))
         (wasm/when (wasm/bit-or (wasm/zero? (ec_seqkp x)) (wasm/< i 0N)) (wasm/unreachable))
         (wasm/set! r (ec_sq_nth x i))
         (wasm/when (wasm/zero? r) (wasm/unreachable))
         r))
     (wasm/defn ec_vec [x] (ec_elems x))
     ;; the elements of x as a vector, or nil when it has none (Phase 2's internal seq)
     (wasm/defn- ec_evec [x]
       (wasm/let [v 0]
         (wasm/set! v (ec_elems x))
         (wasm/if :- :i32 (vec_count v) v (ec_box_nil 0))))
     (wasm/defn ec_elems [x]   ;; the vector of x's elements (nil's: a fresh empty one); another kind traps
       (wasm/let [r 0 i 0 n 0 s 0]
         (wasm/when (ec_nilp x) (wasm/return (ec_vfresh)))
         (wasm/when (ec_vecp x) (wasm/return x))
         (wasm/when (ec_accp x) (wasm/return (ec_arr_elems x)))   ;; an array's (a copy: a Java array is mutable)
         (wasm/when (ec_maprootp x) (wasm/return (ec_entries x)))   ;; a map's [k v] entries, a set's elements
         (wasm/when (ec_stringp x)
           (wasm/set! n (ec_units x))
           (wasm/set! r (ec_vfresh))
           (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
             (wasm/set! r (ec_vpush r (ec_char_at x i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
           (wasm/return r))
         (wasm/when (ec_vseqp x)
           (wasm/when (wasm/zero? (wasm/i32-load (wasm/+ x 8))) (wasm/return (wasm/i32-load (wasm/+ x 4))))
           (wasm/return (ec_slice (wasm/i32-load (wasm/+ x 4)) (wasm/i32-load (wasm/+ x 8)) (vec_count (wasm/i32-load (wasm/+ x 4))))))
         (wasm/when (wasm/zero? (ec_seqkp x)) (wasm/unreachable))
         ;; a list, a lazy seq, a cons, an iterate: walked to its end
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_sq x))
         (wasm/block d2 (wasm/loop l2 (wasm/br-if d2 (wasm/zero? s))
           (wasm/set! r (ec_vpush r (ec_sq_first s)))
           (wasm/set! s (ec_sq (ec_sq_more s)))
           (wasm/br l2)))
         r))

     ;; ── into · update · mapv · reduce · range · take · take-while · mapcat ─────────────────────────────────────
     ;; (into to from): conj of each of from's elements onto to — a vector's into a fresh root eve-core owns (vec.vs's
     ;; linear conj), a map's, a set's, a list's (each prepended, as Clojure's into a list reverses), nil's (a list)
     (wasm/defn ec_into [to from]
       (wasm/let [r 0 i 0 n 0]
         (wasm/when (ec_nilp from) (wasm/return to))
         (wasm/set! from (ec_elems from))
         (wasm/when (wasm/zero? (ec_vecp to))
           (wasm/set! r to)
           (wasm/set! n (vec_count from))
           (wasm/block d0
             (wasm/loop l0
               (wasm/br-if d0 (wasm/>=u i n))
               (wasm/set! r (ec_conj r (vec_nth_off from i)))
               (wasm/set! i (wasm/+ i 1))
               (wasm/br l0)))
           (wasm/return r))
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (vec_count to))
         (wasm/block d1
           (wasm/loop l1
             (wasm/br-if d1 (wasm/>=u i n))
             (wasm/set! r (ec_vpush r (vec_nth_off to i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l1)))
         (wasm/set! i 0)
         (wasm/set! n (vec_count from))
         (wasm/block d2
           (wasm/loop l2
             (wasm/br-if d2 (wasm/>=u i n))
             (wasm/set! r (ec_vpush r (vec_nth_off from i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l2)))
         r))
     ;; (update v k f x) on a vector: (assoc v k (f (get v k) x)); k = count appends. The assoc goes through vec.vs
     ;; vec_assoc_n, whose value operand is one 64-B slot staged in its own block (eve.vs slot_store writes it whole,
     ;; as program_runtime.vs pvassoc stages one) and copied by it, so the staging block is freed.
     (wasm/defn ec_update4 [m k f x]
       (wasm/let [i 0 n 0 v 0 s 0 r 0]
         (wasm/when (wasm/zero? (ec_vecp m)) (wasm/unreachable))
         (wasm/set! i (wasm/i32-wrap-i64 (ec_lng k)))
         (wasm/set! n (vec_count m))
         (wasm/when (wasm/bit-or (wasm/< i 0) (wasm/> i n)) (wasm/unreachable))   ;; IndexOutOfBoundsException
         (wasm/set! v (ec_apply2 f (ec_nth3 m k (ec_box_nil 0)) x))
         (wasm/when (wasm/= i n)
           (wasm/set! r (vec_conj_off m v))
           (wasm/when (wasm/< r 0) (wasm/unreachable))
           (wasm/return r))
         (wasm/set! s (alloc_block (size_to_class (wasm/global-get EXTCID_CORE))))   ;; one 64-B slot
         (wasm/when (wasm/< s 0) (wasm/unreachable))
         (slot_store s v)
         (wasm/set! r (vec_assoc_n m i s))
         (wasm/drop (free_block_off s))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         r))
     (wasm/defn ec_mapv2 [f a b]
       (wasm/let [r 0 i 0 n 0]
         (wasm/set! a (ec_elems a))
         (wasm/set! b (ec_elems b))
         (wasm/set! n (vec_count a))
         (wasm/when (wasm/<u (vec_count b) n) (wasm/set! n (vec_count b)))
         (wasm/set! r (ec_vfresh))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! r (ec_vpush r (ec_apply2 f (vec_nth_off a i) (vec_nth_off b i))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         r))
     ;; (reduce f init coll): a vector by index, any other kind by its seq (ec_fold); a reduced step ends it, its value
     ;; the answer
     (wasm/defn ec_reduce [f init coll]
       (wasm/let [acc 0 i 0 n 0]
         (wasm/when (wasm/zero? (ec_vecp coll)) (wasm/return (ec_fold f init coll)))
         (wasm/set! acc init)
         (wasm/set! n (vec_count coll))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! acc (ec_apply2 f acc (vec_nth_off coll i)))
             (wasm/when (ec_rdcp acc) (wasm/return (wasm/i32-load (wasm/+ acc 4))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         acc))
     (wasm/defn ec_range [n]   ;; the seq of 0 … n-1 (a double bound counts up to it)
       (wasm/let [k :- :i64 0 i :- :i64 0 r 0]
         (wasm/set! r (ec_vfresh))
         (wasm/when (ec_dblp n) (wasm/set! k (wasm/i64-trunc-sat-f64-s (wasm/f64-ceil (ec_f64v n)))))
         (wasm/when (wasm/zero? (ec_dblp n)) (wasm/set! k (ec_lng n)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i k))
             (wasm/set! r (ec_vpush r (ec_mk_lng i)))
             (wasm/set! i (wasm/+ i 1N))
             (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_take [n s]
       (wasm/let [k :- :i64 0 i :- :i64 0 r 0 m 0]
         (wasm/when (ec_lazyk s) (wasm/return (ec_lazy_new 3 n s)))
         (wasm/set! k (ec_lng n))
         (wasm/set! s (ec_elems s))
         (wasm/set! r (ec_vfresh))
         (wasm/set! m (vec_count s))
         (wasm/block d2
           (wasm/loop l2
             (wasm/br-if d2 (wasm/>= i k))
             (wasm/br-if d2 (wasm/>= i (wasm/i64-extend-i32-u m)))
             (wasm/set! r (ec_vpush r (vec_nth_off s (wasm/i32-wrap-i64 i))))
             (wasm/set! i (wasm/+ i 1N))
             (wasm/br l2)))
         (ec_vs r)))
     (wasm/defn ec_drop [n s]
       (wasm/let [k :- :i64 0 m 0]
         (wasm/when (ec_lazyk s) (wasm/return (ec_lazy_new 5 n s)))
         (wasm/set! k (ec_lng n))
         (wasm/set! s (ec_elems s))
         (wasm/set! m (vec_count s))
         (wasm/when (wasm/< k 0N) (wasm/set! k 0N))
         (wasm/when (wasm/> k (wasm/i64-extend-i32-u m)) (wasm/set! k (wasm/i64-extend-i32-u m)))
         (ec_vseq_new s (wasm/i32-wrap-i64 k))))
     (wasm/defn ec_take_while [p s]
       (wasm/let [r 0 x 0 i 0 m 0]
         (wasm/when (ec_lazyk s) (wasm/return (ec_lazy_new 4 p s)))
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems s))
         (wasm/set! m (vec_count s))
         (wasm/block d2
           (wasm/loop l2
             (wasm/br-if d2 (wasm/>=u i m))
             (wasm/set! x (vec_nth_off s i))
             (wasm/br-if d2 (wasm/zero? (ec_truthy (ec_apply1 p x))))
             (wasm/set! r (ec_vpush r x))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l2)))
         (ec_vs r)))
     (wasm/defn ec_mapcat [f coll]
       (wasm/let [r 0 i 0 n 0 y 0 j 0 m 0]
         (wasm/when (ec_lazyk coll) (wasm/return (ec_lazy_new 7 f coll)))
         (wasm/set! r (ec_vfresh))
         (wasm/set! coll (ec_elems coll))
         (wasm/set! n (vec_count coll))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>=u i n))
             (wasm/set! y (ec_apply1 f (vec_nth_off coll i)))
             (wasm/when (ec_lazyk y)   ;; a lazy part: the rest is concatenated lazily
               (wasm/return (ec_concat2 (ec_vs r) (ec_concat2 y (ec_mapcat f (ec_vseq_new coll (wasm/+ i 1)))))))
             (wasm/set! y (ec_elems y))
             (wasm/set! j 0)
             (wasm/set! m (vec_count y))
             (wasm/block dj
               (wasm/loop lj
                 (wasm/br-if dj (wasm/>=u j m))
                 (wasm/set! r (ec_vpush r (vec_nth_off y j)))
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br lj)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (ec_vs r)))


     ;; ══ PHASE 2 — the core eve.net.codec/encode reaches (eve-core-down §3 Phase 2): text, maps, sequences ══════════

     ;; ── text: strings (STRING_LEAF), keywords (string.vs KEYWORD: the leaf shape, payload led by ":"), chars ─────
     ;; A CHAR is the block the codec images (eve.net.codec value-image's CHLF): +0 the typekey 'chlf' (bytes 66 6c 68 63),
     ;; +4…15 zero, +16 its UTF-8 byte count, +20 its code point, +24… its UTF-8 bytes.
     (wasm/global EC_CHLF 1667787878)   ;; 0x63686c66
     (wasm/defn ec_str_new [len]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class (wasm/+ 24 len))))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i64-store r (wasm/global-get STRING_LEAF_CID_LO))
         (wasm/i64-store (wasm/+ r 8) (wasm/global-get STRING_LEAF_CID_HI))
         (wasm/i32-store (wasm/+ r 16) len)
         (wasm/i32-store (wasm/+ r 20) 0)
         r))
     (wasm/defn ec_kw_new [len]
       (wasm/let [r 0]
         (wasm/set! r (ec_str_new len))
         (write_keyword_cid r)
         r))
     (wasm/defn ec_sym_new [len]   ;; a symbol of len payload bytes (the lead byte 0x01, then the name), the caller writes them
       (wasm/let [r 0]
         (wasm/set! r (ec_str_new len))
         (write_symbol_cid r)
         r))
     (wasm/defn- ec_blockp [x n]   ;; x is a block offset with n readable bytes
       (wasm/when (wasm/<u x 65536) (wasm/return 0))
       (wasm/<=u (wasm/+ x n) (wasm/shl (wasm/memory-size) 16)))
     (wasm/defn ec_stringp [x]
       (wasm/when (wasm/zero? (ec_blockp x 24)) (wasm/return 0))
       (wasm/= (wasm/i64-load x) (wasm/global-get STRING_LEAF_CID_LO)))
     (wasm/defn ec_keywordp [x]
       (wasm/when (wasm/zero? (ec_blockp x 24)) (wasm/return 0))
       (string_is_keyword x))
     (wasm/defn ec_symbolp [x]
       (wasm/when (wasm/zero? (ec_blockp x 24)) (wasm/return 0))
       (string_is_symbol x))
     (wasm/defn ec_charp [x]
       (wasm/when (wasm/zero? (ec_blockp x 24)) (wasm/return 0))
       (wasm/bit-and (wasm/= (wasm/i32-load x) (wasm/global-get EC_CHLF)) (wasm/zero? (wasm/i32-load (wasm/+ x 4)))))
     (wasm/defn- ec_tlen [x] (wasm/i32-load (wasm/+ x 16)))   ;; a string / keyword / char's UTF-8 byte count
     (wasm/defn- ec_tbyte [x i] (wasm/i32-load8-u (wasm/+ (wasm/+ x 24) i)))
     ;; the UTF-8 sequence at byte i of x: its code point (low 21 bits) and its length (bits 24…)
     (wasm/defn- ec_cp_at [x i]
       (wasm/let [c 0]
         (wasm/set! c (ec_tbyte x i))
         (wasm/when (wasm/<u c 128) (wasm/return (wasm/bit-or c 16777216)))
         (wasm/when (wasm/<u c 224)
           (wasm/return (wasm/bit-or (wasm/bit-or (wasm/shl (wasm/bit-and c 31) 6) (wasm/bit-and (ec_tbyte x (wasm/+ i 1)) 63)) 33554432)))
         (wasm/when (wasm/<u c 240)
           (wasm/return (wasm/bit-or (wasm/bit-or (wasm/bit-or (wasm/shl (wasm/bit-and c 15) 12) (wasm/shl (wasm/bit-and (ec_tbyte x (wasm/+ i 1)) 63) 6))
                                                   (wasm/bit-and (ec_tbyte x (wasm/+ i 2)) 63)) 50331648)))
         (wasm/bit-or (wasm/bit-or (wasm/bit-or (wasm/bit-or (wasm/shl (wasm/bit-and c 7) 18) (wasm/shl (wasm/bit-and (ec_tbyte x (wasm/+ i 1)) 63) 12))
                                                 (wasm/shl (wasm/bit-and (ec_tbyte x (wasm/+ i 2)) 63) 6))
                                   (wasm/bit-and (ec_tbyte x (wasm/+ i 3)) 63)) 67108864)))
     (wasm/defn- ec_put_utf8 [p cp]   ;; cp's UTF-8 bytes at p → their count
       (wasm/when (wasm/<u cp 128) (wasm/i32-store8 p cp) (wasm/return 1))
       (wasm/when (wasm/<u cp 2048)
         (wasm/i32-store8 p (wasm/bit-or 192 (wasm/shr-u cp 6)))
         (wasm/i32-store8 (wasm/+ p 1) (wasm/bit-or 128 (wasm/bit-and cp 63)))
         (wasm/return 2))
       (wasm/when (wasm/<u cp 65536)
         (wasm/i32-store8 p (wasm/bit-or 224 (wasm/shr-u cp 12)))
         (wasm/i32-store8 (wasm/+ p 1) (wasm/bit-or 128 (wasm/bit-and (wasm/shr-u cp 6) 63)))
         (wasm/i32-store8 (wasm/+ p 2) (wasm/bit-or 128 (wasm/bit-and cp 63)))
         (wasm/return 3))
       (wasm/i32-store8 p (wasm/bit-or 240 (wasm/shr-u cp 18)))
       (wasm/i32-store8 (wasm/+ p 1) (wasm/bit-or 128 (wasm/bit-and (wasm/shr-u cp 12) 63)))
       (wasm/i32-store8 (wasm/+ p 2) (wasm/bit-or 128 (wasm/bit-and (wasm/shr-u cp 6) 63)))
       (wasm/i32-store8 (wasm/+ p 3) (wasm/bit-or 128 (wasm/bit-and cp 63)))
       4)
     (wasm/defn ec_char_new [cp]
       (wasm/let [r 0 n 0]
         (wasm/set! r (alloc_block (size_to_class 28)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_CHLF))
         (wasm/i32-store (wasm/+ r 4) 0) (wasm/i64-store (wasm/+ r 8) 0N)
         (wasm/set! n (ec_put_utf8 (wasm/+ r 24) cp))
         (wasm/i32-store (wasm/+ r 16) n)
         (wasm/i32-store (wasm/+ r 20) cp)
         r))
     ;; a string's characters as Clojure counts them: UTF-16 units (a code point past 0xFFFF is two)
     (wasm/defn- ec_units [x]
       (wasm/let [i 0 n 0 u 0 c 0]
         (wasm/set! n (ec_tlen x))
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (wasm/set! c (ec_cp_at x i))
           (wasm/set! u (wasm/+ u (wasm/if :- :i32 (wasm/>=u (wasm/bit-and c 2097151) 65536) 2 1)))
           (wasm/set! i (wasm/+ i (wasm/shr-u c 24)))
           (wasm/br l)))
         u))
     ;; the char at UTF-16 index k of the string x (a surrogate half of a pair answers its half, as Clojure's (nth s k))
     (wasm/defn- ec_char_at [x k]
       (wasm/let [i 0 n 0 u 0 c 0 cp 0]
         (wasm/set! n (ec_tlen x))
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (wasm/set! c (ec_cp_at x i))
           (wasm/set! cp (wasm/bit-and c 2097151))
           (wasm/if (wasm/>=u cp 65536)
             (wasm/do
               (wasm/when (wasm/= u k) (wasm/return (ec_char_new (wasm/+ 55296 (wasm/shr-u (wasm/- cp 65536) 10)))))
               (wasm/when (wasm/= (wasm/+ u 1) k) (wasm/return (ec_char_new (wasm/+ 56320 (wasm/bit-and (wasm/- cp 65536) 1023)))))
               (wasm/set! u (wasm/+ u 2)))
             (wasm/do
               (wasm/when (wasm/= u k) (wasm/return (ec_char_new cp)))
               (wasm/set! u (wasm/+ u 1))))
           (wasm/set! i (wasm/+ i (wasm/shr-u c 24)))
           (wasm/br l)))
         (wasm/unreachable)))   ;; StringIndexOutOfBoundsException
     ;; (eve.encoding/utf16-units s): the UTF-16 units of the string, a vector of integers
     (wasm/defn ec_utf16_units [x]
       (wasm/let [i 0 n 0 c 0 cp 0 r 0]
         (wasm/when (wasm/zero? (ec_stringp x)) (wasm/unreachable))
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (ec_tlen x))
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (wasm/set! c (ec_cp_at x i))
           (wasm/set! cp (wasm/bit-and c 2097151))
           (wasm/if (wasm/>=u cp 65536)
             (wasm/do
               (wasm/set! r (ec_vpush r (ec_box_i32 (wasm/+ 55296 (wasm/shr-u (wasm/- cp 65536) 10)))))
               (wasm/set! r (ec_vpush r (ec_box_i32 (wasm/+ 56320 (wasm/bit-and (wasm/- cp 65536) 1023))))))
             (wasm/set! r (ec_vpush r (ec_box_i32 cp))))
           (wasm/set! i (wasm/+ i (wasm/shr-u c 24)))
           (wasm/br l)))
         r))

     ;; ── str: the text of a value (nil "", a string itself, a char its character, a keyword ":ns/name", a symbol
     ;; "ns/name", a number as the JVM writes it — a Long's digits, a Double's Double.toString — a boolean "true" /
     ;; "false", a vector, map, set or list its printed form); any other value traps ────────────────────────────────
     ;; THE TEXT BUILDER: a fresh STRING_LEAF, its bytes appended at +24 (the length @+16), its capacity @+20 while it is
     ;; built (ec_tb_done writes the word back 0, as every STRING_LEAF holds it). An append past the capacity moves the
     ;; bytes to a block twice the size and frees the old one — the builder's own: no one else holds it — so each append
     ;; answers the builder to go on with.
     (wasm/defn- ec_tb_new [cap]
       (wasm/let [r 0]
         (wasm/set! r (ec_str_new cap))
         (wasm/i32-store (wasm/+ r 16) 0)
         (wasm/i32-store (wasm/+ r 20) cap)
         r))
     (wasm/defn- ec_tb_room [b n]   ;; b, or its larger copy, with room for n more bytes
       (wasm/let [u 0 c 0 r 0]
         (wasm/set! u (wasm/i32-load (wasm/+ b 16)))
         (wasm/set! c (wasm/i32-load (wasm/+ b 20)))
         (wasm/when (wasm/<=u (wasm/+ u n) c) (wasm/return b))
         (wasm/set! c (wasm/+ (wasm/+ (wasm/shl c 1) n) 32))
         (wasm/set! r (ec_str_new c))
         (wasm/memory-copy (wasm/+ r 24) (wasm/+ b 24) u)
         (wasm/i32-store (wasm/+ r 16) u)
         (wasm/i32-store (wasm/+ r 20) c)
         (wasm/drop (free_block_off b))
         r))
     (wasm/defn- ec_tb_done [b] (wasm/i32-store (wasm/+ b 20) 0) b)
     (wasm/defn- ec_tb_byte [b c]
       (wasm/let [n 0]
         (wasm/set! b (ec_tb_room b 1))
         (wasm/set! n (wasm/i32-load (wasm/+ b 16)))
         (wasm/i32-store8 (wasm/+ (wasm/+ b 24) n) c)
         (wasm/i32-store (wasm/+ b 16) (wasm/+ n 1))
         b))
     (wasm/defn- ec_tb_mem [b p m]   ;; the m bytes at p appended
       (wasm/let [n 0]
         (wasm/set! b (ec_tb_room b m))
         (wasm/set! n (wasm/i32-load (wasm/+ b 16)))
         (wasm/memory-copy (wasm/+ (wasm/+ b 24) n) p m)
         (wasm/i32-store (wasm/+ b 16) (wasm/+ n m))
         b))
     (wasm/defn- ec_tb_zeros [b n]   ;; n '0' digits appended
       (wasm/let [u 0]
         (wasm/set! b (ec_tb_room b n))
         (wasm/set! u (wasm/i32-load (wasm/+ b 16)))
         (wasm/memory-fill (wasm/+ (wasm/+ b 24) u) 48 n)
         (wasm/i32-store (wasm/+ b 16) (wasm/+ u n))
         b))
     (wasm/defn- ec_tb_lit [b :- :i32 v :- :i64 n :- :i32]   ;; the n (≤ 8) low bytes of v appended: a literal's ASCII
       (wasm/let [i 0]
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (wasm/set! b (ec_tb_byte b (wasm/i32-wrap-i64 (wasm/bit-and (wasm/shr-u v (wasm/i64-extend-i32-u (wasm/shl i 3))) 255N))))
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l)))
         b))
     (wasm/defn- ec_tb_bytes [b x] (ec_tb_mem b (wasm/+ x 24) (ec_tlen x)))   ;; x's UTF-8 payload appended
     (wasm/defn- ec_tb_sym [b x] (ec_tb_mem b (wasm/+ x 25) (wasm/- (ec_tlen x) 1)))   ;; a symbol's name: past its 0x01
     (wasm/defn- ec_tb_bool [b x]
       (wasm/if :- :i32 (ec_truthy x) (ec_tb_lit b 1702195828N 4) (ec_tb_lit b 435728179558N 5)))
     ;; a long's digits (Long.toString), written in place: the count first, then the digits from the last, v kept signed
     ;; so the least long needs no negation
     (wasm/defn- ec_tb_long [b :- :i32 v :- :i64]
       (wasm/let [n 0 t :- :i64 0 u 0 p 0 dg :- :i64 0]
         (wasm/when (wasm/= v 0N) (wasm/return (ec_tb_byte b 48)))
         (wasm/when (wasm/< v 0N) (wasm/set! b (ec_tb_byte b 45)))
         (wasm/set! t v)
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/= t 0N))
           (wasm/set! t (wasm/div t 10N))
           (wasm/set! n (wasm/+ n 1))
           (wasm/br l)))
         (wasm/set! b (ec_tb_room b n))
         (wasm/set! u (wasm/i32-load (wasm/+ b 16)))
         (wasm/set! p (wasm/+ (wasm/+ (wasm/+ b 24) u) n))
         (wasm/set! t v)
         (wasm/block d2 (wasm/loop l2
           (wasm/br-if d2 (wasm/= t 0N))
           (wasm/set! p (wasm/- p 1))
           (wasm/set! dg (wasm/rem t 10N))
           (wasm/when (wasm/< dg 0N) (wasm/set! dg (wasm/- 0N dg)))
           (wasm/i32-store8 p (wasm/+ 48 (wasm/i32-wrap-i64 dg)))
           (wasm/set! t (wasm/div t 10N))
           (wasm/br l2)))
         (wasm/i32-store (wasm/+ b 16) (wasm/+ u n))
         b))

     ;; ── a double's text (KE-1): java.lang.Double.toString, as program_runtime.vs dbl_text writes it — the JDK 19+
     ;; shortest digits that read back as d (Burger & Dybvig's free-format generation, "Printing Floating-Point Numbers
     ;; Quickly and Accurately", PLDI '96, over EXACT bignums: 40 little-endian u32 limbs, 1280 bits — r·10 for the least
     ;; subnormal is < 2^1135; the rounding interval's ends read back as d iff the significand is even), laid out plain
     ;; when 10^-3 <= |d| < 10^7 ("0.001", "1234567.0": always a '.' and a digit past it), else as d.dddE[-]n ("1.0E7",
     ;; "2.3E-4"); NaN, Infinity, -Infinity — for `pr` (Clojure's readable printer) ##NaN, ##Inf, ##-Inf; -0.0 is "-0.0".
     ;; The bignums live in one workspace block of the call (seven of 160 B), freed when the text is written.
     (wasm/defn- ec_bn_set64 {:return :none} [p :- :i32 v :- :i64]   ;; p = v (every limb written)
       (wasm/memory-fill p 0 160)
       (wasm/i64-store p v))
     (wasm/defn- ec_bn_mul {:return :none} [p m]   ;; p *= m (m < 2^32)
       (wasm/let [i 0 c :- :i64 0 t :- :i64 0]
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i 160))
           (wasm/set! t (wasm/+ (wasm/* (wasm/i64-load32-u (wasm/+ p i)) (wasm/i64-extend-i32-u m)) c))
           (wasm/i32-store (wasm/+ p i) (wasm/i32-wrap-i64 t))
           (wasm/set! c (wasm/shr-u t 32N))
           (wasm/set! i (wasm/+ i 4))
           (wasm/br l)))))
     (wasm/defn- ec_bn_shl {:return :none} [p n]   ;; p <<= n
       (wasm/block d (wasm/loop l
         (wasm/br-if d (wasm/< n 16))
         (ec_bn_mul p 65536)
         (wasm/set! n (wasm/- n 16))
         (wasm/br l)))
       (wasm/when (wasm/> n 0) (ec_bn_mul p (wasm/shl 1 n))))
     (wasm/defn- ec_bn_add {:return :none} [d a b]   ;; d = a + b (d may be a or b)
       (wasm/let [i 0 c :- :i64 0 t :- :i64 0]
         (wasm/block x (wasm/loop l
           (wasm/br-if x (wasm/>=u i 160))
           (wasm/set! t (wasm/+ (wasm/+ (wasm/i64-load32-u (wasm/+ a i)) (wasm/i64-load32-u (wasm/+ b i))) c))
           (wasm/i32-store (wasm/+ d i) (wasm/i32-wrap-i64 t))
           (wasm/set! c (wasm/shr-u t 32N))
           (wasm/set! i (wasm/+ i 4))
           (wasm/br l)))))
     (wasm/defn- ec_bn_sub {:return :none} [a b]   ;; a -= b (a >= b)
       (wasm/let [i 0 br :- :i64 0 t :- :i64 0]
         (wasm/block x (wasm/loop l
           (wasm/br-if x (wasm/>=u i 160))
           (wasm/set! t (wasm/- (wasm/- (wasm/i64-load32-u (wasm/+ a i)) (wasm/i64-load32-u (wasm/+ b i))) br))
           (wasm/i32-store (wasm/+ a i) (wasm/i32-wrap-i64 t))
           (wasm/set! br (wasm/shr-u t 63N))
           (wasm/set! i (wasm/+ i 4))
           (wasm/br l)))))
     (wasm/defn- ec_bn_cmp [a b]   ;; -1 / 0 / 1 as a <, =, > b
       (wasm/let [i 156 x 0 y 0]
         (wasm/block d (wasm/loop l
           (wasm/set! x (wasm/i32-load (wasm/+ a i)))
           (wasm/set! y (wasm/i32-load (wasm/+ b i)))
           (wasm/when (wasm/<u x y) (wasm/return -1))
           (wasm/when (wasm/>u x y) (wasm/return 1))
           (wasm/br-if d (wasm/zero? i))
           (wasm/set! i (wasm/- i 4))
           (wasm/br l)))
         0))
     (wasm/defn- ec_bn_ge_ok [a b ok]   ;; ok ? a >= b : a > b
       (wasm/let [c 0]
         (wasm/set! c (ec_bn_cmp a b))
         (wasm/if :- :i32 ok (wasm/>= c 0) (wasm/> c 0))))
     (wasm/defn- ec_bn_digit [t s]   ;; the next decimal digit of t/s (t < s): t times ten, s taken out as often as it goes
       (wasm/let [q 0]
         (ec_bn_mul t 10)
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/< (ec_bn_cmp t s) 0))
           (ec_bn_sub t s)
           (wasm/set! q (wasm/+ q 1))
           (wasm/br l)))
         q))
     ;; does the decimal ab × 10^(k-2) read back as the subnormal of significand f? Exactly: |ab·2^1075 − 2f·10^n| against
     ;; 10^n (n = 2 − k > 0) — inside the half-gap 2^-1075 it does, on it only when f is even (round half even); the
     ;; workspace's last three bignums
     (wasm/defn- ec_sub2_reads [blk :- :i32 f :- :i64 ab :- :i32 k :- :i32]
       (wasm/let [a 0 b 0 c 0 n 0 i 0 x 0]
         (wasm/set! a (wasm/+ blk 800))
         (wasm/set! b (wasm/+ blk 960))
         (wasm/set! c (wasm/+ blk 1120))
         (wasm/set! n (wasm/- 2 k))
         (ec_bn_set64 a (wasm/i64-extend-i32-u ab))
         (ec_bn_shl a 1075)
         (ec_bn_set64 b (wasm/shl f 1N))
         (ec_bn_set64 c 1N)
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>= i n))
           (ec_bn_mul b 10)
           (ec_bn_mul c 10)
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l)))
         (wasm/if (wasm/>= (ec_bn_cmp a b) 0)
           (wasm/do (ec_bn_sub a b) (wasm/set! x a))
           (wasm/do (ec_bn_sub b a) (wasm/set! x b)))
         (wasm/set! i (ec_bn_cmp x c))
         (wasm/bit-or (wasm/< i 0) (wasm/bit-and (wasm/zero? i) (wasm/zero? (wasm/i32-wrap-i64 (wasm/bit-and f 1N)))))))
     ;; |d|'s shortest round-tripping digits (d finite and nonzero) at out+32, its decimal exponent k (|d| = 0.d1d2… ×
     ;; 10^k) at out+60; answers the digit count
     (wasm/defn- ec_f64_digits [d :- :f64 blk :- :i32 out :- :i32]
       (wasm/let [bits :- :i64 0 be 0 f :- :i64 0 e 0 x 0 r 0 s 0 mp 0 mm 0 t 0 ok 0 k 0 lg 0 dg 0 nd 0
                  tc1 0 tc2 0 w 0 i 0 cm 0 dt 0 a 0 b 0 k2 0]
         (wasm/set! bits (wasm/i64-reinterpret-f64 (wasm/f64-abs d)))
         (wasm/set! be (wasm/i32-wrap-i64 (wasm/shr-u bits 52N)))
         (wasm/set! f (wasm/bit-and bits 4503599627370495N))
         (wasm/if (wasm/zero? be)
           (wasm/set! e -1074)
           (wasm/do
             (wasm/set! f (wasm/bit-or f 4503599627370496N))
             (wasm/set! e (wasm/- be 1075))))
         (wasm/set! ok (wasm/zero? (wasm/i32-wrap-i64 (wasm/bit-and f 1N))))
         (wasm/set! r blk)
         (wasm/set! s (wasm/+ blk 160))
         (wasm/set! mp (wasm/+ blk 320))
         (wasm/set! mm (wasm/+ blk 480))
         (wasm/set! t (wasm/+ blk 640))
         ;; v = r/s, the rounding interval's half-gaps m+/s, m-/s; x = the unequal-gap case (f = 2^52, not the least
         ;; exponent): the gap below is half the gap above
         (wasm/set! x (wasm/= f 4503599627370496N))
         (wasm/if (wasm/>= e 0)
           (wasm/do
             (ec_bn_set64 r f)
             (ec_bn_shl r (wasm/+ (wasm/+ e 1) x))
             (ec_bn_set64 s 2N)
             (ec_bn_shl s x)
             (ec_bn_set64 mp 1N)
             (ec_bn_shl mp (wasm/+ e x))
             (ec_bn_set64 mm 1N)
             (ec_bn_shl mm e))
           (wasm/do
             (wasm/when (wasm/= e -1074) (wasm/set! x 0))
             (ec_bn_set64 r f)
             (ec_bn_shl r (wasm/+ 1 x))
             (ec_bn_set64 s 1N)
             (ec_bn_shl s (wasm/- (wasm/+ 1 x) e))
             (ec_bn_set64 mp 1N)
             (ec_bn_shl mp x)
             (ec_bn_set64 mm 1N)))
         ;; k's estimate from floor(log2 v) = e + 63 - clz(f): ceil(lg·log10 2) is k or k-1; fixed up below
         (wasm/set! lg (wasm/+ e (wasm/- 63 (wasm/i32-wrap-i64 (wasm/i64-clz f)))))
         (wasm/set! k
           (wasm/i32-trunc-f64-s
             (wasm/f64-ceil
               (wasm/- (wasm/* (wasm/f64-convert-i32 lg) (wasm/f64-const "0.30102999566398114"))
                       (wasm/f64-const "1e-10")))))
         (wasm/if (wasm/>= k 0)
           (wasm/do
             (wasm/set! i k)
             (wasm/block d (wasm/loop l
               (wasm/br-if d (wasm/zero? i))
               (ec_bn_mul s 10)
               (wasm/set! i (wasm/- i 1))
               (wasm/br l))))
           (wasm/do
             (wasm/set! i (wasm/- 0 k))
             (wasm/block d (wasm/loop l
               (wasm/br-if d (wasm/zero? i))
               (ec_bn_mul r 10)
               (ec_bn_mul mp 10)
               (ec_bn_mul mm 10)
               (wasm/set! i (wasm/- i 1))
               (wasm/br l)))))
         ;; fixup: too low while the high end reaches s (the first digit would be >= 10)
         (wasm/block d (wasm/loop l
           (ec_bn_add t r mp)
           (wasm/br-if d (wasm/zero? (ec_bn_ge_ok t s ok)))
           (ec_bn_mul s 10)
           (wasm/set! k (wasm/+ k 1))
           (wasm/br l)))
         ;; digit generation: v = 0.d1d2… × 10^k
         (wasm/set! w (wasm/+ out 32))
         (wasm/block gd (wasm/loop gl
           (ec_bn_mul r 10)
           (ec_bn_mul mp 10)
           (ec_bn_mul mm 10)
           (wasm/set! dg 0)
           (wasm/block qd (wasm/loop ql
             (wasm/br-if qd (wasm/< (ec_bn_cmp r s) 0))
             (ec_bn_sub r s)
             (wasm/set! dg (wasm/+ dg 1))
             (wasm/br ql)))
           (wasm/when (wasm/zero? nd) (wasm/set! dt dg))   ;; the first digit, unrounded
           (wasm/set! tc1 (wasm/if :- :i32 ok (wasm/<= (ec_bn_cmp r mm) 0) (wasm/< (ec_bn_cmp r mm) 0)))
           (ec_bn_add t r mp)
           (wasm/set! tc2 (ec_bn_ge_ok t s ok))
           ;; both last digits read back as v: the nearer one, and on an exact tie (2r = s) the even one
           (wasm/when (wasm/bit-and tc1 tc2)
             (ec_bn_add t r r)
             (wasm/set! cm (ec_bn_cmp t s))
             (wasm/when (wasm/bit-or (wasm/> cm 0) (wasm/bit-and (wasm/zero? cm) (wasm/bit-and dg 1)))
               (wasm/set! dg (wasm/+ dg 1))))
           (wasm/when (wasm/bit-and (wasm/zero? tc1) tc2) (wasm/set! dg (wasm/+ dg 1)))
           (wasm/i32-store8 (wasm/+ w nd) (wasm/+ 48 dg))
           (wasm/set! nd (wasm/+ nd 1))
           (wasm/br-if gd (wasm/bit-or tc1 tc2))
           (wasm/br-if gd (wasm/>=u nd 20))   ;; never reached: the shortest is <= 17 digits
           (wasm/br gl)))
         ;; JDK 19+ Double.toString: when the shortest is ONE digit, the decimals of two digits count too and the one
         ;; nearest d that reads back as d is printed — only a SUBNORMAL's rounding interval is wide enough to hold a
         ;; second such decimal. Its two digits are d's own, rounded half even, from its first significant one: past a 0
         ;; when the interval's top reached the next power of ten (k one too high for d itself). ((str 4.9E-324) is
         ;; "4.9E-324" on the JVM, not "5.0E-324".)
         (wasm/when (wasm/bit-and (wasm/= nd 1) (wasm/zero? be))
           (ec_bn_set64 mm 0N)
           (ec_bn_add t r mm)   ;; t: the first digit's rest
           (wasm/set! a dt)
           (wasm/set! k2 k)
           (wasm/when (wasm/zero? a)
             (wasm/set! a (ec_bn_digit t s))
             (wasm/set! k2 (wasm/- k2 1)))
           (wasm/set! b (ec_bn_digit t s))
           (ec_bn_add mp t t)
           (wasm/set! cm (ec_bn_cmp mp s))
           (wasm/when (wasm/bit-or (wasm/> cm 0) (wasm/bit-and (wasm/zero? cm) (wasm/bit-and b 1)))
             (wasm/set! b (wasm/+ b 1)))
           (wasm/when (wasm/= b 10) (wasm/set! b 0) (wasm/set! a (wasm/+ a 1)))
           (wasm/when (wasm/= a 10) (wasm/set! a 1) (wasm/set! k2 (wasm/+ k2 1)))
           (wasm/when (ec_sub2_reads blk f (wasm/+ (wasm/* a 10) b) k2)
             (wasm/i32-store8 w (wasm/+ 48 a))
             (wasm/set! k k2)
             (wasm/when b
               (wasm/i32-store8 (wasm/+ w 1) (wasm/+ 48 b))
               (wasm/set! nd 2))))
         (wasm/i32-store (wasm/+ out 60) k)
         nd))
     (wasm/defn- ec_dbl_into [b :- :i32 d :- :f64 pr :- :i32]   ;; d's text appended (pr: Clojure's readable form)
       (wasm/let [blk 0 out 0 nd 0 k 0 w 0]
         (wasm/when (wasm/not= d d)
           (wasm/return (wasm/if :- :i32 pr (ec_tb_lit b 336639959843N 5) (ec_tb_lit b 5136718N 3))))
         (wasm/when (wasm/= d (wasm/f64-const "inf"))
           (wasm/return (wasm/if :- :i32 pr (ec_tb_lit b 439936951075N 5) (ec_tb_lit b 8751735898823355977N 8))))
         (wasm/when (wasm/= d (wasm/f64-const "-inf"))
           (wasm/return (wasm/if :- :i32 pr (ec_tb_lit b 112623860130595N 6) (ec_tb_lit (ec_tb_byte b 45) 8751735898823355977N 8))))
         (wasm/when (wasm/= d (wasm/f64-const "0"))   ;; 0.0 and -0.0
           (wasm/when (wasm/< (wasm/i64-reinterpret-f64 d) 0N) (wasm/set! b (ec_tb_byte b 45)))
           (wasm/return (ec_tb_lit b 3157552N 3)))
         (wasm/when (wasm/< d (wasm/f64-const "0")) (wasm/set! b (ec_tb_byte b 45)))
         (wasm/set! blk (alloc_block (size_to_class 1280)))
         (wasm/set! out (alloc_block (size_to_class 64)))
         (wasm/when (wasm/bit-or (wasm/< blk 0) (wasm/< out 0)) (wasm/unreachable))
         (wasm/set! nd (ec_f64_digits d blk out))
         (wasm/set! k (wasm/i32-load (wasm/+ out 60)))
         (wasm/set! w (wasm/+ out 32))
         (wasm/if (wasm/bit-and (wasm/>= k -2) (wasm/<= k 7))
           (wasm/if (wasm/<= k 0)
             (wasm/do
               (wasm/set! b (ec_tb_lit b 11824N 2))
               (wasm/set! b (ec_tb_zeros b (wasm/- 0 k)))
               (wasm/set! b (ec_tb_mem b w nd)))
             (wasm/if (wasm/< k nd)
               (wasm/do
                 (wasm/set! b (ec_tb_mem b w k))
                 (wasm/set! b (ec_tb_byte b 46))
                 (wasm/set! b (ec_tb_mem b (wasm/+ w k) (wasm/- nd k))))
               (wasm/do
                 (wasm/set! b (ec_tb_mem b w nd))
                 (wasm/set! b (ec_tb_zeros b (wasm/- k nd)))
                 (wasm/set! b (ec_tb_lit b 12334N 2)))))
           (wasm/do
             (wasm/set! b (ec_tb_mem b w 1))
             (wasm/set! b (ec_tb_byte b 46))
             (wasm/if (wasm/>u nd 1)
               (wasm/set! b (ec_tb_mem b (wasm/+ w 1) (wasm/- nd 1)))
               (wasm/set! b (ec_tb_byte b 48)))
             (wasm/set! b (ec_tb_byte b 69))   ;; 'E'
             (wasm/set! b (ec_tb_long b (wasm/i64-extend-i32-s (wasm/- k 1))))))
         (wasm/drop (free_block_off blk))
         (wasm/drop (free_block_off out))
         b))

     ;; ── str of values ──────────────────────────────────────────────────────────────────────────────────────────
     (wasm/defn- ec_tb_val [b x]   ;; str's text of x appended
       (wasm/when (ec_nilp x) (wasm/return b))
       (wasm/when (wasm/bit-or (wasm/bit-or (ec_stringp x) (ec_keywordp x)) (ec_charp x)) (wasm/return (ec_tb_bytes b x)))
       (wasm/when (ec_symbolp x) (wasm/return (ec_tb_sym b x)))
       (wasm/when (ec_boolp x) (wasm/return (ec_tb_bool b x)))
       (wasm/when (ec_dblp x) (wasm/return (ec_dbl_into b (ec_f64v x) 0)))
       (wasm/when (wasm/zero? (ec_nkind x)) (wasm/return (ec_tb_long b (ec_lng_v x))))
       (wasm/when (ec_uuidp_raw x) (wasm/return (ec_tb_bytes b (wasm/i32-load (wasm/+ x 4)))))   ;; a UUID's text
       ;; a collection's text is its printed form (Clojure's collections' toString is RT.printString): a vector's, a
       ;; map's, a set's, a list's. A lazy seq's is its identity on the JVM (LazySeq's toString), and it traps here, as
       ;; any other value does
       (wasm/when (wasm/bit-or (wasm/bit-or (ec_vecp x) (ec_maprootp x)) (ec_listp x)) (wasm/return (ec_pr_into b x)))
       (wasm/unreachable))
     (wasm/defn ec_str1 [a]
       (wasm/when (ec_stringp a) (wasm/return a))
       (ec_tb_done (ec_tb_val (ec_tb_new 16) a)))
     (wasm/defn ec_str2 [a c] (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_new 32) a) c)))
     (wasm/defn ec_str3 [a c d] (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_new 48) a) c) d)))
     (wasm/defn- ec_str_coll [xs]   ;; (apply str xs)
       (wasm/let [b 0 i 0 n 0 s 0]
         (wasm/set! s (ec_elems xs))
         (wasm/set! n (vec_count s))
         (wasm/set! b (ec_tb_new 32))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! b (ec_tb_val b (vec_nth_off s i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_tb_done b)))

     ;; ── pr: a value's readable text (Clojure's print-method under *print-readably*): nil, booleans, a number as str
     ;; writes it but ##NaN / ##Inf / ##-Inf, a string quoted (\" \\ \n \t \r \b \f escaped), a char as \c (\newline,
     ;; \space, \tab, \backspace, \formfeed, \return by name), keywords, symbols, [vectors], (lists and seqs), {maps, their
     ;; k v pairs ", " apart}, #{sets}. A map's or a set's elements print in eve-core's order — the kernel HAMT's, by
     ;; XXH3-128 of the canonical key bytes — not the JVM's (an array map's insertion order, a hash map's hash order); a
     ;; value of another kind (a fn, an ex-info) traps ─────────────────────────────────────────────────────────────
     (wasm/defn- ec_pr_string [b x]
       (wasm/let [i 0 n 0 c 0]
         (wasm/set! b (ec_tb_byte b 34))
         (wasm/set! n (ec_tlen x))
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (wasm/set! c (ec_tbyte x i))
           (wasm/set! b
             (wasm/cond (wasm/= c 34) (ec_tb_lit b 8796N 2)
                        (wasm/= c 92) (ec_tb_lit b 23644N 2)
                        (wasm/= c 10) (ec_tb_lit b 28252N 2)
                        (wasm/= c 9) (ec_tb_lit b 29788N 2)
                        (wasm/= c 13) (ec_tb_lit b 29276N 2)
                        (wasm/= c 8) (ec_tb_lit b 25180N 2)
                        (wasm/= c 12) (ec_tb_lit b 26204N 2)
                        :else (ec_tb_byte b c)))
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l)))
         (ec_tb_byte b 34)))
     (wasm/defn- ec_pr_char [b x]
       (wasm/let [c 0]
         (wasm/set! c (wasm/i32-load (wasm/+ x 20)))
         (wasm/set! b (ec_tb_byte b 92))
         (wasm/cond (wasm/= c 10) (ec_tb_lit b 28550371718161774N 7)
                    (wasm/= c 32) (ec_tb_lit b 435459027059N 5)
                    (wasm/= c 9) (ec_tb_lit b 6447476N 3)
                    (wasm/= c 8) (ec_tb_lit (ec_tb_byte b 98) 7305790156125725537N 8)
                    (wasm/= c 12) (ec_tb_lit b 7234299867037855590N 8)
                    (wasm/= c 13) (ec_tb_lit b 121437875889522N 6)
                    :else (ec_tb_bytes b x))))
     (wasm/defn- ec_pr_seq [b v close]   ;; the elements of the vector v printed a space apart, then close
       (wasm/let [i 0 n 0]
         (wasm/set! n (vec_count v))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/when i (wasm/set! b (ec_tb_byte b 32)))
           (wasm/set! b (ec_pr_into b (vec_nth_off v i)))
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l)))
         (ec_tb_byte b close)))
     (wasm/defn- ec_pr_map [b m]
       (wasm/let [e 0 i 0 n 0 p 0]
         (wasm/set! b (ec_tb_byte b 123))
         (wasm/set! e (ec_entries m))
         (wasm/set! n (vec_count e))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/when i (wasm/set! b (ec_tb_lit b 8236N 2)))
           (wasm/set! p (vec_nth_off e i))
           (wasm/set! b (ec_tb_byte (ec_pr_into b (vec_nth_off p 0)) 32))
           (wasm/set! b (ec_pr_into b (vec_nth_off p 1)))
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l)))
         (ec_tb_byte b 125)))
     (wasm/defn- ec_pr_into [b x]
       (wasm/when (ec_nilp x) (wasm/return (ec_tb_lit b 7104878N 3)))
       (wasm/when (ec_boolp x) (wasm/return (ec_tb_bool b x)))
       (wasm/when (ec_dblp x) (wasm/return (ec_dbl_into b (ec_f64v x) 1)))
       (wasm/when (wasm/zero? (ec_nkind x)) (wasm/return (ec_tb_long b (ec_lng_v x))))
       (wasm/when (ec_stringp x) (wasm/return (ec_pr_string b x)))
       (wasm/when (ec_charp x) (wasm/return (ec_pr_char b x)))
       (wasm/when (ec_keywordp x) (wasm/return (ec_tb_bytes b x)))
       (wasm/when (ec_symbolp x) (wasm/return (ec_tb_sym b x)))
       (wasm/when (ec_uuidp_raw x)   ;; #uuid "…"
         (wasm/return (ec_tb_byte (ec_tb_bytes (ec_tb_lit b 9605764846286115N 7) (wasm/i32-load (wasm/+ x 4))) 34)))
       (wasm/when (ec_vecp x) (wasm/return (ec_pr_seq (ec_tb_byte b 91) x 93)))
       (wasm/when (ec_mapp x) (wasm/return (ec_pr_map b x)))
       (wasm/when (ec_hsetp x) (wasm/return (ec_pr_seq (ec_tb_lit b 31523N 2) (ec_elems x) 125)))
       (wasm/when (ec_sequentialp x) (wasm/return (ec_pr_seq (ec_tb_byte b 40) (ec_elems x) 41)))
       (wasm/unreachable))
     (wasm/defn ec_pr_str [x] (ec_tb_done (ec_pr_into (ec_tb_new 16) x)))
     ;; (name x) / (namespace x): a keyword's ":ns/name" (a symbol's 0x01 "ns/name") split at its first "/" after the lead
     ;; byte; a string is its own name
     (wasm/defn- ec_slash [x]   ;; the byte index of the "/" in a keyword's or symbol's payload, or 0
       (wasm/let [i 2 n 0]
         (wasm/set! n (ec_tlen x))
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (wasm/when (wasm/= (ec_tbyte x i) 47) (wasm/return i))
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l)))
         0))
     (wasm/defn- ec_substr [x from to]
       (wasm/let [b 0]
         (wasm/set! b (ec_str_new (wasm/- to from)))
         (wasm/memory-copy (wasm/+ b 24) (wasm/+ (wasm/+ x 24) from) (wasm/- to from))
         b))
     (wasm/defn ec_name [x]
       (wasm/let [s 0]
         (wasm/when (ec_stringp x) (wasm/return x))
         (wasm/when (wasm/zero? (wasm/bit-or (ec_keywordp x) (ec_symbolp x))) (wasm/unreachable))
         (wasm/set! s (ec_slash x))
         (ec_substr x (wasm/if :- :i32 s (wasm/+ s 1) 1) (ec_tlen x))))
     (wasm/defn ec_namespace [x]
       (wasm/let [s 0]
         (wasm/when (wasm/zero? (wasm/bit-or (ec_keywordp x) (ec_symbolp x))) (wasm/unreachable))
         (wasm/set! s (ec_slash x))
         (wasm/when (wasm/zero? s) (wasm/return (ec_box_nil 0)))
         (ec_substr x 1 s)))

     ;; ── the throw path (KE-1): an EX-INFO is a block — +0 the type word EC_EXI ("exin"), +4 its message, +8 its data (a
     ;; map: nil data is {}, as clojure.lang.ExceptionInfo keeps it), +12 its cause (nil) — and `throw` raises the value
     ;; it is given as the payload of the kernel exception tag ec_exn, which unwinds to the nearest handler: the host's,
     ;; when eve's code catches nothing (an embedder reads the payload off the exception: wasmtime's exnref,
     ;; vs/test/eve-kernel/kernel_codec.py). The runtime errors the JVM throws as host exceptions — a divide by zero, a
     ;; long's overflow, an index out of bounds, a ClassCastException — still trap: the kernel writes no message.
     (wasm/tag ec_exn [:i32])
     (wasm/global EC_EXI 1852405861)   ;; 0x6e697865 "exin"
     (wasm/defn ec_ex_info3 [m d c]
       (wasm/let [r 0]
         (wasm/when (ec_nilp d) (wasm/set! d (ec_hm_new)))
         (wasm/set! r (alloc_block (size_to_class 16)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_EXI))
         (wasm/i32-store (wasm/+ r 4) m)
         (wasm/i32-store (wasm/+ r 8) d)
         (wasm/i32-store (wasm/+ r 12) c)
         r))
     (wasm/defn ec_ex_info [m d] (ec_ex_info3 m d (ec_box_nil 0)))
     (wasm/defn ec_exip [x]
       (wasm/when (wasm/zero? (ec_blockp x 16)) (wasm/return 0))
       (wasm/= (wasm/i32-load x) (wasm/global-get EC_EXI)))
     ;; (ex-message x) / (ex-data x): an ex-info's message / data (a host exception's message, its data nil), nil of any
     ;; other value
     (wasm/defn ec_ex_message [x]
       (wasm/when (ec_hexp x) (wasm/return (wasm/i32-load (wasm/+ x 8))))
       (wasm/if :- :i32 (ec_exip x) (wasm/i32-load (wasm/+ x 4)) (ec_box_nil 0)))
     (wasm/defn ec_ex_data [x] (wasm/if :- :i32 (ec_exip x) (wasm/i32-load (wasm/+ x 8)) (ec_box_nil 0)))
     (wasm/defn ec_throw_error [e] (wasm/throw ec_exn e))

     ;; ── type predicates and the few numbers the codec asks of ──────────────────────────────────────────────────
     (wasm/defn- ec_boolp [x]
       (wasm/when (wasm/zero? (ec_blockp x 16)) (wasm/return 0))
       (wasm/bit-or (wasm/= (wasm/i32-load x) -1414812757) (wasm/= (wasm/i32-load x) -2004318072)))
     (wasm/defn ec_truep [x] (ec_box_bool (wasm/bit-and (ec_boolp x) (wasm/= (wasm/i32-load x) -1414812757))))
     (wasm/defn ec_falsep [x] (ec_box_bool (wasm/bit-and (ec_boolp x) (wasm/= (wasm/i32-load x) -2004318072))))
     (wasm/defn- ec_numberp_raw [x]
       (wasm/when (wasm/zero? x) (wasm/return 0))
       (wasm/when (wasm/<u x 65536) (wasm/return 1))
       (wasm/when (wasm/zero? (ec_blockp x 24)) (wasm/return 0))
       (wasm/bit-or (wasm/= (wasm/i32-load x) -791621423) (wasm/= (wasm/i32-load x) -151587082)))
     (wasm/defn ec_numberp [x] (ec_box_bool (ec_numberp_raw x)))
     (wasm/defn ec_integerp [x]   ;; a long or a BIGINT
       (ec_box_bool (wasm/bit-and (ec_numberp_raw x) (wasm/bit-or (wasm/= (ec_nkind x) 0) (wasm/= (ec_nkind x) 2)))))
     (wasm/defn ec_floatp [x] (ec_box_bool (wasm/bit-and (ec_numberp_raw x) (wasm/not= (ec_nkind x) 0))))
     (wasm/defn ec_oddp [x] (ec_box_bool (wasm/i32-wrap-i64 (wasm/bit-and (ec_lng x) 1N))))
     (wasm/defn ec_evenp [x] (ec_box_bool (wasm/zero? (wasm/i32-wrap-i64 (wasm/bit-and (ec_lng x) 1N)))))
     (wasm/defn ec_num_neg1 [x]   ;; (- x): a double negated (-0.0 of 0.0), an exact one negated, an integer subtracted from 0 (its overflow traps)
       (wasm/when (ec_dblp x) (wasm/return (ec_dbl (wasm/f64-neg (ec_f64v x)))))
       (wasm/when (ec_exactc (ec_ncat x)) (wasm/return (ec_xneg x (ec_ncat x))))
       (ec_num_sub (ec_box_i32 0) x))
     ;; (long x): RT.longCast — a double truncated toward zero, NaN 0, one past a long's range throws on the JVM and traps
     (wasm/defn ec_num_long [x]
       (wasm/let [d :- :f64 0 c 0 b 0]
         (wasm/set! c (ec_ncat x))
         (wasm/when (ec_exactc c)   ;; truncated toward zero; past a long's range RT.longCast throws: traps
           (wasm/set! b (wasm/cond (wasm/= c 1) x (wasm/= c 2) (rat_quot x 1) :else (bd_int x)))
           (wasm/when (wasm/zero? (xb_fits b)) (wasm/unreachable))
           (wasm/return (ec_mk_lng (xb_i64 b))))
         (wasm/when (ec_dblp x)
           (wasm/set! d (ec_f64v x))
           (wasm/when (wasm/bit-or (wasm/< d (wasm/f64-const "-9223372036854775808")) (wasm/> d (wasm/f64-const "9223372036854775808")))
             (wasm/unreachable))
           (wasm/return (ec_mk_lng (wasm/i64-trunc-sat-f64-s d))))
         (ec_mk_lng (ec_lng x))))
     (wasm/defn ec_num_double [x]
       (wasm/when (ec_dblp x) (wasm/return x))
       (ec_dbl (wasm/f64-convert-i64 (ec_lng x))))
     (wasm/defn ec_num_div [a b]   ;; a double quotient, an integer one, or the reduced RATIO; a zero divisor traps (Numbers.divide)
       (wasm/let [x :- :i64 0 y :- :i64 0 q :- :f64 0 c 0 n 0 d 0]
         (wasm/set! c (ec_xcat a b))
         (wasm/when c
           (wasm/when (wasm/zero? (ec_sign b)) (wasm/unreachable))
           (wasm/when (wasm/<= c 2) (wasm/return (rat_op a b 3)))
           (wasm/return (ec_xok (bd_div (ec_xok (bd_of a)) (ec_xok (bd_of b))))))
         (wasm/when (ec_either_dbl a b)
           (wasm/set! q (ec_f64v b))
           (wasm/when (wasm/= q (wasm/f64-const "0")) (wasm/unreachable))
           (wasm/return (ec_dbl (wasm/div (ec_f64v a) q))))
         (wasm/set! x (ec_lng a)) (wasm/set! y (ec_lng b))
         (wasm/when (wasm/= y 0N) (wasm/unreachable))
         (wasm/when (wasm/not= (wasm/rem x y) 0N)   ;; Longs' inexact quotient: the reduced RATIO (n_div's), sign on top
           (wasm/set! n (bign_of_i64 x))
           (wasm/set! d (bign_of_i64 y))
           (wasm/when (wasm/< y 0N) (wasm/set! n (bi_negate n)) (wasm/set! d (bi_negate d)))
           (wasm/return (rat_make n d)))
         (ec_mk_lng (wasm/div x y))))
     (wasm/defn ec_dbl_bits [hi lo]   ;; a double literal (program_runtime.vs fa2dblbits): a DOUBLE, marked
       (ec_dbl (wasm/f64-reinterpret-i64 (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u (ec_u32 hi)) 32N)
                                                          (wasm/i64-extend-i32-u (ec_u32 lo))))))
     (wasm/defn ec_vectorp [x] (ec_box_bool (ec_vecp x)))
     (wasm/defn ec_stringp_v [x] (ec_box_bool (ec_stringp x)))
     (wasm/defn ec_keywordp_v [x] (ec_box_bool (ec_keywordp x)))
     (wasm/defn ec_symbolp_v [x] (ec_box_bool (ec_symbolp x)))
     (wasm/defn ec_charp_v [x] (ec_box_bool (ec_charp x)))
     ;; (= a b), Clojure's: numbers by category and value (an integer and a double are never =; NaN is not = itself
     ;; unless it is the same block, as Util.equiv's identity test), nil / booleans by kind, text by bytes, the
     ;; sequential collections element-wise whatever their kinds (a vector, a list, a seq), maps by their entries, sets
     ;; by their elements
     (wasm/defn- ec_eqv [a b]
       (wasm/let [i 0 n 0 x 0 y 0 p 0]
         (wasm/when (wasm/= a b) (wasm/return 1))
         (wasm/when (wasm/bit-and (ec_numberp_raw a) (ec_numberp_raw b))
           (wasm/when (wasm/not= (ec_dblp a) (ec_dblp b)) (wasm/return 0))
           (wasm/when (wasm/not= (wasm/= (ec_nkind a) 4) (wasm/= (ec_nkind b) 4)) (wasm/return 0))   ;; a BIGDEC equals only a BIGDEC
           (wasm/return (wasm/= (ec_cmp a b) 0)))
         (wasm/when (wasm/bit-and (ec_nilp a) (ec_nilp b)) (wasm/return 1))
         (wasm/when (wasm/bit-and (ec_boolp a) (ec_boolp b)) (wasm/return (wasm/= (wasm/i32-load a) (wasm/i32-load b))))
         (wasm/when (wasm/bit-and (ec_uuidp_raw a) (ec_uuidp_raw b)) (wasm/return (ec_eqv (wasm/i32-load (wasm/+ a 4)) (wasm/i32-load (wasm/+ b 4)))))
         (wasm/when (wasm/bit-or (wasm/bit-and (ec_stringp a) (ec_stringp b))
                                 (wasm/bit-or (wasm/bit-or (wasm/bit-and (ec_keywordp a) (ec_keywordp b)) (wasm/bit-and (ec_symbolp a) (ec_symbolp b)))
                                              (wasm/bit-and (ec_charp a) (ec_charp b))))
           (wasm/when (wasm/not= (ec_tlen a) (ec_tlen b)) (wasm/return 0))
           (wasm/set! n (ec_tlen a))
           (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
             (wasm/when (wasm/not= (ec_tbyte a i) (ec_tbyte b i)) (wasm/return 0)) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
           (wasm/return 1))
         (wasm/when (wasm/bit-and (ec_sequentialp a) (ec_sequentialp b))
           (wasm/set! x (ec_elems a))
           (wasm/set! y (ec_elems b))
           (wasm/when (wasm/not= (vec_count x) (vec_count y)) (wasm/return 0))
           (wasm/set! n (vec_count x))
           (wasm/block d2 (wasm/loop l2 (wasm/br-if d2 (wasm/>=u i n))
             (wasm/when (wasm/zero? (ec_eqv (vec_nth_off x i) (vec_nth_off y i))) (wasm/return 0)) (wasm/set! i (wasm/+ i 1)) (wasm/br l2)))
           (wasm/return 1))
         (wasm/when (wasm/bit-or (wasm/bit-and (ec_mapp a) (ec_mapp b)) (wasm/bit-and (ec_hsetp a) (ec_hsetp b)))
           (wasm/when (wasm/not= (hm_count a) (hm_count b)) (wasm/return 0))
           (wasm/set! x (ec_entries a))
           (wasm/set! n (vec_count x))
           (wasm/block d3 (wasm/loop l3 (wasm/br-if d3 (wasm/>=u i n))
             (wasm/set! y (vec_nth_off x i))
             (wasm/if (ec_mapp a)
               (wasm/do (wasm/set! p (ec_hm_pair b (vec_nth_off y 0)))
                        (wasm/when (wasm/zero? p) (wasm/return 0))
                        (wasm/when (wasm/zero? (ec_eqv (vec_nth_off y 1) (vec_nth_off p 1))) (wasm/return 0)))
               (wasm/when (wasm/zero? (ec_hm_pair b y)) (wasm/return 0)))
             (wasm/set! i (wasm/+ i 1)) (wasm/br l3)))
           (wasm/return 1))
         0))
     (wasm/defn ec_equals [a b] (ec_box_bool (ec_eqv a b)))

     ;; ── maps and sets: the kernel's own HAMT (hamt.vs hm_get / hm_assoc / hm_dissoc), each key under eve-core's
     ;; CANONICAL KEY BYTES (below). A map entry's value is the pair [k v] (so keys come back as the values they were:
     ;; hm_vals); a SET is VS's — a map root carrying knc-flag-set (hamt.vs ROOT_FLAGS_OFF bit 0: a rebuilt root does
     ;; not inherit it, so each write stamps it again), each element its own entry's value. A map root is read through
     ;; its metadata word (hamt.vs ROOT_META_OFF + 4, the last fixed field of the root layout) ────────────────────────
     (wasm/defn- ec_maprootp [x]
       (wasm/when (wasm/zero? (ec_blockp x (wasm/+ (wasm/global-get ROOT_META_OFF) 4))) (wasm/return 0))
       (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ x 256)) 237) (wasm/return 0))
       (wasm/= (wasm/i64-load x) (wasm/global-get MAP_ROOT_CID_LO)))
     (wasm/defn ec_mapp [x]
       (wasm/when (wasm/zero? (ec_maprootp x)) (wasm/return 0))
       (wasm/zero? (wasm/bit-and (wasm/i32-load8-u (wasm/+ x (wasm/global-get ROOT_FLAGS_OFF))) 1)))
     (wasm/defn- ec_hsetp [x]
       (wasm/when (wasm/zero? (ec_maprootp x)) (wasm/return 0))
       (wasm/bit-and (wasm/i32-load8-u (wasm/+ x (wasm/global-get ROOT_FLAGS_OFF))) 1))
     (wasm/defn ec_mapp_v [x] (ec_box_bool (ec_mapp x)))
     (wasm/defn ec_setp [x] (ec_box_bool (ec_hsetp x)))

     ;; CANONICAL KEY BYTES: a kind byte, then the payload — 1 a string's UTF-8 · 2 a keyword's payload · 3 a symbol's ·
     ;; 4 an integer's 8 little-endian bytes · 5 nil · 6 true · 7 false · 8 a char's code point (4 bytes) · 9 a double's
     ;; 8 bytes (its bits, NaN's the canonical one: Double.equals' reading, so 1 and 1.0 are two keys, as Clojure's =
     ;; has them) · 10 a sequential collection (a vector, a list, a seq): its count, then each element's bytes, length-
     ;; prefixed · 11 a map: its count, then each entry's key bytes and value bytes, length-prefixed, the entries in byte
     ;; order · 12 a set: its count, then its elements' bytes so. Equal collections have equal bytes whatever their order
     ;; of construction (a vector and a list of equal elements are one key). A key of another kind (a fn) traps.
     ;; THE BYTE BUILDER: a block, @0 its length, @4 its capacity, @8… the bytes; an append past the capacity moves them
     ;; to a block twice the size and frees the old one (the builder's own), so each append answers the builder.
     (wasm/defn- ec_kb_new [cap]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class (wasm/+ 8 cap))))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r 0)
         (wasm/i32-store (wasm/+ r 4) cap)
         r))
     (wasm/defn- ec_kb_room [b n]
       (wasm/let [u 0 c 0 r 0]
         (wasm/set! u (wasm/i32-load b))
         (wasm/set! c (wasm/i32-load (wasm/+ b 4)))
         (wasm/when (wasm/<=u (wasm/+ u n) c) (wasm/return b))
         (wasm/set! r (ec_kb_new (wasm/+ (wasm/+ (wasm/shl c 1) n) 16)))
         (wasm/memory-copy (wasm/+ r 8) (wasm/+ b 8) u)
         (wasm/i32-store r u)
         (wasm/drop (free_block_off b))
         r))
     (wasm/defn- ec_kb_mem [b p n]
       (wasm/let [u 0]
         (wasm/set! b (ec_kb_room b n))
         (wasm/set! u (wasm/i32-load b))
         (wasm/memory-copy (wasm/+ (wasm/+ b 8) u) p n)
         (wasm/i32-store b (wasm/+ u n))
         b))
     (wasm/defn- ec_kb_byte [b c]
       (wasm/let [u 0]
         (wasm/set! b (ec_kb_room b 1))
         (wasm/set! u (wasm/i32-load b))
         (wasm/i32-store8 (wasm/+ (wasm/+ b 8) u) c)
         (wasm/i32-store b (wasm/+ u 1))
         b))
     (wasm/defn- ec_kb_u64 [b :- :i32 v :- :i64]
       (wasm/let [u 0]
         (wasm/set! b (ec_kb_room b 8))
         (wasm/set! u (wasm/i32-load b))
         (wasm/i64-store (wasm/+ (wasm/+ b 8) u) v)
         (wasm/i32-store b (wasm/+ u 8))
         b))
     (wasm/defn- ec_kb_u32 [b v]
       (wasm/let [u 0]
         (wasm/set! b (ec_kb_room b 4))
         (wasm/set! u (wasm/i32-load b))
         (wasm/i32-store (wasm/+ (wasm/+ b 8) u) v)
         (wasm/i32-store b (wasm/+ u 4))
         b))
     (wasm/defn- ec_kb_part [b x]   ;; x's bytes, length-prefixed
       (wasm/let [k 0]
         (wasm/set! k (ec_kb_of x))
         (wasm/set! b (ec_kb_mem (ec_kb_u32 b (wasm/i32-load k)) (wasm/+ k 8) (wasm/i32-load k)))
         (wasm/drop (free_block_off k))
         b))
     (wasm/defn- ec_kb_lt [a b]   ;; the bytes of builder a before b's (byte order, a prefix first)
       (wasm/let [i 0 n 0 x 0 y 0]
         (wasm/set! n (wasm/i32-load a))
         (wasm/when (wasm/<u (wasm/i32-load b) n) (wasm/set! n (wasm/i32-load b)))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! x (wasm/i32-load8-u (wasm/+ (wasm/+ a 8) i)))
           (wasm/set! y (wasm/i32-load8-u (wasm/+ (wasm/+ b 8) i)))
           (wasm/when (wasm/not= x y) (wasm/return (wasm/<u x y)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (wasm/<u (wasm/i32-load a) (wasm/i32-load b))))
     ;; a map's entries or a set's elements, each part's bytes in its own builder, sorted, appended length-prefixed
     (wasm/defn- ec_kb_unordered [b x]
       (wasm/let [es 0 n 0 i 0 j 0 arr 0 k 0 t 0 e 0]
         (wasm/set! es (ec_entries x))
         (wasm/set! n (vec_count es))
         (wasm/set! b (ec_kb_u32 b n))
         (wasm/set! arr (alloc_block (size_to_class (wasm/+ 4 (wasm/shl n 2)))))
         (wasm/when (wasm/< arr 0) (wasm/unreachable))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! e (vec_nth_off es i))
           (wasm/if (ec_hsetp x)
             (wasm/set! k (ec_kb_of e))
             (wasm/set! k (ec_kb_part (ec_kb_part (ec_kb_new 32) (vec_nth_off e 0)) (vec_nth_off e 1))))
           ;; insertion into the sorted prefix
           (wasm/set! j i)
           (wasm/block dj (wasm/loop lj
             (wasm/br-if dj (wasm/zero? j))
             (wasm/set! t (wasm/i32-load (wasm/+ arr (wasm/shl (wasm/- j 1) 2))))
             (wasm/br-if dj (wasm/zero? (ec_kb_lt k t)))
             (wasm/i32-store (wasm/+ arr (wasm/shl j 2)) t)
             (wasm/set! j (wasm/- j 1))
             (wasm/br lj)))
           (wasm/i32-store (wasm/+ arr (wasm/shl j 2)) k)
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (wasm/set! i 0)
         (wasm/block d2 (wasm/loop l2 (wasm/br-if d2 (wasm/>=u i n))
           (wasm/set! k (wasm/i32-load (wasm/+ arr (wasm/shl i 2))))
           (wasm/set! b (ec_kb_mem (ec_kb_u32 b (wasm/i32-load k)) (wasm/+ k 8) (wasm/i32-load k)))
           (wasm/drop (free_block_off k))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l2)))
         (wasm/drop (free_block_off arr))
         b))
     (wasm/defn- ec_kb_into [b x]   ;; x's canonical key bytes appended
       (wasm/let [v 0 i 0 n 0 d :- :f64 0 bits :- :i64 0]
         (wasm/when (wasm/bit-or (wasm/bit-or (ec_stringp x) (ec_keywordp x)) (ec_symbolp x))
           (wasm/set! b (ec_kb_byte b (wasm/if :- :i32 (ec_stringp x) 1 (wasm/if :- :i32 (ec_keywordp x) 2 3))))
           (wasm/return (ec_kb_mem b (wasm/+ x 24) (ec_tlen x))))
         (wasm/when (ec_nilp x) (wasm/return (ec_kb_byte b 5)))
         (wasm/when (ec_uuidp_raw x)
           (wasm/set! v (wasm/i32-load (wasm/+ x 4)))
           (wasm/return (ec_kb_mem (ec_kb_byte b 13) (wasm/+ v 24) (ec_tlen v))))
         (wasm/when (ec_boolp x) (wasm/return (ec_kb_byte b (wasm/if :- :i32 (ec_truthy x) 6 7))))
         (wasm/when (ec_charp x) (wasm/return (ec_kb_u32 (ec_kb_byte b 8) (wasm/i32-load (wasm/+ x 20)))))
         (wasm/when (ec_dblp x)
           (wasm/set! d (ec_f64v x))
           (wasm/set! bits (wasm/if :- :i64 (wasm/not= d d) (wasm/i64-const "0x7ff8000000000000") (wasm/i64-reinterpret-f64 d)))
           (wasm/return (ec_kb_u64 (ec_kb_byte b 9) bits)))
         (wasm/when (wasm/zero? (ec_nkind x)) (wasm/return (ec_kb_u64 (ec_kb_byte b 4) (ec_lng_v x))))
         (wasm/when (ec_sequentialp x)
           (wasm/set! v (ec_elems x))
           (wasm/set! n (vec_count v))
           (wasm/set! b (ec_kb_u32 (ec_kb_byte b 10) n))
           (wasm/block dl (wasm/loop ll (wasm/br-if dl (wasm/>=u i n))
             (wasm/set! b (ec_kb_part b (vec_nth_off v i))) (wasm/set! i (wasm/+ i 1)) (wasm/br ll)))
           (wasm/return b))
         (wasm/when (ec_mapp x) (wasm/return (ec_kb_unordered (ec_kb_byte b 11) x)))
         (wasm/when (ec_hsetp x) (wasm/return (ec_kb_unordered (ec_kb_byte b 12) x)))
         (wasm/unreachable)))
     (wasm/defn- ec_kb_of [x] (ec_kb_into (ec_kb_new 32) x))
     ;; the entry slot of key k in the map or set m — its value (a map's [k v] pair, a set's element) — or 0
     (wasm/defn- ec_hm_pair [m k]
       (wasm/let [kb 0 h 0 out 0 found 0 r 0]
         (wasm/set! kb (ec_kb_of k))
         (wasm/set! h (alloc_block 3))
         (wasm/set! out (alloc_block 3))
         (wasm/when (wasm/bit-or (wasm/< h 0) (wasm/< out 0)) (wasm/unreachable))
         (xxh3_128 (wasm/+ kb 8) (wasm/i32-load kb) h)
         (wasm/set! found (hm_get m h (wasm/+ kb 8) (wasm/i32-load kb) out))
         (wasm/when found (wasm/set! r (eve_slot_child (wasm/i32-load out))))
         (wasm/drop (free_block_off kb)) (wasm/drop (free_block_off h)) (wasm/drop (free_block_off out))
         r))
     ;; m with key k's entry holding the value block val; a set root keeps its flag
     (wasm/defn- ec_hm_put [m k val]
       (wasm/let [kb 0 h 0 x 0 added 0 r 0 s 0]
         (wasm/set! s (ec_hsetp m))
         (wasm/set! kb (ec_kb_of k))
         (wasm/set! h (alloc_block 3))
         (wasm/set! added (alloc_block 3))
         (wasm/set! x (alloc_block (size_to_class (wasm/global-get EXTCID_CORE))))
         (wasm/when (wasm/bit-or (wasm/bit-or (wasm/< h 0) (wasm/< added 0)) (wasm/< x 0)) (wasm/unreachable))
         (write_extcid_local x val)
         (xxh3_128 (wasm/+ kb 8) (wasm/i32-load kb) h)
         (wasm/set! r (hm_assoc m h (wasm/+ kb 8) (wasm/i32-load kb) x (wasm/global-get EXTCID_CORE) added))
         (wasm/drop (free_block_off kb)) (wasm/drop (free_block_off h)) (wasm/drop (free_block_off added))
         (wasm/drop (free_block_off x))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/when s (wasm/drop (hm_set_flag r 1)))
         r))
     (wasm/defn- ec_hm_del [m k]   ;; m without key k's entry (a set root keeps its flag)
       (wasm/let [kb 0 h 0 rm 0 r 0 s 0]
         (wasm/set! s (ec_hsetp m))
         (wasm/set! kb (ec_kb_of k))
         (wasm/set! h (alloc_block 3))
         (wasm/set! rm (alloc_block 3))
         (wasm/when (wasm/bit-or (wasm/< h 0) (wasm/< rm 0)) (wasm/unreachable))
         (xxh3_128 (wasm/+ kb 8) (wasm/i32-load kb) h)
         (wasm/set! r (hm_dissoc m h (wasm/+ kb 8) (wasm/i32-load kb) rm))
         (wasm/drop (free_block_off kb)) (wasm/drop (free_block_off h)) (wasm/drop (free_block_off rm))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/when s (wasm/drop (hm_set_flag r 1)))
         r))
     (wasm/defn- ec_hm_assoc [m k v] (ec_hm_put m k (ec_vpush (ec_vpush (ec_vfresh) k) v)))
     (wasm/defn- ec_hm_new [] (wasm/let [m 0] (wasm/set! m (hm_create)) (wasm/when (wasm/< m 0) (wasm/unreachable)) m))
     (wasm/defn ec_hs_new [] (hm_set_flag (ec_hm_new) 1))
     (wasm/defn- ec_hs_conj [s x] (ec_hm_put s x x))
     (wasm/defn ec_assoc3 [m k v]
       (wasm/when (ec_nilp m) (wasm/return (ec_hm_assoc (ec_hm_new) k v)))
       (wasm/when (ec_mapp m) (wasm/return (ec_hm_assoc m k v)))
       (ec_update_at m k v))
     (wasm/defn ec_dissoc2 [m k]
       (wasm/when (ec_nilp m) (wasm/return m))
       (wasm/when (wasm/zero? (ec_mapp m)) (wasm/unreachable))
       (ec_hm_del m k))
     (wasm/defn ec_disj2 [s x]
       (wasm/when (ec_nilp s) (wasm/return s))
       (wasm/when (wasm/zero? (ec_hsetp s)) (wasm/unreachable))
       (ec_hm_del s x))
     (wasm/defn ec_get3 [m k nf]
       (wasm/let [p 0]
         (wasm/when (ec_nilp m) (wasm/return nf))
         (wasm/when (ec_maprootp m)
           (wasm/set! p (ec_hm_pair m k))
           (wasm/when (wasm/zero? p) (wasm/return nf))
           (wasm/return (wasm/if :- :i32 (ec_hsetp m) p (vec_nth_off p 1))))
         (wasm/when (wasm/bit-or (ec_vecp m) (ec_stringp m))
           (wasm/when (wasm/zero? (ec_numberp_raw k)) (wasm/return nf))
           (wasm/when (ec_dblp k) (wasm/return nf))
           (wasm/return (ec_nth3 m k nf)))
         nf))
     (wasm/defn ec_get2 [m k] (ec_get3 m k (ec_box_nil 0)))
     (wasm/defn ec_containsp [m k]   ;; (contains? m k): a map's or a set's key, a vector's or a string's index
       (wasm/let [i :- :i64 0]
         (wasm/when (ec_nilp m) (wasm/return (ec_box_bool 0)))
         (wasm/when (ec_maprootp m) (wasm/return (ec_box_bool (wasm/not= (ec_hm_pair m k) 0))))
         (wasm/when (wasm/bit-or (ec_vecp m) (ec_stringp m))
           (wasm/when (wasm/not= (ec_nkind k) 0) (wasm/return (ec_box_bool 0)))
           (wasm/set! i (ec_lng_v k))
           (wasm/return (ec_box_bool (wasm/bit-and (wasm/>= i 0N) (wasm/< i (wasm/i64-extend-i32-u (ec_i32v (ec_count m))))))))
         (wasm/unreachable)))
     (wasm/defn- ec_entries [m] (wasm/let [r 0] (wasm/set! r (hm_vals m)) (wasm/when (wasm/< r 0) (wasm/unreachable)) r))
     (wasm/defn ec_keys [m]   ;; a map's keys as a seq, nil when it has none
       (wasm/let [es 0 r 0 i 0 n 0]
         (wasm/when (ec_nilp m) (wasm/return (ec_box_nil 0)))
         (wasm/when (wasm/zero? (ec_mapp m)) (wasm/unreachable))
         (wasm/when (wasm/zero? (hm_count m)) (wasm/return (ec_box_nil 0)))
         (wasm/set! es (ec_entries m))
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (vec_count es))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (vec_nth_off (vec_nth_off es i) 0))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_vals [m]   ;; a map's values as a seq, nil when it has none
       (wasm/let [es 0 r 0 i 0 n 0]
         (wasm/when (ec_nilp m) (wasm/return (ec_box_nil 0)))
         (wasm/when (wasm/zero? (ec_mapp m)) (wasm/unreachable))
         (wasm/when (wasm/zero? (hm_count m)) (wasm/return (ec_box_nil 0)))
         (wasm/set! es (ec_entries m))
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (vec_count es))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (vec_nth_off (vec_nth_off es i) 1))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_zipmap [ks vs]
       (wasm/let [m 0 a 0 b 0 i 0 n 0]
         (wasm/set! m (ec_hm_new))
         (wasm/set! a (ec_evec ks)) (wasm/set! b (ec_evec vs))
         (wasm/when (wasm/bit-or (ec_nilp a) (ec_nilp b)) (wasm/return m))
         (wasm/set! n (vec_count a))
         (wasm/when (wasm/<u (vec_count b) n) (wasm/set! n (vec_count b)))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! m (ec_hm_assoc m (vec_nth_off a i) (vec_nth_off b i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         m))
     (wasm/defn ec_group_by [f coll]
       (wasm/let [m 0 s 0 i 0 n 0 x 0 k 0 p 0]
         (wasm/set! m (ec_hm_new))
         (wasm/set! s (ec_evec coll))
         (wasm/when (ec_nilp s) (wasm/return m))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! x (vec_nth_off s i))
           (wasm/set! k (ec_apply1 f x))
           (wasm/set! p (ec_hm_pair m k))
           (wasm/set! m (ec_hm_assoc m k (wasm/if :- :i32 p (ec_vconj (vec_nth_off p 1) x) (ec_vpush (ec_vfresh) x))))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         m))
     ;; (set coll) / (hash-set …): a set of the elements
     (wasm/defn ec_set1 [coll]
       (wasm/let [s 0 v 0 i 0 n 0]
         (wasm/when (ec_hsetp coll) (wasm/return coll))
         (wasm/set! s (ec_hs_new))
         (wasm/set! v (ec_elems coll))
         (wasm/set! n (vec_count v))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! s (ec_hs_conj s (vec_nth_off v i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         s))
     (wasm/defn ec_hash_set0 [] (ec_hs_new))
     (wasm/defn ec_hash_set1 [a] (ec_hs_conj (ec_hs_new) a))
     (wasm/defn ec_hash_set2 [a b] (ec_hs_conj (ec_hs_conj (ec_hs_new) a) b))
     (wasm/defn ec_hash_set3 [a b c] (ec_hs_conj (ec_hs_conj (ec_hs_conj (ec_hs_new) a) b) c))

     ;; ── the sequence fns, over any collection: a VSEQ of what they answer, realized at once — or, over a LAZY, a
     ;; CONS or an ITER, a LAZY (map, filter, concat: the SEQS note above) ────────────────────────────────────────
     (wasm/defn- ec_vconj [v x] (wasm/let [r 0] (wasm/set! r (vec_conj_off v x)) (wasm/when (wasm/< r 0) (wasm/unreachable)) r))
     ;; (conj c x): a vector's at its end, a map's entry [k v], a set's element, a list's or a seq's at its front (nil's:
     ;; the list (x))
     (wasm/defn ec_conj [c x]
       (wasm/when (ec_nilp c) (wasm/return (ec_lst_cons (ec_lst_new) x)))
       (wasm/when (ec_vecp c) (wasm/return (ec_vconj c x)))
       (wasm/when (ec_mapp c) (wasm/return (ec_hm_assoc c (ec_nth x (ec_box_i32 0)) (ec_nth x (ec_box_i32 1)))))
       (wasm/when (ec_hsetp c) (wasm/return (ec_hs_conj c x)))
       (wasm/when (ec_listp c) (wasm/return (ec_lst_cons c x)))
       (wasm/when (ec_seqkp c) (wasm/return (ec_cons_new x c)))
       (wasm/unreachable))
     (wasm/defn ec_conj3 [c x y] (ec_conj (ec_conj c x) y))
     ;; transient / conj! / persistent! over a vector: the transient is a fresh root eve-core owns (conj! is linear)
     (wasm/defn ec_transient [v]
       (wasm/let [r 0 i 0 n 0]
         (wasm/when (wasm/zero? (ec_vecp v)) (wasm/unreachable))
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (vec_count v))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (vec_nth_off v i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))
     (wasm/defn ec_conj_b [t x] (ec_vpush t x))
     (wasm/defn ec_persistent_b [t] t)
     (wasm/defn- ec_map_vec [f coll]   ;; mapv's vector
       (wasm/let [s 0 r 0 i 0 n 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems coll))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (ec_apply1 f (vec_nth_off s i)))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))
     (wasm/defn ec_map2 [f coll]
       (wasm/when (ec_lazyk coll) (wasm/return (ec_lazy_new 1 f coll)))
       (ec_vs (ec_map_vec f coll)))
     (wasm/defn ec_mapv1 [f coll] (ec_map_vec f coll))
     (wasm/defn ec_map_indexed [f coll]
       (wasm/let [s 0 r 0 i 0 n 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems coll))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (ec_apply2 f (ec_box_i32 i) (vec_nth_off s i)))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_filter [p coll]
       (wasm/let [s 0 r 0 i 0 n 0 x 0]
         (wasm/when (ec_lazyk coll) (wasm/return (ec_lazy_new 2 p coll)))
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems coll))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! x (vec_nth_off s i))
           (wasm/when (ec_truthy (ec_apply1 p x)) (wasm/set! r (ec_vpush r x)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn- ec_append [r coll]   ;; coll's elements pushed onto r (a root eve-core owns)
       (wasm/let [s 0 i 0 n 0]
         (wasm/set! s (ec_elems coll))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (vec_nth_off s i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))
     (wasm/defn ec_concat2 [a b]
       (wasm/when (wasm/bit-or (ec_lazyk a) (ec_lazyk b)) (wasm/return (ec_lazy_new 6 a b)))
       (ec_vs (ec_append (ec_append (ec_vfresh) a) b)))
     (wasm/defn ec_concat4 [a b c d] (ec_concat2 a (ec_concat2 b (ec_concat2 c d))))
     (wasm/defn- ec_concat_coll [cs]   ;; (apply concat cs)
       (wasm/let [s 0 r 0 i 0 n 0 x 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems cs))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! x (vec_nth_off s i))
           (wasm/when (ec_lazyk x)   ;; a lazy part: the rest concatenated lazily
             (wasm/return (ec_concat2 (ec_vs r) (ec_concat2 x (ec_concat_coll (ec_vseq_new s (wasm/+ i 1)))))))
           (wasm/set! r (ec_append r x)) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_reverse [coll]   ;; a list (Clojure's reverse is (reduce conj () coll))
       (wasm/let [s 0 r 0 i 0 n 0]
         (wasm/set! r (ec_lst_new))
         (wasm/set! s (ec_elems coll))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! r (ec_lst_cons r (vec_nth_off s i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))
     (wasm/defn ec_repeat [k x]
       (wasm/let [r 0 n :- :i64 0 i :- :i64 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (ec_lng k))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>= i n))
           (wasm/set! r (ec_vpush r x)) (wasm/set! i (wasm/+ i 1N)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn- ec_slice [s from to]   ;; a fresh vector of s's elements [from, to)
       (wasm/let [r 0 i 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! i from)
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i to))
           (wasm/set! r (ec_vpush r (vec_nth_off s i))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))
     (wasm/defn ec_subvec3 [v a b]
       (wasm/let [x 0 y 0]
         (wasm/when (wasm/zero? (ec_vecp v)) (wasm/unreachable))
         (wasm/set! x (wasm/i32-wrap-i64 (ec_lng a))) (wasm/set! y (wasm/i32-wrap-i64 (ec_lng b)))
         (wasm/when (wasm/bit-or (wasm/bit-or (wasm/< x 0) (wasm/> y (vec_count v))) (wasm/> x y)) (wasm/unreachable))
         (ec_slice v x y)))
     (wasm/defn ec_subvec2 [v a] (ec_subvec3 v a (ec_box_i32 (vec_count v))))
     (wasm/defn- ec_partition_by [k coll all]   ;; (partition k coll) / (partition-all k coll): a seq of seqs
       (wasm/let [s 0 r 0 i 0 n 0 m 0 e 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems coll))
         (wasm/set! m (wasm/i32-wrap-i64 (ec_lng k)))
         (wasm/when (wasm/<= m 0) (wasm/unreachable))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! e (wasm/+ i m))
           (wasm/when (wasm/>u e n)
             (wasm/br-if d (wasm/zero? all))
             (wasm/set! e n))
           (wasm/set! r (ec_vpush r (ec_vs (ec_slice s i e))))
           (wasm/set! i e) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_partition [k coll] (ec_partition_by k coll 0))
     (wasm/defn ec_partition_all [k coll] (ec_partition_by k coll 1))
     ;; (sort coll): a stable insertion sort over a fresh vector, its seq
     (wasm/defn ec_sort [coll]
       (wasm/let [r 0 i 0 j 0 n 0 x 0]
         (wasm/set! r (ec_transient (ec_elems coll)))
         (wasm/set! n (vec_count r))
         (wasm/set! i 1)
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! x (vec_nth_off r i))
           (wasm/set! j i)
           (wasm/block dj (wasm/loop lj
             (wasm/br-if dj (wasm/zero? j))
             (wasm/br-if dj (wasm/<= (ec_compare (vec_nth_off r (wasm/- j 1)) x) 0))
             (wasm/set! r (ec_update_at r (ec_box_i32 j) (vec_nth_off r (wasm/- j 1))))
             (wasm/set! j (wasm/- j 1))
             (wasm/br lj)))
           (wasm/set! r (ec_update_at r (ec_box_i32 j) x))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     ;; (assoc v k x) on a vector — ec_update4's staging (vec_assoc_n over an ExtCID it copies)
     (wasm/defn- ec_update_at [m k v]
       (wasm/let [i 0 n 0 s 0 r 0]
         (wasm/when (wasm/zero? (ec_vecp m)) (wasm/unreachable))
         (wasm/set! i (wasm/i32-wrap-i64 (ec_lng k)))
         (wasm/set! n (vec_count m))
         (wasm/when (wasm/bit-or (wasm/< i 0) (wasm/> i n)) (wasm/unreachable))
         (wasm/when (wasm/= i n) (wasm/return (ec_vconj m v)))
         (wasm/set! s (alloc_block (size_to_class (wasm/global-get EXTCID_CORE))))   ;; one 64-B slot
         (wasm/when (wasm/< s 0) (wasm/unreachable))
         (slot_store s v)
         (wasm/set! r (vec_assoc_n m i s))
         (wasm/drop (free_block_off s))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         r))

     ;; ── core fns taken as values (the generator's core-fn-table: a leaf naming one, held as data) and apply ─────
     ;; A CORE-FN VALUE: +0 the type word EC_CFN ("ecfn"), +4 its id. ec_apply<k> calls it by arity (an arity the fn
     ;; has not traps); a keyword called as a fn is a lookup (Clojure's (:k m) / (:k m nf)).
     (wasm/global EC_CFN 1852204901)   ;; 0x6e666765 "egfn"
     (wasm/defn ec_cfn [id]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 8)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_CFN)) (wasm/i32-store (wasm/+ r 4) id)
         r))
     (wasm/defn- ec_cfnp [f]
       (wasm/when (wasm/zero? (ec_blockp f 8)) (wasm/return 0))
       (wasm/= (wasm/i32-load f) (wasm/global-get EC_CFN)))
     (wasm/defn- ec_cfn_call0 [id]
       (wasm/when (wasm/= id 1) (wasm/return (ec_tb_done (ec_tb_new 0))))
       (wasm/when (wasm/= id 17) (wasm/return (ec_lst_new)))
       (wasm/when (wasm/bit-or (wasm/= id 18) (wasm/= id 3)) (wasm/return (ec_vfresh)))
       (wasm/when (wasm/= id 7) (wasm/return (ec_box_i32 0)))
       (wasm/when (wasm/= id 10) (wasm/return (ec_box_i32 1)))
       (wasm/unreachable))
     (wasm/defn- ec_cfn_call1 [id a]
       (wasm/when (wasm/= id 1) (wasm/return (ec_str1 a)))
       (wasm/when (wasm/= id 6) (wasm/return (ec_count a)))
       (wasm/when (wasm/bit-or (wasm/= id 12) (wasm/= id 3)) (wasm/return a))   ;; identity · (conj coll)
       (wasm/when (wasm/= id 13) (wasm/return (ec_vec a)))
       (wasm/when (wasm/= id 14) (wasm/return (ec_first a)))
       (wasm/when (wasm/= id 15) (wasm/return (ec_second a)))
       (wasm/when (wasm/= id 16) (wasm/return (ec_num_neg1 a)))
       (wasm/when (wasm/= id 7) (wasm/return a))
       (wasm/when (wasm/= id 17) (wasm/return (ec_list1 a)))
       (wasm/when (wasm/= id 18) (wasm/return (ec_vpush (ec_vfresh) a)))
       (wasm/when (wasm/= id 19) (wasm/return (ec_num_inc a)))
       (wasm/when (wasm/= id 20) (wasm/return (ec_num_dec a)))
       (wasm/when (wasm/= id 21) (wasm/return (ec_oddp a)))
       (wasm/when (wasm/= id 22) (wasm/return (ec_evenp a)))
       (wasm/when (wasm/= id 23) (wasm/return (ec_rest a)))
       (wasm/when (wasm/= id 24) (wasm/return (ec_next a)))
       (wasm/when (wasm/= id 25) (wasm/return (ec_seq a)))
       (wasm/unreachable))
     (wasm/defn- ec_cfn_call2 [id a b]
       (wasm/when (wasm/= id 1) (wasm/return (ec_str2 a b)))
       (wasm/when (wasm/= id 2) (wasm/return (ec_concat2 a b)))
       (wasm/when (wasm/= id 3) (wasm/return (ec_conj a b)))
       (wasm/when (wasm/= id 4) (wasm/return (ec_into a b)))
       (wasm/when (wasm/= id 5) (wasm/return (ec_map2 a b)))
       (wasm/when (wasm/= id 7) (wasm/return (ec_num_add a b)))
       (wasm/when (wasm/= id 8) (wasm/return (ec_equals a b)))
       (wasm/when (wasm/= id 9) (wasm/return (ec_num_lt a b)))
       (wasm/when (wasm/= id 26) (wasm/return (ec_num_gt a b)))
       (wasm/when (wasm/= id 10) (wasm/return (ec_num_mul a b)))
       (wasm/when (wasm/= id 11) (wasm/return (ec_num_quot a b)))
       (wasm/when (wasm/= id 16) (wasm/return (ec_num_sub a b)))
       (wasm/when (wasm/= id 17) (wasm/return (ec_list2 a b)))
       (wasm/when (wasm/= id 18) (wasm/return (ec_vpush (ec_vpush (ec_vfresh) a) b)))
       (wasm/unreachable))
     (wasm/defn- ec_cfn_call3 [id a b c]
       (wasm/when (wasm/= id 1) (wasm/return (ec_str3 a b c)))
       (wasm/when (wasm/= id 2) (wasm/return (ec_concat2 a (ec_concat2 b c))))
       (wasm/when (wasm/= id 17) (wasm/return (ec_list3 a b c)))
       (wasm/when (wasm/= id 5) (wasm/return (ec_mapv2 a b c)))
       (wasm/when (wasm/= id 7) (wasm/return (ec_num_add3 a b c)))
       (wasm/unreachable))
     ;; (apply f coll): a core fn over all of coll (str and concat at any count; + and the rest by count), a closure by
     ;; count (0…3 args: ec_dispatch<k>)
     (wasm/defn ec_apply_coll [f coll]
       (wasm/let [s 0 n 0]
         (wasm/when (ec_vfnp f) (wasm/return (ec_vfn_apply f (ec_elems coll))))   ;; a variadic fn: any count
         (wasm/when (ec_cfnp f)
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ f 4)) 1) (wasm/return (ec_str_coll coll)))
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ f 4)) 2) (wasm/return (ec_concat_coll coll)))
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ f 4)) 18) (wasm/return (ec_append (ec_vfresh) coll)))
           (wasm/when (wasm/= (wasm/i32-load (wasm/+ f 4)) 17) (wasm/return (ec_lst_of (ec_elems coll)))))
         (wasm/set! s (ec_evec coll))
         (wasm/set! n (wasm/if :- :i32 (ec_nilp s) 0 (vec_count s)))
         (wasm/when (wasm/= n 0) (wasm/return (ec_apply0 f)))
         (wasm/when (wasm/= n 1) (wasm/return (ec_apply1 f (vec_nth_off s 0))))
         (wasm/when (wasm/= n 2) (wasm/return (ec_apply2 f (vec_nth_off s 0) (vec_nth_off s 1))))
         (wasm/when (wasm/= n 3) (wasm/return (ec_apply3 f (vec_nth_off s 0) (vec_nth_off s 1) (vec_nth_off s 2))))
         (wasm/unreachable)))
     ;; the codec's crypto adapter on the kernel host (eve/adapters/crypto: each host its digests) — the kernel's own
     ;; sha256 and xxh3_128 over a byte vector, the digest a vector of 0…255 (xxh3_128 big-endian, hi then lo)
     (wasm/defn- ec_bytes_buf [v]   ;; a fresh block holding v's bytes (≤ 10240), @+0 their count, @+4… the bytes
       (wasm/let [b 0 n 0 i 0]
         (wasm/set! v (ec_elems v))
         (wasm/set! n (vec_count v))
         (wasm/set! b (alloc_block (size_to_class (wasm/+ 8 n))))
         (wasm/when (wasm/< b 0) (wasm/unreachable))
         (wasm/i32-store b n)
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/i32-store8 (wasm/+ (wasm/+ b 4) i) (wasm/i32-wrap-i64 (ec_lng (vec_nth_off v i))))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         b))
     (wasm/defn- ec_digest [b out k]   ;; the k digest bytes at out as a vector; the staging blocks freed
       (wasm/let [r 0 i 0]
         (wasm/set! r (ec_vfresh))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i k))
           (wasm/set! r (ec_vpush r (ec_box_i32 (wasm/i32-load8-u (wasm/+ out i))))) (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (wasm/drop (free_block_off b)) (wasm/drop (free_block_off out))
         r))
     (wasm/defn ec_crypto_sha256 [v]
       (wasm/let [b 0 out 0]
         (wasm/set! b (ec_bytes_buf v))
         (wasm/set! out (alloc_block (size_to_class 32)))
         (wasm/when (wasm/< out 0) (wasm/unreachable))
         (sha256 (wasm/+ b 4) (wasm/i32-load b) out)
         (ec_digest b out 32)))
     (wasm/defn ec_crypto_xxh3_128 [v]
       (wasm/let [b 0 out 0]
         (wasm/set! b (ec_bytes_buf v))
         (wasm/set! out (alloc_block (size_to_class 16)))
         (wasm/when (wasm/< out 0) (wasm/unreachable))
         (xxh3_128 (wasm/+ b 4) (wasm/i32-load b) out)
         (ec_digest b out 16)))

     ;; ══ KE-1 · the names KE-0 measured eve's resident code calling (ARCHITECTURE §10.1.4, claude/KE0-closed-subset):
     ;; number rows, predicates, string arities, arrays, collection fns, host exceptions — each as Clojure answers it ══

     ;; ── numbers ──────────────────────────────────────────────────────────────────────────────────────────────
     (wasm/defn ec_not_equals [a b] (ec_box_bool (wasm/zero? (ec_eqv a b))))
     ;; (int x): RT.intCast — a char its code, an integer in int's range, a double truncated (NaN 0); past int's range
     ;; the JVM throws (IllegalArgumentException) and this traps
     (wasm/defn ec_num_int [x]
       (wasm/let [v :- :i64 0 d :- :f64 0]
         (wasm/when (ec_charp x) (wasm/return (ec_box_i32 (wasm/i32-load (wasm/+ x 20)))))
         (wasm/when (ec_dblp x)
           (wasm/set! d (ec_f64v x))
           (wasm/when (wasm/bit-or (wasm/< d (wasm/f64-const "-2147483648")) (wasm/> d (wasm/f64-const "2147483647")))
             (wasm/unreachable))
           (wasm/return (ec_box_i32 (wasm/i32-trunc-sat-f64-s d))))
         (wasm/set! v (ec_lng x))
         (wasm/when (wasm/not= (wasm/i64-extend-i32-s (wasm/i32-wrap-i64 v)) v) (wasm/unreachable))
         (ec_box_i32 (wasm/i32-wrap-i64 v))))
     ;; (unchecked-int x): Number.intValue — a long's low 32 bits, a double (int)-cast (saturating, NaN 0); a char its code
     (wasm/defn ec_num_uint [x]
       (wasm/when (ec_charp x) (wasm/return (ec_box_i32 (wasm/i32-load (wasm/+ x 20)))))
       (wasm/when (ec_dblp x) (wasm/return (ec_box_i32 (wasm/i32-trunc-sat-f64-s (ec_f64v x)))))
       (ec_box_i32 (wasm/i32-wrap-i64 (ec_lng x))))
     ;; (unchecked-long x): Number.longValue — a double (long)-cast (saturating, NaN 0); a char traps (ClassCastException)
     (wasm/defn ec_num_ulong [x]
       (wasm/when (ec_dblp x) (wasm/return (ec_mk_lng (wasm/i64-trunc-sat-f64-s (ec_f64v x)))))
       (ec_mk_lng (ec_lng x)))
     ;; (unchecked-byte x): Number.byteValue — the low 8 bits, signed (a double through (int) first)
     (wasm/defn ec_num_ubyte [x]
       (ec_box_i32 (wasm/i32-extend8-s (wasm/if :- :i32 (ec_dblp x) (wasm/i32-trunc-sat-f64-s (ec_f64v x)) (wasm/i32-wrap-i64 (ec_lng x))))))
     ;; (unchecked-multiply-int a b): the low 32 bits of the product of two ints (each RT.intCast: past int's range traps)
     (wasm/defn ec_num_umul_int [a b] (ec_box_i32 (wasm/* (ec_i32v (ec_num_int a)) (ec_i32v (ec_num_int b)))))
     ;; (max a b) / (min a b), Numbers': two doubles by Math.max / Math.min (NaN wins, -0.0 below 0.0); else a NaN operand
     ;; wins, and of two equal values the second is the answer
     (wasm/defn- ec_minmax [a b mx]
       (wasm/let [p :- :f64 0 q :- :f64 0 c 0]
         (wasm/when (wasm/bit-and (ec_dblp a) (ec_dblp b))
           (wasm/set! p (ec_f64v a))
           (wasm/set! q (ec_f64v b))
           (wasm/return (ec_dbl (wasm/if :- :f64 mx (wasm/f64-max p q) (wasm/f64-min p q)))))
         (wasm/when (ec_dblp a) (wasm/when (wasm/not= (ec_f64v a) (ec_f64v a)) (wasm/return a)))
         (wasm/when (ec_dblp b) (wasm/when (wasm/not= (ec_f64v b) (ec_f64v b)) (wasm/return b)))
         (wasm/set! c (ec_cmp a b))
         (wasm/if :- :i32 mx (wasm/select a b (wasm/= c 1)) (wasm/select a b (wasm/= c -1)))))
     (wasm/defn ec_num_max [a b] (ec_minmax a b 1))
     (wasm/defn ec_num_min [a b] (ec_minmax a b 0))
     ;; (parse-long s): Long/valueOf's grammar — an optional + or -, then decimal digits, in a long's range — else nil; a
     ;; non-string traps (IllegalArgumentException). The digits are ASCII's (Character.digit would also take the other
     ;; Unicode decimal digits)
     (wasm/defn ec_parse_long [s]
       (wasm/let [n 0 i 0 neg 0 c 0 v :- :i64 0 d :- :i64 0]
         (wasm/when (wasm/zero? (ec_stringp s)) (wasm/unreachable))
         (wasm/set! n (ec_tlen s))
         (wasm/when (wasm/zero? n) (wasm/return (ec_box_nil 0)))
         (wasm/set! c (ec_tbyte s 0))
         (wasm/when (wasm/bit-or (wasm/= c 43) (wasm/= c 45))
           (wasm/set! neg (wasm/= c 45))
           (wasm/set! i 1))
         (wasm/when (wasm/>=u i n) (wasm/return (ec_box_nil 0)))
         ;; accumulated negatively (the least long has no positive twin), each step checked
         (wasm/block d0 (wasm/loop l0 (wasm/br-if d0 (wasm/>=u i n))
           (wasm/set! c (ec_tbyte s i))
           (wasm/when (wasm/bit-or (wasm/<u c 48) (wasm/>u c 57)) (wasm/return (ec_box_nil 0)))
           (wasm/set! d (wasm/i64-extend-i32-u (wasm/- c 48)))
           (wasm/when (wasm/< v -922337203685477580N) (wasm/return (ec_box_nil 0)))
           (wasm/set! v (wasm/* v 10N))
           (wasm/when (wasm/< v (wasm/+ (wasm/i64-const "0x8000000000000000") d)) (wasm/return (ec_box_nil 0)))
           (wasm/set! v (wasm/- v d))
           (wasm/set! i (wasm/+ i 1))
           (wasm/br l0)))
         (wasm/when (wasm/zero? neg)
           (wasm/when (wasm/= v (wasm/i64-const "0x8000000000000000")) (wasm/return (ec_box_nil 0)))
           (wasm/set! v (wasm/- 0N v)))
         (ec_mk_lng v)))
     ;; the variadic + * bit-or: a left fold, as Clojure's (+ a b c …) is (+ (+ a b) c …)
     (wasm/defn ec_num_add5 [a b c d e] (ec_num_add (ec_num_add4 a b c d) e))
     (wasm/defn ec_num_add6 [a b c d e f] (ec_num_add (ec_num_add5 a b c d e) f))
     (wasm/defn ec_num_add7 [a b c d e f g] (ec_num_add (ec_num_add6 a b c d e f) g))
     (wasm/defn ec_num_add8 [a b c d e f g h] (ec_num_add (ec_num_add7 a b c d e f g) h))
     (wasm/defn ec_num_mul3 [a b c] (ec_num_mul (ec_num_mul a b) c))
     (wasm/defn ec_num_mul4 [a b c d] (ec_num_mul (ec_num_mul3 a b c) d))
     (wasm/defn ec_num_mul5 [a b c d e] (ec_num_mul (ec_num_mul4 a b c d) e))
     (wasm/defn ec_num_mul6 [a b c d e f] (ec_num_mul (ec_num_mul5 a b c d e) f))
     (wasm/defn ec_num_bor3 [a b c] (ec_num_bor (ec_num_bor a b) c))
     (wasm/defn ec_num_bor4 [a b c d] (ec_num_bor (ec_num_bor3 a b c) d))
     (wasm/defn ec_num_bor5 [a b c d e] (ec_num_bor (ec_num_bor4 a b c d) e))
     (wasm/defn ec_num_bor6 [a b c d e f] (ec_num_bor (ec_num_bor5 a b c d e) f))
     (wasm/defn ec_num_bor7 [a b c d e f g] (ec_num_bor (ec_num_bor6 a b c d e f) g))
     (wasm/defn ec_num_bor8 [a b c d e f g h] (ec_num_bor (ec_num_bor7 a b c d e f g) h))
     ;; the UTF-16 units of the UTF-8 bytes [i, n) of the text x
     (wasm/defn- ec_u16_len [x i n]
       (wasm/let [u 0 c 0]
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! c (ec_cp_at x i))
           (wasm/set! u (wasm/+ u (wasm/if :- :i32 (wasm/>=u (wasm/bit-and c 2097151) 65536) 2 1)))
           (wasm/set! i (wasm/+ i (wasm/shr-u c 24)))
           (wasm/br l)))
         u))
     ;; String.compareTo of the texts a[ai, an) and b[bi, bn) (their UTF-8 bytes read as UTF-16 units): the first
     ;; differing unit's difference, else the difference of their lengths
     (wasm/defn- ec_u16_cmp [a ai an b bi bn]
       (wasm/let [ca 0 cb 0 pa 0 pb 0 ua 0 ub 0]
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/bit-or (wasm/>=u ai an) (wasm/>=u bi bn)))
           (wasm/set! ca (ec_cp_at a ai))
           (wasm/set! cb (ec_cp_at b bi))
           (wasm/set! pa (wasm/bit-and ca 2097151))
           (wasm/set! pb (wasm/bit-and cb 2097151))
           (wasm/when (wasm/not= pa pb)
             ;; each one's first unit (a supplementary code point's high surrogate)
             (wasm/set! ua (wasm/if :- :i32 (wasm/>=u pa 65536) (wasm/+ 55296 (wasm/shr-u (wasm/- pa 65536) 10)) pa))
             (wasm/set! ub (wasm/if :- :i32 (wasm/>=u pb 65536) (wasm/+ 55296 (wasm/shr-u (wasm/- pb 65536) 10)) pb))
             (wasm/when (wasm/not= ua ub) (wasm/return (wasm/- ua ub)))
             ;; one high surrogate: the low ones differ
             (wasm/return (wasm/- (wasm/bit-and (wasm/- pa 65536) 1023) (wasm/bit-and (wasm/- pb 65536) 1023))))
           (wasm/set! ai (wasm/+ ai (wasm/shr-u ca 24)))
           (wasm/set! bi (wasm/+ bi (wasm/shr-u cb 24)))
           (wasm/br l)))
         (wasm/- (ec_u16_len a ai an) (ec_u16_len b bi bn))))
     ;; (compare a b), clojure.lang.Util.compare: the same value 0; nil first; numbers by value (Numbers.compare: -1 / 0 /
     ;; 1, an unordered pair 0); strings by String.compareTo; keywords and symbols by namespace (none first), then name,
     ;; each String.compareTo; chars by their difference; booleans false first; vectors by length, then element-wise;
     ;; any other pair traps (ClassCastException)
     (wasm/defn- ec_compare [a b]
       (wasm/let [c 0 i 0 n 0 sa 0 sb 0]
         (wasm/when (wasm/= a b) (wasm/return 0))
         (wasm/when (ec_nilp a) (wasm/return (wasm/if :- :i32 (ec_nilp b) 0 -1)))
         (wasm/when (ec_nilp b) (wasm/return 1))
         (wasm/when (wasm/bit-and (ec_numberp_raw a) (ec_numberp_raw b))
           (wasm/set! c (ec_cmp a b))
           (wasm/return (wasm/select 0 c (wasm/= c 2))))
         (wasm/when (wasm/bit-and (ec_stringp a) (ec_stringp b)) (wasm/return (ec_u16_cmp a 0 (ec_tlen a) b 0 (ec_tlen b))))
         (wasm/when (wasm/bit-or (wasm/bit-and (ec_keywordp a) (ec_keywordp b)) (wasm/bit-and (ec_symbolp a) (ec_symbolp b)))
           (wasm/set! sa (ec_slash a))
           (wasm/set! sb (ec_slash b))
           (wasm/when (wasm/bit-and (wasm/zero? sa) (wasm/not= sb 0)) (wasm/return -1))
           (wasm/when (wasm/bit-and (wasm/not= sa 0) (wasm/zero? sb)) (wasm/return 1))
           (wasm/when sa
             (wasm/set! c (ec_u16_cmp a 1 sa b 1 sb))
             (wasm/when c (wasm/return c)))
           (wasm/return (ec_u16_cmp a (wasm/if :- :i32 sa (wasm/+ sa 1) 1) (ec_tlen a) b (wasm/if :- :i32 sb (wasm/+ sb 1) 1) (ec_tlen b))))
         (wasm/when (wasm/bit-and (ec_charp a) (ec_charp b))
           (wasm/return (wasm/- (wasm/i32-load (wasm/+ a 20)) (wasm/i32-load (wasm/+ b 20)))))
         (wasm/when (wasm/bit-and (ec_boolp a) (ec_boolp b))
           (wasm/return (wasm/if :- :i32 (wasm/= (ec_truthy a) (ec_truthy b)) 0 (wasm/if :- :i32 (ec_truthy a) 1 -1))))
         (wasm/when (wasm/bit-and (ec_vecp a) (ec_vecp b))
           (wasm/when (wasm/<u (vec_count a) (vec_count b)) (wasm/return -1))
           (wasm/when (wasm/>u (vec_count a) (vec_count b)) (wasm/return 1))
           (wasm/set! n (vec_count a))
           (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
             (wasm/set! c (ec_compare (vec_nth_off a i) (vec_nth_off b i)))
             (wasm/when c (wasm/return c))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
           (wasm/return 0))
         (wasm/unreachable)))
     (wasm/defn ec_compare_v [a b] (ec_box_i32 (ec_compare a b)))

     ;; ── predicates ───────────────────────────────────────────────────────────────────────────────────────────
     (wasm/defn ec_nilp_v [x] (ec_box_bool (ec_nilp x)))
     (wasm/defn ec_somep [x] (ec_box_bool (wasm/zero? (ec_nilp x))))
     (wasm/defn ec_booleanp [x] (ec_box_bool (ec_boolp x)))
     (wasm/defn ec_boolean [x] (ec_box_bool (ec_truthy x)))
     ;; fn?: a closure, a core fn, a variadic fn or one of eve-core's native fns (Clojure's Fn); a keyword, a map, a set
     ;; or a vector is callable (IFn) but no fn?
     (wasm/defn ec_fnp [x]
       (ec_box_bool (wasm/bit-or (wasm/bit-or (ec_clop x) (ec_cfnp x)) (wasm/bit-or (ec_vfnp x) (ec_nfnp x)))))
     ;; a Pattern: eve-core makes no regex, so no value here is one
     (wasm/defn ec_regexp [x] (ec_box_bool 0))
     ;; (every? p coll) / (some p coll), walking the seq (an infinite one ends at the first answer)
     (wasm/defn ec_every [p coll]
       (wasm/let [s 0]
         (wasm/set! s (ec_sq coll))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/zero? s))
           (wasm/when (wasm/zero? (ec_truthy (ec_apply1 p (ec_sq_first s)))) (wasm/return (ec_box_bool 0)))
           (wasm/set! s (ec_sq (ec_sq_more s)))
           (wasm/br l)))
         (ec_box_bool 1)))
     (wasm/defn ec_some [p coll]
       (wasm/let [s 0 r 0]
         (wasm/set! s (ec_sq coll))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/zero? s))
           (wasm/set! r (ec_apply1 p (ec_sq_first s)))
           (wasm/when (ec_truthy r) (wasm/return r))
           (wasm/set! s (ec_sq (ec_sq_more s)))
           (wasm/br l)))
         (ec_box_nil 0)))
     ;; REDUCED: +0 EC_RDC ("erdc"), +4 the value — (reduced x), reduced?, and every reduce here stops at one
     (wasm/global EC_RDC 1667527269)   ;; 0x63647265 "erdc"
     (wasm/defn ec_reduced [x]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 8)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_RDC))
         (wasm/i32-store (wasm/+ r 4) x)
         r))
     (wasm/defn- ec_rdcp [x] (ec_tagp x (wasm/global-get EC_RDC) 8))
     (wasm/defn ec_reducedp [x] (ec_box_bool (ec_rdcp x)))
     ;; UUIDs: +0 EC_UUID ("euid"), +4 its canonical text (36 lowercase hex digits and dashes, a STRING_LEAF) — uuid?, =
     ;; by text, str its text, pr #uuid "…". (VS's own reader makes a {:vs-type "java.util.UUID" :uuid text} map, which
     ;; map? would answer true of; the JVM's UUID is no map, and eve-core's is a block of its own.)
     (wasm/global EC_UUID 1684632933)   ;; 0x64697565 "euid"
     (wasm/defn- ec_uuidp_raw [x] (ec_tagp x (wasm/global-get EC_UUID) 8))
     (wasm/defn ec_uuidp [x] (ec_box_bool (ec_uuidp_raw x)))
     (wasm/defn- ec_hexv [c]   ;; a hex digit's value, or -1
       (wasm/when (wasm/bit-and (wasm/>=u c 48) (wasm/<=u c 57)) (wasm/return (wasm/- c 48)))
       (wasm/when (wasm/bit-and (wasm/>=u c 97) (wasm/<=u c 102)) (wasm/return (wasm/- c 87)))
       (wasm/when (wasm/bit-and (wasm/>=u c 65) (wasm/<=u c 70)) (wasm/return (wasm/- c 55)))
       -1)
     ;; (parse-uuid s): UUID.fromString's reading — at most 36 characters, five dash-separated hex fields (each led by an
     ;; optional +, its value masked to its width: 8 4 4 4 12 digits) — as the canonical lowercase text, else nil
     (wasm/defn ec_parse_uuid [s]
       (wasm/let [n 0 i 0 f 0 st 0 c 0 v :- :i64 0 w 0 t 0 j 0 k 0 any 0]
         (wasm/when (wasm/zero? (ec_stringp s)) (wasm/unreachable))
         (wasm/set! n (ec_tlen s))
         (wasm/when (wasm/>u n 36) (wasm/return (ec_box_nil 0)))
         (wasm/set! t (ec_str_new 36))
         (wasm/block df (wasm/loop lf (wasm/br-if df (wasm/>=u f 5))
           ;; field f: [st, i) up to the next dash (or the end for the last)
           (wasm/set! st i)
           (wasm/block dc (wasm/loop lc (wasm/br-if dc (wasm/>=u i n))
             (wasm/br-if dc (wasm/= (ec_tbyte s i) 45))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lc)))
           (wasm/when (wasm/bit-and (wasm/< f 4) (wasm/>=u i n)) (wasm/return (ec_box_nil 0)))
           (wasm/when (wasm/bit-and (wasm/= f 4) (wasm/<u i n)) (wasm/return (ec_box_nil 0)))
           (wasm/set! w (wasm/select 8 (wasm/select 12 4 (wasm/= f 4)) (wasm/zero? f)))
           (wasm/set! v 0N)
           (wasm/set! j st)
           (wasm/when (wasm/bit-and (wasm/<u j i) (wasm/= (ec_tbyte s j) 43)) (wasm/set! j (wasm/+ j 1)))
           (wasm/set! any 0)
           (wasm/block dd (wasm/loop ld (wasm/br-if dd (wasm/>=u j i))
             (wasm/set! c (ec_hexv (ec_tbyte s j)))
             (wasm/when (wasm/< c 0) (wasm/return (ec_box_nil 0)))
             (wasm/when (wasm/>u (wasm/- i j) 16) (wasm/return (ec_box_nil 0)))   ;; past a long's 16 digits: Long.parseLong refuses
             (wasm/set! v (wasm/bit-or (wasm/shl v 4N) (wasm/i64-extend-i32-u c)))
             (wasm/set! any 1)
             (wasm/set! j (wasm/+ j 1))
             (wasm/br ld)))
           (wasm/when (wasm/zero? any) (wasm/return (ec_box_nil 0)))
           ;; the field's w lowercase digits, its value masked to them
           (wasm/set! j 0)
           (wasm/block dw (wasm/loop lw (wasm/br-if dw (wasm/>=u j w))
             (wasm/set! c (wasm/i32-wrap-i64 (wasm/bit-and (wasm/shr-u v (wasm/i64-extend-i32-u (wasm/shl (wasm/- (wasm/- w j) 1) 2))) 15N)))
             (wasm/i32-store8 (wasm/+ (wasm/+ t 24) k) (wasm/+ c (wasm/select 48 87 (wasm/<u c 10))))
             (wasm/set! k (wasm/+ k 1))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br lw)))
           (wasm/when (wasm/< f 4) (wasm/i32-store8 (wasm/+ (wasm/+ t 24) k) 45) (wasm/set! k (wasm/+ k 1)))
           (wasm/set! i (wasm/+ i 1))
           (wasm/set! f (wasm/+ f 1))
           (wasm/br lf)))
         (ec_uuid_of t)))
     (wasm/defn- ec_uuid_of [t]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 8)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_UUID))
         (wasm/i32-store (wasm/+ r 4) t)
         r))
     ;; (uuid s) — ClojureScript's constructor, which L19's encoding adapter calls with a canonical text: the same reading,
     ;; a text it refuses traps
     (wasm/defn ec_uuid [s]
       (wasm/let [u 0]
         (wasm/set! u (ec_parse_uuid s))
         (wasm/when (ec_nilp u) (wasm/unreachable))
         u))

     ;; ── strings ──────────────────────────────────────────────────────────────────────────────────────────────
     (wasm/defn ec_str4 [a b c d] (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_new 64) a) b) c) d)))
     (wasm/defn ec_str5 [a b c d e] (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_new 64) a) b) c) d) e)))
     (wasm/defn ec_str6 [a b c d e f]
       (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_new 64) a) b) c) d) e) f)))
     (wasm/defn ec_str7 [a b c d e f g]
       (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_new 64) a) b) c) d) e) f) g)))
     (wasm/defn ec_str8 [a b c d e f g h]
       (ec_tb_done (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_val (ec_tb_new 64) a) b) c) d) e) f) g) h)))
     ;; the byte offset of UTF-16 index k of the text x, or -1 when k is past its end or between a surrogate pair's units
     (wasm/defn- ec_u16_off [x k]
       (wasm/let [i 0 n 0 u 0 c 0]
         (wasm/set! n (ec_tlen x))
         (wasm/block d (wasm/loop l
           (wasm/when (wasm/= u k) (wasm/return i))
           (wasm/br-if d (wasm/>=u i n))
           (wasm/br-if d (wasm/>u u k))
           (wasm/set! c (ec_cp_at x i))
           (wasm/set! u (wasm/+ u (wasm/if :- :i32 (wasm/>=u (wasm/bit-and c 2097151) 65536) 2 1)))
           (wasm/set! i (wasm/+ i (wasm/shr-u c 24)))
           (wasm/br l)))
         -1))
     ;; (subs s start) / (subs s start end): String.substring over UTF-16 indices — out of range traps
     ;; (StringIndexOutOfBoundsException), as does an index between a surrogate pair's units (no text holds half a pair)
     (wasm/defn ec_subs3 [s a b]
       (wasm/let [x 0 y 0 i :- :i64 0 j :- :i64 0]
         (wasm/when (wasm/zero? (ec_stringp s)) (wasm/unreachable))
         (wasm/set! i (ec_lng a))
         (wasm/set! j (ec_lng b))
         (wasm/when (wasm/bit-or (wasm/bit-or (wasm/< i 0N) (wasm/> i j)) (wasm/> j 2147483647N)) (wasm/unreachable))
         (wasm/set! x (ec_u16_off s (wasm/i32-wrap-i64 i)))
         (wasm/set! y (ec_u16_off s (wasm/i32-wrap-i64 j)))
         (wasm/when (wasm/bit-or (wasm/< x 0) (wasm/< y 0)) (wasm/unreachable))
         (ec_substr s x y)))
     (wasm/defn ec_subs2 [s a] (ec_subs3 s a (ec_box_i32 (ec_units s))))
     ;; (char x): a char itself, an integer in 0…65535 its char (another value traps: IllegalArgumentException)
     (wasm/defn ec_char [x]
       (wasm/let [v :- :i64 0]
         (wasm/when (ec_charp x) (wasm/return x))
         (wasm/set! v (wasm/if :- :i64 (ec_dblp x) (wasm/i64-trunc-sat-f64-s (ec_f64v x)) (ec_lng x)))
         (wasm/when (wasm/bit-or (wasm/< v 0N) (wasm/> v 65535N)) (wasm/unreachable))
         (ec_char_new (wasm/i32-wrap-i64 v))))
     ;; (clojure.string/replace s match replacement) of a string match (every occurrence, literally; an empty match before
     ;; each character and at the end, as String.replace) or a char match; a pattern traps (eve-core has no regex)
     (wasm/defn ec_str_replace [s m r]
       (wasm/let [b 0 i 0 n 0 k 0 j 0 hit 0 c 0]
         (wasm/when (wasm/zero? (ec_stringp s)) (wasm/unreachable))
         (wasm/when (wasm/bit-and (ec_charp m) (ec_charp r))
           (wasm/set! m (ec_str1_of_char m))
           (wasm/set! r (ec_str1_of_char r)))
         (wasm/when (wasm/zero? (wasm/bit-and (ec_stringp m) (ec_stringp r))) (wasm/unreachable))
         (wasm/set! n (ec_tlen s))
         (wasm/set! k (ec_tlen m))
         (wasm/set! b (ec_tb_new (wasm/+ n 16)))
         (wasm/when (wasm/zero? k)
           (wasm/block d0 (wasm/loop l0
             (wasm/set! b (ec_tb_bytes b r))
             (wasm/br-if d0 (wasm/>=u i n))
             (wasm/set! c (wasm/shr-u (ec_cp_at s i) 24))
             (wasm/set! b (ec_tb_mem b (wasm/+ (wasm/+ s 24) i) c))
             (wasm/set! i (wasm/+ i c))
             (wasm/br l0)))
           (wasm/return (ec_tb_done b)))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! hit (wasm/<=u (wasm/+ i k) n))
           (wasm/set! j 0)
           (wasm/block dj (wasm/loop lj (wasm/br-if dj (wasm/bit-or (wasm/zero? hit) (wasm/>=u j k)))
             (wasm/when (wasm/not= (ec_tbyte s (wasm/+ i j)) (ec_tbyte m j)) (wasm/set! hit 0))
             (wasm/set! j (wasm/+ j 1))
             (wasm/br lj)))
           (wasm/if hit
             (wasm/do (wasm/set! b (ec_tb_bytes b r)) (wasm/set! i (wasm/+ i k)))
             (wasm/do (wasm/set! b (ec_tb_byte b (ec_tbyte s i))) (wasm/set! i (wasm/+ i 1))))
           (wasm/br l)))
         (ec_tb_done b)))
     (wasm/defn- ec_str1_of_char [c] (ec_substr c 0 (ec_tlen c)))   ;; a char's text as a string

     ;; ── arrays: program-runtime's (program_runtime.vs acc_handle / acc_data_new, which ec_aget / ec_alength read) — a
     ;; HANDLE (type word 1111704385 'ACCB' @0, its element kind @12 — 1 a byte — 2 @16, 0 @20, the data block @24, the
     ;; length @28) over a DATA block ('vec ' 1986356000 @0, its fill @16, its capacity @20, a value a slot @24…). A Java
     ;; array is mutable: aset writes the slot in place. A data block past 10,240 B comes from the coalescing class
     ;; (hamt.vs alloc_node), up to 65,535 B: 16,377 elements; a larger array traps ───────────────────────────────
     (wasm/defn- ec_arr_new [n kind]
       (wasm/let [h 0 d 0 sz 0]
         (wasm/when (wasm/< n 0) (wasm/unreachable))   ;; NegativeArraySizeException
         (wasm/set! sz (wasm/+ 24 (wasm/shl n 2)))
         (wasm/set! d (alloc_node (node_class sz) sz))
         (wasm/set! h (alloc_block 3))
         (wasm/when (wasm/bit-or (wasm/< d 0) (wasm/< h 0)) (wasm/unreachable))
         (wasm/i32-store d 1986356000)
         (wasm/i32-store (wasm/+ d 16) n)
         (wasm/i32-store (wasm/+ d 20) n)
         (wasm/i32-store h 1111704385)
         (wasm/i32-store h 0 :offset 4)    ;; value slots (THE RAW ARRAY's class word and length: every handle writes them)
         (wasm/i32-store h 0 :offset 8)
         (wasm/i32-store (wasm/+ h 12) kind)
         (wasm/i32-store (wasm/+ h 16) 2)
         (wasm/i32-store (wasm/+ h 20) 0)
         (wasm/i32-store (wasm/+ h 24) d)
         (wasm/i32-store (wasm/+ h 28) n)
         h))
     ;; (byte-array n) — n zeros — or (byte-array coll), each element's byteValue
     (wasm/defn ec_byte_array [x]
       (wasm/let [h 0 d 0 n 0 i 0 z 0 v 0]
         (wasm/when (wasm/bit-and (ec_numberp_raw x) (wasm/zero? (ec_nkind x)))
           (wasm/set! n (wasm/i32-wrap-i64 (ec_lng x)))
           (wasm/set! h (ec_arr_new n 1))
           (wasm/set! d (wasm/i32-load (wasm/+ h 24)))
           (wasm/set! z (ec_box_i32 0))
           (wasm/block d0 (wasm/loop l0 (wasm/br-if d0 (wasm/>=u i n))
             (wasm/i32-store (wasm/+ (wasm/+ d 24) (wasm/shl i 2)) z) (wasm/set! i (wasm/+ i 1)) (wasm/br l0)))
           (wasm/return h))
         (wasm/set! v (ec_elems x))
         (wasm/set! n (vec_count v))
         (wasm/set! h (ec_arr_new n 1))
         (wasm/set! d (wasm/i32-load (wasm/+ h 24)))
         (wasm/block d1 (wasm/loop l1 (wasm/br-if d1 (wasm/>=u i n))
           (wasm/i32-store (wasm/+ (wasm/+ d 24) (wasm/shl i 2)) (ec_num_ubyte (vec_nth_off v i)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l1)))
         h))
     ;; (aset a i v): v into slot i, in place; answers v (an index out of bounds traps)
     (wasm/defn ec_aset [a k v]
       (wasm/let [i :- :i64 0]
         (wasm/when (wasm/zero? (ec_accp a)) (wasm/unreachable))
         (wasm/set! i (ec_lng k))
         (wasm/when (wasm/bit-or (wasm/< i 0N) (wasm/>= i (wasm/i64-extend-i32-u (ec_acc_len a)))) (wasm/unreachable))
         ;; THE RAW ARRAY: eight bytes — a Long into i64 elements, a real number into f64 ones; another value traps
         (wasm/when (wasm/= (wasm/i32-load a :offset 4) 1)
           (wasm/i64-store (wasm/+ (wasm/+ (wasm/i32-load (wasm/+ a 24)) 24) (wasm/shl (wasm/i32-wrap-i64 i) 3)) (ec_lng v))
           (wasm/return v))
         (wasm/when (wasm/= (wasm/i32-load a :offset 4) 2)
           (wasm/f64-store (wasm/+ (wasm/+ (wasm/i32-load (wasm/+ a 24)) 24) (wasm/shl (wasm/i32-wrap-i64 i) 3)) (ec_f64v v))
           (wasm/return v))
         (wasm/i32-store (wasm/+ (wasm/+ (wasm/i32-load (wasm/+ a 24)) 24) (wasm/shl (wasm/i32-wrap-i64 i) 2)) v)
         v))
     (wasm/defn- ec_arr_elems [a]   ;; an array's elements as a fresh vector
       (wasm/let [r 0 i 0 n 0 d 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! n (ec_acc_len a))
         (wasm/set! d (wasm/i32-load (wasm/+ a 24)))
         (wasm/block dl (wasm/loop l (wasm/br-if dl (wasm/>=u i n))
           (wasm/set! r (ec_vpush r (wasm/if :- :i32 (ec_acc_rawp a)
                                      (ec_acc_raw a i)   ;; THE RAW ARRAY: the element boxed
                                      (wasm/i32-load (wasm/+ (wasm/+ d 24) (wasm/shl i 2))))))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))

     ;; ── native fns: eve-core's own fn values — +0 EC_NFN ("enfn"), +4 op, +8 a, +12 b: (map f) and (filter p) as
     ;; transducers (op 1, 3; applied to a reducing fn they answer its step, op 2, 4: [] its init, [acc] its completion,
     ;; [acc x] its step), (comp f g) (op 5). VARIADIC fns (make-variadic-fn: program_runtime.vs 'vfn '): +0 EC_VFN
     ;; ("evfn"), +4 the fn, +8 its fixed count — a call packs the args past the fixed ones into a list (nil if none) ──
     (wasm/global EC_NFN 1852206693)   ;; 0x6e666e65 "enfn"
     (wasm/global EC_VFN 1852208741)   ;; 0x6e667665 "evfn"
     (wasm/defn- ec_nfnp [x] (ec_tagp x (wasm/global-get EC_NFN) 16))
     (wasm/defn- ec_vfnp [x] (ec_tagp x (wasm/global-get EC_VFN) 12))
     (wasm/defn- ec_nfn_new [op a b]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 16)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_NFN))
         (wasm/i32-store (wasm/+ r 4) op)
         (wasm/i32-store (wasm/+ r 8) a)
         (wasm/i32-store (wasm/+ r 12) b)
         r))
     (wasm/defn ec_map1 [f] (ec_nfn_new 1 f 0))
     (wasm/defn ec_filter1 [p] (ec_nfn_new 3 p 0))
     (wasm/defn ec_comp2 [f g] (ec_nfn_new 5 f g))
     (wasm/defn ec_make_variadic_fn [f n]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 12)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_VFN))
         (wasm/i32-store (wasm/+ r 4) f)
         (wasm/i32-store (wasm/+ r 8) (ec_i32v n))
         r))
     ;; a native fn called with k args (0…3; the args past k are 0)
     (wasm/defn- ec_nfn_call [f k a b c]
       (wasm/let [op 0 x 0 y 0]
         (wasm/set! op (wasm/i32-load (wasm/+ f 4)))
         (wasm/set! x (wasm/i32-load (wasm/+ f 8)))
         (wasm/set! y (wasm/i32-load (wasm/+ f 12)))
         (wasm/when (wasm/bit-or (wasm/= op 1) (wasm/= op 3))   ;; a transducer applied to a reducing fn: its step
           (wasm/when (wasm/not= k 1) (wasm/unreachable))
           (wasm/return (ec_nfn_new (wasm/+ op 1) x a)))
         (wasm/when (wasm/bit-or (wasm/= op 2) (wasm/= op 4))   ;; a step: [] init, [acc] completion, [acc x]
           (wasm/when (wasm/zero? k) (wasm/return (ec_apply0 y)))
           (wasm/when (wasm/= k 1) (wasm/return (ec_apply1 y a)))
           (wasm/when (wasm/= op 2) (wasm/return (ec_apply2 y a (ec_apply1 x b))))
           (wasm/when (ec_truthy (ec_apply1 x b)) (wasm/return (ec_apply2 y a b)))
           (wasm/return a))
         (wasm/when (wasm/= op 5)   ;; (comp f g): f of g's answer
           (wasm/when (wasm/zero? k) (wasm/return (ec_apply1 x (ec_apply0 y))))
           (wasm/when (wasm/= k 1) (wasm/return (ec_apply1 x (ec_apply1 y a))))
           (wasm/when (wasm/= k 2) (wasm/return (ec_apply1 x (ec_apply2 y a b))))
           (wasm/return (ec_apply1 x (ec_apply3 y a b c))))
         (wasm/when (wasm/= op 6)   ;; (partial f x): f of x and the args
           (wasm/when (wasm/zero? k) (wasm/return (ec_apply1 x y)))
           (wasm/when (wasm/= k 1) (wasm/return (ec_apply2 x y a)))
           (wasm/when (wasm/= k 2) (wasm/return (ec_apply3 x y a b)))
           (wasm/return (ec_apply_coll x (ec_vpush (ec_vpush (ec_vpush (ec_vpush (ec_vfresh) y) a) b) c))))
         (wasm/unreachable)))
     ;; a variadic fn applied to the args in the vector v: the fixed ones, then the rest as a list (nil when none)
     (wasm/defn- ec_vfn_apply [f v]
       (wasm/let [g 0 nf 0 n 0 r 0]
         (wasm/set! g (wasm/i32-load (wasm/+ f 4)))
         (wasm/set! nf (wasm/i32-load (wasm/+ f 8)))
         (wasm/set! n (vec_count v))
         (wasm/when (wasm/<u n nf) (wasm/unreachable))   ;; ArityException
         (wasm/set! r (wasm/if :- :i32 (wasm/= n nf) (ec_box_nil 0) (ec_lst_of (ec_slice v nf n))))
         (wasm/when (wasm/zero? nf) (wasm/return (ec_apply1 g r)))
         (wasm/when (wasm/= nf 1) (wasm/return (ec_apply2 g (vec_nth_off v 0) r)))
         (wasm/when (wasm/= nf 2) (wasm/return (ec_apply3 g (vec_nth_off v 0) (vec_nth_off v 1) r)))
         (wasm/unreachable)))
     ;; a variadic fn called with k args (0…3)
     (wasm/defn- ec_vfn_call [f k a b c]
       (wasm/let [v 0]
         (wasm/set! v (ec_vfresh))
         (wasm/when (wasm/>u k 0) (wasm/set! v (ec_vpush v a)))
         (wasm/when (wasm/>u k 1) (wasm/set! v (ec_vpush v b)))
         (wasm/when (wasm/>u k 2) (wasm/set! v (ec_vpush v c)))
         (ec_vfn_apply f v)))
     ;; (vs.core/rt-dyn name root): a core dynamic var's binding in force, else its root — eve-core binds none
     (wasm/defn ec_rt_dyn [nm root] root)

     ;; ── collection fns ───────────────────────────────────────────────────────────────────────────────────────
     (wasm/defn ec_concat3 [a b c] (ec_concat2 a (ec_concat2 b c)))
     (wasm/defn ec_keep_indexed [f coll]
       (wasm/let [s 0 r 0 i 0 n 0 y 0]
         (wasm/set! r (ec_vfresh))
         (wasm/set! s (ec_elems coll))
         (wasm/set! n (vec_count s))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! y (ec_apply2 f (ec_box_i32 i) (vec_nth_off s i)))
           (wasm/when (wasm/zero? (ec_nilp y)) (wasm/set! r (ec_vpush r y)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     ;; a reduce's fold over the seq of coll from acc, stopping at a reduced (its value the answer)
     (wasm/defn- ec_fold [f acc coll]
       (wasm/let [s 0]
         (wasm/set! s (ec_sq coll))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/zero? s))
           (wasm/set! acc (ec_apply2 f acc (ec_sq_first s)))
           (wasm/when (ec_rdcp acc) (wasm/return (wasm/i32-load (wasm/+ acc 4))))
           (wasm/set! s (ec_sq (ec_sq_more s)))
           (wasm/br l)))
         acc))
     ;; (reduce f coll): (f) of none, the one element of one, else the fold from the first
     (wasm/defn ec_reduce2 [f coll]
       (wasm/let [s 0]
         (wasm/set! s (ec_sq coll))
         (wasm/when (wasm/zero? s) (wasm/return (ec_apply0 f)))
         (ec_fold f (ec_sq_first s) (ec_sq_more s))))
     ;; (into to xform from): the transducer over conj — its step over from's elements (a reduced stops it), then its
     ;; completion
     (wasm/defn ec_into3 [to xf from]
       (wasm/let [rf 0 acc 0 s 0]
         (wasm/set! rf (ec_apply1 xf (ec_cfn 3)))
         (wasm/set! acc to)
         (wasm/set! s (ec_sq from))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/zero? s))
           (wasm/set! acc (ec_apply2 rf acc (ec_sq_first s)))
           (wasm/when (ec_rdcp acc) (wasm/set! acc (wasm/i32-load (wasm/+ acc 4))) (wasm/br d))
           (wasm/set! s (ec_sq (ec_sq_more s)))
           (wasm/br l)))
         (ec_apply1 rf acc)))
     ;; a Comparator's answer for a fn (AFunction.compare): a boolean answer as (if (f a b) -1 (if (f b a) 1 0)), a
     ;; number's int value (nil, no Number, traps: the JVM's NullPointerException)
     (wasm/defn- ec_fn_compare [f a b]
       (wasm/let [r 0]
         (wasm/set! r (ec_apply2 f a b))
         (wasm/when (ec_boolp r)
           (wasm/when (ec_truthy r) (wasm/return -1))
           (wasm/return (wasm/if :- :i32 (ec_truthy (ec_apply2 f b a)) 1 0)))
         (wasm/i32-wrap-i64 (ec_lng r))))
     ;; a stable insertion sort of the vector v (fresh, eve-core's), by keyfn kf (0: the element) under comparator f (0:
     ;; compare)
     (wasm/defn- ec_sort_by [kf f v]
       (wasm/let [r 0 i 0 j 0 n 0 x 0 kx 0 c 0]
         (wasm/set! r (ec_transient v))
         (wasm/set! n (vec_count r))
         (wasm/set! i 1)
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! x (vec_nth_off r i))
           (wasm/set! kx (wasm/if :- :i32 kf (ec_apply1 kf x) x))
           (wasm/set! j i)
           (wasm/block dj (wasm/loop lj
             (wasm/br-if dj (wasm/zero? j))
             (wasm/set! c (wasm/if :- :i32 kf (ec_apply1 kf (vec_nth_off r (wasm/- j 1))) (vec_nth_off r (wasm/- j 1))))
             (wasm/set! c (wasm/if :- :i32 f (ec_fn_compare f c kx) (ec_compare c kx)))
             (wasm/br-if dj (wasm/<= c 0))
             (wasm/set! r (ec_update_at r (ec_box_i32 j) (vec_nth_off r (wasm/- j 1))))
             (wasm/set! j (wasm/- j 1))
             (wasm/br lj)))
           (wasm/set! r (ec_update_at r (ec_box_i32 j) x))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_vs r)))
     (wasm/defn ec_sort2 [f coll] (ec_sort_by 0 f (ec_elems coll)))
     (wasm/defn ec_sort_by2 [kf coll] (ec_sort_by kf 0 (ec_elems coll)))
     (wasm/defn ec_sort_by3 [kf f coll] (ec_sort_by kf f (ec_elems coll)))
     ;; (doall coll): coll, realized whole · (dorun coll): realized, nil
     (wasm/defn ec_doall [coll] (wasm/drop (ec_elems coll)) coll)
     (wasm/defn ec_dorun [coll] (wasm/drop (ec_elems coll)) (ec_box_nil 0))
     ;; Clojure 1.11's seq-to-map-for-destructuring: two or more elements read as keys and values (createAsIfByAssoc:
     ;; the later of a key wins; a key with no value traps, IllegalArgumentException), one element itself, none {}
     (wasm/defn ec_seq_to_map [s]
       (wasm/let [v 0 m 0 i 0 n 0]
         (wasm/set! v (ec_elems s))
         (wasm/set! n (vec_count v))
         (wasm/when (wasm/zero? n) (wasm/return (ec_hm_new)))
         (wasm/when (wasm/= n 1) (wasm/return (vec_nth_off v 0)))
         (wasm/when (wasm/bit-and n 1) (wasm/unreachable))
         (wasm/set! m (ec_hm_new))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/set! m (ec_hm_assoc m (vec_nth_off v i) (vec_nth_off v (wasm/+ i 1))))
           (wasm/set! i (wasm/+ i 2)) (wasm/br l)))
         m))
     ;; (rseq v): a vector's elements backwards as a seq, nil for an empty one (another kind traps)
     (wasm/defn ec_rseq [v]
       (wasm/let [r 0 n 0]
         (wasm/when (wasm/zero? (ec_vecp v)) (wasm/unreachable))
         (wasm/set! n (vec_count v))
         (wasm/when (wasm/zero? n) (wasm/return (ec_box_nil 0)))
         (wasm/set! r (ec_vfresh))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/zero? n))
           (wasm/set! n (wasm/- n 1)) (wasm/set! r (ec_vpush r (vec_nth_off v n))) (wasm/br l)))
         (ec_vs r)))

     ;; ── host exceptions: a JDK class's raise (vs.core/prog-h-throwable "<class>" <message> — the analyzer's lowering of
     ;; (throw (Klass. msg)), case's no-match, assert — and vs.interop/construct of an exception class): +0 EC_HEX
     ;; ("ehex"), +4 the class name, +8 the message (nil if none); thrown like an ex-info ──────────────────────────
     (wasm/global EC_HEX 2019911781)   ;; 0x78656865 "ehex"
     (wasm/defn- ec_hexp [x] (ec_tagp x (wasm/global-get EC_HEX) 12))
     (wasm/defn ec_throwable [cls msg]
       (wasm/let [r 0]
         (wasm/set! r (alloc_block (size_to_class 12)))
         (wasm/when (wasm/< r 0) (wasm/unreachable))
         (wasm/i32-store r (wasm/global-get EC_HEX))
         (wasm/i32-store (wasm/+ r 4) cls)
         (wasm/i32-store (wasm/+ r 8) msg)
         r))
     ;; (Klass.) / (Klass. msg) — an exception class's construction (vs.interop/construct "<fqcn>" …); another class traps
     (wasm/defn- ec_exn_classp [c]   ;; the class name ends "Exception" or "Error", or names Throwable
       (wasm/let [n 0]
         (wasm/when (wasm/zero? (ec_stringp c)) (wasm/return 0))
         (wasm/set! n (ec_tlen c))
         (wasm/when (wasm/bit-and (wasm/>=u n 9) (wasm/= (wasm/i64-load (wasm/+ (wasm/+ c 24) (wasm/- n 8))) (wasm/i64-const "0x6e6f697470656378")))
           (wasm/return 1))   ;; "xception"
         (wasm/when (wasm/bit-and (wasm/>=u n 5) (wasm/= (wasm/i32-load (wasm/+ (wasm/+ c 24) (wasm/- n 4))) 1919906418))
           (wasm/return 1))   ;; "rror"
         (wasm/bit-and (wasm/>=u n 9) (wasm/= (wasm/i64-load (wasm/+ (wasm/+ c 24) (wasm/- n 8))) (wasm/i64-const "0x656c6261776f7268")))))   ;; "hrowable"
     (wasm/defn ec_construct1 [c]
       (wasm/when (wasm/zero? (ec_exn_classp c)) (wasm/unreachable))
       (ec_throwable c (ec_box_nil 0)))
     (wasm/defn ec_construct2 [c msg]
       (wasm/when (wasm/zero? (ec_exn_classp c)) (wasm/unreachable))
       (ec_throwable c msg))
     ;; the n (≤ 8) low bytes of v written at byte `at` of the text r (a fresh string or keyword its builder sized)
     (wasm/defn- ec_lit_into [r :- :i32 v :- :i64 n :- :i32 at :- :i32]
       (wasm/let [i 0]
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/i32-store8 (wasm/+ (wasm/+ (wasm/+ r 24) at) i) (wasm/i32-wrap-i64 (wasm/shr-u v (wasm/i64-extend-i32-u (wasm/shl i 3)))))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         r))
     (wasm/defn- ec_kw_name [] (ec_lit_into (ec_kw_new 5) 435626798650N 5 0))   ;; :name
     ;; a Class value, as VS's (core.vs prog-h-make-type-object): {:vs-type "java.lang.Class" :name "<a.b.T>"} — the class
     ;; literal a.b.T is (vs.core/prog-h-type-object "a.b/T"), its first "/" the name's last dot. VS interns it (one block a
     ;; qname, so identical? holds); eve-core makes it afresh, = to another of its name
     (wasm/defn ec_type_object [q]
       (wasm/let [n 0 i 0 c 0 t 0]
         (wasm/when (wasm/zero? (ec_stringp q)) (wasm/unreachable))
         (wasm/set! n (ec_tlen q))
         (wasm/set! t (ec_substr q 0 n))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u i n))
           (wasm/when (wasm/= (ec_tbyte t i) 47) (wasm/i32-store8 (wasm/+ (wasm/+ t 24) i) 46) (wasm/br d))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (wasm/set! c (ec_lit_into (ec_lit_into (ec_str_new 15) 7953757363372450154N 8 0) 32496484587089511N 7 8))
         (ec_hm_assoc (ec_hm_assoc (ec_hm_new) (ec_lit_into (ec_kw_new 8) 7309475735108023866N 8 0) c) (ec_kw_name) t)))
     ;; (instance? Klass x) — vs.interop/instance-of? of a Class value (its :name) or an fqcn — for the classes eve-core's
     ;; values are: a Pattern none of them; String, Character, Boolean, Keyword, Symbol, UUID, Long, Double, Number,
     ;; IPersistentVector (a vector), Object (any but nil); another class traps
     (wasm/defn- ec_tq [c :- :i32 off :- :i32 v :- :i64] (wasm/= (wasm/i64-load (wasm/+ (wasm/+ c 24) off)) v))   ;; 8 text bytes at off equal v
     (wasm/defn ec_instance_of [c x]
       (wasm/let [n 0]
         (wasm/when (ec_mapp c) (wasm/set! c (ec_get3 c (ec_kw_name) (ec_box_nil 0))))
         (wasm/when (wasm/zero? (ec_stringp c)) (wasm/unreachable))
         (wasm/set! n (ec_tlen c))
         (wasm/when (wasm/= n 23) (wasm/when (wasm/bit-and (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6974752e6176616a")) (ec_tq c 8 (wasm/i64-const "0x2e78656765722e6c"))) (ec_tq c 15 (wasm/i64-const "0x6e7265747461502e")))   ;; java.util.regex.Pattern
           (wasm/return (ec_box_bool 0))))
         (wasm/when (wasm/= n 16) (wasm/when (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 8 (wasm/i64-const "0x676e697274532e67")))   ;; java.lang.String
           (wasm/return (ec_box_bool (ec_stringp x)))))
         (wasm/when (wasm/= n 19) (wasm/when (wasm/bit-and (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 8 (wasm/i64-const "0x6361726168432e67"))) (ec_tq c 11 (wasm/i64-const "0x7265746361726168")))   ;; java.lang.Character
           (wasm/return (ec_box_bool (ec_charp x)))))
         (wasm/when (wasm/= n 17) (wasm/when (wasm/bit-and (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 8 (wasm/i64-const "0x61656c6f6f422e67"))) (ec_tq c 9 (wasm/i64-const "0x6e61656c6f6f422e")))   ;; java.lang.Boolean
           (wasm/return (ec_box_bool (ec_boolp x)))))
         (wasm/when (wasm/= n 20) (wasm/when (wasm/bit-and (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x2e6572756a6f6c63")) (ec_tq c 8 (wasm/i64-const "0x79654b2e676e616c"))) (ec_tq c 12 (wasm/i64-const "0x64726f7779654b2e")))   ;; clojure.lang.Keyword
           (wasm/return (ec_box_bool (ec_keywordp x)))))
         (wasm/when (wasm/= n 19) (wasm/when (wasm/bit-and (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x2e6572756a6f6c63")) (ec_tq c 8 (wasm/i64-const "0x6d79532e676e616c"))) (ec_tq c 11 (wasm/i64-const "0x6c6f626d79532e67")))   ;; clojure.lang.Symbol
           (wasm/return (ec_box_bool (ec_symbolp x)))))
         (wasm/when (wasm/= n 14) (wasm/when (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6974752e6176616a")) (ec_tq c 6 (wasm/i64-const "0x444955552e6c6974")))   ;; java.util.UUID
           (wasm/return (ec_box_bool (ec_uuidp_raw x)))))
         (wasm/when (wasm/= n 14) (wasm/when (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 6 (wasm/i64-const "0x676e6f4c2e676e61")))   ;; java.lang.Long
           (wasm/return (ec_box_bool (wasm/bit-and (ec_numberp_raw x) (wasm/zero? (ec_nkind x)))))))
         (wasm/when (wasm/= n 16) (wasm/when (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 8 (wasm/i64-const "0x656c62756f442e67")))   ;; java.lang.Double
           (wasm/return (ec_box_bool (ec_dblp x)))))
         (wasm/when (wasm/= n 16) (wasm/when (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 8 (wasm/i64-const "0x7265626d754e2e67")))   ;; java.lang.Number
           (wasm/return (ec_box_bool (ec_numberp_raw x)))))
         (wasm/when (wasm/= n 30) (wasm/when (wasm/bit-and (wasm/bit-and (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x2e6572756a6f6c63")) (ec_tq c 8 (wasm/i64-const "0x6550492e676e616c"))) (ec_tq c 16 (wasm/i64-const "0x746e657473697372"))) (ec_tq c 22 (wasm/i64-const "0x726f74636556746e")))   ;; clojure.lang.IPersistentVector
           (wasm/return (ec_box_bool (ec_vecp x)))))
         (wasm/when (wasm/= n 16) (wasm/when (wasm/bit-and (ec_tq c 0 (wasm/i64-const "0x6e616c2e6176616a")) (ec_tq c 8 (wasm/i64-const "0x7463656a624f2e67")))   ;; java.lang.Object
           (wasm/return (ec_box_bool (wasm/zero? (ec_nilp x))))))
         (wasm/unreachable)))
     ;; ── the exact numbers' rows eve's :vs encoding adapter calls (integer->twos, twos->integer, make-ratio): over
     ;; numtower.vs, as program_runtime.vs's n_bigint / n_arith mode 1 / n_neg mode 1 / n_ratpart ───────────────────────
     ;; (bigint x): a long's BIGINT, a BIGINT itself, a RATIO's truncation, a BIGDEC's integer part; a double's (its
     ;; decimal text) and a string's (its parse) are the program runtime's: traps
     (wasm/defn ec_num_bigint [x]
       (wasm/let [c 0]
         (wasm/set! c (ec_ncat x))
         (wasm/when (wasm/zero? c) (wasm/return (bign_of_i64 (ec_lng x))))
         (wasm/when (wasm/= c 1) (wasm/return x))
         (wasm/when (wasm/= c 2) (wasm/return (rat_quot x 1)))
         (wasm/when (wasm/= c 3) (wasm/return (bd_int x)))
         (wasm/unreachable)))
     ;; +' and *': an exact or double operand as + and *; two Longs' overflow promotes to a BIGINT (l_addsub / l_mul mode 1)
     (wasm/defn ec_num_addp [a b]
       (wasm/let [x :- :i64 0 y :- :i64 0 r :- :i64 0]
         (wasm/when (wasm/bit-or (ec_xcat a b) (ec_either_dbl a b)) (wasm/return (ec_num_add a b)))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/set! r (wasm/+ x y))
         (wasm/when (wasm/< (wasm/bit-and (wasm/bit-xor x r) (wasm/bit-xor y r)) 0N)
           (wasm/return (bi_addsub (bign_of_i64 x) (bign_of_i64 y) 0)))
         (ec_mk_lng r)))
     (wasm/defn ec_num_mulp [a b]
       (wasm/let [x :- :i64 0 y :- :i64 0 r :- :i64 0 o 0]
         (wasm/when (wasm/bit-or (ec_xcat a b) (ec_either_dbl a b)) (wasm/return (ec_num_mul a b)))
         (wasm/set! x (ec_lng a))
         (wasm/set! y (ec_lng b))
         (wasm/set! r (wasm/* x y))
         (wasm/if (wasm/= y -1N)
           (wasm/set! o (wasm/= x (wasm/i64-const "0x8000000000000000")))
           (wasm/when (wasm/not= y 0N) (wasm/set! o (wasm/not= (wasm/div r y) x))))
         (wasm/when o (wasm/return (bi_mul (bign_of_i64 x) (bign_of_i64 y))))
         (ec_mk_lng r)))
     ;; (-' x): Long/MIN_VALUE's negation promotes to a BIGINT
     (wasm/defn ec_num_subp1 [x]
       (wasm/when (wasm/bit-and (wasm/zero? (ec_ncat x)) (wasm/= (ec_lng x) (wasm/i64-const "0x8000000000000000")))
         (wasm/return (bi_negate (bign_of_i64 (ec_lng x)))))
       (ec_num_neg1 x))
     ;; (numerator r) / (denominator r): a RATIO's parts (anything else: ClassCastException, traps)
     (wasm/defn ec_num_numerator [x] (wasm/when (wasm/not= (ec_nkind x) 3) (wasm/unreachable)) (rat_n x))
     (wasm/defn ec_num_denominator [x] (wasm/when (wasm/not= (ec_nkind x) 3) (wasm/unreachable)) (rat_d x))
     ;; ── KE-3 (the types set): the rest of clojure.core eve's type layer calls, Clojure's shapes over the shelf's rows ──
     (wasm/defn ec_partial2 [f x] (ec_nfn_new 6 f x))
     (wasm/defn ec_hash_map0 [] (ec_hm_new))
     ;; identical?: the same value word (a boxed number is its own block, as a JVM Long past the small cache)
     (wasm/defn ec_identical [a b] (ec_box_bool (wasm/= a b)))
     ;; (swap! a f): f of the value read, CAS'd from that read, retried when another writer committed between (a lost CAS
     ;; lets its new value go: tally_atom_cas); a foreign-domain refusal (-2) traps, as reset!'s
     (wasm/defn ec_swap [a f]
       (wasm/let [o 0 v 0 r 0]
         (wasm/block d (wasm/loop l
           (wasm/set! o (tally_atom_value a))
           (wasm/set! v (ec_apply1 f (tally_handout o)))
           (wasm/set! r (tally_atom_cas a o v))
           (wasm/when (wasm/< r 0) (wasm/unreachable))
           (wasm/br-if d r)
           (wasm/br l)))
         v))
     ;; (update-in m [k & ks] f x): assoc of k's update, down the path (a nil level is a fresh map, as assoc's)
     (wasm/defn ec_update_in4 [m ks f x]
       (wasm/let [k 0 more 0]
         (wasm/set! k (ec_first ks))
         (wasm/set! more (ec_next ks))
         (wasm/when (ec_nilp more) (wasm/return (ec_assoc3 m k (ec_apply2 f (ec_get2 m k) x))))
         (ec_assoc3 m k (ec_update_in4 (ec_get2 m k) more f x))))
     ;; (repeatedly n f): the n calls' answers, in order (the shelf's seqs are realized: f runs n times, here)
     (wasm/defn ec_repeatedly2 [n f]
       (wasm/let [k :- :i64 0 i :- :i64 0 r 0]
         (wasm/set! k (ec_lng n))
         (wasm/set! r (ec_vfresh))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>= i k))
           (wasm/set! r (ec_vpush r (ec_apply0 f))) (wasm/set! i (wasm/+ i 1N)) (wasm/br l)))
         (ec_vs r)))
     ;; (object-array n | coll): program-runtime's array of element kind 9 (core.vs prog--object-array--1), n nils or
     ;; coll's elements
     (wasm/defn ec_object_array [x]
       (wasm/let [h 0 d 0 n 0 i 0 v 0]
         (wasm/when (wasm/bit-and (ec_numberp_raw x) (wasm/zero? (ec_nkind x)))
           (wasm/set! n (wasm/i32-wrap-i64 (ec_lng x)))
           (wasm/set! h (ec_arr_new n 9))
           (wasm/set! d (wasm/i32-load (wasm/+ h 24)))
           (wasm/block d0 (wasm/loop l0 (wasm/br-if d0 (wasm/>=u i n))
             (wasm/i32-store (wasm/+ (wasm/+ d 24) (wasm/shl i 2)) (ec_box_nil 0)) (wasm/set! i (wasm/+ i 1)) (wasm/br l0)))
           (wasm/return h))
         (wasm/set! v (ec_elems x))
         (wasm/set! n (vec_count v))
         (wasm/set! h (ec_arr_new n 9))
         (wasm/set! d (wasm/i32-load (wasm/+ h 24)))
         (wasm/block d1 (wasm/loop l1 (wasm/br-if d1 (wasm/>=u i n))
           (wasm/i32-store (wasm/+ (wasm/+ d 24) (wasm/shl i 2)) (vec_nth_off v i)) (wasm/set! i (wasm/+ i 1)) (wasm/br l1)))
         h))
     ;; (rand-int n): xorshift32 over a per-instance state, seeded on first use from the boot's host entropy (the page-CID
     ;; salt, PAGE_CID_SALT_OFF 592) mixed with a block this instance allocates (distinct per thread); [0, n)
     (wasm/global ThreadUnsafe_EC_RAND {:mut :i32} 0)
     (wasm/defn ec_rand_int [n]
       (wasm/let [s 0 b 0]
         (wasm/set! s (wasm/global-get ThreadUnsafe_EC_RAND))
         (wasm/when (wasm/zero? s)
           (wasm/set! b (alloc_block 3))
           (wasm/when (wasm/< b 0) (wasm/unreachable))
           (wasm/set! s (wasm/bit-xor (wasm/i32-load (wasm/global-get PAGE_CID_SALT_OFF)) (wasm/* b -1640531535)))
           (wasm/drop (free_block_off b))
           (wasm/when (wasm/zero? s) (wasm/set! s 1)))
         (wasm/set! s (wasm/bit-xor s (wasm/shl s 13)))
         (wasm/set! s (wasm/bit-xor s (wasm/shr-u s 17)))
         (wasm/set! s (wasm/bit-xor s (wasm/shl s 5)))
         (wasm/global-set ThreadUnsafe_EC_RAND s)
         (ec_box_long (wasm/i64-trunc-sat-f64-s
                        (wasm/* (wasm/* (wasm/f64-convert-i32-u s) (wasm/f64-const "2.3283064365386963E-10"))
                                (wasm/f64-convert-i64 (ec_lng n)))))))
     ;; the number tower's kinds (ec_nkind: 3 a ratio, 4 a decimal)
     (wasm/defn ec_ratiop [x] (ec_box_bool (wasm/= (ec_nkind x) 3)))
     (wasm/defn ec_decimalp [x] (ec_box_bool (wasm/= (ec_nkind x) 4)))
     ;; an instant is VS's {:vs-type "java.util.Date" :millis <epoch ms>} (core.vs prog-h-inst?)
     (wasm/defn- ec_kw_vs_type [] (ec_lit_into (ec_kw_new 7) 28552639590265718N 7 0))   ;; :vs-type
     (wasm/defn- ec_instp_raw [x]
       (wasm/let [t 0]
         (wasm/when (wasm/zero? (ec_mapp x)) (wasm/return 0))
         (wasm/set! t (ec_get3 x (ec_kw_vs_type) (ec_box_nil 0)))
         (wasm/when (wasm/zero? (ec_stringp t)) (wasm/return 0))
         (wasm/when (wasm/not= (ec_tlen t) 14) (wasm/return 0))
         (wasm/bit-and (ec_tq t 0 (wasm/i64-const "0x6974752e6176616a")) (ec_tq t 6 (wasm/i64-const "0x657461442e6c6974")))))   ;; java.util.Date
     (wasm/defn ec_instp [x] (ec_box_bool (ec_instp_raw x)))
     (wasm/defn ec_inst_ms [x]
       (wasm/when (wasm/zero? (ec_instp_raw x)) (wasm/unreachable))   ;; no Inst impl: IllegalArgumentException
       (ec_get3 x (ec_lit_into (ec_kw_new 6) 126896627804525N 6 0) (ec_box_nil 0)))   ;; :millis
     ;; the text search vs.core routes clojure.string's through (core.vs char-index-of / char-starts-with?): x a string
     ;; or a char, matched on its UTF-8 bytes; index-of answers the match's index in UTF-16 units (a 4-byte lead counts 2)
     (wasm/defn- ec_bytes_at [s i x n]
       (wasm/let [j 0]
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>=u j n))
           (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ (wasm/+ (wasm/+ s 24) i) j)) (wasm/i32-load8-u (wasm/+ (wasm/+ x 24) j)))
             (wasm/return 0))
           (wasm/set! j (wasm/+ j 1)) (wasm/br l)))
         1))
     (wasm/defn ec_char_starts_with [s x]
       (wasm/when (wasm/bit-or (ec_nilp s) (ec_nilp x)) (wasm/unreachable))   ;; NullPointerException
       (wasm/when (wasm/>u (ec_tlen x) (ec_tlen s)) (wasm/return (ec_box_bool 0)))
       (ec_box_bool (ec_bytes_at s 0 x (ec_tlen x))))
     (wasm/defn ec_char_index_of [s x]
       (wasm/let [ls 0 lx 0 i 0 j 0 u 0 b 0]
         (wasm/when (wasm/bit-or (ec_nilp s) (ec_nilp x)) (wasm/unreachable))
         (wasm/set! ls (ec_tlen s)) (wasm/set! lx (ec_tlen x))
         (wasm/block d (wasm/loop l (wasm/br-if d (wasm/>u (wasm/+ i lx) ls))
           (wasm/when (ec_bytes_at s i x lx)
             (wasm/block d2 (wasm/loop l2 (wasm/br-if d2 (wasm/>=u j i))
               (wasm/set! b (wasm/i32-load8-u (wasm/+ (wasm/+ s 24) j)))
               (wasm/when (wasm/not= (wasm/shr-u b 6) 2) (wasm/set! u (wasm/+ u 1)))
               (wasm/when (wasm/>=u b 240) (wasm/set! u (wasm/+ u 1)))
               (wasm/set! j (wasm/+ j 1)) (wasm/br l2)))
             (wasm/return (ec_box_i32 u)))
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (ec_box_nil 0)))
   ])
