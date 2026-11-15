;; poseidon2.vs — TaceoLabs Poseidon2 (t = 3, x^5 sbox) over BN254 Fr, the hashes built on it, and the round-constant
;; half of the kernel's crypto constants page (design: docs/vs-crypto-libs/kernel-wasm-crypto-plan.md §KW1, §KW2).
;;
;; EXPORTS — each calls crypto_consts_ensure (field_bn254.vs) first, then an internal body that never re-checks:
;;   pos_t3(in, out)                      the permutation over three field elements (96 B → 96 B); inputs may be any
;;                                        256-bit values (they enter through a Montgomery multiply by R^2, which reduces)
;;   pos_hash(a, b, out)                  the 2→1 compression t3([a, b, 0])[0] — capacity LAST, as the reference
;;                                        src/aegis/broker/poseidon2_bn254.vs `hash` and every aegis Noir gadget
;;                                        (merkle.nr compress2, nullifier.nr) compute it
;;   pos_hash_n(fields, n, out)           poseidon2_bn254 `chain`: acc = 0; acc = hash(acc, f_i) over n fields at
;;                                        fields + 32i; out = acc (out may alias any input)
;;   pos_string_to_field(in, len, out)    bytes → one field: 31-byte BIG-endian chunks, state = hash(state, chunk) from
;;                                        state = 0, then state = hash(state, len) (the length binding)
;;   pos_leaf(kvh, key, klen, val, vlen, out)
;;                                        the Merkle-sidecar leaf hash(BE16(kvHash), hash(stringToField(key),
;;                                        stringToField(val)))
;;   pos_digest384(in, len, out)          the 48-byte POSEIDON_384 digest (below), one shot
;;   (The streaming form of that digest — the caller-state sponge eve.vs's seal fed — is deleted with the Poseidon
;;   seal, ExtCID v3 R-A1.3: nothing in the kernel absorbs a seal image any more.)
;;
;; INTERNAL, NO CONSTANTS CHECK (for crypto callers that already ensured — the permutation's ~800 field ops never
;; re-check): ps_t3, ps_hash, ps_hash_n, ps_string_to_field, p384_squeeze_body, ps_fe_set_u64, and be_to_field
;; (needs no constants; hamt.vs calls it directly).
;;
;; THE CONSTANTS PAGE (rule 11: slab-resident, self-provisioned — no host seeding). crypto_consts_ensure
;; (field_bn254.vs; state word CRYPTO_CONSTS_STATE @25700) runs crypto_consts_write exactly once per memory: the field
;; constants (CONST_P / R2 / ONE / N32) and then the 80 round constants at PS_RC_FIRST / PS_RC_PART / PS_RC_SECOND,
;; stored canonical and converted IN PLACE to Montgomery form (c·R = montmul(c, R^2)), so the permutation stays in
;; Montgomery domain end to end. The VALUES are the generated table poseidon2_consts.vs (vs/scripts/gen-poseidon2-consts,
;; byte-for-byte aegis/noir/vendor/poseidon2/src/bn254/consts.nr::x5_3_config()); this file turns them into
;; (wasm/i64-store … (wasm/i64-const "0x…") :memory data) forms at kernel-build time — `consts-body`, the region globals
;; and the init. EVERY module that splices field_bn254.vs's body splices consts-body too (it holds the callee of
;; crypto_consts_ensure): `body` below carries it (poseidon2_module.vs, merkle_module.vs, kernel.vs), and
;; field_bn254_module.vs splices it beside the field alone.
;;
;; BYTE ORDERS. A field element crosses the boundary as 32 bytes LITTLE-endian, fully reduced (< P) — field_bn254.vs's
;; eight 32-bit LE limbs; every *_off argument above names such a value unless stated. Big-endian appears only where the
;; reference defines it: the byte → field chunks of stringToField and the digest (a chunk's LAST byte is least
;; significant), the 16-byte xxHash128 sort key of pos_leaf (read as a big-endian number), and the digest's output.
;;
;; THE 48-BYTE DIGEST (POSEIDON_384) — src/vs/eve/poseidon.js's construction (frozen branch
;; origin/claude/aegis-zk-policies-Ehuyz) with pos_hash as the 2→1 compression:
;;   S = absorb(bytes) exactly as pos_string_to_field (31-byte BE chunks, then the length binding with the TOTAL
;;       byte length);  d1 = hash(1, S);  d2 = hash(2, S);
;;   out[0..32)  = the big-endian 32-byte rendering of d1;
;;   out[32..48) = bytes [16..32) of the big-endian 32-byte rendering of d2 (its low 16 bytes, big-endian).
;; NOTE: poseidon.js as shipped absorbs with poseidon-lite's `poseidon2` — the iden3/circom Poseidon, NOT TaceoLabs
;; Poseidon2 (hamt_hash.js moved to TaceoLabs in Phase J Track 2 Phase 6; poseidon.js never did). This kernel digest
;; uses pos_hash (TaceoLabs), so it equals poseidon.js's CONSTRUCTION over TaceoLabs, not poseidon.js's bytes today.
;;
;; THREAD SAFETY. The constants page is shared, written once under crypto_consts_ensure's CAS and read-only after.
;; The permutation state and sponge temporaries (PS_*, PS2_*) still live at fixed offsets in the slab header band,
;; but every use is now serialized by PS_WORKSPACE_LOCK (a CAS spinlock, cf. sha256.vs): the _body functions assume
;; the lock is held; the locking wrappers (ps_t3, ps_hash, ps_hash_n, ps_string_to_field) acquire/release it; pos_leaf
;; and pos_digest384 hold it across their multi-step PS2_* sequences.
;;
;; Value-parity gates: test/aegis/kw1_poseidon2_parity_test.js, test/aegis/kw2_sponge_parity_test.js.

(ns vs.kernel.wasm.poseidon2 {:vs/lang true}
  (:require [vs.kernel.wasm.poseidon2_consts :as pc]))

;; ── kernel-build time: the constants-page init, generated from the table (poseidon2_consts.vs) ──
;; Each generated writer body stays small (≤ 56 stores): the kernel rebuild transpiles bodies in windows of
;; whole-kernel context (scripts/kernel-rebuild), and one flat 333-store body is a needless risk at that wall.

(defn- fe-stores
  "The four (wasm/i64-store …) forms that write one table value — four LE i64 hex limbs — as its 32-byte LE image at
   (global-get base) + off."
  [base off limbs]
  (reduce (fn [acc k]
            (let [o (+ off (* 8 k))]
              (conj acc (apply list (into ['wasm/i64-store (list 'wasm/global-get base)
                                           (list 'wasm/i64-const (nth limbs k))]
                                          (if (zero? o) [:memory 'data] [:offset o :memory 'data]))))))
          [] (range 4)))

(defn- region-stores
  "The stores for table values [from, to) of `vals`, value k at (global-get base) + 32k."
  [base vals from to]
  (reduce (fn [acc k] (into acc (fe-stores base (* 32 k) (nth vals k)))) [] (range from to)))

(defn- writer
  "(wasm/defn- <nm> {:return :none} [] <forms>…)"
  [nm forms]
  (apply list (into ['wasm/defn- nm {:return :none} []] forms)))

;; The round constants, canonical: one writer per full-round region, four for the 56 partial constants (14 each —
;; the generator pins the table at 12 + 56 + 12).
(def ^:private rc-writers
  [(writer 'crypto_consts_rc_first  (region-stores 'PS_RC_FIRST pc/first-full-rc 0 (count pc/first-full-rc)))
   (writer 'crypto_consts_rc_part_0 (region-stores 'PS_RC_PART pc/partial-rc 0 14))
   (writer 'crypto_consts_rc_part_1 (region-stores 'PS_RC_PART pc/partial-rc 14 28))
   (writer 'crypto_consts_rc_part_2 (region-stores 'PS_RC_PART pc/partial-rc 28 42))
   (writer 'crypto_consts_rc_part_3 (region-stores 'PS_RC_PART pc/partial-rc 42 56))
   (writer 'crypto_consts_rc_second (region-stores 'PS_RC_SECOND pc/second-full-rc 0 (count pc/second-full-rc)))])

;; crypto_consts_write — the whole page, in dependency order: the field constants first (montmul reads P and N32),
;; then the canonical round constants, then each round-constant region to Montgomery form in place. N32 is ONE 32-bit
;; limb: written with i64-store32, never an 8-byte store (the state word sits right after it, at 25700).
(def ^:private consts-write
  (writer 'crypto_consts_write
    (reduce into []
      [(fe-stores 'CONST_P 0 pc/field-p)
       (fe-stores 'CONST_R2 0 pc/field-r2)
       (fe-stores 'CONST_ONE 0 pc/field-one)
       [(list 'wasm/i64-store32 (list 'wasm/global-get 'CONST_N32) (list 'wasm/i64-const pc/field-n32)
              :memory 'data)]
       '[(crypto_consts_rc_first)
         (crypto_consts_rc_part_0)
         (crypto_consts_rc_part_1)
         (crypto_consts_rc_part_2)
         (crypto_consts_rc_part_3)
         (crypto_consts_rc_second)]
       [(list 'crypto_consts_to_mont '(wasm/global-get PS_RC_FIRST) (count pc/first-full-rc))
        (list 'crypto_consts_to_mont '(wasm/global-get PS_RC_PART) (count pc/partial-rc))
        (list 'crypto_consts_to_mont '(wasm/global-get PS_RC_SECOND) (count pc/second-full-rc))]])))

;; consts-body — the round-constant regions and the page's init. Spliced by every module that splices field_bn254.vs
;; (`body` below includes it; field_bn254_module.vs splices it beside the field alone).
(def consts-body
  (reduce into []
    ['[;; ── Poseidon2 t=3 round constants, MONTGOMERY form after crypto_consts_write ──
       ;; FIRST/SECOND are [4][3] (96 B per round); PARTIAL is [56]. Contiguous: 26624 .. 29184.
       (wasm/global PS_RC_FIRST  26624)  ;; 12 elems
       (wasm/global PS_RC_PART   27008)  ;; 56 elems
       (wasm/global PS_RC_SECOND 28800)  ;; 12 elems

       ;; Workspace spinlock: 0=free, 1=held. At 516, in the freed 512..547 band (was string.vs's fixed workspace;
       ;; sha256.vs's SHA_WORKSPACE_LOCK moved to 552). Serializes every use of the field's workspace — T_OFF and MONT_*
       ;; (field_bn254.vs) — and of the PS_*/PS2_* temporaries: poseidon2.vs's pos_* AND field_bn254.vs's fe_* take it.
       ;; It lives HERE, in consts-body, because every module that splices field_bn254.vs's body splices consts-body too
       ;; (field_bn254_module.vs splices it beside the field alone). model-migration D6: the fe_* exports computed in
       ;; T_OFF / MONT_* with no lock while pos_* computed there under this one — MEASURED before (kernel
       ;; de99903175e3abf5, 2026-10-30 3:51 PM ET, vs/test-xfail/phase0-guards/kernel_guards.py fe-race 5, two
       ;; instances over one shared memory): FE-RACE RED fe_mul 29531/39403 pos_hash 3216/3765 wrong.
       (wasm/global PS_WORKSPACE_LOCK 516)

       ;; Acquire the workspace spinlock (atomic CAS 0->1, spin). Not re-entrant: a holder calls only *_raw / *_body
       ;; functions, never an fe_* / pos_* export.
       (wasm/defn ps_workspace_lock {:return :none} []
         (wasm/block done
           (wasm/loop spin
             (wasm/br-if done
               (wasm/= (wasm/atomic-rmw-cas :i32
                          (wasm/global-get PS_WORKSPACE_LOCK) 0 1)
                       0))
             (wasm/br spin))))

       ;; Release the workspace spinlock.
       (wasm/defn ps_workspace_unlock {:return :none} []
         (wasm/atomic-store :i32 (wasm/global-get PS_WORKSPACE_LOCK) 0))

       ;; n field elements at base, base+32, … : canonical → Montgomery in place (c := c·R^2·R^-1 = c·R mod P;
       ;; montmul reads both operands before it writes its output, so out may alias a).
       (wasm/defn- crypto_consts_to_mont {:return :none} [base n]
         (wasm/let [k :- :i32 0 c :- :i32 0]
           (wasm/set! k 0)
           (wasm/block d (wasm/loop l
             (wasm/br-if d (wasm/>=u k n))
             (wasm/set! c (wasm/+ base (wasm/* k 32)))
             (montmul c (wasm/global-get CONST_R2) c)
             (wasm/set! k (wasm/+ k 1)) (wasm/br l)))))]
     [consts-write]
     rc-writers]))

(def body
  (reduce into []
    [consts-body
     '[
     ;; ── Poseidon2 t=3 — permutation state + temporaries (fixed offsets, serialized by PS_WORKSPACE_LOCK) ──
     (wasm/global PS_S         29184)  ;; state[3]  (S0/S1/S2 @ +0/+32/+64)
     (wasm/global PS_SUM       29280)  ;; linear-layer sum scratch
     (wasm/global PS_TMP       29312)  ;; 2*S2 scratch
     (wasm/global PS_SB0       29344)  ;; sbox temp (in^2)
     (wasm/global PS_SB1       29376)  ;; sbox temp (in^4)
     (wasm/global PS_HASH_IN   29408)  ;; hash input [a,b,0]

     ;; ── sponge temporaries (TaceoLabs/pos_hash domain) ──
     (wasm/global PS2_STATE    29504)  ;; stringToField sponge state
     (wasm/global PS2_CHUNK    29536)  ;; 31-byte chunk → field
     (wasm/global PS2_LEN      29568)  ;; length-binding field
     (wasm/global PS2_KF       29600)  ;; stringToField(key)
     (wasm/global PS2_VF       29632)  ;; stringToField(val)
     (wasm/global PS2_COMMIT   29664)  ;; kvCommit = hash(kf,vf)
     (wasm/global PS2_KVH      29696)  ;; kvHashField (BE 16B → field)
     (wasm/global PS2_ACC      29728)  ;; pos_hash_n accumulator
     (wasm/global PS2_DS       29760)  ;; pos_digest384: the absorbed state S
     (wasm/global PS2_DW       29792)  ;; pos_digest384: the squeeze work field
                                       ;; (free to 30720, merkle.vs KW3_ZH)
     ;; PS_WORKSPACE_LOCK and its acquire/release live in consts-body above (model-migration D6): field_bn254.vs's fe_*
     ;; take the same lock, and field_bn254_module.vs splices consts-body, not this body.

     ;; ── Poseidon2 t=3 permutation ──
     ;; Inputs/outputs/round-constants/state are all Montgomery-domain
     ;; inside; ps_t3 converts in/out once. Mirrors poseidon2_bn254.vs.

     ;; out = in^5  (Montgomery in/out; the x^5 sbox)
     (wasm/defn- mont_pow5 {:return :none} [in_off out_off]
       (montmul in_off in_off (wasm/global-get PS_SB0))                                   ;; in^2
       (montmul (wasm/global-get PS_SB0) (wasm/global-get PS_SB0) (wasm/global-get PS_SB1))     ;; in^4
       (montmul (wasm/global-get PS_SB1) in_off out_off))                                 ;; in^5

     ;; S = external_3(S): sum=S0+S1+S2; Si += sum  (R-linear → direct mod-add)
     (wasm/defn- ps_external {:return :none} []
       (wasm/let [S :- :i32 (wasm/global-get PS_S) sm :- :i32 (wasm/global-get PS_SUM)]
         (fe_add_raw S (wasm/+ S 32) sm)
         (fe_add_raw sm (wasm/+ S 64) sm)
         (fe_add_raw S sm S)
         (fe_add_raw (wasm/+ S 32) sm (wasm/+ S 32))
         (fe_add_raw (wasm/+ S 64) sm (wasm/+ S 64))))

     ;; S = internal_3(S): sum=S0+S1+S2; S0+=sum; S1+=sum; S2=2*S2+sum
     (wasm/defn- ps_internal {:return :none} []
       (wasm/let [S :- :i32 (wasm/global-get PS_S) sm :- :i32 (wasm/global-get PS_SUM)
               tm :- :i32 (wasm/global-get PS_TMP)]
         (fe_add_raw S (wasm/+ S 32) sm)
         (fe_add_raw sm (wasm/+ S 64) sm)
         (fe_add_raw S sm S)
         (fe_add_raw (wasm/+ S 32) sm (wasm/+ S 32))
         (fe_add_raw (wasm/+ S 64) (wasm/+ S 64) tm)
         (fe_add_raw tm sm (wasm/+ S 64))))

     ;; ps_t3_body(in_off, out_off): the t=3 permutation over 3 LE field
     ;; elements (96 B) at in_off → 3 elements at out_off. NO LOCK — the
     ;; caller must hold PS_WORKSPACE_LOCK (it uses PS_S/PS_SUM/PS_TMP and
     ;; mont_pow5's PS_SB0/PS_SB1).
     (wasm/defn- ps_t3_body {:return :none} [in_off out_off]
       (wasm/let [S  :- :i32 (wasm/global-get PS_S)
               r  :- :i32 0
               rc :- :i32 0]
         ;; to Montgomery: S = in * R
         (montmul in_off (wasm/global-get CONST_R2) S)
         (montmul (wasm/+ in_off 32) (wasm/global-get CONST_R2) (wasm/+ S 32))
         (montmul (wasm/+ in_off 64) (wasm/global-get CONST_R2) (wasm/+ S 64))
         (ps_external)
         ;; 4 full rounds (FIRST_FULL_RC)
         (wasm/set! r 0)
         (wasm/block cf1 (wasm/loop lf1
           (wasm/br-if cf1 (wasm/>=u r 4))
           (wasm/set! rc (wasm/+ (wasm/global-get PS_RC_FIRST) (wasm/* r 96)))
           (fe_add_raw S rc S)
           (fe_add_raw (wasm/+ S 32) (wasm/+ rc 32) (wasm/+ S 32))
           (fe_add_raw (wasm/+ S 64) (wasm/+ rc 64) (wasm/+ S 64))
           (mont_pow5 S S)
           (mont_pow5 (wasm/+ S 32) (wasm/+ S 32))
           (mont_pow5 (wasm/+ S 64) (wasm/+ S 64))
           (ps_external)
           (wasm/set! r (wasm/+ r 1)) (wasm/br lf1)))
         ;; 56 partial rounds (PARTIAL_RC; sbox + rc on S0 only)
         (wasm/set! r 0)
         (wasm/block cp (wasm/loop lp
           (wasm/br-if cp (wasm/>=u r 56))
           (fe_add_raw S (wasm/+ (wasm/global-get PS_RC_PART) (wasm/* r 32)) S)
           (mont_pow5 S S)
           (ps_internal)
           (wasm/set! r (wasm/+ r 1)) (wasm/br lp)))
         ;; 4 full rounds (SECOND_FULL_RC)
         (wasm/set! r 0)
         (wasm/block cf2 (wasm/loop lf2
           (wasm/br-if cf2 (wasm/>=u r 4))
           (wasm/set! rc (wasm/+ (wasm/global-get PS_RC_SECOND) (wasm/* r 96)))
           (fe_add_raw S rc S)
           (fe_add_raw (wasm/+ S 32) (wasm/+ rc 32) (wasm/+ S 32))
           (fe_add_raw (wasm/+ S 64) (wasm/+ rc 64) (wasm/+ S 64))
           (mont_pow5 S S)
           (mont_pow5 (wasm/+ S 32) (wasm/+ S 32))
           (mont_pow5 (wasm/+ S 64) (wasm/+ S 64))
           (ps_external)
           (wasm/set! r (wasm/+ r 1)) (wasm/br lf2)))
         ;; from Montgomery → out
         (montmul S (wasm/global-get CONST_ONE) out_off)
         (montmul (wasm/+ S 32) (wasm/global-get CONST_ONE) (wasm/+ out_off 32))
         (montmul (wasm/+ S 64) (wasm/global-get CONST_ONE) (wasm/+ out_off 64))))

     ;; ps_t3(in_off, out_off): locking entry point — for direct callers
     ;; (pos_t3, crypto modules) that need the permutation.
     (wasm/defn- ps_t3 {:return :none} [in_off out_off]
       (ps_workspace_lock)
       (ps_t3_body in_off out_off)
       (ps_workspace_unlock))

     (wasm/defn pos_t3 {:export true :return :none} [in_off out_off]
       (crypto_consts_ensure)
       (ps_t3 in_off out_off))

     ;; ps_hash_body(a,b,out): out = t3([a,b,0])[0]  (2-input compression).
     ;; a and b are copied in before anything is written: out may alias either.
     ;; NO LOCK — the caller must hold PS_WORKSPACE_LOCK (uses PS_HASH_IN).
     (wasm/defn- ps_hash_body {:return :none} [a_off b_off out_off]
       (wasm/let [hi :- :i32 (wasm/global-get PS_HASH_IN) k :- :i32 0]
         (wasm/set! k 0)
         (wasm/block c (wasm/loop l
           (wasm/br-if c (wasm/>=u k 8))
           (wasm/i32-store (wasm/+ hi (wasm/* k 4)) (wasm/i32-load (wasm/+ a_off (wasm/* k 4)) :memory data) :memory data)
           (wasm/i32-store (wasm/+ (wasm/+ hi 32) (wasm/* k 4)) (wasm/i32-load (wasm/+ b_off (wasm/* k 4)) :memory data) :memory data)
           (wasm/i32-store (wasm/+ (wasm/+ hi 64) (wasm/* k 4)) 0 :memory data)
           (wasm/set! k (wasm/+ k 1)) (wasm/br l)))
         (ps_t3_body hi hi)
         (wasm/set! k 0)
         (wasm/block c2 (wasm/loop l2
           (wasm/br-if c2 (wasm/>=u k 8))
           (wasm/i32-store (wasm/+ out_off (wasm/* k 4)) (wasm/i32-load (wasm/+ hi (wasm/* k 4)) :memory data) :memory data)
           (wasm/set! k (wasm/+ k 1)) (wasm/br l2)))))

     ;; ps_hash(a,b,out): locking entry point.
     (wasm/defn- ps_hash {:return :none} [a_off b_off out_off]
       (ps_workspace_lock)
       (ps_hash_body a_off b_off out_off)
       (ps_workspace_unlock))

     (wasm/defn pos_hash {:export true :return :none} [a_off b_off out_off]
       (crypto_consts_ensure)
       (ps_hash a_off b_off out_off))

     ;; ── hash constructions (KW2) ──

     ;; dst = v as a field element (32-byte LE: v in the low 8 bytes, the rest 0)
     (wasm/defn- ps_fe_set_u64 {:return :none} [dst :- :i32 v :- :i64]
       (wasm/i64-store dst v :memory data)
       (wasm/i64-store dst (wasm/i64-const "0") :offset 8 :memory data)
       (wasm/i64-store dst (wasm/i64-const "0") :offset 16 :memory data)
       (wasm/i64-store dst (wasm/i64-const "0") :offset 24 :memory data))

     ;; ps_hash_n_body(fields, n, out): poseidon2_bn254 `chain` — acc = 0; acc = hash(acc, fields[i]) for i in [0, n);
     ;; out = acc. The accumulator is PS2_ACC, not out, so out may alias any input field.
     ;; NO LOCK — the caller must hold PS_WORKSPACE_LOCK (uses PS2_ACC).
     (wasm/defn- ps_hash_n_body {:return :none} [fields_off n out_off]
       (wasm/let [acc :- :i32 (wasm/global-get PS2_ACC) i :- :i32 0]
         (ps_fe_set_u64 acc (wasm/i64-const "0"))
         (wasm/set! i 0)
         (wasm/block d (wasm/loop l
           (wasm/br-if d (wasm/>=u i n))
           (ps_hash_body acc (wasm/+ fields_off (wasm/* i 32)) acc)
           (wasm/set! i (wasm/+ i 1)) (wasm/br l)))
         (wasm/memory-copy out_off acc 32)))

     ;; ps_hash_n(fields, n, out): locking entry point.
     (wasm/defn- ps_hash_n {:return :none} [fields_off n out_off]
       (ps_workspace_lock)
       (ps_hash_n_body fields_off n out_off)
       (ps_workspace_unlock))

     (wasm/defn pos_hash_n {:export true :return :none} [fields_off n out_off]
       (crypto_consts_ensure)
       (ps_hash_n fields_off n out_off))

     ;; out = BIG-ENDIAN bytes [src, src+len) as a field (len ≤ 31, so
     ;; value < 2^248 < P — no reduction). Writes 32-byte LE field: the
     ;; chunk's last byte is least-significant. (len=0 → field 0.)
     (wasm/defn- be_to_field {:return :none} [src len out_off]
       (wasm/let [k :- :i32 0]
         (wasm/set! k 0)
         (wasm/block z (wasm/loop lz (wasm/br-if z (wasm/>=u k 32))
           (wasm/i32-store8 (wasm/+ out_off k) 0 :memory data)
           (wasm/set! k (wasm/+ k 1)) (wasm/br lz)))
         (wasm/set! k 0)
         (wasm/block r (wasm/loop lr (wasm/br-if r (wasm/>=u k len))
           (wasm/i32-store8 (wasm/+ out_off k)
             (wasm/i32-load8-u (wasm/+ src (wasm/- (wasm/- len 1) k)) :memory data) :memory data)
           (wasm/set! k (wasm/+ k 1)) (wasm/br lr)))))

     ;; ps_string_to_field_body: chunked Poseidon2 sponge over `blen` bytes —
     ;;   state=0; for each 31-B BE chunk: state=ps_hash(state,chunkField);
     ;;   state=ps_hash(state, blen)   (length binding)
     ;; → out_off. NO squeeze (outputs the absorbed state field).
     ;; NO LOCK — the caller must hold PS_WORKSPACE_LOCK (uses PS2_STATE/CHUNK/LEN).
     (wasm/defn- ps_string_to_field_body {:return :none} [in_off blen out_off]
       (wasm/let [st :- :i32 (wasm/global-get PS2_STATE)
               ck :- :i32 (wasm/global-get PS2_CHUNK)
               ln :- :i32 (wasm/global-get PS2_LEN)
               off :- :i32 0 rem :- :i32 0 L :- :i32 0 k :- :i32 0]
         (wasm/set! rem blen)
         ;; state = 0
         (wasm/set! k 0)
         (wasm/block z (wasm/loop lz (wasm/br-if z (wasm/>=u k 32))
           (wasm/i32-store8 (wasm/+ st k) 0 :memory data) (wasm/set! k (wasm/+ k 1)) (wasm/br lz)))
         ;; absorb 31-byte chunks
         (wasm/block cdone (wasm/loop cloop
           (wasm/br-if cdone (wasm/zero? rem))
           (wasm/set! L 31) (wasm/when (wasm/<u rem 31) (wasm/set! L rem))
           (be_to_field (wasm/+ in_off off) L ck)
           (ps_hash_body st ck st)
           (wasm/set! off (wasm/+ off L)) (wasm/set! rem (wasm/- rem L)) (wasm/br cloop)))
         ;; length binding: ln = blen (LE, zero-extended) ; state=hash(state,len)
         (wasm/set! k 0)
         (wasm/block zl (wasm/loop lzl (wasm/br-if zl (wasm/>=u k 32))
           (wasm/i32-store8 (wasm/+ ln k) 0 :memory data) (wasm/set! k (wasm/+ k 1)) (wasm/br lzl)))
         (wasm/i32-store ln blen :memory data)
         (ps_hash_body st ln out_off)))

     ;; ps_string_to_field(in, blen, out): locking entry point.
     (wasm/defn- ps_string_to_field {:return :none} [in_off blen out_off]
       (ps_workspace_lock)
       (ps_string_to_field_body in_off blen out_off)
       (ps_workspace_unlock))

     (wasm/defn pos_string_to_field {:export true :return :none} [in_off blen out_off]
       (crypto_consts_ensure)
       (ps_string_to_field in_off blen out_off))

     ;; pos_leaf: Merkle sidecar leaf =
     ;;   hash( BE16(kvHash), hash(stringToField(key), stringToField(val)) )
     ;; Holds PS_WORKSPACE_LOCK across the whole PS2_KF/VF/COMMIT/KVH
     ;; sequence (a second worker must not interleave its own KF/VF here).
     (wasm/defn pos_leaf {:export true :return :none}
         [kvh_off key_off key_len val_off val_len out_off]
       (crypto_consts_ensure)
       (ps_workspace_lock)
       (ps_string_to_field_body key_off key_len (wasm/global-get PS2_KF))
       (ps_string_to_field_body val_off val_len (wasm/global-get PS2_VF))
       (ps_hash_body (wasm/global-get PS2_KF) (wasm/global-get PS2_VF) (wasm/global-get PS2_COMMIT))
       (be_to_field kvh_off 16 (wasm/global-get PS2_KVH))
       (ps_hash_body (wasm/global-get PS2_KVH) (wasm/global-get PS2_COMMIT) out_off)
       (ps_workspace_unlock))

     ;; ── the 48-byte POSEIDON_384 digest (header: the construction; the state block) ──

     ;; p384_squeeze_body(s, w, out): d1 = hash(1, S) → out[0..32) big-endian; d2 = hash(2, S) → out[32..48) = bytes
     ;; [16..32) of its big-endian rendering. w is a 32-byte work field (holds the domain tag, then the squeeze).
     ;; NO LOCK — the caller must hold PS_WORKSPACE_LOCK (calls ps_hash_body).
     (wasm/defn- p384_squeeze_body {:return :none} [s_off w_off out_off]
       (wasm/let [k :- :i32 0]
         (ps_fe_set_u64 w_off (wasm/i64-const "1"))
         (ps_hash_body w_off s_off w_off)
         (wasm/set! k 0)
         (wasm/block c1 (wasm/loop l1 (wasm/br-if c1 (wasm/>=u k 32))
           (wasm/i32-store8 (wasm/+ out_off k)
             (wasm/i32-load8-u (wasm/+ w_off (wasm/- 31 k)) :memory data) :memory data)
           (wasm/set! k (wasm/+ k 1)) (wasm/br l1)))
         (ps_fe_set_u64 w_off (wasm/i64-const "2"))
         (ps_hash_body w_off s_off w_off)
         (wasm/set! k 0)
         (wasm/block c2 (wasm/loop l2 (wasm/br-if c2 (wasm/>=u k 16))
           (wasm/i32-store8 (wasm/+ (wasm/+ out_off 32) k)
             (wasm/i32-load8-u (wasm/+ w_off (wasm/- 15 k)) :memory data) :memory data)
           (wasm/set! k (wasm/+ k 1)) (wasm/br l2)))))

     ;; pos_digest384(in, len, out): the one-shot digest — absorb exactly as stringToField, then squeeze.
     ;; Holds PS_WORKSPACE_LOCK across absorb+squeeze (PS2_DS/PS2_DW).
     (wasm/defn pos_digest384 {:export true :return :none} [in_off len out_off]
       (crypto_consts_ensure)
       (ps_workspace_lock)
       (ps_string_to_field_body in_off len (wasm/global-get PS2_DS))
       (p384_squeeze_body (wasm/global-get PS2_DS) (wasm/global-get PS2_DW) out_off)
       (ps_workspace_unlock))
   ]]))
