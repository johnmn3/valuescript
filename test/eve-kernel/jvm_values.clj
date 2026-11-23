;; jvm_values.clj — the JVM's answers for kernel_values.py (KE-2's run-values / run-colls): Clojure on its reference host,
;; one line a case of ke2/values.cases or ke2/colls.cases (two EDN values a line, the generators below as tagged
;; literals): `<case> => <(= a b)> <(hash a)> <(hash b)> <the language model's =>`, where the language model's `=` is VS's
;; `{:vs/lang true}` namespace's as its documents define it — two numbers that are each a Long within ±2^53 or a Double
;; compare by value (`==`: vs/docs/semantics.md, "`=` compares a number with a number"; program_runtime.vs eq_raw's numk
;; arm), two non-numbers as `=` — and `-` (recorded by kernel_values.py, not graded) for any other pair holding a number
;; and for every collection pair. A line `intern <name>` answers `(identical? <name made> <name made again>)`.
;;   clojure -M vs/test/eve-kernel/jvm_values.clj < vs/test/eve-kernel/ke2/values.cases > vs/test/eve-kernel/ke2/values.expected
;; Standalone script (run alone: clojure -M <this file>). The two ignores below cover analyzer artifacts:
;; ns-less scripts are analyzed as one shared namespace, so a sibling script's requires read as duplicates
;; of this file's, and jvm_codec.clj's own (def out ...) reads as a redefinition of this file's.
#_{:clj-kondo/ignore [:duplicate-require]}
(require '[clojure.edn :as edn] '[clojure.string :as str])
#_{:clj-kondo/ignore [:redefined-var]}
(def out (java.io.PrintStream. (java.io.FileOutputStream. java.io.FileDescriptor/out) true "UTF-8"))
;; the generators: #gen/vec N, #gen/list N — 0 … N-1; #map/<k> N, #set/<k> N — key i :k<i> (kw), "k<i>" (str), i (num),
;; [i] (coll), a map's value i; the -rev forms built in reverse insertion order (equal, built otherwise)
(defn- k-of [kind] (case kind "kw" #(keyword (str "k" %)) "str" #(str "k" %) "num" identity "coll" vector))
(defn- order [rev? n] (if rev? (reverse (range n)) (range n)))
(def readers
     (into {'gen/vec (fn [n] (vec (range n))) 'gen/list (fn [n] (apply list (range n)))}
           (for [coll ["map" "set"] kind ["kw" "str" "num" "coll"] rev? [false true]]
                [(symbol coll (str kind (when rev? "-rev")))
                 (let [k (k-of kind)]
                      (if (= coll "map")
                          (fn [n] (reduce (fn [m i] (assoc m (k i) i)) {} (order rev? n)))
                          (fn [n] (reduce (fn [s i] (conj s (k i))) #{} (order rev? n)))))])))
(defn- small? [x] (or (instance? Double x) (and (instance? Long x) (<= -9007199254740992 (long x) 9007199254740992))))
(defn- lang-eq [a b]
       (cond (and (number? a) (number? b)) (if (and (small? a) (small? b)) (== a b) "-")
             (or (number? a) (number? b)) (if (and (or (not (number? a)) (small? a)) (or (not (number? b)) (small? b))) (= a b) "-")
             (or (coll? a) (coll? b)) "-"
             :else (= a b)))
(defn- two [line]   ;; the two values, each its own object: EDN reads ##NaN as one shared Double, so b is re-boxed
       (let [r (java.io.PushbackReader. (java.io.StringReader. line))
             o {:readers readers :eof ::eof}
             a (edn/read o r) b (edn/read o r)]
            [a (if (instance? Double b) (Double. (double b)) b)]))
(defn- made [s]   ;; a name made at run time, as the kernel and the language arm make it
       (let [v (edn/read-string s)]
            (if (keyword? v) (keyword (namespace v) (name v)) (symbol (namespace v) (name v)))))
(doseq [line (remove #(or (str/blank? %) (str/starts-with? % ";"))
                     (line-seq (java.io.BufferedReader. (java.io.InputStreamReader. System/in "UTF-8"))))]
       (.println out
                 (str line " => "
                      (if (str/starts-with? line "intern ")
                          (let [s (subs line 7)] (str (identical? (made s) (made s))))
                          (let [[a b] (two line)]
                               (str (= a b) " " (hash a) " " (hash b) " " (lang-eq a b)))))))
