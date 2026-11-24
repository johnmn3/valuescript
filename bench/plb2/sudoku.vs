;; plb2 sudoku — Kudoku algorithm for hard Sudoku puzzles
;; Same algorithm as plb2/src/javascript/sudoku.js
;;
;; PORT (bench/language-suites-port, 2026-11-20): the spring file printed
;; rows with (.join row "") — JS Array.prototype.join interop from the
;; JS-host era. Present-day VS has no .join method on arrays (measured:
;; RUN-TRIP "No matching method join found taking 1 args for class
;; [Ljava.lang.Object;"); the array interop methods it does rewrite are
;; .push/.pop/.sort. clojure.string/join is the supported spelling.

(require '[clojure.string :as str])

(defn build-tables []
  (let [C (make-array 729)
        R (make-array 324)]
    (dotimes [i 9]
      (dotimes [j 9]
        (dotimes [k 9]
          (let [ri (+ (* i 81) (* j 9) k)
                row (make-array 4)]
            (aset row 0 (+ (* 9 i) j))
            (aset row 1 (+ (* (+ (* (quot i 3) 3)
                                 (quot j 3))
                              9) k 81))
            (aset row 2 (+ (* 9 i) k 162))
            (aset row 3 (+ (* 9 j) k 243))
            (aset C ri row)))))
    (dotimes [c 324]
      (aset R c (make-array 0)))
    (dotimes [ri 729]
      (dotimes [c2 4]
        (.push (aget R (aget (aget C ri) c2)) ri)))
    (let [out (make-array 2)]
      (aset out 0 C)
      (aset out 1 R)
      out)))

;; update_for inner: process one constraint column c2.
;; Returns packed [min-val, min-c] as (min-val << 16 | min-c).
(defn update-for-col [C R sr sc Cr c2 min-val min-c]
  (let [c (aget Cr c2)
        Rc (aget R c)]
    (loop [min-val min-val min-c min-c r2 0]
      (if (>= r2 9)
        (bit-or (bit-shift-left min-val 16) min-c)
        (let [rr (aget Rc r2)
              sr-rr (aget sr rr)]
          (aset sr rr (inc sr-rr))
          (if (not (zero? sr-rr))
            (recur min-val min-c (inc r2))
            ;; sr[rr] was 0 — decrement constraint counts
            (let [Crr (aget C rr)
                  ;; Unroll the 4-constraint update instead of a loop
                  cc0 (aget Crr 0) ns0 (dec (aget sc cc0))
                  _ (aset sc cc0 ns0)
                  min-val (if (< ns0 min-val) ns0 min-val)
                  min-c   (if (< ns0 (inc min-val)) cc0 min-c) ;; wrong, redo

                  cc1 (aget Crr 1) ns1 (dec (aget sc cc1))
                  _ (aset sc cc1 ns1)

                  cc2 (aget Crr 2) ns2 (dec (aget sc cc2))
                  _ (aset sc cc2 ns2)

                  cc3 (aget Crr 3) ns3 (dec (aget sc cc3))
                  _ (aset sc cc3 ns3)

                  ;; find min among ns0..ns3 vs current min
                  mv0 min-val mc0 min-c
                  mv1 (if (< ns0 mv0) ns0 mv0) mc1 (if (< ns0 mv0) cc0 mc0)
                  mv2 (if (< ns1 mv1) ns1 mv1) mc2 (if (< ns1 mv1) cc1 mc1)
                  mv3 (if (< ns2 mv2) ns2 mv2) mc3 (if (< ns2 mv2) cc2 mc2)
                  mv4 (if (< ns3 mv3) ns3 mv3) mc4 (if (< ns3 mv3) cc3 mc3)]
              (recur mv4 mc4 (inc r2)))))))))

(defn sd-update-for [C R sr sc r]
  (let [Cr (aget C r)]
    ;; mark constraints
    (aset sc (aget Cr 0) (bit-or (aget sc (aget Cr 0)) 128))
    (aset sc (aget Cr 1) (bit-or (aget sc (aget Cr 1)) 128))
    (aset sc (aget Cr 2) (bit-or (aget sc (aget Cr 2)) 128))
    (aset sc (aget Cr 3) (bit-or (aget sc (aget Cr 3)) 128))
    ;; process 4 constraint columns sequentially
    (let [p0 (update-for-col C R sr sc Cr 0 10 0)
          m0 (unsigned-bit-shift-right p0 16) c0 (bit-and p0 0xffff)
          p1 (update-for-col C R sr sc Cr 1 m0 c0)
          m1 (unsigned-bit-shift-right p1 16) c1 (bit-and p1 0xffff)
          p2 (update-for-col C R sr sc Cr 2 m1 c1)
          m2 (unsigned-bit-shift-right p2 16) c2-val (bit-and p2 0xffff)
          p3 (update-for-col C R sr sc Cr 3 m2 c2-val)]
      p3)))

(defn sd-update-rev [C R sr sc r]
  (let [Cr (aget C r)]
    (aset sc (aget Cr 0) (bit-and (aget sc (aget Cr 0)) 0x7f))
    (aset sc (aget Cr 1) (bit-and (aget sc (aget Cr 1)) 0x7f))
    (aset sc (aget Cr 2) (bit-and (aget sc (aget Cr 2)) 0x7f))
    (aset sc (aget Cr 3) (bit-and (aget sc (aget Cr 3)) 0x7f))
    (dotimes [c2 4]
      (let [c (aget Cr c2)
            Rc (aget R c)]
        (dotimes [r2 9]
          (let [rr (aget Rc r2)
                new-sr (dec (aget sr rr))]
            (aset sr rr new-sr)
            (when (zero? new-sr)
              (let [p (aget C rr)]
                (aset sc (aget p 0) (inc (aget sc (aget p 0))))
                (aset sc (aget p 1) (inc (aget sc (aget p 1))))
                (aset sc (aget p 2) (inc (aget sc (aget p 2))))
                (aset sc (aget p 3) (inc (aget sc (aget p 3))))))))))))

(defn sd-solve [C R s]
  (let [sr  (make-array 729)
        sc  (make-array 324)
        cr  (make-array 81)
        cc  (make-array 81)
        out (make-array 81)
        ret (make-array 0)
        ;; mutable state: si[0]=i, si[1]=dir, si[2]=cand
        si  (make-array 3)]
    (dotimes [r 729] (aset sr r 0))
    (dotimes [c 324] (aset sc c 9))
    (let [hints (loop [hints 0 idx 0]
                  (if (>= idx 81)
                    hints
                    (let [code (.charCodeAt s idx)
                          a (if (and (>= code 49) (<= code 57))   ;; '1'..'9'
                              (- code 49)
                              -1)]
                      (when (>= a 0)
                        (sd-update-for C R sr sc (+ (* idx 9) a)))
                      (aset cr idx -1)
                      (aset cc idx -1)
                      (aset out idx (inc a))
                      (recur (if (>= a 0) (inc hints) hints) (inc idx)))))]
      (aset si 0 0)
      (aset si 1 1)
      (aset si 2 (bit-shift-left 10 16))
      ;; outer for(;;)
      (loop []
        ;; inner while (i >= 0 && i < 81-hints)
        (loop []
          (let [i (aget si 0)]
            (when (and (>= i 0) (< i (- 81 hints)))
              ;; if dir==1: find min constraint
              (when (= (aget si 1) 1)
                (let [cand (aget si 2)
                      min-init (unsigned-bit-shift-right cand 16)]
                  (aset cc i (bit-and cand 0xffff))
                  (let [mn (if (> min-init 1)
                             (loop [mn min-init c 0]
                               (if (>= c 324)
                                 mn
                                 (if (< (aget sc c) mn)
                                   (let [new-mn (aget sc c)]
                                     (aset cc i c)
                                     (if (<= new-mn 1)
                                       new-mn
                                       (recur new-mn (inc c))))
                                   (recur mn (inc c)))))
                             min-init)]
                    (when (or (zero? mn) (= mn 10))
                      (aset cr i -1)
                      (aset si 0 (dec i))
                      (aset si 1 -1)))))
              ;; common code
              (let [i2 (aget si 0)
                    c-idx (aget cc i2)]
                (when (and (= (aget si 1) -1) (>= (aget cr i2) 0))
                  (sd-update-rev C R sr sc (aget (aget R c-idx) (aget cr i2))))
                (let [Rc (aget R c-idx)
                      r2 (loop [r2 (inc (aget cr i2))]
                           (if (or (>= r2 9) (zero? (aget sr (aget Rc r2))))
                             r2
                             (recur (inc r2))))]
                  (if (< r2 9)
                    (do (aset si 2 (sd-update-for C R sr sc (aget Rc r2)))
                        (aset cr i2 r2)
                        (aset si 0 (inc i2))
                        (aset si 1 1))
                    (do (aset cr i2 -1)
                        (aset si 0 (dec i2))
                        (aset si 1 -1)))))
              (recur))))
        ;; after inner while
        (let [i (aget si 0)]
          (if (< i 0)
            nil
            (do
              (let [y (make-array 81)]
                (dotimes [j 81] (aset y j (aget out j)))
                (dotimes [j i]
                  (let [r (aget (aget R (aget cc j)) (aget cr j))]
                    (aset y (quot r 9) (inc (mod r 9)))))
                (.push ret y))
              (aset si 0 (dec i))
              (aset si 1 -1)
              (recur))))))
    ret))

(def hard20
  ["..............3.85..1.2.......5.7.....4...1...9.......5......73..2.1........4...9"
   ".......12........3..23..4....18....5.6..7.8.......9.....85.....9...4.5..47...6..."
   ".2..5.7..4..1....68....3...2....8..3.4..2.5.....6...1...2.9.....9......57.4...9.."
   "........3..1..56...9..4..7......9.5.7.......8.5.4.2....8..2..9...35..1..6........"
   "12.3....435....1....4........54..2..6...7.........8.9...31..5.......9.7.....6...8"
   "1.......2.9.4...5...6...7...5.9.3.......7.......85..4.7.....6...3...9.8...2.....1"
   ".......39.....1..5..3.5.8....8.9...6.7...2...1..4.......9.8..5..2....6..4..7....."
   "12.3.....4.....3....3.5......42..5......8...9.6...5.7...15..2......9..6......7..8"
   "..3..6.8....1..2......7...4..9..8.6..3..4...1.7.2.....3....5.....5...6..98.....5."
   "1.......9..67...2..8....4......75.3...5..2....6.3......9....8..6...4...1..25...6."
   "..9...4...7.3...2.8...6...71..8....6....1..7.....56...3....5..1.4.....9...2...7.."
   "....9..5..1.....3...23..7....45...7.8.....2.......64...9..1.....8..6......54....7"
   "4...3.......6..8..........1....5..9..8....6...7.2........1.27..5.3....4.9........"
   "7.8...3.....2.1...5.........4.....263...8.......1...9..9.6....4....7.5..........."
   "3.7.4...........918........4.....7.....16.......25..........38..9....5...2.6....."
   "........8..3...4...9..2..6.....79.......612...6.5.2.7...8...5...1.....2.4.5.....3"
   ".......1.4.........2...........5.4.7..8...3....1.9....3..4..2...5.1........8.6..."
   ".......12....35......6...7.7.....3.....4..8..1...........12.....8.....4..5....6.."
   "1.......2.9.4...5...6...7...5.3.4.......6........58.4...2...6...3...9.8.7.......1"
   ".....1.2.3...4.5.....6....7..2.....1.8..9..3.4.....8..5....2....9..3.4....67....."])

(let [n (if (seq *command-line-args*)
          (js/parseInt (first *command-line-args*))
          200)
      tables (build-tables)
      C (aget tables 0)
      R (aget tables 1)]
  (dotimes [i n]
    (dotimes [j (count hard20)]
      (let [results (sd-solve C R (nth hard20 j))]
        (dotimes [k (alength results)]
          (println (str/join "" (aget results k))))
        (println)))))
