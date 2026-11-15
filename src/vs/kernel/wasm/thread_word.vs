;; thread_word.vs — THE PER-THREAD RUNTIME WORDS (model-migration P6 "split the box table", census V12; scope §6 P6,
;; §14.4; D2-43).
;;
;; program_runtime.vs is global-free (toolchain/bake.vs `global-free`), so it kept words that belong to ONE THREAD
;; in its box table — the 32 KB block at slab cell 65532, shared by every thread:
;;   - rand's splitmix64 state (+32808), one stream every thread advanced by atomic add;
;;   - the STM transaction in force (+32828: core.vs THE STM, "one thread");
;;   - the binding-stack depth a foreign thread's body began at (+32832: an agent's action, a future's thunk);
;;   - the math context `with-precision` sets (+32816 the precision, +32820 the rounding mode), which numtower.vs's
;;     BigDecimal arithmetic reads;
;;   - the reader's number mark read-string sets around its read (+32800);
;;   - the four DIRECT-MAPPED MEMOS' tables — $bdm (+32776: leg:runtime.box-i32's values past 4,095), the DOUBLE and
;;     LONG literal caches (+32796, +32844) and the fn-value-by-name memo $fnval (+32784) — one shared table each, its
;;     entries written in place on every fill and eviction.
;; One word for all threads: two threads inside a dosync, or two future bodies, overwrote each other's transaction or
;; base, and one thread's with-precision or read-string changed every other thread's arithmetic and reads. Scope §6 P6's
;; homes for them: "STM transaction in force, foreign-thread binding base | EH1 / wasm globals (thread-confined by
;; meaning)", "rand's splitmix state | per-instance wasm global (a per-thread PRNG stream)" and "reader read mark,
;; MathContext | dynamic bindings (bnd.vs): they are per-thread dynamic context in Clojure". The last two are set and
;; restored around a body on one thread (core.vs with-precision*, num-read-string), as a binding is; what a bnd.vs
;; binding would add is CONVEYANCE — a future started inside with-precision computing under it, as Clojure's
;; binding-conveyor gives — which a per-thread word does not (the shared word conveyed it by leaking it to every thread).
;; The memos are scope §14.1(5)'s "per-thread memos (Q3)": each thread fills and evicts ITS OWN table, made on the
;; thread's first use (program_runtime.vs $tmemo, under the quiet tally) and named only by the global below. An entry
;; is keyed by content (a value, a double's bits, a name leaf), never stale; it holds the box or fn value it answers
;; (THE TALLY: held on fill, released on eviction, as before). What a per-thread memo changes: two threads each make a
;; box or a fn value for one key where one table made one — fn values by name are then identical within a thread, not
;; across threads (the shared memo's identity already broke on an eviction); and the tables cost each boxing thread its
;; own ~648 KB, kept for the instance's life.
;;
;; Here they are ThreadUnsafe_ globals of this module's instance — one instance per thread (rule 11) — never published
;; and never stored anywhere else; program_runtime.vs reads and writes them through the exports below. CLAUDE.md rule 12's
;; per-thread words: (a) a ThreadUnsafe_ global of the instance; (b) every word but one is a number, and the
;; transaction cell holds the value it names by THE TALLY (program_runtime.vs f1325: the new one held, the old one
;; released), as the box table's word did — no reader but this thread; (c) each starts at its first value (0: no
;; transaction, base 0, rand unseeded, no math context, no read mark, no memo table) with the instance; (d) nothing
;; outside this thread knows them. numtower.vs reads the math context's two globals directly (the same kernel instance).
;;
;; Spliced LAST into kernel.vs (after hmemo.vs), so every existing function and global keeps its index.

(ns vs.kernel.wasm.thread-word {:vs/lang true})

(def body
  '[
     (wasm/global ThreadUnsafe_THW_RAND {:mut :i64} :- :i64 0)   ;; rand's splitmix64 state, 0 = not seeded on this thread yet
     (wasm/global ThreadUnsafe_THW_TXN {:mut :i32} 0)            ;; the STM transaction in force on this thread, 0 = none
     (wasm/global ThreadUnsafe_THW_BASE {:mut :i32} 0)           ;; the binding-stack depth this thread's body began at
     (wasm/global ThreadUnsafe_THW_MC_PREC {:mut :i32} 0)        ;; the math context's precision, 0 = unlimited (no context)
     (wasm/global ThreadUnsafe_THW_MC_MODE {:mut :i32} 0)        ;; its RoundingMode ordinal, 0..7
     (wasm/global ThreadUnsafe_THW_READ_MARK {:mut :i32} 0)      ;; the reader's number mark, 0 / 1
     (wasm/global ThreadUnsafe_THW_MEMO_BDM {:mut :i32} 0)       ;; this thread's memo tables, 0 = not made yet: $bdm (512 KB)
     (wasm/global ThreadUnsafe_THW_MEMO_DBL {:mut :i32} 0)       ;;   the DOUBLE literal cache (64 KB)
     (wasm/global ThreadUnsafe_THW_MEMO_LNG {:mut :i32} 0)       ;;   the LONG literal cache (64 KB)
     (wasm/global ThreadUnsafe_THW_MEMO_FNV {:mut :i32} 0)       ;;   $fnval (8 KB)

     (wasm/defn thw_rand {:export true :return :i64} []
       (wasm/global-get ThreadUnsafe_THW_RAND))
     (wasm/defn thw_rand_set {:export true :return :none} [s :- :i64]
       (wasm/global-set ThreadUnsafe_THW_RAND s))
     (wasm/defn thw_txn {:export true} []
       (wasm/global-get ThreadUnsafe_THW_TXN))
     (wasm/defn thw_txn_set {:export true :return :none} [t]
       (wasm/global-set ThreadUnsafe_THW_TXN t))
     (wasm/defn thw_base {:export true} []
       (wasm/global-get ThreadUnsafe_THW_BASE))
     (wasm/defn thw_base_set {:export true :return :none} [n]
       (wasm/global-set ThreadUnsafe_THW_BASE n))
     ;; the math context packed as program_runtime.vs's num-mc-set answers it: precision << 3 | mode
     (wasm/defn thw_mc {:export true} []
       (wasm/bit-or (wasm/shl (wasm/global-get ThreadUnsafe_THW_MC_PREC) 3) (wasm/global-get ThreadUnsafe_THW_MC_MODE)))
     (wasm/defn thw_mc_set {:export true :return :none} [p m]
       (wasm/global-set ThreadUnsafe_THW_MC_PREC p)
       (wasm/global-set ThreadUnsafe_THW_MC_MODE (wasm/bit-and m 7)))
     (wasm/defn thw_read_mark {:export true} []
       (wasm/global-get ThreadUnsafe_THW_READ_MARK))
     (wasm/defn thw_read_mark_set {:export true :return :none} [on]
       (wasm/global-set ThreadUnsafe_THW_READ_MARK (wasm/not= on 0)))
     ;; this thread's memo table k (0 $bdm · 1 DOUBLE · 2 LONG · 3 $fnval), 0 when not made yet · set once its maker has
     ;; written every entry
     (wasm/defn thw_memo {:export true} [k]
       (wasm/if (wasm/= k 0) (wasm/global-get ThreadUnsafe_THW_MEMO_BDM)
         (wasm/if (wasm/= k 1) (wasm/global-get ThreadUnsafe_THW_MEMO_DBL)
           (wasm/if (wasm/= k 2) (wasm/global-get ThreadUnsafe_THW_MEMO_LNG) (wasm/global-get ThreadUnsafe_THW_MEMO_FNV)))))
     (wasm/defn thw_memo_set {:export true :return :none} [k t]
       (wasm/if (wasm/= k 0) (wasm/global-set ThreadUnsafe_THW_MEMO_BDM t)
         (wasm/if (wasm/= k 1) (wasm/global-set ThreadUnsafe_THW_MEMO_DBL t)
           (wasm/if (wasm/= k 2) (wasm/global-set ThreadUnsafe_THW_MEMO_LNG t) (wasm/global-set ThreadUnsafe_THW_MEMO_FNV t)))))
   ])
