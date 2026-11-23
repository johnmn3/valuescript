;; GENERATED from vs/test/eve-kernel/lazy.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.lazy
    "KE-1's lazy cases — test code, not eve's (lazy seqs: Clojure's sequence fns over lazy and infinite seqs): each case of vs/test/eve-kernel/lazy.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value.")

(defn- evens-from [n] (lazy-seq (cons n (evens-from (+ n 2)))))

(def cases
     [(fn [] (map inc [1 2 3]))
      (fn [] (map inc []))
      (fn [] (take 5 (iterate (fn [x] (* 2 x)) 1)))
      (fn [] (take 4 (map (fn [x] (* x x)) (iterate inc 1))))
      (fn [] (take 3 (filter odd? (iterate inc 0))))
      (fn [] (take-while (fn [x] (< x 20)) (map (fn [x] (* 3 x)) (iterate inc 0))))
      (fn [] (take 5 (drop 3 (iterate inc 0))))
      (fn [] (take 6 (concat [1 2] (iterate inc 10))))
      (fn [] (take 7 (mapcat (fn [x] [x x]) (iterate inc 0))))
      (fn [] [(nth (iterate (fn [x] (* 2 x)) 1) 20) (nth (iterate inc 5) 0)])
      (fn [] [(first (drop 4 (iterate inc 0))) (second (map inc (iterate inc 0)))])
      (fn [] (lazy-seq (cons 1 (lazy-seq (cons 2 nil)))))
      (fn [] (take 5 (evens-from 0)))
      (fn [] (cons 0 (take 2 (iterate inc 1))))
      (fn [] (filter even? (range 10)))
      (fn [] (concat (range 3) (list 7 8)))
      (fn [] (reverse (take 3 (iterate inc 0))))
      (fn [] [(count (take 9 (iterate inc 0))) (seq? (map inc [1])) (vector? (map inc [1])) (seq? [1]) (seq? (seq [1]))])
      (fn [] (take 3 (repeat 4 :x)))
      (fn [] (rest [1 2 3]))
      (fn [] [(next [1]) (seq []) (first []) (rest [])])
      (fn [] (take 4 (rest (iterate inc 0))))
      (fn [] (map (fn [p] [(first p) (second p)]) (partition 2 (take 6 (iterate inc 0)))))
      (fn [] [(= (map inc [1 2]) [2 3]) (= (list 1 2) [1 2]) (= (take 2 (iterate inc 0)) (list 0 1)) (= [1] [1.0])])
      ;; splint/disable reason: this case's subject is `into` itself — rewriting it
      ;; to `vec` would change the kernel behavior under test.
      #_{:splint/disable [lint/into-literal]}
      (fn [] (into [] (take 3 (map (fn [x] (* 10 x)) (iterate inc 1)))))
      (fn [] (seq (take 0 (iterate inc 0))))
      (fn [] (keys {:a 1}))
      (fn [] [(seq? (keys {:a 1})) (list? (list 1)) (list? (reverse [1])) (list? (map inc [1]))])
      (fn [] (take 4 (lazy-seq [1 2 3 4 5])))
      (fn [] (map (fn [x] (* x 1.5)) (take 3 (iterate inc 1))))])

(defn run [i] ((nth cases i)))
