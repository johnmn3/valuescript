;; bnd.vs — THE PER-THREAD BINDING STACK (L05 C7, T6): Clojure's dynamic binding is per thread (`binding` binds for the
;; current thread only; a future runs its body under the frame captured when it was made). VSv1's was (runtime.js
;; _conveyedBindings :5733-5760). Before this module the binding was SHALLOW: program-runtime's push-thread-bindings SET
;; each var's value in the slab's one var table (vars.vs) and a pop restored it, so on the worker mesh a binding on one
;; thread was every thread's (MEASURED 2026-10-13, vs/wasm-threads/tests/progs/bindings.vs at --workers 2: `own= [4 3]`,
;; `iso= 5` where Clojure answers [3 4] and 1).
;;
;; The stack is THIS INSTANCE's -- its head lives in per-instance wasm globals (wasm globals are per instance = per
;; thread, the sarr.vs / ks.vs precedent), so every thread has its own and none is shared: ThreadUnsafe by name (rule
;; 12). Its frames live in slab blocks the thread allocates (class 9: 8 B of header + 135 pairs), chained newest first:
;;   +0 prev block (0: the oldest) · +4 pairs used in this block · +8 pairs [name value] x used
;; A FRAME is a marker pair [0 gen] followed by its [name value] pairs (one push-thread-bindings); gen is the count of
;; frames opened on this thread so far (bnd_frame), the frame's identity for program-runtime's rt-bind-fid (core.vs
;; prog-h-tbox keys a frame's Var$TBox boxes by it) — a raw count, held by nothing, released by nothing. A name is a var's name
;; string (content-compared, vars.vs key_eq's relation). The var table's readers (vars.vs vr-get / vr-find-str,
;; program-runtime's read cache) ask bnd_slot first while bnd_n is non-zero; the table keeps the ROOT values.
;; Every value a pair holds is held (tally.vs tally_hold) for as long as the pair exists and released when the frame
;; is popped (tally_release: the scope the binding's body ran in keeps it first), as the registry holds what it
;; publishes. Every field of a block is written when it is minted (rule 12: no block is assumed zeroed); a block
;; emptied by a pop is freed (free_block_off), never kept aside.

(ns vs.kernel.wasm.bnd {:vs/lang true})

(def body
  '[
     (wasm/global ThreadUnsafe_BND_TOP {:mut :i32} 0)   ;; this thread's newest block, 0 = none
     (wasm/global ThreadUnsafe_BND_N   {:mut :i32} 0)   ;; pairs on this thread's stack, markers included
     (wasm/global BND_PER_BLOCK 135)                    ;; (1088 - 8) / 8: one class-9 block
     (wasm/global ThreadUnsafe_BND_GEN {:mut :i32} 0)   ;; frames opened on this thread so far: the newest frame's generation
     ;; THE NAMES' FILTER: two bits a name this thread's stack has bound since it was last empty ($bnd_bits), so bnd_slot
     ;; answers a name no pair can name without walking the pairs. Bits only (rule 12: holds no value, names no block),
     ;; set by bnd_append, cleared when a pop empties the stack; a stale bit costs a walk, never a wrong answer.
     ;; MEASURED before (2026-12-18, K6 front composing usermanager, gdb): cohost's VS host keeps clojure.main's frame of
     ;; ten vars for the whole run (cohost.hosts.vs root-core-vars!), and every var read walked its pairs and compared
     ;; names by content — vr-find-str -> bnd_slot -> bnd_name_eq in the sampled stacks; 39,792 lookup-value calls,
     ;; 39,791 past the identity cache, which a thread with any binding in force never read
     (wasm/global ThreadUnsafe_BND_BLOOM {:mut :i64} :- :i64 0)

     ;; a name's two filter bits: from its length and its first and last bytes, so two names of equal bytes (bnd_name_eq's
     ;; relation) take the same bits; every bit (-1) for a name that is no string, which only its own leaf can equal
     (wasm/defn- bnd_bits {:return :i64} [nm]
       (wasm/let [n 0 l 0 f 0]
         (wasm/when (wasm/<=u nm 65535) (wasm/return -1N))
         (wasm/when (wasm/zero? (string_is_string nm)) (wasm/return -1N))
         (wasm/set! n (string_length nm))
         (wasm/when (wasm/zero? n) (wasm/return -1N))
         (wasm/set! l (string_byte_at nm (wasm/- n 1)))
         (wasm/set! f (string_byte_at nm 0))
         (wasm/bit-or (wasm/shl 1N (wasm/i64-extend-i32-u (wasm/bit-and (wasm/+ (wasm/* n 7) l) 63)))
                      (wasm/shl 1N (wasm/i64-extend-i32-u
                                    (wasm/bit-and (wasm/+ (wasm/* f 5) (wasm/+ (wasm/* n 3) (wasm/* l 11))) 63))))))

     ;; bnd_n() -> the pairs on this thread's stack (0: no binding in force on this thread -- the readers' fast path)
     (wasm/defn bnd_n {:export true} []
       (wasm/global-get ThreadUnsafe_BND_N))

     (wasm/defn- bnd_append {:return :none} [nm v]
       (wasm/let [b 0 u 0 nb 0]
         (wasm/set! b (wasm/global-get ThreadUnsafe_BND_TOP))
         (wasm/when b (wasm/set! u (wasm/i32-load b :offset 4)))
         (wasm/when (wasm/bit-or (wasm/zero? b) (wasm/>=u u (wasm/global-get BND_PER_BLOCK)))
           (wasm/drop (tally_quiet_begin))   ;; THE TALLY: a frame block is freed by hand (bnd_pop_frame), no scope's
           (wasm/set! nb (alloc_block 9))
           (wasm/drop (tally_quiet_end))
           (wasm/when (wasm/< nb 0) (wasm/unreachable))
           (wasm/i32-store nb b)
           (wasm/i32-store nb 0 :offset 4)
           (wasm/global-set ThreadUnsafe_BND_TOP nb)
           (wasm/set! b nb)
           (wasm/set! u 0))
         (wasm/i32-store (wasm/+ (wasm/+ b 8) (wasm/shl u 3)) nm)
         (wasm/i32-store (wasm/+ (wasm/+ b 8) (wasm/shl u 3)) v :offset 4)
         (wasm/i32-store b (wasm/+ u 1) :offset 4)
         (wasm/when nm   ;; a frame's marker (name 0) names nothing
           (wasm/global-set ThreadUnsafe_BND_BLOOM (wasm/bit-or (wasm/global-get ThreadUnsafe_BND_BLOOM) (bnd_bits nm))))
         (wasm/global-set ThreadUnsafe_BND_N (wasm/+ (wasm/global-get ThreadUnsafe_BND_N) 1))))

     ;; bnd_frame() -> the new depth: open a frame (its marker pair [0 gen], gen the frame's generation on this thread)
     (wasm/defn bnd_frame {:export true} []
       (wasm/global-set ThreadUnsafe_BND_GEN (wasm/+ (wasm/global-get ThreadUnsafe_BND_GEN) 1))
       (bnd_append 0 (wasm/global-get ThreadUnsafe_BND_GEN))
       (wasm/global-get ThreadUnsafe_BND_N))

     ;; bnd_push(name, value) -> value: bind name in the open frame; the pair holds the value
     (wasm/defn bnd_push {:export true} [nm v]
       (wasm/when v (wasm/drop (tally_hold v)))   ;; THE TALLY (tally.vs): the pair holds its value
       (bnd_append nm v)
       v)

     ;; bnd_pop_frame() -> the pairs left: drop the newest frame, its marker included; each value it held is released,
     ;; and a block it empties is freed. A pop with no frame open answers 0 and changes nothing.
     (wasm/defn bnd_pop_frame {:export true} []
       (wasm/let [b 0 u 0 p 0 nm 0 v 0]
         (wasm/block done
           (wasm/loop l
             (wasm/set! b (wasm/global-get ThreadUnsafe_BND_TOP))
             (wasm/br-if done (wasm/zero? b))
             (wasm/set! u (wasm/i32-load b :offset 4))
             (wasm/when (wasm/zero? u)
               (wasm/global-set ThreadUnsafe_BND_TOP (wasm/i32-load b))
               (wasm/drop (free_block_off b))
               (wasm/br l))
             (wasm/set! p (wasm/+ (wasm/+ b 8) (wasm/shl (wasm/- u 1) 3)))
             (wasm/set! nm (wasm/i32-load p))
             (wasm/set! v (wasm/i32-load p :offset 4))
             (wasm/i32-store b (wasm/- u 1) :offset 4)
             (wasm/global-set ThreadUnsafe_BND_N (wasm/- (wasm/global-get ThreadUnsafe_BND_N) 1))
             (wasm/when (wasm/zero? nm)
               ;; the marker: the frame is gone; free the block if the marker was its last pair
               (wasm/when (wasm/= u 1)
                 (wasm/global-set ThreadUnsafe_BND_TOP (wasm/i32-load b))
                 (wasm/drop (free_block_off b)))
               (wasm/br done))
             ;; the pair lets its value go; the binding's body may have answered it, so the scope it ran in keeps it first
             (wasm/when v (wasm/drop (tally_release v 0)))
             (wasm/br l)))
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_BND_N)) (wasm/global-set ThreadUnsafe_BND_BLOOM 0N))
         (wasm/global-get ThreadUnsafe_BND_N)))

     ;; two names the same: one leaf, or two strings of equal bytes (vars.vs key_eq's relation)
     (wasm/defn- bnd_name_eq [a b]
       (wasm/let [n 0 i 0]
         (wasm/when (wasm/= a b) (wasm/return 1))
         (wasm/when (wasm/bit-or (wasm/<=u a 65535) (wasm/<=u b 65535)) (wasm/return 0))
         (wasm/when (wasm/zero? (wasm/bit-and (string_is_string a) (string_is_string b))) (wasm/return 0))
         (wasm/set! n (string_length a))
         (wasm/when (wasm/not= n (string_length b)) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/when (wasm/not= (string_byte_at a i) (string_byte_at b i)) (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         1))

     ;; bnd_slot(name) -> the address of the value of this thread's NEWEST binding of name, 0 when none is in force
     (wasm/defn bnd_slot {:export true} [nm]
       (wasm/let [b 0 u 0 p 0 k 0 m :- :i64 0N]
         (wasm/when (wasm/zero? (wasm/global-get ThreadUnsafe_BND_N)) (wasm/return 0))
         ;; THE NAMES' FILTER: a name whose two bits are not both set was bound by no pair on the stack
         (wasm/set! m (bnd_bits nm))
         (wasm/when (wasm/not= (wasm/bit-and (wasm/global-get ThreadUnsafe_BND_BLOOM) m) m) (wasm/return 0))
         (wasm/set! b (wasm/global-get ThreadUnsafe_BND_TOP))
         (wasm/block done
           (wasm/loop bl
             (wasm/br-if done (wasm/zero? b))
             (wasm/set! u (wasm/i32-load b :offset 4))
             (wasm/block bd
               (wasm/loop pl
                 (wasm/br-if bd (wasm/zero? u))
                 (wasm/set! u (wasm/- u 1))
                 (wasm/set! p (wasm/+ (wasm/+ b 8) (wasm/shl u 3)))
                 (wasm/set! k (wasm/i32-load p))
                 (wasm/when (wasm/bit-and (wasm/not= k 0) (bnd_name_eq k nm))
                   (wasm/return (wasm/+ p 4)))
                 (wasm/br pl)))
             (wasm/set! b (wasm/i32-load b))
             (wasm/br bl)))
         0))

     ;; bnd_pair(i) -> the address of pair i, OLDEST first (0 .. bnd_n - 1), 0 past the end: the frames as they were
     ;; pushed, for get-thread-bindings and the binding depth
     (wasm/defn bnd_pair {:export true} [i]
       (wasm/let [b 0 u 0 j 0]
         (wasm/when (wasm/>=u i (wasm/global-get ThreadUnsafe_BND_N)) (wasm/return 0))
         ;; j: the index of the newest block's first pair; walk older blocks until i falls in one
         (wasm/set! j (wasm/global-get ThreadUnsafe_BND_N))
         (wasm/set! b (wasm/global-get ThreadUnsafe_BND_TOP))
         (wasm/block done
           (wasm/loop l
             (wasm/br-if done (wasm/zero? b))
             (wasm/set! u (wasm/i32-load b :offset 4))
             (wasm/set! j (wasm/- j u))
             (wasm/when (wasm/>= i j)
               (wasm/return (wasm/+ (wasm/+ b 8) (wasm/shl (wasm/- i j) 3))))
             (wasm/set! b (wasm/i32-load b))
             (wasm/br l)))
         0))
   ])
