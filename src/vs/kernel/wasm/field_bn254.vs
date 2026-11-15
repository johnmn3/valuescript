;; field_bn254.vs — BN254 scalar-field (Fr) arithmetic for the kernel's
;; crypto (design: docs/vs-crypto-libs/kernel-wasm-crypto-plan.md).
;;
;; 256-bit modular arithmetic over
;;   P = 0x30644e72e131a029b85045b68181585d2833e84879b9709143e1f593f0000001
;; using 8 × 32-bit little-endian limbs and CIOS Montgomery
;; multiplication. The canonical-domain ABI (fe_add/sub/mul/pow5) takes
;; and returns canonical 32-byte LE field elements at memory offsets;
;; Montgomery form is internal to fe_mul / fe_pow5.
;;
;; Value-parity gate: test/aegis/kw0_field_parity_test.js (vs the BigInt
;; reference in src/aegis/broker/poseidon2_bn254.vs).
;;
;; Constants (P, R^2 mod P, ONE, N32 = -P^-1 mod 2^32) live at the CONST_*
;; offsets below. The Poseidon2 permutation built on this field is
;; poseidon2.vs; the Merkle root and frontier, merkle.vs.
;;
;; THE CONSTANTS PAGE (rule 11) — self-provisioned, no host seeding. The
;; kernel's crypto constants (CONST_* here, the 80 Poseidon2 round constants
;; at poseidon2.vs PS_RC_*) are written into this memory by the kernel
;; itself, once, under crypto_consts_ensure (exported, no args): an i32
;; state word CRYPTO_CONSTS_STATE @25700 (0 = uninitialised, 1 =
;; initialising, 2 = ready) over SHARED memory. Fast path: an atomic load
;; reads 2 → return. Otherwise CAS 0→1; the winner runs crypto_consts_write
;; (poseidon2.vs consts-body, built at kernel-build time from the generated
;; table poseidon2_consts.vs) and atomically stores 2; a loser spins on
;; atomic loads until it reads 2 (the init is microseconds — no futex).
;; Every exported crypto entry point calls it first: fe_add / fe_sub /
;; fe_mul / fe_pow5 here are `ensure` + the unchanged arithmetic, which is
;; fe_add_raw / fe_sub_raw / fe_mul_raw / fe_pow5_raw (internal — callers
;; inside the crypto stack, the permutation's ~800 field ops, never
;; re-check). A module that splices this body must splice poseidon2.vs's
;; consts-body too (the callee of the ensure): poseidon2.vs's `body`
;; carries it; field_bn254_module.vs splices it beside this file alone.
;;
;; THREAD SAFETY: the T accumulator + montgomery temporaries live at fixed
;; memory offsets — ONE workspace per memory, and every thread of the slab
;; shares the memory. So every use of it holds PS_WORKSPACE_LOCK (516,
;; poseidon2.vs's consts-body): the fe_* exports take it around their *_raw
;; body, pos_* around theirs; a *_raw caller already holds it
;; (model-migration D6 — before it, fe_* computed here with no lock while
;; pos_* computed here under it). The constants page is the exception:
;; written once under the CAS, read-only after, safe from any thread.

(ns vs.kernel.wasm.field_bn254 {:vs/lang true})

(def body
  '[
     ;; ── fixed memory layout (CONST_* = the constants page, written by
     ;;    crypto_consts_ensure; T/AM.. are scratch) ──
     ;; Offsets sit in the kernel's free header band [21772, 65536) so they
     ;; don't collide with kernel scratch (sha256@4096-13568, eve@6144,
     ;; compile@2080…) when field_bn254/body is spliced into kernel.vs.
     ;; Base = 24576; standalone module (2 pages) accommodates them too.
     (wasm/global CONST_P    25600)  ;; 8 limbs  (P)
     (wasm/global CONST_R2   25632)  ;; 8 limbs  (R^2 mod P)
     (wasm/global CONST_ONE  25664)  ;; 8 limbs  ([1,0,...])
     (wasm/global CONST_N32  25696)  ;; 1 limb   (-P^-1 mod 2^32)
     (wasm/global CRYPTO_CONSTS_STATE 25700)  ;; i32 state word (atomic): 0 uninit · 1 initialising · 2 ready
                                              ;; (25704..25727 unused)
     (wasm/global T_OFF      25728)  ;; 10 limbs (CIOS acc)
     (wasm/global MONT_AM    25768)  ;; 8 limbs
     (wasm/global MONT_BM    25800)  ;; 8 limbs
     (wasm/global MONT_X     25832)  ;; 8 limbs
     (wasm/global MONT_Y     25864)  ;; 8 limbs
     (wasm/global MONT_Z     25896)  ;; 8 limbs

     ;; ── CIOS Montgomery multiply: out = a * b * R^-1 mod P ──
     ;; a_off, b_off, out_off are byte offsets of 8-limb LE elements.
     (wasm/defn- montmul {:return :none} [a_off b_off out_off]
       (wasm/let [T   :- :i32 (wasm/global-get T_OFF)
               P   :- :i32 (wasm/global-get CONST_P)
               n32 :- :i32 (wasm/i32-load (wasm/global-get CONST_N32) :memory data)
               i   :- :i32 0
               j   :- :i32 0
               b_i :- :i32 0
               m   :- :i32 0
               C   :- :i64 0
               sum :- :i64 0]
         ;; clear T[0..9]
         (wasm/set! j 0)
         (wasm/block clr (wasm/loop lclr
           (wasm/br-if clr (wasm/>=u j 10))
           (wasm/i32-store (wasm/+ T (wasm/* j 4)) 0 :memory data)
           (wasm/set! j (wasm/+ j 1)) (wasm/br lclr)))
         ;; for i in 0..7
         (wasm/set! i 0)
         (wasm/block ci (wasm/loop li
           (wasm/br-if ci (wasm/>=u i 8))
           (wasm/set! b_i (wasm/i32-load (wasm/+ b_off (wasm/* i 4)) :memory data))
           ;; phase 1: T += a * b_i
           (wasm/set! C 0)
           (wasm/set! j 0)
           (wasm/block c1 (wasm/loop l1
             (wasm/br-if c1 (wasm/>=u j 8))
             (wasm/set! sum
               (wasm/+ (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T (wasm/* j 4)) :memory data))
                         (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ a_off (wasm/* j 4)) :memory data))
                              (wasm/i64-extend-i32-u b_i)))
                    C))
             (wasm/i32-store (wasm/+ T (wasm/* j 4)) (wasm/i32-wrap-i64 sum) :memory data)
             (wasm/set! C (wasm/shr-u sum 32))
             (wasm/set! j (wasm/+ j 1)) (wasm/br l1)))
           ;; T[8] += C ; T[9] = carry-out
           (wasm/set! sum (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T 32) :memory data)) C))
           (wasm/i32-store (wasm/+ T 32) (wasm/i32-wrap-i64 sum) :memory data)
           (wasm/i32-store (wasm/+ T 36) (wasm/i32-wrap-i64 (wasm/shr-u sum 32)) :memory data)
           ;; phase 2: m = T[0]*n32 mod 2^32 ; T = (T + m*P) / 2^32
           (wasm/set! m (wasm/i32-wrap-i64
                       (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load T :memory data))
                            (wasm/i64-extend-i32-u n32))))
           ;; C = (T[0] + m*P[0]) >> 32   (low limb cancels to 0)
           (wasm/set! C (wasm/shr-u
                       (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load T :memory data))
                            (wasm/* (wasm/i64-extend-i32-u m)
                                 (wasm/i64-extend-i32-u (wasm/i32-load P :memory data))))
                       32))
           (wasm/set! j 1)
           (wasm/block c2 (wasm/loop l2
             (wasm/br-if c2 (wasm/>=u j 8))
             (wasm/set! sum
               (wasm/+ (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T (wasm/* j 4)) :memory data))
                         (wasm/* (wasm/i64-extend-i32-u m)
                              (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ P (wasm/* j 4)) :memory data))))
                    C))
             (wasm/i32-store (wasm/+ T (wasm/* (wasm/- j 1) 4)) (wasm/i32-wrap-i64 sum) :memory data)
             (wasm/set! C (wasm/shr-u sum 32))
             (wasm/set! j (wasm/+ j 1)) (wasm/br l2)))
           ;; T[7] = T[8] + C ; T[8] = T[9] + carry
           (wasm/set! sum (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T 32) :memory data)) C))
           (wasm/i32-store (wasm/+ T 28) (wasm/i32-wrap-i64 sum) :memory data)
           (wasm/i32-store (wasm/+ T 32)
             (wasm/i32-wrap-i64 (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T 36) :memory data))
                                  (wasm/shr-u sum 32))) :memory data)
           (wasm/set! i (wasm/+ i 1)) (wasm/br li)))
         ;; conditional final subtraction of P → out
         (cond_sub_p out_off)))

     ;; out = (T[0..7] (with carry T[8]) >= P) ? T-P : T[0..7]
     (wasm/defn- cond_sub_p {:return :none} [out_off]
       (wasm/let [T   :- :i32 (wasm/global-get T_OFF)
               P   :- :i32 (wasm/global-get CONST_P)
               ge  :- :i32 1
               k   :- :i32 0
               tk  :- :i32 0
               pk  :- :i32 0
               br  :- :i64 0
               d   :- :i64 0]
         (wasm/if (wasm/i32-load (wasm/+ T 32) :memory data)
           (wasm/set! ge 1)                       ;; carry set ⇒ definitely ≥ P
           (wasm/do                               ;; else big-endian compare T vs P
             (wasm/set! ge 1)                      ;; all-equal ⇒ subtract (T-P=0)
             (wasm/set! k 7)
             (wasm/block cc (wasm/loop lc
               (wasm/br-if cc (wasm/< k 0))
               (wasm/set! tk (wasm/i32-load (wasm/+ T (wasm/* k 4)) :memory data))
               (wasm/set! pk (wasm/i32-load (wasm/+ P (wasm/* k 4)) :memory data))
               (wasm/when (wasm/not= tk pk)
                 (wasm/set! ge (wasm/>=u tk pk))
                 (wasm/br cc))
               (wasm/set! k (wasm/- k 1)) (wasm/br lc)))))
         (wasm/if ge
           (wasm/do                                ;; out = T - P
             (wasm/set! br 0) (wasm/set! k 0)
             (wasm/block cs (wasm/loop ls
               (wasm/br-if cs (wasm/>=u k 8))
               (wasm/set! d (wasm/- (wasm/- (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T (wasm/* k 4)) :memory data))
                                   (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ P (wasm/* k 4)) :memory data)))
                              br))
               (wasm/i32-store (wasm/+ out_off (wasm/* k 4)) (wasm/i32-wrap-i64 d) :memory data)
               (wasm/set! br (wasm/bit-and (wasm/shr-u d 63) 1))
               (wasm/set! k (wasm/+ k 1)) (wasm/br ls))))
           (wasm/do                                ;; out = T[0..7]
             (wasm/set! k 0)
             (wasm/block cp (wasm/loop lp
               (wasm/br-if cp (wasm/>=u k 8))
               (wasm/i32-store (wasm/+ out_off (wasm/* k 4)) (wasm/i32-load (wasm/+ T (wasm/* k 4)) :memory data) :memory data)
               (wasm/set! k (wasm/+ k 1)) (wasm/br lp)))))))

     ;; ── the constants page: provisioned once per memory, thread-safe ──
     ;; State word protocol in the header above. The winner's
     ;; crypto_consts_write calls montmul only (never an ensuring export),
     ;; so it cannot re-enter here. Every access to the word is atomic (it is
     ;; 4-aligned; the N32 limb before it is written with a 4-byte store).
     (wasm/defn crypto_consts_ensure {:export true :return :none} []
       (wasm/let [st :- :i32 (wasm/global-get CRYPTO_CONSTS_STATE)]
         (wasm/when (wasm/not= (wasm/atomic-load :i32 st) 2)
           (wasm/if (wasm/zero? (wasm/atomic-rmw-cas :i32 st 0 1))
             (wasm/do                              ;; won: write the page, then publish
               (crypto_consts_write)
               (wasm/atomic-store :i32 st 2))
             (wasm/block ready (wasm/loop spin     ;; lost: another thread is writing it
               (wasm/br-if ready (wasm/= (wasm/atomic-load :i32 st) 2))
               (wasm/br spin)))))))

     ;; ── canonical-domain ABI ──
     ;; Exports: ensure, then the arithmetic under the workspace lock. The *_raw bodies are the arithmetic itself,
     ;; unchanged, for callers that already ensured and hold the lock (poseidon2.vs's bodies). THE LOCK (model-migration
     ;; D6): the arithmetic computes in T_OFF and MONT_* — one workspace per memory, shared by every thread of the slab —
     ;; as pos_* do, so each export takes PS_WORKSPACE_LOCK (516; poseidon2.vs's consts-body, which every module splicing
     ;; this body splices) as pos_* do. MEASURED before (kernel de99903175e3abf5, 2026-10-30 3:51 PM ET,
     ;; vs/test-xfail/phase0-guards/kernel_guards.py fe-race 5): FE-RACE RED fe_mul 29531/39403 pos_hash 3216/3765.

     (wasm/defn fe_add {:export true :return :none} [a_off b_off out_off]
       (crypto_consts_ensure)
       (ps_workspace_lock)
       (fe_add_raw a_off b_off out_off)
       (ps_workspace_unlock))

     (wasm/defn fe_sub {:export true :return :none} [a_off b_off out_off]
       (crypto_consts_ensure)
       (ps_workspace_lock)
       (fe_sub_raw a_off b_off out_off)
       (ps_workspace_unlock))

     (wasm/defn fe_mul {:export true :return :none} [a_off b_off out_off]
       (crypto_consts_ensure)
       (ps_workspace_lock)
       (fe_mul_raw a_off b_off out_off)
       (ps_workspace_unlock))

     (wasm/defn fe_pow5 {:export true :return :none} [a_off out_off]
       (crypto_consts_ensure)
       (ps_workspace_lock)
       (fe_pow5_raw a_off out_off)
       (ps_workspace_unlock))

     ;; out = (a + b) mod P
     (wasm/defn- fe_add_raw {:return :none} [a_off b_off out_off]
       (wasm/let [T :- :i32 (wasm/global-get T_OFF) k :- :i32 0 C :- :i64 0 sum :- :i64 0]
         (wasm/set! C 0) (wasm/set! k 0)
         (wasm/block c (wasm/loop l
           (wasm/br-if c (wasm/>=u k 8))
           (wasm/set! sum (wasm/+ (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ a_off (wasm/* k 4)) :memory data))
                                 (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ b_off (wasm/* k 4)) :memory data)))
                            C))
           (wasm/i32-store (wasm/+ T (wasm/* k 4)) (wasm/i32-wrap-i64 sum) :memory data)
           (wasm/set! C (wasm/shr-u sum 32))
           (wasm/set! k (wasm/+ k 1)) (wasm/br l)))
         (wasm/i32-store (wasm/+ T 32) (wasm/i32-wrap-i64 C) :memory data)   ;; carry → T[8]
         (cond_sub_p out_off)))

     ;; out = (a - b) mod P
     (wasm/defn- fe_sub_raw {:return :none} [a_off b_off out_off]
       (wasm/let [T :- :i32 (wasm/global-get T_OFF) P :- :i32 (wasm/global-get CONST_P)
               k :- :i32 0 br :- :i64 0 d :- :i64 0 C :- :i64 0 sum :- :i64 0]
         (wasm/set! br 0) (wasm/set! k 0)
         (wasm/block c (wasm/loop l
           (wasm/br-if c (wasm/>=u k 8))
           (wasm/set! d (wasm/- (wasm/- (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ a_off (wasm/* k 4)) :memory data))
                               (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ b_off (wasm/* k 4)) :memory data)))
                          br))
           (wasm/i32-store (wasm/+ T (wasm/* k 4)) (wasm/i32-wrap-i64 d) :memory data)
           (wasm/set! br (wasm/bit-and (wasm/shr-u d 63) 1))
           (wasm/set! k (wasm/+ k 1)) (wasm/br l)))
         (wasm/if (wasm/i32-wrap-i64 br)                ;; borrowed ⇒ add P back
           (wasm/do
             (wasm/set! C 0) (wasm/set! k 0)
             (wasm/block c2 (wasm/loop l2
               (wasm/br-if c2 (wasm/>=u k 8))
               (wasm/set! sum (wasm/+ (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ T (wasm/* k 4)) :memory data))
                                     (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ P (wasm/* k 4)) :memory data)))
                                C))
               (wasm/i32-store (wasm/+ out_off (wasm/* k 4)) (wasm/i32-wrap-i64 sum) :memory data)
               (wasm/set! C (wasm/shr-u sum 32))
               (wasm/set! k (wasm/+ k 1)) (wasm/br l2))))
           (wasm/do
             (wasm/set! k 0)
             (wasm/block c3 (wasm/loop l3
               (wasm/br-if c3 (wasm/>=u k 8))
               (wasm/i32-store (wasm/+ out_off (wasm/* k 4)) (wasm/i32-load (wasm/+ T (wasm/* k 4)) :memory data) :memory data)
               (wasm/set! k (wasm/+ k 1)) (wasm/br l3)))))))

     ;; out = (a * b) mod P  (canonical via to_mont/montmul/from_mont)
     (wasm/defn- fe_mul_raw {:return :none} [a_off b_off out_off]
       (montmul a_off (wasm/global-get CONST_R2) (wasm/global-get MONT_AM))   ;; aR
       (montmul b_off (wasm/global-get CONST_R2) (wasm/global-get MONT_BM))   ;; bR
       (montmul (wasm/global-get MONT_AM) (wasm/global-get MONT_BM) (wasm/global-get MONT_X)) ;; abR
       (montmul (wasm/global-get MONT_X) (wasm/global-get CONST_ONE) out_off))            ;; ab

     ;; out = a^5 mod P  (the x^5 sbox; stays in Montgomery form)
     (wasm/defn- fe_pow5_raw {:return :none} [a_off out_off]
       (montmul a_off (wasm/global-get CONST_R2) (wasm/global-get MONT_AM))   ;; aR
       (montmul (wasm/global-get MONT_AM) (wasm/global-get MONT_AM) (wasm/global-get MONT_X)) ;; a^2 R
       (montmul (wasm/global-get MONT_X) (wasm/global-get MONT_X) (wasm/global-get MONT_Y))   ;; a^4 R
       (montmul (wasm/global-get MONT_Y) (wasm/global-get MONT_AM) (wasm/global-get MONT_Z))  ;; a^5 R
       (montmul (wasm/global-get MONT_Z) (wasm/global-get CONST_ONE) out_off))             ;; a^5

   ])
