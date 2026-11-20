;; plb2 bedcov — Implicit interval tree overlap + coverage
;; Same algorithm as plb2/src/javascript/bedcov.js
;;
;; Intervals stored as arrays of [st, en, max, data] int-arrays.

(def ST 0)
(def EN 1)
(def MX 2)
(def DT 3)

(defn make-intv [st en mx data]
  (let [iv (make-array 4)]
    (aset iv ST st)
    (aset iv EN en)
    (aset iv MX mx)
    (aset iv DT data)
    iv))

(defn iit-sort-copy [a]
  ;; PORT (bench/language-suites-port, 2026-11-20): spring used JS
  ;; Array.prototype.sort via (.sort a cmp) — present-day VS has no .sort
  ;; method on arrays (measured: RUN-TRIP "No matching method sort found
  ;; taking 1 args for class [Ljava.lang.Object;"). Same comparator, core
  ;; sort over a vector of the elements, written back in place.
  (let [s (sort (fn [x y] (- (aget x ST) (aget y ST)))
                (into [] (map (fn [i] (aget a i)) (range (alength a)))))]
    (dotimes [i (alength a)]
      (aset a i (nth s i))))
  (let [n (alength a)
        b (make-array n)]
    (dotimes [i n]
      (let [ai (aget a i)]
        (aset b i (make-intv (aget ai ST) (aget ai EN) 0 (aget ai DT)))))
    b))

(defn iit-index [a]
  (let [n (alength a)]
    (if (zero? n)
      -1
      (let [last-arr (make-array 1)
            last-i-arr (make-array 1)]
        ;; init: every other element
        (loop [i 0]
          (when (< i n)
            (aset (aget a i) MX (aget (aget a i) EN))
            (aset last-arr 0 (aget (aget a i) EN))
            (aset last-i-arr 0 i)
            (recur (+ i 2))))
        ;; build tree levels
        (loop [k 1]
          (if (> (bit-shift-left 1 k) n)
            (dec k)
            (let [i0 (dec (bit-shift-left 1 k))
                  step (bit-shift-left 1 (inc k))
                  x (bit-shift-left 1 (dec k))]
              (loop [i i0]
                (when (< i n)
                  (aset (aget a i) MX (aget (aget a i) EN))
                  (when (< (aget (aget a i) MX) (aget (aget a (- i x)) MX))
                    (aset (aget a i) MX (aget (aget a (- i x)) MX)))
                  (let [e (if (< (+ i x) n)
                            (aget (aget a (+ i x)) MX)
                            (aget last-arr 0))]
                    (when (< (aget (aget a i) MX) e)
                      (aset (aget a i) MX e)))
                  (recur (+ i step))))
              (let [li (aget last-i-arr 0)
                    new-li (if (not (zero? (bit-and (unsigned-bit-shift-right li k) 1)))
                             (- li x)
                             (+ li x))]
                (aset last-i-arr 0 new-li)
                (when (< new-li n)
                  (let [cur-last (aget last-arr 0)
                        cand (aget (aget a new-li) MX)]
                    (when (< cur-last cand)
                      (aset last-arr 0 cand)))))
              (recur (inc k)))))))))

(defn iit-overlap [a st en]
  (let [b (make-array 0)
        stack (make-array 0)
        n (alength a)]
    ;; compute h
    (let [h (loop [h 0]
              (if (> (bit-shift-left 1 h) n)
                (dec h)
                (recur (inc h))))]
      ;; push initial
      (.push stack (dec (bit-shift-left 1 h)))
      (.push stack h)
      (.push stack 0)
      ;; process stack (3 elements per entry: x, h, w)
      (loop []
        (when (> (alength stack) 0)
          (let [w (.pop stack)
                th (.pop stack)
                x (.pop stack)]
            (if (<= th 3)
              ;; leaf scan
              (let [i0 (bit-shift-left (unsigned-bit-shift-right x th) th)
                    i1-raw (dec (+ i0 (bit-shift-left 1 (inc th))))
                    i1 (if (>= i1-raw n) n i1-raw)]
                (loop [i i0]
                  (when (and (< i i1) (< (aget (aget a i) ST) en))
                    (when (< st (aget (aget a i) EN))
                      (.push b (aget a i)))
                    (recur (inc i)))))
              (if (zero? w)
                ;; left child not processed
                (do
                  (.push stack x)
                  (.push stack th)
                  (.push stack 1)
                  (let [y (- x (bit-shift-left 1 (dec th)))]
                    (when (or (>= y n) (> (aget (aget a y) MX) st))
                      (.push stack y)
                      (.push stack (dec th))
                      (.push stack 0))))
                ;; left done, process current + right
                (when (and (< x n) (< (aget (aget a x) ST) en))
                  (when (< st (aget (aget a x) EN))
                    (.push b (aget a x)))
                  (let [right (+ x (bit-shift-left 1 (dec th)))]
                    (.push stack right)
                    (.push stack (dec th))
                    (.push stack 0))))))
          (recur))))
    b))

(defn splitmix32 [seed]
  ;; PORT (bench/language-suites-port, 2026-11-20): the spring body rode
  ;; JS-host int32 coercions (| 0, Math.imul) that present-day VS does not
  ;; perform — VS integers are 64-bit and +/bit-xor do not wrap at 32 bits,
  ;; so the spring stream diverged from bedcov.js (measured: coverage
  ;; 235219 vs reference 245283 at n=1000). This body keeps every value an
  ;; unsigned 32-bit long (mask after add/multiply), reproducing the JS
  ;; stream exactly under plain Clojure long semantics.
  (let [state (make-array 1)]
    (aset state 0 seed)
    (fn []
      (let [a (bit-and (+ (aget state 0) 0x9e3779b9) 0xffffffff)]
        (aset state 0 a)
        (let [t1 (bit-and (unchecked-multiply (bit-xor a (bit-shift-right a 16)) 0x21f0aaad) 0xffffffff)
              t2 (bit-and (unchecked-multiply (bit-xor t1 (bit-shift-right t1 15)) 0x735a2d97) 0xffffffff)
              t3 (bit-xor t2 (bit-shift-right t2 15))]
          t3)))))

(defn gen-intv [n rng bit-st bit-len]
  (let [mask-st (dec (bit-shift-left 1 bit-st))
        mask-len (dec (bit-shift-left 1 bit-len))
        a (make-array n)]
    (dotimes [i n]
      (let [st (bit-and (rng) mask-st)
            len (bit-and (rng) mask-len)]
        (aset a i (make-intv st (+ st len) 0 i))))
    a))

(let [bit-st 28
      bit-len 14
      seed 11
      n (if (seq *command-line-args*)
          (js/parseInt (first *command-line-args*))
          1000000)
      rng (splitmix32 seed)
      a1 (iit-sort-copy (gen-intv n rng bit-st bit-len))
      a2 (gen-intv n rng bit-st bit-len)
      _ (iit-index a1)
      tot-cov (loop [tot-cov 0 j 0]
                (if (>= j (alength a2))
                  tot-cov
                  (let [st0 (aget (aget a2 j) ST)
                        en0 (aget (aget a2 j) EN)
                        ovlp (iit-overlap a1 st0 en0)
                        cov (loop [cov-st 0 cov-en 0 cov 0 i 0]
                              (if (>= i (alength ovlp))
                                (+ cov (- cov-en cov-st))
                                (let [ai (aget ovlp i)
                                      st1 (if (> (aget ai ST) st0) (aget ai ST) st0)
                                      en1 (if (< (aget ai EN) en0) (aget ai EN) en0)]
                                  (if (> st1 cov-en)
                                    (recur st1 en1 (+ cov (- cov-en cov-st)) (inc i))
                                    (recur cov-st (if (> cov-en en1) cov-en en1) cov (inc i))))))]
                    (recur (+ tot-cov cov) (inc j)))))]
  (println tot-cov))
