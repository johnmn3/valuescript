;; GENERATED from vs/test/eve-kernel/preds.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.preds
    "KE-1's preds cases — test code, not eve's (the predicates eve's resident code calls (KE-0 §10.1.4): nil? some? boolean? fn? map? list? empty? every? some reduced? uuid? a Pattern's instance?, boolean): each case of vs/test/eve-kernel/preds.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value.")

(def cases
  ;; Case rows are test data: a coercion applied to a value already of the target type
  ;; ((double 2.5), (boolean false), (char \z), (unchecked-int \b)) is a case the kernel must answer,
  ;; not redundant code — the per-form kondo ignores below carry that reason. The
  ;; java.util.regex.Pattern row's unresolved-symbol ignore (in the .cases source)
  ;; covers the fully-qualified JDK class name, which kondo's cljs analysis of this
  ;; portable file cannot resolve; on the JVM leg it is java.util.regex.Pattern.
     [(fn [] [(nil? nil) (nil? false) (nil? 0) (nil? []) (some? nil) (some? false) (some? [])])
      (fn [] [(boolean? true) (boolean? false) (boolean? nil) (boolean? 0) (boolean? "true")])
      (fn [] [(fn? inc) (fn? (fn [x] x)) (fn? :k) (fn? {}) (fn? nil) (fn? "f") (fn? [])])
      (fn [] [(map? {}) (map? {:a 1}) (map? #{}) (map? []) (map? nil) (map? (list))])
      (fn [] [(list? (list 1)) (list? ()) (list? [1]) (list? (seq [1])) (list? (cons 1 nil)) (list? (cons 1 (list 2)))])
      (fn [] [(empty? []) (empty? [1]) (empty? nil) (empty? "") (empty? {}) (empty? (map inc [])) (empty? #{1})])
      (fn [] [(every? odd? [1 3 5]) (every? odd? [1 2]) (every? odd? []) (some odd? [2 4 5]) (some odd? [2 4]) (some (fn [x] (when (> x 1) (* 10 x))) [1 2 3])])
      (fn [] [(reduced? (reduced 1)) (reduced? 1) (reduce (fn [a x] (if (> a 5) (reduced a) (+ a x))) 0 (range 10)) (reduce (fn [_a x] (reduced x)) 0 [7 8])])
      (fn [] [(uuid? (parse-uuid "00000000-0000-0000-0000-000000000000")) (uuid? "x") (str (parse-uuid "123e4567-e89b-12d3-a456-426614174000")) (= (parse-uuid "123e4567-e89b-12d3-a456-426614174000") (parse-uuid "123E4567-E89B-12D3-A456-426614174000"))])
      (fn [] #_{:clj-kondo/ignore [:unresolved-symbol]} [(instance? java.util.regex.Pattern "a") (instance? java.util.regex.Pattern nil) (instance? java.util.regex.Pattern 1)])
      (fn [] [(boolean nil) #_{:clj-kondo/ignore [:redundant-primitive-coercion]} (boolean false) (boolean 0) (boolean "") (boolean [])])])

(defn run [i] ((nth cases i)))
