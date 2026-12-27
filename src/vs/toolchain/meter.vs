(ns vs.toolchain.meter
  "vs.toolchain.meter — σ's injector (docs/metering.md; metering brief MW-1; type-system unit 7 step 9,
   docs/type-system/U7-cost-certificates.md §7 Q1): a module's bytes in, the same module metered out. Every function
   body is cut into metered blocks, and each block's fee is pre-charged before its first instruction runs. The
   injector's version is vs.meter.schedule/injector-version (`vs.toolchain.meter/1`), so σ v1's schedule id names
   this placement.

   THE REALIZATION. metering.md leaves this to the injector; v1 does it as follows.
   - meter_left is THIS THREAD's. It lives in kernel.wasm's thread word ThreadUnsafe_THW_METER (thread_word.vs, a
     ThreadUnsafe global of the kernel instance: rule 12 (a)), not in a global of each module, since a linked image
     gives no reader a module's own global. The word holds what is spent below 2^63-1, so its zero start is an
     unlimited meter: meter_left = 2^63-1 - the word.
   - The charge is the import `k.mc` (i32) -> i32, THE LINK's leg `leg:k.mc` (program_runtime.vs). It takes the fee
     from meter_left. When the fee would take meter_left below 0, it sets meter_left to 0 and ends the run with
     VS_METER_EXHAUSTED (96), and the block does not run.
   - A charge is `i32.const <fee> · call <k.mc> · drop`, written at a metered block's start. A block whose fee is 0
     gets none. The charge's own instructions are the meter's, not the program's, and are not charged.
   - A host sets meter_left before a call and reads it after (vs.core/rt-meter-set!, rt-meter-left). σ of the call is
     the difference.

   What v1 does, exactly:
   - Blocks. A block starts at a body's first instruction and after every instruction metering.md lists: block loop
     if else end br br_if br_table br_on_null br_on_non_null return unreachable, every call, throw throw_ref
     try_table. Blocks are not merged.
   - Fees. A block's fee is the sum of its instructions' S0 costs. A body's first block adds S2's entry fee.
   - S1. Every v1 rate is 0, so no operand read is written (metering.md: \"an injector writes no operand read for a
     0 rate\").
   - S2's logical stack. stack_limit is a parameter of the run, and no value is proposed for it (metering.md). With
     no limit the stack rules never end a run, so v1 writes no stack accounting.
   - The import is appended last among the imports, so every defined function's index moves up one. These are
     rewritten: call, return_call and ref.func immediates, function exports, the start function, and global
     initializers. `vs.pos` (the session's position marks, program_runtime.vs srcflush) is re-pointed at the moved
     bytes.
   - Refused by name, never guessed: an operator σ v1 has no S0 row for (metering.md), an element section, a `name`
     section, a type or local the injector does not read, and a body that does not walk to its end.

   A module is a vector of byte values. Builder code reads this file (vs.jit-wasm/def-meter!), so it keeps to
   vectors and loops."
  {:vs/lang true}
  (:require [vs.meter.schedule :as s]))

(defn- refuse [why data]
  (throw (ex-info (str "vs.toolchain.meter: " why) {:vs.meter/refused (assoc data :why why)})))

;; ── bytes and LEB128 ─────────────────────────────────────────────────────────────────────────────────────────

(defn uleb
  "the unsigned LEB128 at p"
  [bs p]
  (loop [p p r 0 m 1]
    (let [c (nth bs p)]
      (if (< c 128) (+ r (* c m)) (recur (+ p 1) (+ r (* (- c 128) m)) (* m 128))))))

(defn- leb-end [bs p] (if (< (nth bs p) 128) (+ p 1) (recur bs (+ p 1))))

(defn enc-u
  "the unsigned LEB128 bytes of v, a vector"
  [v]
  (loop [v v out []]
    (let [c (rem v 128) v (quot v 128)]
      (if (> v 0) (recur v (conj out (+ c 128))) (conj out c)))))

(defn enc-s
  "the signed LEB128 bytes of v, a vector"
  [v]
  (loop [v v out []]
    (let [c (mod v 128) v (quot (- v c) 128)]
      (if (or (and (= v 0) (< c 64)) (and (= v -1) (>= c 64)))
        (conj out c)
        (recur v (conj out (+ c 128)))))))

(defn- put [out xs] (loop [i 0 out out] (if (< i (count xs)) (recur (+ i 1) (conj out (nth xs i))) out)))
(defn- put-range [out bs a b] (loop [i a out out] (if (< i b) (recur (+ i 1) (conj out (nth bs i))) out)))
(defn- name-end [bs p] (+ (leb-end bs p) (uleb bs p)))
(defn- name-is? [bs p want]   ;; the name at p is the bytes `want`
  (and (= (uleb bs p) (count want))
       (let [q (leb-end bs p)] (loop [i 0] (cond (>= i (count want)) true (= (nth bs (+ q i)) (nth want i)) (recur (+ i 1)) :else false)))))

;; ── the instruction walk (vs.toolchain.wasm/instr-end's, over a vector) ────────────────────────────────────────

(defn- blocktype-end [bs p]
  (let [x (nth bs p)] (if (or (= x 0x40) (and (>= x 0x6f) (<= x 0x7f))) (+ p 1) (leb-end bs p))))

(defn- catches-end [bs p]
  (let [m (uleb bs p)]
    (loop [i 0 p (leb-end bs p)]
      (if (< i m)
        (let [kk (nth bs p) q (leb-end bs (+ p 1))]
          (recur (+ i 1) (if (< kk 2) (leb-end bs q) q)))
        p))))

(defn- lebs-end [bs p k] (if (> k 0) (recur bs (leb-end bs p) (- k 1)) p))

(defn- memarg-end [bs p]
  (let [q (leb-end bs p)]
    (leb-end bs (if (= 0 (bit-and (uleb bs p) 64)) q (leb-end bs q)))))

(defn- one-leb? [op]   ;; an operator whose immediate is one LEB128
  (or (= op 0x10) (= op 0x12) (= op 0xd2) (= op 0x14) (= op 0x15) (= op 0x0c) (= op 0x0d) (= op 0x08)
      (= op 0x20) (= op 0x21) (= op 0x22) (= op 0x23) (= op 0x24) (= op 0x25) (= op 0x26)
      (= op 0x41) (= op 0x42) (= op 0xd5) (= op 0xd6)))

(defn- bare? [op]   ;; an operator with no immediate
  (or (= op 0x00) (= op 0x01) (= op 0x05) (= op 0x0b) (= op 0x0f) (= op 0x1a) (= op 0x1b) (= op 0xd1) (= op 0xd4)
      (= op 0x0a) (and (>= op 0x45) (<= op 0xc4))))

(defn- fc-end [bs q]
  (let [sub (uleb bs q) r (leb-end bs q)]
    (cond (<= sub 7) r
          (= sub 10) (+ r 2)
          (= sub 11) (+ r 1)
          (= sub 8) (+ (leb-end bs r) 1)
          (or (= sub 9) (= sub 13)) (leb-end bs r)
          (or (= sub 12) (= sub 14)) (leb-end bs (leb-end bs r))
          (and (>= sub 15) (<= sub 17)) (leb-end bs r)
          :else -1)))

(defn instr-end
  "the offset after the instruction at p, or -1 at an operator the walk does not carry"
  [bs p]
  (let [op (nth bs p) q (+ p 1)]
    (cond
      (or (= op 0x02) (= op 0x03) (= op 0x04)) (blocktype-end bs q)
      (= op 0x1f) (catches-end bs (blocktype-end bs q))
      (one-leb? op) (leb-end bs q)
      (or (= op 0x11) (= op 0x13)) (leb-end bs (leb-end bs q))
      (or (= op 0x3f) (= op 0x40) (= op 0xd0)) (+ q 1)
      (= op 0x43) (+ q 4)
      (= op 0x44) (+ q 8)
      (= op 0x0e) (lebs-end bs (leb-end bs q) (+ (uleb bs q) 1))
      (= op 0x1c) (+ (leb-end bs q) (uleb bs q))
      (= op 0xfc) (fc-end bs q)
      (= op 0xfe) (if (= (uleb bs q) 3) (+ (leb-end bs q) 1) (memarg-end bs (leb-end bs q)))
      (and (>= op 0x28) (<= op 0x3e)) (memarg-end bs q)
      (bare? op) q
      :else -1)))

(defn op-key-at
  "the S0 key of the operator at p (vs.meter.schedule/op-key)"
  [bs p]
  (let [op (nth bs p)]
    (if (or (= op 0xfc) (= op 0xfe)) (s/op-key op (uleb bs (+ p 1))) op)))

(defn splits?
  "true when the operator byte op ends a metered block: control flow, a call, or a throw (metering.md)"
  [op]
  (or (= op 0x00) (= op 0x02) (= op 0x03) (= op 0x04) (= op 0x05) (= op 0x08) (= op 0x0a) (= op 0x0b) (= op 0x0c)
      (= op 0x0d) (= op 0x0e) (= op 0x0f) (= op 0x10) (= op 0x11) (= op 0x12) (= op 0x13) (= op 0x14) (= op 0x15)
      (= op 0x1f) (= op 0xd5) (= op 0xd6)))

;; ── sections ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- header? [bs]
  (and (>= (count bs) 8) (= (nth bs 0) 0) (= (nth bs 1) 97) (= (nth bs 2) 115) (= (nth bs 3) 109)
       (= (nth bs 4) 1) (= (nth bs 5) 0) (= (nth bs 6) 0) (= (nth bs 7) 0)))

(defn- sections   ;; -> [id a e …]: each section's id and its payload's range
  [bs]
  (loop [p 8 acc []]
    (if (>= p (count bs))
      acc
      (let [a (leb-end bs (+ p 1)) e (+ a (uleb bs (+ p 1)))]
        (when (> e (count bs)) (refuse "a section past the module's end" {:at p}))
        (recur e (conj (conj (conj acc (nth bs p)) a) e))))))

(defn- sec-at [ss id]   ;; the position in ss of the section with id, -1 none (custom sections are not looked up)
  (loop [j 0] (cond (>= j (count ss)) -1 (= (nth ss j) id) j :else (recur (+ j 3)))))

(defn- valtypes-end [bs p]   ;; a vec(valtype) at p -> the offset after it
  (let [n (uleb bs p) q (leb-end bs p)]
    (loop [i 0]
      (when (< i n)
        (let [t (nth bs (+ q i))]
          (when (or (= t 0x63) (= t 0x64)) (refuse "a type the injector does not read" {:at (+ q i)}))
          (recur (+ i 1)))))
    (+ q n)))

(defn- find-type   ;; the type section's payload at a -> [the index of (i32) -> i32, or -1; the count]
  [bs a]
  (let [n (uleb bs a)]
    (loop [i 0 p (leb-end bs a) found -1]
      (if (< i n)
        (do (when (not= (nth bs p) 0x60) (refuse "a type the injector does not read" {:at p}))
            (recur (+ i 1) (valtypes-end bs (valtypes-end bs (+ p 1)))
                   (if (and (< found 0) (= 1 (nth bs (+ p 1))) (= 0x7f (nth bs (+ p 2))) (= 1 (nth bs (+ p 3)))
                            (= 0x7f (nth bs (+ p 4))))
                     i
                     found)))
        [found n]))))

(defn- limits-end [bs p] (let [q (leb-end bs (+ p 1))] (if (odd? (nth bs p)) (leb-end bs q) q)))

(defn- import-end [bs p]   ;; the import entry at p -> [1 when it imports a function, else 0; the offset after it]
  (let [q (name-end bs (name-end bs p)) kd (nth bs q) r (+ q 1)]
    (cond (= kd 0) [1 (leb-end bs r)]
          (= kd 1) [0 (limits-end bs (+ r 1))]
          (= kd 2) [0 (limits-end bs r)]
          (= kd 3) [0 (+ r 2)]
          (= kd 4) [0 (leb-end bs (+ r 1))]
          :else (refuse "an import the injector does not read" {:at q}))))

(defn- func-imports [bs a]   ;; the import section's payload at a -> the functions it imports
  (let [n (uleb bs a)]
    (loop [i 0 p (leb-end bs a) f 0]
      (if (< i n) (let [r (import-end bs p)] (recur (+ i 1) (nth r 1) (+ f (nth r 0)))) f))))

;; ── rewriting: k is the new import's index, every defined function's old index at or past it moves up one ─────

(defn- moved [f k] (if (>= f k) (+ f 1) f))

(defn- copy-instr [out bs q r k]
  (let [op (nth bs q)]
    (if (or (= op 0x10) (= op 0x12) (= op 0xd2))
      (put (conj out op) (enc-u (moved (uleb bs (+ q 1)) k)))
      (put-range out bs q r))))

(defn- copy-expr [out bs p k]   ;; a constant expression at p, through its `end` -> [out, the offset after it]
  (loop [q p out out]
    (let [r (instr-end bs q)]
      (when (< r 0) (refuse "an expression that does not walk to its end" {:at q}))
      (if (= (nth bs q) 0x0b) [(copy-instr out bs q r k) r] (recur r (copy-instr out bs q r k))))))

(defn- charge [out fee k]   ;; i32.const fee · call k (k.mc) · drop
  (conj (put (conj (put (conj out 0x41) (enc-s fee)) 0x10) (enc-u k)) 0x1a))

(defn- locals-end [bs p]
  (let [n (uleb bs p)]
    (loop [i 0 q (leb-end bs p)]
      (if (< i n)
        (let [t (leb-end bs q)]
          (when (or (= (nth bs t) 0x63) (= (nth bs t) 0x64)) (refuse "a local the injector does not read" {:at t}))
          (recur (+ i 1) (+ t 1)))
        q))))

(defn block-at
  "the metered block of a body starting at p (the body ends at e): [its fee, the offset after its last instruction].
   Its last instruction is the first one that splits (splits?), or the body's last"
  [bs p e]
  (loop [q p fee 0]
    (if (>= q e)
      [fee q]
      (let [k (op-key-at bs q) c (s/cost k) r (instr-end bs q)]
        (when (nil? c) (refuse "an operator outside σ v1" {:op k :at q}))
        (when (or (< r 0) (> r e)) (refuse "a body that does not walk to its end" {:at q}))
        (if (splits? (nth bs q)) [(+ fee c) r] (recur r (+ fee c)))))))

(defn- copy-block [bs p r out bps k]   ;; [p, r) copied -> [out, bps + [old new] per instruction]
  (loop [q p out out bps bps]
    (if (>= q r)
      [out bps]
      (let [n (instr-end bs q)]
        (recur n (copy-instr out bs q n k) (conj (conj bps q) (count out)))))))

(defn- meter-body   ;; the body [a, e) metered -> [its bytes, breakpoints [old new-in-body …]]
  [bs a e k entry]
  (let [le (locals-end bs a)]
    (loop [p le out (put-range [] bs a le) bps [] fee0 entry]
      (if (>= p e)
        [out (conj (conj bps e) (count out))]
        (let [blk (block-at bs p e)
              fee (+ (nth blk 0) fee0)
              cb (copy-block bs p (nth blk 1) (if (> fee 0) (charge out fee k) out) bps k)]
          (recur (nth blk 1) (nth cb 0) (nth cb 1) 0))))))

(defn- moved-bps [acc bps base]   ;; bps appended to acc, each new offset moved by base
  (loop [i 0 acc acc]
    (if (< i (count bps)) (recur (+ i 2) (conj (conj acc (nth bps i)) (+ base (nth bps (+ i 1))))) acc)))

(defn- meter-code   ;; the code section's payload [a, e) -> [payload, breakpoints [old new-in-payload …]]
  [bs a e k]
  (let [n (uleb bs a) entry (:entry-fee (:s2 s/sigma-v1))]
    (loop [i 0 p (leb-end bs a) out (enc-u n) bps []]
      (if (< i n)
        (let [b0 (leb-end bs p) b1 (+ b0 (uleb bs p))
              mb (meter-body bs b0 b1 k entry)
              hdr (enc-u (count (nth mb 0)))]
          (recur (+ i 1) b1 (put (put out hdr) (nth mb 0)) (moved-bps bps (nth mb 1) (+ (count out) (count hdr)))))
        (do (when (not= p e) (refuse "a code section that does not walk to its end" {:at p}))
            [out bps])))))

(defn remap
  "the new offset of old offset o, by breakpoints bps [old new …] ascending in old: the last breakpoint at or before
   o, moved as it moved"
  [bps o]
  (let [n (quot (count bps) 2)]
    (if (or (= n 0) (< o (nth bps 0)))
      o
      (loop [lo 0 hi (- n 1)]
        (if (>= lo hi)
          (+ (nth bps (+ (* 2 lo) 1)) (- o (nth bps (* 2 lo))))
          (let [mid (quot (+ lo hi 1) 2)]
            (if (<= (nth bps (* 2 mid)) o) (recur mid hi) (recur lo (- mid 1)))))))))

(defn- str-end [bs p] (+ (leb-end bs p) (uleb bs p)))

(defn- vspos   ;; the `vs.pos` payload [a, e) with every mark's offset remapped (program_runtime.vs srcflush's layout)
  [bs a e bps]
  (let [p0 (name-end bs a)
        _ (when (not= 1 (uleb bs p0)) (refuse "a vs.pos section of another version" {:at p0}))
        p1 (leb-end bs p0)
        p2 (loop [i 0 p (leb-end bs p1)] (if (< i (uleb bs p1)) (recur (+ i 1) (str-end bs p)) p))
        n (uleb bs p2)]
    (loop [i 0 p (leb-end bs p2) out (put (put-range [] bs a p2) (enc-u n))]
      (if (< i n)
        (let [q (leb-end bs p) q3 (str-end bs (lebs-end bs q 5))]
          (recur (+ i 1) q3 (put-range (put out (enc-u (remap bps (uleb bs p)))) bs q q3)))
        (do (when (not= p e) (refuse "a vs.pos section that does not read to its end" {:at p}))
            out)))))

(defn- exports [bs a k]   ;; the export section's payload at a, each function export's index moved
  (let [n (uleb bs a)]
    (loop [i 0 p (leb-end bs a) out (enc-u n)]
      (if (< i n)
        (let [q (name-end bs p) kd (nth bs q) r (leb-end bs (+ q 1))]
          (recur (+ i 1) r (if (= kd 0) (put (conj (put-range out bs p q) 0) (enc-u (moved (uleb bs (+ q 1)) k))) (put-range out bs p r))))
        out))))

(defn- globals [bs a k]   ;; the global section's payload at a, each initializer's ref.func moved
  (let [n (uleb bs a)]
    (loop [i 0 p (leb-end bs a) out (enc-u n)]
      (if (< i n)
        (let [t (nth bs p)]
          (when (or (= t 0x63) (= t 0x64)) (refuse "a global the injector does not read" {:at p}))
          (let [r (copy-expr (put-range out bs p (+ p 2)) bs (+ p 2) k)] (recur (+ i 1) (nth r 1) (nth r 0))))
        out))))

(def ^:private vs-pos-name [118 115 46 112 111 115])   ;; "vs.pos"
(def ^:private name-name [110 97 109 101])              ;; "name"

(defn- payload   ;; one section's new payload -> [payload, breakpoints relative to it (the code section's), or nil]
  [bs id a e cx]
  (let [k (nth cx 0)]
    (cond
      (= id 1) (if (>= (nth cx 1) 0)
                 [(put-range [] bs a e) nil]
                 [(put (put-range (enc-u (+ (nth cx 2) 1)) bs (leb-end bs a) e) [0x60 1 0x7f 1 0x7f]) nil])
      (= id 2) [(put (put-range (enc-u (+ (uleb bs a) 1)) bs (leb-end bs a) e) (nth cx 3)) nil]
      (= id 6) [(globals bs a k) nil]
      (= id 7) [(exports bs a k) nil]
      (= id 8) [(enc-u (moved (uleb bs a) k)) nil]
      (= id 9) (refuse "an element section" {:at a})
      (= id 10) (meter-code bs a e k)
      (= id 0) (cond (name-is? bs a vs-pos-name) (if (nil? (nth cx 4))
                                                   (refuse "a vs.pos section before the code" {:at a})
                                                   [(vspos bs a e (nth cx 4)) nil])
                     (name-is? bs a name-name) (refuse "a name section" {:at a})
                     :else [(put-range [] bs a e) nil])
      :else [(put-range [] bs a e) nil])))

(defn- section-out [out id pl]   ;; out with the section appended -> [out, where its payload starts in out]
  (let [hdr (enc-u (count pl)) base (+ (count out) 1 (count hdr))]
    [(put (put (conj out id) hdr) pl) base]))

(defn inject
  "module bytes bs (a vector of byte values) metered under σ v1 -> the metered module's bytes, a vector. Refuses what
   v1 cannot meter with an ex-info {:vs.meter/refused {:why …}} (the namespace's docstring)"
  [bs]
  (when (not (header? bs)) (refuse "not a wasm module" {}))
  (let [ss (sections bs)
        ti (sec-at ss 1)
        _ (when (< ti 0) (refuse "a module without a type section" {}))
        ft (find-type bs (nth ss (+ ti 1)))
        ii (sec-at ss 2)
        k (if (< ii 0) 0 (func-imports bs (nth ss (+ ii 1))))
        ;; cx: [k, (i32)->i32's index or -1, the type count, the new import entry, the breakpoints once the code is out]
        cx0 [k (nth ft 0) (nth ft 1) (put [1 107 2 109 99 0] (enc-u (if (>= (nth ft 0) 0) (nth ft 0) (nth ft 1)))) nil]]
    (loop [j 0 out (put-range [] bs 0 8) cx cx0 imp (>= ii 0)]
      (if (>= j (count ss))
        out
        (let [id (nth ss j)]
          (if (and (not imp) (> id 2))   ;; no import section: the new one goes before the first section past it
            (recur j (nth (section-out out 2 (put (enc-u 1) (nth cx 3))) 0) cx true)
            (let [pr (payload bs id (nth ss (+ j 1)) (nth ss (+ j 2)) cx)
                  so (section-out out id (nth pr 0))]
              (recur (+ j 3) (nth so 0)
                     (if (some? (nth pr 1)) (assoc cx 4 (moved-bps [] (nth pr 1) (nth so 1))) cx)
                     imp))))))))

(defn profile
  "the metered blocks of every function body of module bs, as v1 cuts them: a vector per body of [fee loops], fee the
   block's charge (the first block's S2 entry fee included) and loops the `loop`s open at its first instruction"
  [bs]
  (let [ss (sections bs) ci (sec-at ss 10) entry (:entry-fee (:s2 s/sigma-v1))]
    (if (< ci 0)
      []
      (let [a (nth ss (+ ci 1)) n (uleb bs a)]
        (loop [i 0 p (leb-end bs a) acc []]
          (if (< i n)
            (let [b0 (leb-end bs p) b1 (+ b0 (uleb bs p))]
              (recur (+ i 1) b1
                     (conj acc (loop [q (locals-end bs b0) stack [] blocks [] fee0 entry]
                                 (if (>= q b1)
                                   blocks
                                   (let [blk (block-at bs q b1)
                                         loops (count (filter (fn [x] (= x 1)) stack))
                                         r (nth blk 1)
                                         lst (loop [x q y q] (if (>= x r) y (recur (instr-end bs x) x)))   ;; the block's last instruction
                                         op (nth bs lst)
                                         st (cond (= op 0x03) (conj stack 1)
                                                  (or (= op 0x02) (= op 0x04) (= op 0x1f)) (conj stack 0)
                                                  (and (= op 0x0b) (> (count stack) 0)) (pop stack)
                                                  :else stack)]
                                     (recur r st (conj blocks [(+ (nth blk 0) fee0) loops]) 0)))))))
            acc))))))
