;; numtower.vs — THE EXACT NUMBERS in the kernel: a BIGINT 'bign' (its canonical signed decimal), a RATIO 'rato' (its
;; reduced `n NUL d`), a BIGDEC 'bdec' (its canonical unscaled digits `NUL` its scale) — the digit-magnitude arithmetic
;; (dm_*), BigInteger's (bi_*), Ratio's (rat_* / rq_*) and BigDecimal's (bd_*), the exact kinds' reads (xkind, xb_*) and
;; the decimal writers. MOVED here from program_runtime.vs (eve-residence-unfuck, 2026-10-28) so there is ONE
;; definition the program runtime and eve-core both run: program_runtime.vs imports every one it calls
;; (`kernel/<name> :as <name>`), and eve-core's number rows (eve_core.vs) call them directly — eve's :vs encoding
;; adapter (eve/adapters/encoding/vs: integer->twos, twos->integer, make-ratio) computes on these blocks inside the
;; kernel. The bodies are program_runtime.vs's, verbatim, but for the four edges a kernel module cannot cross:
;;   - allocation: nt_alloc / nt_free / nt_lit below, the kernel's own allocator (an exhausted slab traps here; the
;;     program runtime's alloc_sized raises its out-of-memory exception instead);
;;   - the math context: THIS THREAD's (thread_word.vs ThreadUnsafe_THW_MC_PREC / _MODE, the same kernel instance;
;;     model-migration P6, census V12 — the box table's +32816 / +32820 were one context for every thread): precision 0
;;     is no context;
;;   - the two ArithmeticExceptions a kernel function cannot build: bd_divx answers 1 (the non-terminating decimal
;;     expansion) and bd_rnd 2 (Rounding necessary) — raw scalars, never a block (no block lives below 64 KiB); every
;;     caller here passes them straight through (bd_div, bd_mc, bd_of), and the program runtime's wrappers of those
;;     three raise the exception the program sees (program_runtime.vs nx_chk).
;; Every symbol here is a program_runtime.vs name or `nt_` prefixed.

(ns vs.kernel.wasm.numtower {:vs/lang true})

(def body
  '[
     ;; the kernel's allocation for the tower: a bitmap-class block up to 10,240 B (class 4 for 64 B or less, as
     ;; alloc_sized), a coalescing node up to 65,535 B (hamt.vs alloc_node), consecutive regions past that
     ;; (alloc.vs claim_regions) — an exhausted slab traps
     (wasm/defn- nt_alloc [size]
       (wasm/let [blk 0]
         (wasm/cond
           (wasm/<=u size 64) (wasm/set! blk (alloc_block 4))
           (wasm/<=u size 10240) (wasm/set! blk (alloc_block (size_to_class size)))
           (wasm/<=u size 65535) (wasm/set! blk (alloc_node (node_class size) size))
           :else (wasm/set! blk (claim_regions (wasm/shr-u (wasm/+ size 1048575) 20))))
         (wasm/when (wasm/< blk 0) (wasm/unreachable))
         blk))
     ;; a staging block nt_alloc made, released (consecutive regions carry no page header: they stay claimed)
     (wasm/defn- nt_free {:return :none} [blk size]
       (wasm/when (wasm/>u size 65535) (wasm/return))
       (wasm/when (wasm/<u blk 65536) (wasm/return))
       (wasm/drop (free_block_off blk)))
     ;; an exact block of type key tk and n content bytes @+24 (its length @+16): program_runtime.vs $lit_bytes's layout
     (wasm/defn- nt_lit [tk n]
       (wasm/let [blk 0]
         (wasm/set! blk (nt_alloc (wasm/+ 24 n)))
         (wasm/i32-store blk tk)
         (wasm/i32-store (wasm/+ blk 16) n)
         blk))
     ;; this thread's math context's rounding mode (thread_word.vs; mc_prec below its precision)
     (wasm/defn- nt_mc_mode [] (wasm/global-get ThreadUnsafe_THW_MC_MODE))

     ;; a ± b (nb 1 subtracts) at the larger scale
     (wasm/defn bd_addsub [a b nb]
       (wasm/let [sa 0 sb 0 s 0]
         (wasm/set! sa (bd_scale a))
         (wasm/set! sb (bd_scale b))
         (wasm/set! s (wasm/select sa sb (wasm/> sa sb)))
         (bd_make (bi_addsub (bi_pow10 (bd_u a) (wasm/- s sa)) (bi_pow10 (bd_u b) (wasm/- s sb)) nb) s)))
     (wasm/defn bd_cmp [a b]
       (wasm/let [sa 0 sb 0 s 0]
         (wasm/set! sa (bd_scale a))
         (wasm/set! sb (bd_scale b))
         (wasm/set! s (wasm/select sa sb (wasm/> sa sb)))
         (bi_cmp (bi_pow10 (bd_u a) (wasm/- s sa)) (bi_pow10 (bd_u b) (wasm/- s sb)))))
     ;; a ÷ b (two BIGDECs, b nonzero) as BigDecimal's divide(divisor, mc): the quotient to the context's precision, its
     ;; last digit by the mode, an exact one at the scale nearest the preferred sa - sb its digits allow; with no context
     ;; the exact divide ($bd_divx: the non-terminating expansion throws)
     (wasm/defn bd_div [a b]
       (wasm/let [p 0 ua 0 ub 0 sa 0 sb 0 e 0 q 0 r 0 s 0 ten 0]
         (wasm/set! ua (bd_u a))
         (wasm/set! sa (bd_scale a))
         (wasm/set! ub (bd_u b))
         (wasm/set! sb (bd_scale b))
         (wasm/set! p (mc_prec))
         (wasm/when (wasm/zero? p) (wasm/return (bd_divx ua sa ub sb)))
         (wasm/when (bi_zerop ua) (wasm/return (bd_make ua (wasm/- sa sb))))
         ;; |ua| × 10^e ÷ |ub| has p + 1 or p + 2 digits — past the precision, so rounding it rounds the quotient
         (wasm/set! e (wasm/+ (wasm/- (wasm/+ p 1) (bi_ml ua)) (bi_ml ub)))
         (wasm/if (wasm/>= e 0)
           (wasm/do (wasm/set! q (bi_qr (bi_pow10 (bi_abs ua) e) (bi_abs ub) 0))
                    (wasm/set! r (bi_qr (bi_pow10 (bi_abs ua) e) (bi_abs ub) 1)))
           (wasm/do (wasm/set! q (bi_qr (bi_abs ua) (bi_pow10 (bi_abs ub) (wasm/- 0 e)) 0))
                    (wasm/set! r (bi_qr (bi_abs ua) (bi_pow10 (bi_abs ub) (wasm/- 0 e)) 1))))
         (wasm/set! s (wasm/+ e (wasm/- sa sb)))
         (wasm/set! ten (bign_of_i64 10N))
         (wasm/if (bi_zerop r)
           ;; exact: its trailing zeros dropped toward the preferred scale
           (wasm/do
             (wasm/block d
               (wasm/loop l
                 (wasm/br-if d (wasm/<= s (wasm/- sa sb)))
                 (wasm/br-if d (wasm/not= (bi_last q) 0))
                 (wasm/set! q (bi_qr q ten 0))
                 (wasm/set! s (wasm/- s 1))
                 (wasm/br l))))
           ;; inexact: one nonzero digit more stands for the remainder — it rounds as the whole tail does
           (wasm/do (wasm/set! q (bi_addsub (bi_mul q ten) (bign_of_i64 1N) 0))
                    (wasm/set! s (wasm/+ s 1))))
         (bd_rnd (wasm/if (wasm/bit-xor (bi_negp ua) (bi_negp ub)) (bi_negate q) q) s)))
     ;; ua × 10^-sa ÷ ub × 10^-sb exactly (ub nonzero), as java.math.BigDecimal's divide(BigDecimal): the quotient at the
     ;; preferred scale sa - sb, or at the least scale past it that holds it exactly — the reduced denominator's 2s and
     ;; 5s; with any other factor the expansion never ends, and that throws
     (wasm/defn- bd_divx [ua sa ub sb]
       (wasm/let [g 0 d 0 x2 0 x5 0 k 0 two 0 five 0]
         (wasm/when (bi_zerop ua) (wasm/return (bd_make ua (wasm/- sa sb))))
         (wasm/set! g (bi_gcd ua ub))
         (wasm/set! ua (bi_qr ua g 0))
         (wasm/set! ub (bi_qr ub g 0))
         (wasm/set! d (bi_abs ub))
         (wasm/set! two (bign_of_i64 2N))
         (wasm/set! five (bign_of_i64 5N))
         (wasm/block e2
           (wasm/loop l2
             (wasm/br-if e2 (wasm/bit-and (bi_last d) 1))
             (wasm/set! d (bi_qr d two 0))
             (wasm/set! x2 (wasm/+ x2 1))
             (wasm/br l2)))
         (wasm/block e5
           (wasm/loop l5
             (wasm/br-if e5 (wasm/not= (bi_last d) 5))
             (wasm/set! d (bi_qr d five 0))
             (wasm/set! x5 (wasm/+ x5 1))
             (wasm/br l5)))
         (wasm/when (wasm/zero? (wasm/bit-and (wasm/= (bi_ml d) 1) (wasm/= (wasm/i32-load8-u (bi_mp d)) 49)))
           (wasm/return 1))
         (wasm/set! k (wasm/select x2 x5 (wasm/> x2 x5)))
         (bd_make (bi_qr (bi_pow10 ua k) ub 0) (wasm/+ (wasm/- sa sb) k))))
     ;; two BIGDECs of the same value, at any scale (java.math.BigDecimal's compareTo, which Clojure's `=` reads)
     (wasm/defn bd_eq [a b]
       (wasm/let [la 0 lb 0 sa 0 sb 0 ta 0 tb 0 i 0]
         (wasm/when (bd_zerop a) (wasm/return (bd_zerop b)))
         (wasm/when (bd_zerop b) (wasm/return 0))
         (wasm/set! ta (bd_tz a))
         (wasm/set! tb (bd_tz b))
         (wasm/set! la (wasm/- (bd_ulen a) ta))
         (wasm/set! lb (wasm/- (bd_ulen b) tb))
         (wasm/set! sa (wasm/- (bd_scale a) ta))
         (wasm/set! sb (wasm/- (bd_scale b) tb))
         (wasm/when (wasm/bit-or (wasm/not= la lb) (wasm/not= sa sb)) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i la))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ (wasm/+ a 24) i)) (wasm/i32-load8-u (wasm/+ (wasm/+ b 24) i)))
               (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         1))
     ;; a BIGDEC's integer part as a BIGINT (truncated toward zero)
     (wasm/defn bd_int [x]
       (wasm/let [s 0]
         (wasm/set! s (bd_scale x))
         (wasm/if (wasm/<= s 0) (bi_pow10 (bd_u x) (wasm/- 0 s)) (bi_qr (bd_u x) (bi_pow10 (bign_of_i64 1N) s) 0))))
     ;; the BIGDEC of unscaled u (a BIGINT) and scale s
     (wasm/defn bd_make [u s]
       (wasm/let [ul 0 neg 0 m 0 sl 0 r 0 p 0]
         (wasm/set! ul (wasm/i32-load u :offset 16))
         (wasm/set! neg (wasm/< s 0))
         (wasm/set! m (wasm/select (wasm/- 0 s) s neg))
         (wasm/set! sl (dec_len m))
         (wasm/set! r (nt_lit 1650746723 (wasm/+ (wasm/+ (wasm/+ ul 1) neg) sl)))
         (wasm/set! p (wasm/+ r 24))
         (wasm/memory-copy p (wasm/+ u 24) ul)
         (wasm/i32-store8 (wasm/+ p ul) 0)
         (wasm/when neg (wasm/i32-store8 (wasm/+ (wasm/+ p ul) 1) 45))
         (write_dec (wasm/+ (wasm/+ (wasm/+ p ul) 1) neg) sl m)
         r))
     ;; a BIGDEC answered by BigDecimalOps, rounded to the context (itself when there is none)
     (wasm/defn bd_mc [x]
       (wasm/when (wasm/zero? (mc_prec)) (wasm/return x))
       (bd_rnd (bd_u x) (bd_scale x)))
     (wasm/defn bd_mul [a b] (bd_make (bi_mul (bd_u a) (bd_u b)) (wasm/+ (bd_scale a) (bd_scale b))))
     (wasm/defn bd_negate [a] (bd_make (bi_negate (bd_u a)) (bd_scale a)))
     ;; the BIGDEC of a Long, a BIGINT, a RATIO (its exact decimal, or the non-terminating throw) or a BIGDEC
     (wasm/defn bd_of [x]
       (wasm/let [k 0]
         (wasm/set! k (xkind x))
         (wasm/when (wasm/= k 3) (wasm/return x))
         (wasm/when (wasm/= k 2) (wasm/return (bd_div (bd_make (rat_n x) 0) (bd_make (rat_d x) 0))))   ;; as divide (UP1 A2 slice 6)
         (bd_make (bi_of x) 0)))
     ;; java.math.BigDecimal's divideToIntegralValue: a ÷ b truncated to an integer, at the preferred scale sa - sb when
     ;; that is >= 0; below it, with as many of its trailing zeros dropped as bring it toward that scale
     (wasm/defn bd_quot [a b]
       (wasm/let [sa 0 sb 0 s 0 q 0 ps 0 sc 0 ten 0]
         (wasm/set! sa (bd_scale a))
         (wasm/set! sb (bd_scale b))
         (wasm/set! s (wasm/select sa sb (wasm/> sa sb)))
         (wasm/set! q (bi_qr (bi_pow10 (bd_u a) (wasm/- s sa)) (bi_pow10 (bd_u b) (wasm/- s sb)) 0))
         (wasm/set! ps (wasm/- sa sb))
         (wasm/when (wasm/>= ps 0) (wasm/return (bd_make (bi_pow10 q ps) ps)))
         (wasm/when (bi_zerop q) (wasm/return (bd_make q ps)))
         (wasm/set! ten (bign_of_i64 10N))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/<= sc ps))
             (wasm/br-if d (wasm/not= (bi_last q) 0))
             (wasm/set! q (bi_qr q ten 0))
             (wasm/set! sc (wasm/- sc 1))
             (wasm/br l)))
         (bd_make q sc)))
     ;; java.math.BigDecimal's remainder: a - (divideToIntegralValue a b) × b
     (wasm/defn bd_rem [a b] (bd_addsub a (bd_mul (bd_quot a b) b) 1))
     ;; ±u × 10^-s (u a BIGINT) rounded to the context's precision, as BigDecimal's doRound: the unscaled value's digits
     ;; past the precision dropped, the kept ones stepped once by the mode — a carry to one digit more drops one more —
     ;; the scale lowered by the digits dropped; UNNECESSARY throws when a dropped digit is not 0
     (wasm/defn- bd_rnd [u s]
       (wasm/let [p 0 k 0 neg 0 a 0 pk 0 q 0 r 0 c 0 m 0 up 0]
         (wasm/set! p (mc_prec))
         (wasm/set! k (wasm/- (bi_ml u) p))
         (wasm/when (wasm/bit-or (wasm/zero? p) (wasm/<= k 0)) (wasm/return (bd_make u s)))
         (wasm/set! neg (bi_negp u))
         (wasm/set! a (bi_abs u))
         (wasm/set! pk (bi_pow10 (bign_of_i64 1N) k))
         (wasm/set! q (bi_qr a pk 0))
         (wasm/set! r (bi_qr a pk 1))
         (wasm/when (bi_zerop r)
           (wasm/return (bd_make (wasm/if neg (bi_negate q) q) (wasm/- s k))))
         (wasm/set! m (nt_mc_mode))
         (wasm/when (wasm/= m 7) (wasm/return 2))
         (wasm/set! c (bi_cmp (bi_addsub r r 0) pk))   ;; the dropped digits against half a unit of the last kept one
         (wasm/set! up (wasm/cond (wasm/= m 0) 1
                                  (wasm/= m 1) 0
                                  (wasm/= m 2) (wasm/zero? neg)
                                  (wasm/= m 3) neg
                                  (wasm/= m 4) (wasm/>= c 0)
                                  (wasm/= m 5) (wasm/> c 0)
                                  :else (wasm/bit-or (wasm/> c 0) (wasm/bit-and (wasm/zero? c) (wasm/bit-and (bi_last q) 1)))))
         (wasm/when up
           (wasm/set! q (bi_addsub q (bign_of_i64 1N) 0))
           (wasm/when (wasm/> (bi_ml q) p)
             (wasm/set! q (bi_qr q (bign_of_i64 10N) 0))
             (wasm/set! k (wasm/+ k 1))))
         (bd_make (wasm/if neg (bi_negate q) q) (wasm/- s k))))
     (wasm/defn bd_scale [x]
       (wasm/let [n 0 i 0 s 0 neg 0]
         (wasm/set! n (wasm/i32-load x :offset 16))
         (wasm/set! i (wasm/+ (bd_ulen x) 1))
         ;; a negative scale (an arithmetic result's — UP1 A2 slice 3) is "-n"
         (wasm/when (wasm/bit-and (wasm/< i n) (wasm/= (wasm/i32-load8-u (wasm/+ (wasm/+ x 24) i)) 45))
           (wasm/set! neg 1)
           (wasm/set! i (wasm/+ i 1)))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/set! s (wasm/+ (wasm/* s 10) (wasm/- (wasm/i32-load8-u (wasm/+ (wasm/+ x 24) i)) 48)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/if neg (wasm/- 0 s) s)))
     ;; how many trailing zeros a nonzero BIGDEC's unscaled value has: without them, at its scale less that many, its
     ;; value is the same — java's stripTrailingZeros, which Clojure's = and hash of a BigDecimal read (the scale may go
     ;; negative: 30M is 3E+1M — UP1 A2 slice 3; it stopped at scale 0)
     (wasm/defn bd_tz [x]
       (wasm/let [l 0 t 0]
         (wasm/set! l (bd_ulen x))
         (wasm/block d
           (wasm/loop p
             (wasm/br-if d (wasm/>= t (wasm/- l 1)))
             (wasm/br-if d (wasm/not= (wasm/i32-load8-u (wasm/+ (wasm/+ x 23) (wasm/- l t))) 48))
             (wasm/set! t (wasm/+ t 1))
             (wasm/br p)))
         t))
     ;; the unscaled value as a BIGINT
     (wasm/defn bd_u [x]
       (wasm/let [neg 0]
         (wasm/set! neg (wasm/= (wasm/i32-load8-u x :offset 24) 45))
         (bi_make neg (wasm/+ (wasm/+ x 24) neg) (wasm/- (bd_ulen x) neg))))
     ;; a BIGDEC's parts: the unscaled text's length (sign included) — the index of its NUL — and its scale
     (wasm/defn bd_ulen [x]
       (wasm/let [n 0 i 0]
         (wasm/set! n (wasm/i32-load x :offset 16))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/br-if d (wasm/zero? (wasm/i32-load8-u (wasm/+ (wasm/+ x 24) i))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         i))
     ;; a BIGDEC zero (its canonical unscaled text is "0", any scale)
     (wasm/defn bd_zerop [x]
       (wasm/bit-and (wasm/= (bd_ulen x) 1) (wasm/= (wasm/i32-load8-u x :offset 24) 48)))
     (wasm/defn- bi_abs [b] (wasm/if (bi_negp b) (bi_make 0 (bi_mp b) (bi_ml b)) b))
     ;; a + b (nb 0) or a - b (nb 1)
     (wasm/defn bi_addsub [a b nb]
       (wasm/let [sa 0 sb 0 la 0 lb 0 cap 0 out 0 n 0 r 0]
         (wasm/set! sa (bi_negp a))
         (wasm/set! sb (wasm/bit-xor (bi_negp b) nb))
         (wasm/set! la (bi_ml a))
         (wasm/set! lb (bi_ml b))
         (wasm/set! cap (wasm/+ (wasm/select la lb (wasm/> la lb)) 1))
         (wasm/set! out (nt_alloc cap))
         (wasm/if (wasm/= sa sb)
           (wasm/do (wasm/set! n (dm_add (bi_mp a) la (bi_mp b) lb out))
                    (wasm/set! r (bi_make sa out n)))
           (wasm/if (wasm/>= (dm_cmp (bi_mp a) la (bi_mp b) lb) 0)
             (wasm/do (wasm/set! n (dm_sub (bi_mp a) la (bi_mp b) lb out))
                      (wasm/set! r (bi_make sa out n)))
             (wasm/do (wasm/set! n (dm_sub (bi_mp b) lb (bi_mp a) la out))
                      (wasm/set! r (bi_make sb out n)))))
         (nt_free out cap)
         r))
     (wasm/defn bi_cmp [a b]
       (wasm/let [sa 0 c 0]
         (wasm/set! sa (bi_negp a))
         (wasm/when (wasm/not= sa (bi_negp b)) (wasm/return (wasm/select -1 1 sa)))
         (wasm/set! c (dm_cmp (bi_mp a) (bi_ml a) (bi_mp b) (bi_ml b)))
         (wasm/select (wasm/- 0 c) c sa)))
     ;; gcd(|a|, |b|) — gcd(0, 0) is 0
     (wasm/defn- bi_gcd [a b]
       (wasm/let [t 0]
         (wasm/set! a (bi_abs a))
         (wasm/set! b (bi_abs b))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (bi_zerop b))
             (wasm/set! t (bi_qr a b 1))
             (wasm/set! a b)
             (wasm/set! b t)
             (wasm/br l)))
         a))
     ;; the last digit of a BIGINT's magnitude
     (wasm/defn bi_last [b] (wasm/- (wasm/i32-load8-u (wasm/+ (wasm/+ b 23) (wasm/i32-load b :offset 16))) 48))
     ;; a BIGINT's low 64 bits (java's BigInteger.longValue: the two's-complement wrap)
     (wasm/defn bi_low64 {:return :i64} [b]
       (wasm/let [p 0 n 0 i 0 acc :- :i64 0]
         (wasm/set! p (bi_mp b))
         (wasm/set! n (bi_ml b))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/set! acc (wasm/+ (wasm/* acc 10N) (wasm/i64-extend-i32-u (wasm/- (wasm/i32-load8-u (wasm/+ p i)) 48))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/if (bi_negp b) (wasm/- 0N acc) acc)))
     ;; the BIGINT of sign neg and the n digits at p (no -0)
     (wasm/defn bi_make [neg p n]
       (wasm/let [b 0]
         (wasm/when (wasm/bit-and (wasm/= n 1) (wasm/= (wasm/i32-load8-u p) 48)) (wasm/set! neg 0))
         (wasm/set! b (nt_lit 1651074926 (wasm/+ n neg)))
         (wasm/when neg (wasm/i32-store8 b 45 :offset 24))
         (wasm/memory-copy (wasm/+ (wasm/+ b 24) neg) p n)
         b))
     (wasm/defn bi_ml [b] (wasm/- (wasm/i32-load b :offset 16) (bi_negp b)))   ;; their count
     (wasm/defn bi_mp [b] (wasm/+ (wasm/+ b 24) (bi_negp b)))   ;; the magnitude's digits
     (wasm/defn bi_mul [a b]
       (wasm/let [la 0 lb 0 cap 0 out 0 n 0 r 0]
         (wasm/set! la (bi_ml a))
         (wasm/set! lb (bi_ml b))
         (wasm/set! cap (wasm/+ la lb))
         (wasm/set! out (nt_alloc cap))
         (wasm/set! n (dm_mul (bi_mp a) la (bi_mp b) lb out))
         (wasm/set! r (bi_make (wasm/bit-xor (bi_negp a) (bi_negp b)) out n))
         (nt_free out cap)
         r))
     (wasm/defn bi_negate [b] (bi_make (wasm/zero? (bi_negp b)) (bi_mp b) (bi_ml b)))
     (wasm/defn bi_negp [b] (wasm/= (wasm/i32-load8-u b :offset 24) 45))
     ;; an integer-category value (a Long or a BIGINT) as a BIGINT
     (wasm/defn bi_of [x] (wasm/if (wasm/= (xkind x) 1) x (bign_of_i64 (ec_lng_v x))))
     ;; b × 10^k (k > 0: k zeros appended; else b)
     (wasm/defn bi_pow10 [b k]
       (wasm/let [n 0 r 0]
         (wasm/when (wasm/bit-or (wasm/<= k 0) (bi_zerop b)) (wasm/return b))
         (wasm/set! n (wasm/i32-load b :offset 16))
         (wasm/set! r (nt_lit 1651074926 (wasm/+ n k)))
         (wasm/memory-copy (wasm/+ r 24) (wasm/+ b 24) n)
         (wasm/memory-fill (wasm/+ (wasm/+ r 24) n) 48 k)
         r))
     ;; a quot b (which 0: truncated toward zero) or a rem b (which 1: a's sign); b nonzero
     (wasm/defn bi_qr [a b which]
       (wasm/let [la 0 lb 0 q 0 rr 0 pk :- :i64 0 r 0]
         (wasm/set! la (bi_ml a))
         (wasm/set! lb (bi_ml b))
         (wasm/set! q (nt_alloc la))
         (wasm/set! rr (nt_alloc (wasm/+ lb 1)))
         (wasm/set! pk (dm_divmod (bi_mp a) la (bi_mp b) lb q rr))
         (wasm/set! r (wasm/if (wasm/zero? which)
                        (bi_make (wasm/bit-xor (bi_negp a) (bi_negp b)) q (wasm/i32-wrap-i64 (wasm/shr-u pk 32N)))
                        (bi_make (bi_negp a) rr (wasm/i32-wrap-i64 pk))))
         (nt_free q la)
         (nt_free rr (wasm/+ lb 1))
         r))
     (wasm/defn bi_zerop [b]
       (wasm/bit-and (wasm/= (wasm/i32-load b :offset 16) 1) (wasm/= (wasm/i32-load8-u b :offset 24) 48)))
     ;; a canonical signed decimal of v into a fresh 'bign' block
     (wasm/defn bign_of_i64 [v :- :i64]
       (wasm/let [neg 0 m :- :i64 0 len 0 blk 0 d 0]
         (wasm/set! neg (wasm/< v 0))
         (wasm/set! m (i64_abs v))
         (wasm/set! len (i64_dec_len m))
         (wasm/set! blk (nt_lit 1651074926 (wasm/+ len neg)))
         (wasm/set! d (wasm/+ blk 24))
         (wasm/when neg (wasm/i32-store8 d 45) (wasm/set! d (wasm/+ d 1)))
         (write_i64_dec d len m)
         blk))
     (wasm/defn dec_len [v]
       (wasm/let [n 0]
         (wasm/set! n 1)
         (wasm/block done
           (wasm/loop L
             (wasm/br-if done (wasm/<u v 10))
             (wasm/set! v (wasm/div-u v 10))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br L)))
         n))
     ;; a + b into out (room for max(la, lb) + 1 digits): the sum's digit count
     (wasm/defn- dm_add [pa la pb lb out]
       (wasm/let [n 0 i 1 c 0 s 0]
         (wasm/set! n (wasm/+ (wasm/select la lb (wasm/> la lb)) 1))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/> i n))
             (wasm/set! s c)
             (wasm/when (wasm/<= i la) (wasm/set! s (wasm/+ s (wasm/- (wasm/i32-load8-u (wasm/+ pa (wasm/- la i))) 48))))
             (wasm/when (wasm/<= i lb) (wasm/set! s (wasm/+ s (wasm/- (wasm/i32-load8-u (wasm/+ pb (wasm/- lb i))) 48))))
             (wasm/set! c (wasm/>= s 10))
             (wasm/when c (wasm/set! s (wasm/- s 10)))
             (wasm/i32-store8 (wasm/+ out (wasm/- n i)) (wasm/+ s 48))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (dm_trim out n)))
     ;; a against b: -1, 0 or 1
     (wasm/defn- dm_cmp [pa la pb lb]
       (wasm/let [i 0 ca 0 cb 0]
         (wasm/when (wasm/< la lb) (wasm/return -1))
         (wasm/when (wasm/> la lb) (wasm/return 1))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i la))
             (wasm/set! ca (wasm/i32-load8-u (wasm/+ pa i)))
             (wasm/set! cb (wasm/i32-load8-u (wasm/+ pb i)))
             (wasm/when (wasm/< ca cb) (wasm/return -1))
             (wasm/when (wasm/> ca cb) (wasm/return 1))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         0))
     ;; the m limbs at w (leading zero limbs allowed) as digits at out, no leading 0 (but "0" itself): their count —
     ;; the top limb's digits unpadded, every lower limb's nine, so the count is exact and out needs no slack
     (wasm/defn- dm_digits [w m out]
       (wasm/let [v 0 dg 0 n 0 i 0 j 0 t 0]
         (wasm/block dz
           (wasm/loop lz
             (wasm/br-if dz (wasm/<= m 1))
             (wasm/br-if dz (wasm/not= (wasm/i32-load (wasm/+ w (wasm/shl (wasm/- m 1) 2))) 0))
             (wasm/set! m (wasm/- m 1))
             (wasm/br lz)))
         (wasm/set! v (wasm/i32-load (wasm/+ w (wasm/shl (wasm/- m 1) 2))))
         (wasm/set! dg 1)
         (wasm/set! t (wasm/div-u v 10))
         (wasm/block dc
           (wasm/loop lc
             (wasm/br-if dc (wasm/= t 0))
             (wasm/set! dg (wasm/+ dg 1))
             (wasm/set! t (wasm/div-u t 10))
             (wasm/br lc)))
         (wasm/set! n (wasm/+ dg (wasm/* 9 (wasm/- m 1))))
         (wasm/set! j n)
         (wasm/set! i 0)
         (wasm/block dl
           (wasm/loop ll
             (wasm/br-if dl (wasm/>= i m))
             (wasm/set! v (wasm/i32-load (wasm/+ w (wasm/shl i 2))))
             (wasm/set! t (wasm/if (wasm/= (wasm/+ i 1) m) dg 9))
             (wasm/block dk
               (wasm/loop lk
                 (wasm/br-if dk (wasm/= t 0))
                 (wasm/set! j (wasm/- j 1))
                 (wasm/i32-store8 (wasm/+ out j) (wasm/+ (wasm/rem-u v 10) 48))
                 (wasm/set! v (wasm/div-u v 10))
                 (wasm/set! t (wasm/- t 1))
                 (wasm/br lk)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br ll)))
         n))
     ;; a ÷ b (b > 0): the quotient's digits into q (room for la), the remainder's into r (room for lb + 1) — answers
     ;; (the quotient's digit count << 32) | the remainder's. Knuth's algorithm D in base 10^9 (TAOCP 4.3.1; the
     ;; divisor normalized by d = B / (v[n-1] + 1), the trial digit from the top two limbs with its two-limb check,
     ;; one add-back when the subtraction goes negative); a one-limb divisor by short division; a < b answers 0 and a
     (wasm/defn- dm_divmod {:return :i64} [pa la pb lb q r]
       (wasm/let [m 0 n 0 cap 0 w 0 wu 0 wv 0 wun 0 wvn 0 wq 0 i 0 j 0 ql 0 rl 0
                  bb :- :i64 0 dd :- :i64 0 t :- :i64 0 c :- :i64 0 k :- :i64 0 p :- :i64 0
                  qhat :- :i64 0 rhat :- :i64 0 vtop :- :i64 0 vnext :- :i64 0]
         (wasm/when (wasm/< (dm_cmp pa la pb lb) 0)
           (wasm/i32-store8 q 48)
           (wasm/memory-copy r pa la)
           (wasm/return (wasm/bit-or (wasm/shl 1N 32N) (wasm/i64-extend-i32-u la))))
         (wasm/set! bb (wasm/i64-const "0x3b9aca00"))
         (wasm/set! m (wasm/div-u (wasm/+ la 8) 9))
         (wasm/set! n (wasm/div-u (wasm/+ lb 8) 9))
         ;; scratch: u (m) · v (n) · un (m + 1) · vn (n) · the quotient (m) limbs
         (wasm/set! cap (wasm/shl (wasm/+ (wasm/+ (wasm/* 3 m) (wasm/* 2 n)) 1) 2))
         (wasm/set! w (nt_alloc cap))
         (wasm/set! wu w)
         (wasm/set! wv (wasm/+ wu (wasm/shl m 2)))
         (wasm/set! wun (wasm/+ wv (wasm/shl n 2)))
         (wasm/set! wvn (wasm/+ wun (wasm/shl (wasm/+ m 1) 2)))
         (wasm/set! wq (wasm/+ wvn (wasm/shl n 2)))
         (wasm/set! m (dm_limbs pa la wu))
         (wasm/set! n (dm_limbs pb lb wv))
         (wasm/when (wasm/= n 1)
           ;; short division by the one limb
           (wasm/set! dd (wasm/i64-extend-i32-u (wasm/i32-load wv)))
           (wasm/set! k 0N)
           (wasm/set! i (wasm/- m 1))
           (wasm/block ds
             (wasm/loop ls
               (wasm/br-if ds (wasm/< i 0))
               (wasm/set! t (wasm/+ (wasm/* k bb) (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wu (wasm/shl i 2))))))
               (wasm/i32-store (wasm/+ wq (wasm/shl i 2)) (wasm/i32-wrap-i64 (wasm/div-u t dd)))
               (wasm/set! k (wasm/rem-u t dd))
               (wasm/set! i (wasm/- i 1))
               (wasm/br ls)))
           (wasm/i32-store wun (wasm/i32-wrap-i64 k))
           (wasm/set! ql (dm_digits wq m q))
           (wasm/set! rl (dm_digits wun 1 r))
           (nt_free w cap)
           (wasm/return (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u ql) 32N) (wasm/i64-extend-i32-u rl))))
         ;; normalize: vn = v × d, un = u × d (m + 1 limbs), d = B / (v[n-1] + 1)
         (wasm/set! dd (wasm/div-u bb (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wv (wasm/shl (wasm/- n 1) 2)))) 1N)))
         (wasm/set! c 0N)
         (wasm/set! i 0)
         (wasm/block dv
           (wasm/loop lv
             (wasm/br-if dv (wasm/>= i n))
             (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wv (wasm/shl i 2)))) dd) c))
             (wasm/i32-store (wasm/+ wvn (wasm/shl i 2)) (wasm/i32-wrap-i64 (wasm/rem-u t bb)))
             (wasm/set! c (wasm/div-u t bb))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lv)))
         (wasm/set! c 0N)
         (wasm/set! i 0)
         (wasm/block du
           (wasm/loop lu
             (wasm/br-if du (wasm/>= i m))
             (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wu (wasm/shl i 2)))) dd) c))
             (wasm/i32-store (wasm/+ wun (wasm/shl i 2)) (wasm/i32-wrap-i64 (wasm/rem-u t bb)))
             (wasm/set! c (wasm/div-u t bb))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lu)))
         (wasm/i32-store (wasm/+ wun (wasm/shl m 2)) (wasm/i32-wrap-i64 c))
         (wasm/set! vtop (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wvn (wasm/shl (wasm/- n 1) 2)))))
         (wasm/set! vnext (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wvn (wasm/shl (wasm/- n 2) 2)))))
         (wasm/set! j (wasm/- m n))
         (wasm/block dj
           (wasm/loop lj
             (wasm/br-if dj (wasm/< j 0))
             ;; the trial digit from un[j+n], un[j+n-1], checked against un[j+n-2]
             (wasm/set! t (wasm/+ (wasm/* (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl (wasm/+ j n) 2)))) bb)
                                  (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl (wasm/- (wasm/+ j n) 1) 2))))))
             (wasm/set! qhat (wasm/div-u t vtop))
             (wasm/set! rhat (wasm/rem-u t vtop))
             (wasm/block dc
               (wasm/loop lc
                 (wasm/br-if dc (wasm/bit-and (wasm/< qhat bb)
                                              (wasm/<= (wasm/* qhat vnext)
                                                       (wasm/+ (wasm/* rhat bb)
                                                               (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl (wasm/- (wasm/+ j n) 2) 2))))))))
                 (wasm/set! qhat (wasm/- qhat 1N))
                 (wasm/set! rhat (wasm/+ rhat vtop))
                 (wasm/br-if dc (wasm/>= rhat bb))
                 (wasm/br lc)))
             ;; un[j..j+n] -= qhat × vn
             (wasm/set! k 0N)
             (wasm/set! i 0)
             (wasm/block dm
               (wasm/loop lm
                 (wasm/br-if dm (wasm/>= i n))
                 (wasm/set! p (wasm/* qhat (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wvn (wasm/shl i 2))))))
                 (wasm/set! t (wasm/- (wasm/- (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl (wasm/+ i j) 2)))) k)
                                      (wasm/rem-u p bb)))
                 (wasm/set! k (wasm/div-u p bb))
                 (wasm/when (wasm/< t 0N) (wasm/set! t (wasm/+ t bb)) (wasm/set! k (wasm/+ k 1N)))
                 (wasm/when (wasm/< t 0N) (wasm/set! t (wasm/+ t bb)) (wasm/set! k (wasm/+ k 1N)))
                 (wasm/i32-store (wasm/+ wun (wasm/shl (wasm/+ i j) 2)) (wasm/i32-wrap-i64 t))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br lm)))
             (wasm/set! t (wasm/- (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl (wasm/+ j n) 2)))) k))
             (wasm/when (wasm/< t 0N)
               ;; the trial digit was one too big: add vn back
               (wasm/set! qhat (wasm/- qhat 1N))
               (wasm/set! c 0N)
               (wasm/set! i 0)
               (wasm/block db
                 (wasm/loop lb2
                   (wasm/br-if db (wasm/>= i n))
                   (wasm/set! p (wasm/+ (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl (wasm/+ i j) 2))))
                                                (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wvn (wasm/shl i 2)))))
                                        c))
                   (wasm/i32-store (wasm/+ wun (wasm/shl (wasm/+ i j) 2)) (wasm/i32-wrap-i64 (wasm/rem-u p bb)))
                   (wasm/set! c (wasm/div-u p bb))
                   (wasm/set! i (wasm/+ i 1))
                   (wasm/br lb2)))
               (wasm/set! t (wasm/+ t c)))
             (wasm/i32-store (wasm/+ wun (wasm/shl (wasm/+ j n) 2)) (wasm/i32-wrap-i64 t))
             (wasm/i32-store (wasm/+ wq (wasm/shl j 2)) (wasm/i32-wrap-i64 qhat))
             (wasm/set! j (wasm/- j 1))
             (wasm/br lj)))
         ;; the remainder is un[0..n) / d
         (wasm/set! k 0N)
         (wasm/set! i (wasm/- n 1))
         (wasm/block dr
           (wasm/loop lr
             (wasm/br-if dr (wasm/< i 0))
             (wasm/set! t (wasm/+ (wasm/* k bb) (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wun (wasm/shl i 2))))))
             (wasm/i32-store (wasm/+ wun (wasm/shl i 2)) (wasm/i32-wrap-i64 (wasm/div-u t dd)))
             (wasm/set! k (wasm/rem-u t dd))
             (wasm/set! i (wasm/- i 1))
             (wasm/br lr)))
         (wasm/set! ql (dm_digits wq (wasm/+ (wasm/- m n) 1) q))
         (wasm/set! rl (dm_digits wun n r))
         (nt_free w cap)
         (wasm/bit-or (wasm/shl (wasm/i64-extend-i32-u ql) 32N) (wasm/i64-extend-i32-u rl))))
     ;; MEASURED on the committed builder (eve/test/eve/runner/vs_bigint_probe.vs, 2026-10-23): a 255-bit multiply
     ;; 64 µs, a 510-bit ÷ 255-bit quotient 438 µs, a 255-bit modpow 166 ms — digit-by-digit schoolbook with a
     ;; repeated-subtraction quotient digit, ~400× the JVM's. The lane converts both operands to limbs (linear), multiplies
     ;; or divides limb-wise (Knuth's algorithm D, u64 intermediates), and writes the result's digits back (linear);
     ;; the block format ('bign': the canonical signed decimal) is untouched, as is every caller.
     ;; the n digits at p as limbs at w (room for (n + 8) / 9 limbs): their count (n ≥ 1; the top limb is 0 only for "0")
     (wasm/defn- dm_limbs [p n w]
       (wasm/let [m 0 e 0 s 0 v 0 i 0]
         (wasm/set! e n)
         (wasm/block dz
           (wasm/loop lz
             (wasm/br-if dz (wasm/<= e 0))
             (wasm/set! s (wasm/- e 9))
             (wasm/when (wasm/< s 0) (wasm/set! s 0))
             (wasm/set! v 0)
             (wasm/set! i s)
             (wasm/block dg
               (wasm/loop lg
                 (wasm/br-if dg (wasm/>= i e))
                 (wasm/set! v (wasm/+ (wasm/* v 10) (wasm/- (wasm/i32-load8-u (wasm/+ p i)) 48)))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br lg)))
             (wasm/i32-store (wasm/+ w (wasm/shl m 2)) v)
             (wasm/set! m (wasm/+ m 1))
             (wasm/set! e s)
             (wasm/br lz)))
         m))
     ;; a × b into out (room for la + lb digits): the product's digit count — a's, b's and the product's limbs in one
     ;; scratch block, freed here
     (wasm/defn- dm_mul [pa la pb lb out]
       (wasm/let [ma 0 mb 0 cap 0 w 0 wa 0 wb 0 wp 0 i 0 j 0 n 0 q 0 t :- :i64 0 c :- :i64 0 ai :- :i64 0 bb :- :i64 0]
         (wasm/set! bb (wasm/i64-const "0x3b9aca00"))
         (wasm/set! ma (wasm/div-u (wasm/+ la 8) 9))
         (wasm/set! mb (wasm/div-u (wasm/+ lb 8) 9))
         (wasm/set! cap (wasm/shl (wasm/* 2 (wasm/+ ma mb)) 2))
         (wasm/set! w (nt_alloc cap))
         (wasm/set! wa w)
         (wasm/set! wb (wasm/+ wa (wasm/shl ma 2)))
         (wasm/set! wp (wasm/+ wb (wasm/shl mb 2)))
         (wasm/drop (dm_limbs pa la wa))
         (wasm/drop (dm_limbs pb lb wb))
         (wasm/memory-fill wp 0 (wasm/shl (wasm/+ ma mb) 2))
         (wasm/block di
           (wasm/loop li
             (wasm/br-if di (wasm/>= i ma))
             (wasm/set! ai (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wa (wasm/shl i 2)))))
             (wasm/set! c 0N)
             (wasm/set! j 0)
             (wasm/block dj
               (wasm/loop lj
                 (wasm/br-if dj (wasm/>= j mb))
                 (wasm/set! q (wasm/+ wp (wasm/shl (wasm/+ i j) 2)))
                 (wasm/set! t (wasm/+ (wasm/+ (wasm/i64-extend-i32-u (wasm/i32-load q))
                                              (wasm/* ai (wasm/i64-extend-i32-u (wasm/i32-load (wasm/+ wb (wasm/shl j 2))))))
                                      c))
                 (wasm/i32-store q (wasm/i32-wrap-i64 (wasm/rem-u t bb)))
                 (wasm/set! c (wasm/div-u t bb))
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br lj)))
             (wasm/i32-store (wasm/+ wp (wasm/shl (wasm/+ i mb) 2)) (wasm/i32-wrap-i64 c))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br li)))
         (wasm/set! n (dm_digits wp (wasm/+ ma mb) out))
         (nt_free w cap)
         n))
     ;; a - b (a >= b) into out (room for la digits; out may be a's own): the difference's digit count
     (wasm/defn- dm_sub [pa la pb lb out]
       (wasm/let [i 1 b 0 s 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/> i la))
             (wasm/set! s (wasm/- (wasm/- (wasm/i32-load8-u (wasm/+ pa (wasm/- la i))) 48) b))
             (wasm/when (wasm/<= i lb) (wasm/set! s (wasm/- s (wasm/- (wasm/i32-load8-u (wasm/+ pb (wasm/- lb i))) 48))))
             (wasm/set! b (wasm/< s 0))
             (wasm/when b (wasm/set! s (wasm/+ s 10)))
             (wasm/i32-store8 (wasm/+ out (wasm/- la i)) (wasm/+ s 48))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (dm_trim out la)))
     ;; p's n digits without their leading 0s (one digit stays), moved to p: answers how many are left
     (wasm/defn dm_trim [p n]
       (wasm/let [z 0]
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= (wasm/+ z 1) n))
             (wasm/br-if d (wasm/not= (wasm/i32-load8-u (wasm/+ p z)) 48))
             (wasm/set! z (wasm/+ z 1))
             (wasm/br l)))
         (wasm/when (wasm/> z 0) (wasm/memory-copy p (wasm/+ p z) (wasm/- n z)))
         (wasm/- n z)))
     (wasm/defn i64_abs {:return :i64} [v :- :i64]
       (wasm/if (wasm/< v 0)
         (wasm/- 0 v)
         v))
     ;; ratio-literal(s) -> the JS leg is `c5_ratioLiteral`:
     ;; split "n/d" · BigInt both (empty side throws) · d == 0 throws
     ;; ("Divide by zero") · sign normalised onto n · gcd-reduced · d == 1 →
     ;; an INTEGER (a JS number when |n| ≤ 2^53−1, else a BigInt) · else the
     ;; ratio object {n, d}. Emitted here as: a FLOAT64 box · a 'bign' block ·
     ;; a 'rato' block (0x7261746f) with content `n ‖ \x00 ‖ d`, both canonical
     ;; decimals. DOMAIN, stated: magnitudes are parsed into i64 — a side with
     ;; more than 18 digits TRAPS where the JS leg computes with BigInt. That is
     ;; a recorded NARROWING (loud, never a wrong value); widen it by an i64×2
     ;; long division when a literal needs it. Every JS-throw path traps.
     (wasm/defn i64_dec_len [v :- :i64]
       (wasm/let [n 0]
         (wasm/set! n 1)
         (wasm/block done
           (wasm/loop L
             (wasm/br-if done (wasm/<u v 10))
             (wasm/set! v (wasm/div-u v 10))
             (wasm/set! n (wasm/+ n 1))
             (wasm/br L)))
         n))
     ;; gcd(|a|,|b|) with gcd(0,0) = 1 — -c5-gcd verbatim
     (wasm/defn i64_gcd {:return :i64} [a :- :i64 b :- :i64]
       (wasm/let [t :- :i64 0]
         (wasm/set! a (i64_abs a))
         (wasm/set! b (i64_abs b))
         (wasm/block done
           (wasm/loop L
             (wasm/br-if done (wasm/zero? b))
             (wasm/set! t (wasm/rem-u a b))
             (wasm/set! a b)
             (wasm/set! b t)
             (wasm/br L)))
         (wasm/if (wasm/zero? a) 1 a)))
     ;; Clojure's with-precision binds *math-context* to a java.math.MathContext — a precision and a RoundingMode — and
     ;; BigDecimalOps answers each add / subtract / multiply / divide / negate (inc and dec are adds) as x.op(y, mc):
     ;; the result rounded to that many digits. The context lives in the box table ($bcache +32816 the precision, 0 for
     ;; none — the exact ops; +32820 the mode, java.math.RoundingMode's ordinal: 0 UP · 1 DOWN · 2 CEILING · 3 FLOOR ·
     ;; 4 HALF_UP · 5 HALF_DOWN · 6 HALF_EVEN · 7 UNNECESSARY); core.vs's with-precision* sets it around its body and
     ;; restores it on every way out. MEASURED before (the board at main 3c0c9d39): every with-precision row RUN-TRIP
     ;; with-precision* — the name had no row.
     (wasm/defn- mc_prec [] (wasm/global-get ThreadUnsafe_THW_MC_PREC))
     (wasm/defn rat_cmp [a b] (bi_cmp (bi_mul (rq_n a) (rq_d b)) (bi_mul (rq_n b) (rq_d a))))
     (wasm/defn rat_d [x]
       (wasm/let [z 0]
         (wasm/set! z (rat_nul x))
         (bi_make 0 (wasm/+ (wasm/+ x 25) z) (wasm/- (wasm/- (wasm/i32-load x :offset 16) z) 1))))
     ;; n ÷ d (two BIGINTs, d nonzero) as Clojure's Numbers.divide(BigInteger, BigInteger) answers it: reduced, a BigInt
     ;; when the denominator is 1, else a RATIO with the sign on its numerator
     (wasm/defn rat_make [n d]
       (wasm/let [g 0 neg 0 ml 0 dl 0 r 0 p 0]
         (wasm/set! g (bi_gcd n d))
         (wasm/set! n (bi_qr n g 0))
         (wasm/set! d (bi_qr d g 0))
         (wasm/set! neg (wasm/bit-xor (bi_negp n) (bi_negp d)))
         (wasm/set! ml (bi_ml n))
         (wasm/set! dl (bi_ml d))
         (wasm/when (wasm/bit-and (wasm/= dl 1) (wasm/= (wasm/i32-load8-u (bi_mp d)) 49))
           (wasm/return (bi_make neg (bi_mp n) ml)))
         (wasm/set! r (nt_lit 1918989423 (wasm/+ (wasm/+ (wasm/+ neg ml) 1) dl)))
         (wasm/set! p (wasm/+ r 24))
         (wasm/when neg (wasm/i32-store8 p 45))
         (wasm/memory-copy (wasm/+ p neg) (bi_mp n) ml)
         (wasm/i32-store8 (wasm/+ (wasm/+ p neg) ml) 0)
         (wasm/memory-copy (wasm/+ (wasm/+ (wasm/+ p neg) ml) 1) (bi_mp d) dl)
         r))
     ;; its numerator, its denominator, as BIGINTs
     (wasm/defn rat_n [x]
       (wasm/let [neg 0]
         (wasm/set! neg (wasm/= (wasm/i32-load8-u x :offset 24) 45))
         (bi_make neg (wasm/+ (wasm/+ x 24) neg) (wasm/- (rat_nul x) neg))))
     (wasm/defn rat_nul [x]   ;; the NUL's index
       (wasm/let [n 0 i 0]
         (wasm/set! n (wasm/i32-load x :offset 16))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/br-if d (wasm/zero? (wasm/i32-load8-u (wasm/+ (wasm/+ x 24) i))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         i))
     ;; Clojure's RatioOps over two Ratio-or-integers: op 0 +, 1 -, 2 ×, 3 ÷ (b nonzero)
     (wasm/defn rat_op [a b op]
       (wasm/let [an 0 ad 0 bn 0 bd 0]
         (wasm/set! an (rq_n a))
         (wasm/set! ad (rq_d a))
         (wasm/set! bn (rq_n b))
         (wasm/set! bd (rq_d b))
         (wasm/when (wasm/= op 2) (wasm/return (rat_make (bi_mul an bn) (bi_mul ad bd))))
         (wasm/when (wasm/= op 3) (wasm/return (rat_make (bi_mul an bd) (bi_mul ad bn))))
         (rat_make (bi_addsub (bi_mul an bd) (bi_mul bn ad) (wasm/= op 1)) (bi_mul ad bd))))
     ;; RatioOps' quotient: (an × bd) quot (ad × bn), a BigInt (b nonzero)
     (wasm/defn rat_quot [a b] (bi_qr (bi_mul (rq_n a) (rq_d b)) (bi_mul (rq_d a) (rq_n b)) 0))
     (wasm/defn- rq_d [x] (wasm/if (wasm/= (xkind x) 2) (rat_d x) (bign_of_i64 1N)))
     ;; a Ratio-or-integer's numerator, denominator (an integer's is 1)
     (wasm/defn- rq_n [x] (wasm/if (wasm/= (xkind x) 2) (rat_n x) (bi_of x)))
     ;; writes `v` right-aligned into [dst, dst+len)
     (wasm/defn write_dec {:return :none} [dst len v]
       (wasm/let [p 0]
         (wasm/set! p (wasm/+ dst len))
         (wasm/block done
           (wasm/loop L
             (wasm/set! p (wasm/- p 1))
             (wasm/i32-store8 p (wasm/+ 48 (wasm/rem-u v 10)))
             (wasm/set! v (wasm/div-u v 10))
             (wasm/br-if done (wasm/<= p dst))
             (wasm/br L)))))
     (wasm/defn write_i64_dec {:return :none} [dst :- :i32 len :- :i32 v :- :i64]
       (wasm/let [p 0]
         (wasm/set! p (wasm/+ dst len))
         (wasm/block done
           (wasm/loop L
             (wasm/set! p (wasm/- p 1))
             (wasm/i32-store8 p (wasm/+ 48 (wasm/i32-wrap-i64 (wasm/rem-u v 10))))
             (wasm/set! v (wasm/div-u v 10))
             (wasm/br-if done (wasm/<= p dst))
             (wasm/br L)))))
     ;; a BIGINT whose value is a long: at most 18 digits always, 19 when at most 2^63 - 1 (2^63 when negative)
     (wasm/defn xb_fits [x]
       (wasm/let [n 0 p 0 i 0 m 0 acc :- :i64 0]
         (wasm/set! n (wasm/i32-load x :offset 16))
         (wasm/set! p (wasm/+ x 24))
         (wasm/when (wasm/= (wasm/i32-load8-u p) 45)
           (wasm/set! p (wasm/+ p 1))
           (wasm/set! n (wasm/- n 1))
           (wasm/set! m 1))
         (wasm/when (wasm/< n 19) (wasm/return 1))
         (wasm/when (wasm/> n 19) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/set! acc (wasm/+ (wasm/* acc 10) (wasm/i64-extend-i32-u (wasm/- (wasm/i32-load8-u (wasm/+ p i)) 48))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/<=u acc (wasm/+ 9223372036854775807N (wasm/i64-extend-i32-u m)))))
     ;; a BIGINT's value as an i64 ($xb_fits holds)
     (wasm/defn xb_i64 {:return :i64} [x]
       (wasm/let [n 0 p 0 i 0 neg 0 acc :- :i64 0]
         (wasm/set! n (wasm/i32-load x :offset 16))
         (wasm/set! p (wasm/+ x 24))
         (wasm/when (wasm/= (wasm/i32-load8-u p) 45) (wasm/set! neg 1) (wasm/set! i 1))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/set! acc (wasm/+ (wasm/* acc 10) (wasm/i64-extend-i32-u (wasm/- (wasm/i32-load8-u (wasm/+ p i)) 48))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/if neg (wasm/- 0 acc) acc)))
     ;; two exact blocks' contents, byte for byte
     (wasm/defn xbytes_eq [a b]
       (wasm/let [n 0 i 0]
         (wasm/set! n (wasm/i32-load a :offset 16))
         (wasm/when (wasm/not= n (wasm/i32-load b :offset 16)) (wasm/return 0))
         (wasm/block d
           (wasm/loop l
             (wasm/br-if d (wasm/>= i n))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ (wasm/+ a 24) i)) (wasm/i32-load8-u (wasm/+ (wasm/+ b 24) i)))
               (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         1))
     ;; The reader's literal blocks above ARE the program's values of those classes (one representation per class: the
     ;; toolchain's DSL data reads the same 'bign' blocks): the content @+24, its length @+16 — a BIGINT its canonical
     ;; decimal, a RATIO its reduced `n NUL d`, a BIGDEC its canonical unscaled digits `NUL` its scale (never negative:
     ;; the reader pads an exponent's zeros). Clojure's `=` is by category and value: a BIGINT equals a long of the same
     ;; value (`(= 1N 1)`), a RATIO only a ratio, a BIGDEC a bigdec of the same value at any scale (`(= 1.5M 1.50M)`,
     ;; java's compareTo); `hash` agrees. MEASURED before (main 3c0c9d39): `1/2` and `0.5M` did not compile
     ;; (`vs-analyze: unported form ?`), `(= 1N 1N)` was false, `(pr-str 1N)` printed 1.
     ;; $xkind: 1 BIGINT · 2 RATIO · 3 BIGDEC · 0 anything else (nil, a raw scalar and a handle included)
     (wasm/defn xkind [x]
       (wasm/let [tk 0]
         (wasm/when (wasm/<u x 65536) (wasm/return 0))
         (wasm/when (wasm/>=u x (wasm/shl (wasm/memory-size) 16)) (wasm/return 0))
         (wasm/set! tk (wasm/i32-load x))
         (wasm/when (wasm/= tk 1651074926) (wasm/return 1))
         (wasm/when (wasm/= tk 1918989423) (wasm/return 2))
         (wasm/when (wasm/= tk 1650746723) (wasm/return 3))
         0))
   ])
