;; GENERATED from vs/test/eve-kernel/colls.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.colls
    "KE-1's colls cases — test code, not eve's (the collection fns eve's resident code calls (KE-0 §10.1.4): concat, keep-indexed, the map / filter transducers into into, sort with a comparator, sort-by, doall, dorun, keyword-args destructuring, reduce without init, rseq, vals, sequential?, contains?): each case of vs/test/eve-kernel/colls.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value.")

(def cases
     [(fn [] (concat [1] [2] [3]))
      (fn [] (keep-indexed (fn [i x] (when (odd? i) (* 10 x))) [1 2 3 4]))
      (fn [] (into [] (map inc) [1 2 3]))
      (fn [] (into [] (comp (map inc) (filter odd?)) [1 2 3 4 5]))
      (fn [] (into #{} (map (fn [x] (* x x))) [1 2 3]))
      (fn [] (sort > [3 1 2]))
      (fn [] (sort (fn [a b] (compare b a)) [3 1 2]))
      (fn [] (sort-by - [1 3 2]))
      (fn [] (sort-by - < [1 3 2]))
      (fn [] (vec (map first (sort-by (fn [p] [(- (second p)) (first p)]) [["b" 2] ["a" 2] ["c" 3]]))))
      (fn [] (vec (sort ["b" "a" "ab" "B" "é" "e"])))
      (fn [] (doall (map inc [1 2])))
      ;; splint/disable reason: this case's subject is dorun's laziness contract —
      ;; rewriting it to run! would change the kernel behavior under test.
      #_{:splint/disable [lint/dorun-map]}
      (fn [] [(dorun (map inc [1 2]))])
      (fn [] ((fn [& {:keys [a b]}] [a b]) :a 1 :b 2))
      (fn [] ((fn [& {:keys [a] :or {a 9}}] [a])))
      (fn [] [(reduce + [1 2 3]) (reduce + []) (reduce + [5]) (reduce (fn [a b] (* a b)) (list 2 3 4))])
      (fn [] (rseq [1 2 3]))
      (fn [] [(rseq [])])
      (fn [] (vals {:a 1}))
      (fn [] [(sequential? [1]) (sequential? (list)) (sequential? {}) (contains? {:a 1} :a) (contains? #{2} 3) (contains? [5 6] 1)])])

(defn run [i] ((nth cases i)))
