;; L09 (core-census) — slab bytes per element of every loop added to core.vs (the rule: "a per-element allocation in a hot path is a leak"; the plan's step 3, "every new loop measured in
;; slab pages per N"). A compiled program frees only what an atom's write replaces, so the number that matters is the slab
;; growth of one call: used bytes (classes 0-14: usedBlocks * blockSize) plus the class-15 coalescing descriptors, before
;; and after, at three sizes; a per-element cost shows as a bytes/N column that does not fall with N.
;;
;;   vs run vs/bench/core-census/loop_cost.vs [label ...]   (one line per row: label N bytes bytes/N c15-blocks)
(ns loop-cost)

(defn census [] (get-slab-census))
(defn used-bytes [c] (reduce + (map (fn [r] (if (= (:cls r) 15) 0 (* (:usedBlocks r) (:blockSize r)))) c)))
(defn c15 [c] (:usedBlocks (nth c 15)))

(def want (set *command-line-args*))   ;; row labels to run, none given = every row

(defn row [label n f]
  (when (or (empty? want) (contains? want label))
    (let [c0 (census) b0 (used-bytes c0) k0 (c15 c0)
          r (f)
          c1 (census) b1 (used-bytes c1) k1 (c15 c1)
          d (- b1 b0)]
      (println label n d (quot d n) (- k1 k0))
      r)))

;; `vs run` maps the repo root to the guest's `/` (wasmtime --dir <root>::/): a /tmp path is not in the sandbox (measured 2026-10-14:
;; FileNotFoundException on the committed builder), so the scratch file lives under the repo's gitignored .work/ (mkdir -p .work first)
(def path "/.work/l09-loop-cost.bin")

(defn run-n [n]
  ;; the baseline every row is read against: building a vector of n numbers
  (row "vec-of-range" n (fn [] (vec (range n))))
  (spit path (apply str (repeat n "x")))
  (row "file-bytes" n (fn [] (file-bytes path)))
  (row "par-xf-apply-map" n (fn [] (doall (par-xf-apply (map inc) (range n)))))
  (row "par-xf-apply-take" n (fn [] (doall (par-xf-apply (take 3) (range n)))))
  (row "waitable-set" n (fn [] (waitable-set (vec (range n)))))
  ;; n calls of a 4-argument vs-js-obj (an `apply` of a qualified fn over 2n arguments is refused at more than 20: "Wrong number of
  ;; args (> 20) passed to a fn", measured 2026-10-14 -- not vs-js-obj's row)
  (row "vs-js-obj" n (fn [] (dotimes [i n] (vs.core/vs-js-obj "a" i "b" i))))
  (row "thread-pcalls" n (fn [] (apply thread-pcalls (repeat n (fn [] 1)))))
  (row "wasm-mem-u64-neg" n (fn [] (dotimes [i n] (wasm-memory-write-u64 nil 0 -1) (wasm-memory-read-u64 nil 0)))))

(doseq [n [1000 10000 100000]] (run-n n))
