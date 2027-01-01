;; base.vs — what the translator stands on: the refusals, the heap, growable arrays, the output, texts, sorting, SHA-1.
;; In the spelling of vs.toolchain.modc-surface.
;;
;; THE HEAP is a bump pointer over the module's own memory. A run starts it again at the end of the static data, so
;; nothing is ever freed and nothing is zero: whoever allocates a block writes every word it reads.
;;
;; THE OUTPUT goes out a stretch at a time: what is written lies in chunks of the heap, and PIECES lists it, (start, end)
;; pairs in order. The caller writes those bytes where they belong and the same chunks are used again (`out-reset`), so
;; the memory a run takes follows its largest function, not the module. `cut` ends the piece being written, so a range
;; of the list names a stretch of text: a function's body is written before its head (its stack slots are known only at
;; its end) and listed after it.

(ns base)

(memory mem 32 65536)
(tag bail)                              ;; the run is over: STATUS and MSG say why
(global STATUS 0) (global MSG 0)
(const INVALID 1) (const UNSUPPORTED 3) ;; the module is no valid one · a valid one this engine does not take

(global HEAP HEAP0) (global HP 0) (global TOP 0)      ;; its start, the next free byte, the memory's end
(global PIECES 0)                       ;; a vec: start, end, start, end …
(global OP 0) (global OE 0)             ;; the next output byte, the chunk's end
(global PS 0)                           ;; the open piece's start
(global CUT-OFF 0)                      ;; the bytes of the pieces before it, since the last out-reset
(global CHUNKS 0) (global USED 0)       ;; a vec: every chunk there is · how many of them are in use
(global TX 0)                           ;; the text being built (text-open), 0: none
(global OP1 0) (global OE1 0)           ;; the output's OP and OE meanwhile

;; ── refusals ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn bad :never [msg] (set! STATUS INVALID) (set! MSG msg) (throw bail))
(defn too-big :never [] (set! STATUS UNSUPPORTED) (set! MSG "a module this large (the translator's 4 GB)") (throw bail))

;; ── the heap ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn alloc [n]
  (let [p HP q (+ p (bit-and (+ n 15) 0xfffffff0))]
    (when (or (< q p) (> n 0xfff00000)) (too-big))
    (when (> q TOP)
      (let [pages (memory-size) want (- (+ (shr q 16) 1) pages) more (div pages 4)]
        (when (> q 0xfff00000) (too-big))
        (when (< want more) (set! want more))
        (when (> (+ pages want) 65535) (set! want (- 65535 pages)))
        (when (= (memory-grow want) 0xffffffff) (too-big))
        (set! TOP (shl (memory-size) 16))
        (when (> q TOP) (too-big))))
    (set! HP q)
    p))

(defn words-0 [n] (let [p (alloc (* 4 n))] (fill p 0 (* 4 n)) p))

(fields V_ AT N CAP)

(defn vec-new [cap]
  (let [v (alloc V_SIZE)] (st v V_AT (alloc (* 4 cap))) (st v V_N 0) (st v V_CAP cap) v))

(defn vpush :none [v x]
  (let [n (ld v V_N) cap (ld v V_CAP)]
    (when (= n cap)
      (let [p (alloc (* 8 cap))]
        (copy p (ld v V_AT) (* 4 cap))
        (st v V_AT p) (st v V_CAP (* 2 cap))))
    (st (+ (ld v V_AT) (* 4 n)) 0 x)
    (st v V_N (inc n))))

(defn vat [v i] (ld (+ (ld v V_AT) (* 4 i))))
(defn vlen [v] (ld v V_N))

;; ── the output ────────────────────────────────────────────────────────────────────────────────────────────────

(const CHUNK 65536)

(defn cut :none []
  (when (> OP PS) (add! CUT-OFF (- OP PS)) (vpush PIECES PS) (vpush PIECES OP))
  (set! PS OP))

(defn written "the bytes written since the last out-reset" [] (+ CUT-OFF (- OP PS)))

(defn new-chunk :none "room for n bytes in a row; n is a chunk at most, unless a text is being built" [n]
  (if TX
    (let [have (- OP TX) size (+ (* 2 (+ have n)) 64) p (alloc size)]
      (copy p TX have)
      (set! TX p) (set! OP (+ p have)) (set! OE (+ p size)))
    (do (cut)
        (when (= USED (vlen CHUNKS)) (vpush CHUNKS (alloc CHUNK)))
        (set! OP (vat CHUNKS USED)) (set! PS OP) (set! OE (+ OP CHUNK))
        (inc! USED))))

(defn out-start :none [] (set! CHUNKS (vec-new 16)) (set! PIECES (vec-new 1024)) (set! TX 0) (out-reset))

(defn out-reset :none "what was written has been taken: from the first chunk on again" []
  (set! USED 0) (set! OP 0) (set! PS 0) (set! OE 0)
  (new-chunk 1)
  (set! CUT-OFF 0)
  (st PIECES V_N 0))

(defn room :none [n] (when (> n (- OE OP)) (new-chunk n)))

(defn putc :none [c] (when (= OP OE) (new-chunk 1)) (st8 OP 0 c) (inc! OP))
(defn putn :none [p n]
  (when (> n (- OE OP))
    (if TX
      (new-chunk n)
      (while (> n (- OE OP))
        (let [k (- OE OP)] (copy OP p k) (add! OP k) (add! p k) (set! n (- n k)) (new-chunk 1)))))
  (copy OP p n)
  (add! OP n))
(defn puts :none [s] (putn (+ s 4) (ld s)))

(defn putu :none [n]
  (when (> 10 (- OE OP)) (new-chunk 10))
  (cond (< n 10) (do (st8 OP 0 (+ \0 n)) (inc! OP))
        (< n 100) (do (st8 OP 0 (+ \0 (div n 10))) (st8 OP 1 (+ \0 (rem n 10))) (add! OP 2))
        :else (let [k 2 lim 100]
                (while (and (< k 10) (>= n lim)) (inc! k) (set! lim (if (= k 10) 0 (* lim 10))))
                (let [q (+ OP k)]
                  (add! OP k)
                  (while (> k 0) (set! q (dec q)) (st8 q 0 (+ \0 (rem n 10))) (set! n (div n 10)) (set! k (dec k)))))))

(defn putu64 :none [:i64 n]
  (if (= 0 (wrap (shr n 32)))
    (putu (wrap n))
    (let [:i64 q (div n 1000000000) r (wrap (rem n 1000000000)) lim 100000000]
      (putu64 q)
      (while (> lim 0) (putc (+ \0 (rem (div r lim) 10))) (set! lim (div lim 10))))))

(defn puti64 :none [:i64 n]
  (if (<s n 0) (do (putc \-) (putu64 (- 0 n))) (putu64 n)))

(defn hexdigit [d] (if (< d 10) (+ \0 d) (+ 87 d)))
(defn hex2 :none [b] (putc (hexdigit (shr b 4))) (putc (hexdigit (bit-and b 15))))

(defn puthex64 :none [:i64 n]
  (let [sh 60]
    (while (and (> sh 0) (= 0 (wrap (shr n (u64 sh))))) (set! sh (- sh 4)))
    (while 1
      (putc (hexdigit (bit-and 15 (wrap (shr n (u64 sh))))))
      (when (= sh 0) (break))
      (set! sh (- sh 4)))))

(defn puthex :none [n] (puthex64 (u64 n)))

;; A text of its own, built with the output's functions: [length][bytes]. One at a time.
(defn text-open :none []
  (set! OP1 OP) (set! OE1 OE)
  (set! TX (alloc 256))
  (set! OP (+ TX 4)) (set! OE (+ TX 256)))

(defn text-close []
  (let [t TX end OP]
    (when (= HP (bit-and (+ OE 15) 0xfffffff0)) (set! HP (bit-and (+ OP 15) 0xfffffff0)))
    (st t 0 (- (- end t) 4))
    (set! TX 0) (set! OP OP1) (set! OE OE1)
    t))

(defn text-of [p n] (let [t (alloc (+ n 4))] (st t 0 n) (copy (+ t 4) p n) t))

;; ── comparing, sorting, counting texts ────────────────────────────────────────────────────────────────────────

(defn text-cmp
  [a b]
  (let [n (ld a) m (ld b) k (if (< n m) n m)]
    (for [i 0 k]
      (let [x (ld8 (+ a i) 4) y (ld8 (+ b i) 4)]
        (when (not= x y) (return (if (< x y) -1 1)))))
    (if (= n m) 0 (if (< n m) -1 1))))

(defn fnv64 :i64 [p n]
  (let [:i64 h (i64 -3750763034362895579)]
    (for [i 0 n] (set! h (* (bit-xor h (u64 (ld8 (+ p i)))) (i64 1099511628211))))
    h))

;; a word for each text, 0 at first: an open-addressed table of (text, word) pairs, twice the size it is asked for
(fields S_ AT MASK)

(defn seen-new [n]
  (let [cap 16 s (alloc S_SIZE)]
    (while (< cap (* 2 n)) (set! cap (* cap 2)))
    (st s S_AT (words-0 (* 2 cap)))
    (st s S_MASK (dec cap))
    s))

(defn seen-at "where t's word is" [s t]
  (let [i (wrap (fnv64 (+ t 4) (ld t)))]
    (while 1
      (let [e (+ (ld s S_AT) (* 8 (bit-and i (ld s S_MASK)))) u (ld e)]
        (when (= u 0) (st e 0 t) (return (+ e 4)))
        (when (= 0 (text-cmp u t)) (return (+ e 4))))
      (inc! i))
    0))

(defn seen "how often t was met before now" [s t]
  (let [p (seen-at s t) n (ld p)] (st p 0 (inc n)) n))

;; a stable merge sort of n words at p. How two compare: BY-NUMBER, BY-TEXT (texts), BY-KEY (through the words of
;; SORTKEY: item x's key is its x-th word) with the keys texts, or numbers taken largest first
(const BY-NUMBER 0) (const BY-TEXT 1) (const BY-KEY-TEXT 2) (const BY-KEY-DOWN 3)
(global SORTKEY 0)

(defn sort-before "does b go before a?" [how a b]
  (switch :i32 how
    (BY-NUMBER (< b a))
    (BY-TEXT (<s (text-cmp b a) 0))
    (BY-KEY-TEXT (<s (text-cmp (ld (+ SORTKEY (* 4 b))) (ld (+ SORTKEY (* 4 a)))) 0))
    (else (> (ld (+ SORTKEY (* 4 b))) (ld (+ SORTKEY (* 4 a)))))))

(defn sort :none [p n how]
  (let [from p to (alloc (* 4 n)) w 1]
    (while (< w n)
      (let [i 0]
        (while (< i n)
          (let [mid (if (< (+ i w) n) (+ i w) n) end (if (< (+ mid w) n) (+ mid w) n) a i b mid k i]
            (while (< k end)
              (if (or (= a mid) (and (< b end) (sort-before how (ld (+ from (* 4 a))) (ld (+ from (* 4 b))))))
                (do (st (+ to (* 4 k)) 0 (ld (+ from (* 4 b)))) (inc! b))
                (do (st (+ to (* 4 k)) 0 (ld (+ from (* 4 a)))) (inc! a)))
              (inc! k))
            (set! i end))))
      (let [t from] (set! from to) (set! to t))
      (set! w (* w 2)))
    (when (not= from p) (copy p from (* 4 n)))))

;; ── SHA-1 ─────────────────────────────────────────────────────────────────────────────────────────────────────

(global SHA 0)     ;; five words of state, 80 of schedule, a 64-byte block, its fill, the length so far
(const SHA-W 20) (const SHA-B 340) (const SHA-N 404) (const SHA-LEN 408)

(defn be32 [p] (bit-or (bit-or (shl (ld8 p 0) 24) (shl (ld8 p 1) 16)) (bit-or (shl (ld8 p 2) 8) (ld8 p 3))))
(defn st-be32 :none [p x] (st8 p 0 (shr x 24)) (st8 p 1 (shr x 16)) (st8 p 2 (shr x 8)) (st8 p 3 x))

(defn sha-start :none []
  (when (= SHA 0) (set! SHA (alloc 416)))
  (st SHA 0 0x67452301) (st SHA 4 0xefcdab89) (st SHA 8 0x98badcfe) (st SHA 12 0x10325476) (st SHA 16 0xc3d2e1f0)
  (st SHA SHA-N 0) (st SHA SHA-LEN 0))

(defn sha-block :none [p]
  (let [w (+ SHA SHA-W)]
    (for [i 0 16] (st (+ w (* 4 i)) 0 (be32 (+ p (* 4 i)))))
    (for [i 16 80]
      (let [q (+ w (* 4 i))]
        (st q 0 (rotl (bit-xor (bit-xor (ld (- q 12)) (ld (- q 32))) (bit-xor (ld (- q 56)) (ld (- q 64)))) 1))))
    (let [a (ld SHA 0) b (ld SHA 4) c (ld SHA 8) d (ld SHA 12) x (ld SHA 16)]
      (for [i 0 80]
        (let [f (cond (< i 20) (bit-or (bit-and b c) (bit-and (bit-xor b 0xffffffff) d))
                      (< i 40) (bit-xor (bit-xor b c) d)
                      (< i 60) (bit-or (bit-or (bit-and b c) (bit-and b d)) (bit-and c d))
                      :else (bit-xor (bit-xor b c) d))
              k (cond (< i 20) 0x5a827999 (< i 40) 0x6ed9eba1 (< i 60) 0x8f1bbcdc :else 0xca62c1d6)
              t (+ (+ (+ (rotl a 5) f) (+ x k)) (ld (+ w (* 4 i))))]
          (set! x d) (set! d c) (set! c (rotl b 30)) (set! b a) (set! a t)))
      (st SHA 0 (+ a (ld SHA 0))) (st SHA 4 (+ b (ld SHA 4))) (st SHA 8 (+ c (ld SHA 8)))
      (st SHA 12 (+ d (ld SHA 12))) (st SHA 16 (+ x (ld SHA 16))))))

(defn sha-add :none [p n]
  (let [fil (ld SHA SHA-N) q p e (+ p n)]
    (st SHA SHA-LEN (+ n (ld SHA SHA-LEN)))
    (when fil
      (while (and (< q e) (< fil 64)) (st8 (+ (+ SHA SHA-B) fil) 0 (ld8 q)) (inc! q) (inc! fil))
      (when (= fil 64) (sha-block (+ SHA SHA-B)) (set! fil 0)))
    (when (= fil 0)
      (while (<= 64 (- e q)) (sha-block q) (add! q 64))
      (while (< q e) (st8 (+ (+ SHA SHA-B) fil) 0 (ld8 q)) (inc! q) (inc! fil)))
    (st SHA SHA-N fil)))

(defn sha-hex16 :none "the first 16 hex digits of the digest, to the output" []
  (let [b (+ SHA SHA-B) fil (ld SHA SHA-N) len (ld SHA SHA-LEN)]
    (st8 (+ b fil) 0 128) (inc! fil)
    (when (> fil 56) (fill (+ b fil) 0 (- 64 fil)) (sha-block b) (set! fil 0))
    (fill (+ b fil) 0 (- 56 fil))
    (st-be32 (+ b 56) (shr len 29)) (st-be32 (+ b 60) (shl len 3))
    (sha-block b)
    (for [i 0 2] (let [x (ld (+ SHA (* 4 i)))] (hex2 (shr x 24)) (hex2 (bit-and 255 (shr x 16))) (hex2 (bit-and 255 (shr x 8))) (hex2 (bit-and 255 x))))))
