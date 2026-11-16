(ns jvmprobe.handle
  "A flat HANDLE in miniature: a deftype over bytes implementing the clojure.lang interfaces eve's JVM handles
   implement (chunk.cljc defseqhandle: Counted, Indexed, ILookup, Seqable, IHashEq, Object's equals / hashCode), read
   through clojure.core's own vocabulary — what a delivered flat value must answer. A measurement probe."
  )
(deftype Row [^bytes b]
  clojure.lang.Counted (count [_] (alength b))
  clojure.lang.Indexed (nth [_ i] (aget b (int i))) (nth [_ i nf] (if (< i (alength b)) (aget b (int i)) nf))
  clojure.lang.ILookup (valAt [_ k] (when (= k :first) (aget b 0))) (valAt [_ k nf] (if (= k :first) (aget b 0) nf))
  clojure.lang.Seqable (seq [_] (seq (vec b)))
  clojure.lang.IHashEq (hasheq [_] 42)
  Object
  (equals [_ o] (and (instance? Row o) (= (vec b) (vec (.-b ^Row o)))))
  (hashCode [_] 42)
  (toString [_] "Row!"))
(defn t [nm f]
  (println (str "HANDLE " nm " -> " (try (pr-str (f)) (catch Throwable e (str "THREW " (.getMessage e)))))))
(def r (Row. (byte-array [5 6 7])))
(def r2 (Row. (byte-array [5 6 7])))
(t "(.count r) direct method" (fn [] (.count r)))
(t "(count r)" (fn [] (count r)))
(t "(nth r 1)" (fn [] (nth r 1)))
(t "(get r :first)" (fn [] (get r :first)))
(t "(:first r)" (fn [] (:first r)))
(t "(seq r)" (fn [] (seq r)))
(t "(first r)" (fn [] (first r)))
(t "(reduce + 0 r)" (fn [] (reduce + 0 r)))
(t "(= r r2)" (fn [] (= r r2)))
(t "(hash r)" (fn [] (hash r)))
(t "(str r)" (fn [] (str r)))
(t "(counted? r)" (fn [] (counted? r)))
(t "(instance? clojure.lang.Counted r)" (fn [] (instance? clojure.lang.Counted r)))
(println "HANDLE probe: reached the end")
