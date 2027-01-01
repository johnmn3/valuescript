;; low_regions.vs — a program saved and loaded again keeps THE LOW REGIONS as it left them (alloc.vs claim_low): what an
;; earlier run put below the data is still there, and a later run's claims never land on it.
;;
;; Each run finds the windows earlier runs signed, reads every word of them back, takes one window more, sees that it is
;; empty and lies on none of them, signs and fills it. Regions 1-15 are used up after some runs; the next windows lie
;; above the data. It prints `LOW-REGIONS OK run <n> …` and exits 0, or names what is wrong and exits 1.
;;
;;   vs compile test/hosts/eve-mmap/progs/low_regions.vs low.wasm        # then, twenty times over the same <dir>:
;;   vs-eve-host --cache-path <dir> low.wasm                             # the slab is <dir>'s page files: run n+1 adopts run n's
;;   vs -e "$(cat test/hosts/eve-mmap/progs/low_regions.vs)"             # the evaluator's saved start: always run 1

(def REGION 1048576)
(def WORDS 100000)              ;; the words a run writes in its window, 800,000 bytes of the region's 983,040
(def SIGN 5786930140093827)     ;; a window's first word; its run's number is the second

(defn word-of [a run i] (+ (* 31 (+ a i)) run))

(defn signed
  "the windows earlier runs signed: [address run]"
  []
  (vec (for [k (range 1 (vs.core/rt-region-ctr))
             :let [a (+ 65536 (* k REGION) 65536)]
             :when (= SIGN (mmap/i64 a))]
         [a (mmap/i64 (+ a 8))])))

(defn fill! [a run]
  (mmap/i64! a SIGN)
  (mmap/i64! (+ a 8) run)
  (loop [i 2] (when (< i WORDS) (mmap/i64! (+ a (* 8 i)) (word-of a run i)) (recur (inc i)))))

(defn wrong [a run]
  (loop [i 2 n 0] (if (< i WORDS) (recur (inc i) (if (= (mmap/i64 (+ a (* 8 i))) (word-of a run i)) n (inc n))) n)))

(defn not-empty-words [a]
  (loop [i 0 n 0] (if (< i WORDS) (recur (inc i) (if (= 0 (mmap/i64 (+ a (* 8 i)))) n (inc n))) n)))

(let [top0 (mmap/i32 188)
      old (signed)
      run (inc (count old))
      kept (atom [0])
      _ (dotimes [i 1000] (swap! kept conj i))
      a (mmap/reserve! 900000)
      full (not-empty-words a)
      _ (fill! a run)
      tables (vec (for [c [176 472 804] :let [v (mmap/i32 c)] :when (pos? v)] v))
      bad (vec (concat
                 (when-not (pos? top0) [["cell 188 is 0: this program was linked by a pair without the low regions"]])
                 (when (pos? full) [["the window it was given is not empty:" full "words"]])
                 (when (some (fn [[b _]] (= a b)) old) [["it was given an earlier run's window" a]])
                 (when-not (= (range 1 run) (sort (map second old))) [["the earlier runs found are" (map second old)]])
                 (for [[b r] (conj old [a run]) :let [n (wrong b r)] :when (pos? n)] ["the window at" b "of run" r "has" n "wrong words"])
                 (for [t tables [b r] (conj old [a run]) :when (= t (- b 65536))] ["a table lies in the window of run" r])
                 (when-not (= 1001 (count @kept)) [["the atom holds" (count @kept)]])))]
  (println (if (empty? bad) "LOW-REGIONS OK run" "LOW-REGIONS WRONG run") run "top" top0 "->" (mmap/i32 188) "window" a "tables" tables)
  (doseq [b bad] (apply println " " b))
  (when (seq bad) (System/exit 1)))
