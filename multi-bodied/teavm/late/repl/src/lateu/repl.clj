(ns lateu.repl
  "C2 3a REPL proof: forms read and evaluated IN the TeaVM image with clojure.core/eval.
   Every non-def form, every fn* and every ns expansion compiles to a JVM class in-image
   (Compiler -> DynamicClassLoader.defineClass), which spike.late.Late turns into a late-linked
   Wasm GC module. Usage: main with no args runs the proof forms; with args, evaluates each arg."
  (:require [clojure.core.specs.alpha] ; AOT'd beside the app: the ns/defn macro spec check loads it in-image
            [lateu.census])        ; deftype/defrecord/protocol bodies for the bridge census (G2.4)
  (:gen-class))

(def proof-forms
  ["(ns u.r)"
   "(defn f [x] (inc x))"
   "(f 41)"
   "(defn g [& xs] (apply + xs))"
   "(g 1 2 3)"
   "(vec (map f [1 2 3]))"
   "(let [a (atom 0)] (dotimes [_ 5] (swap! a f)) @a)"
   "(defmacro twice [x] `(do ~x ~x))"
   "(let [n (atom 0)] (twice (swap! n inc)) @n)"
   "(try (/ 1 0) (catch ArithmeticException e :caught))"
   "(reduce + (range 1000))"
   "(ns u.other (:require [u.r :as r]))"
   "(r/f 99)"])

(def open-forms
  "G2.4 open world: run-time interfaces, deftype, reify, defrecord, defprotocol/extend, all
   compiled in-image (each type is a late class on a rebadged host-pool class)."
  [["(ns u.o)" nil]
   ["(definterface IGreet (greet [x]))" nil]
   ["(deftype Pt [a b] IGreet (greet [_ x] (+ a x)))" nil]
   ["(.greet ^IGreet (Pt. 40 1) 2)" 42]
   ["(let [p (->Pt 1 2)] [(= (class p) Pt) (.getName (class p)) (instance? IGreet p) (instance? clojure.lang.IType p) (instance? clojure.lang.IDeref p) (.-b p)])"
    [true "u.o.Pt" true true false 2]]
   ["(.greet (Pt. 40 1) 1)" 41]
   ["@(reify clojure.lang.IDeref (deref [_] 42))" 42]
   ["(let [v 41] (deref (reify clojure.lang.IDeref (deref [_] (inc v)))))" 42]
   ["(defrecord R [x y])" nil]
   ["(let [r (->R 1 2)] [(:x r) (:y (assoc r :y 5)) (= r (map->R {:x 1 :y 2})) (instance? R r) (count r) (record? r) (get r :z :none) (:w (assoc r :w 9))])"
    [1 5 true true 2 true :none 9]]
   ["(pr-str (->R 1 2))" "#u.o.R{:x 1, :y 2}"]
   ["(= (hash (->R 1 2)) (hash (->R 1 2)))" true]
   ["(defprotocol Shape (area [s]) (label [s p]))" nil]
   ["(extend-protocol Shape R (area [r] (* (:x r) (:y r))) (label [r p] (str p \"R\")) Long (area [n] (* n n)) (label [n p] (str p n)))" nil]
   ["[(area (->R 3 4)) (area 5) (label (->R 1 1) \"<\") (label 7 \">\")]" [12 25 "<R" ">7"]]
   ["(defrecord Sq [s] Shape (area [_] (* s s)) (label [_ p] (str p \"sq\")))" nil]
   ["[(area (->Sq 6)) (label (->Sq 1) \"#\") (satisfies? Shape (->Sq 1)) (satisfies? Shape :k)]" [36 "#sq" true false]]
   ["(extend-type String Shape (area [s] (count s)) (label [s p] (str p s)))" nil]
   ["(area \"abcd\")" 4]
   ["(deftype Box [v] Shape (area [_] v) (label [_ p] p))" nil]
   ["(area (Box. 9))" 9]
   ["(map area [(->R 2 3) (->Sq 2) 3 \"xy\" (Box. 1)])" [6 4 9 2 1]]
   ;; G2.4 as TEAVM-COMPILER-PLAN states it: a run-time deftype implementing IFn, ILookup, Counted + a run-time
   ;; protocol, used from AOT call sites (count, get, keyword invoke, mapv, apply, satisfies?)
   ["(deftype Bag [m] clojure.lang.IFn (invoke [_ k] (get m k)) (applyTo [this args] (clojure.lang.AFn/applyToHelper this args)) clojure.lang.ILookup (valAt [_ k] (get m k)) (valAt [_ k nf] (get m k nf)) clojure.lang.Counted (count [_] (count m)) Shape (area [_] (* 10 (count m))) (label [_ p] p))" nil]
   ["(let [b (Bag. {:a 1 :b 2})] [(instance? clojure.lang.IFn b) (instance? clojure.lang.ILookup b) (instance? clojure.lang.Counted b) (satisfies? Shape b) (count b) (get b :a) (get b :z :nf) (b :b) (:a b) (area b) (mapv b [:a :b]) (apply b [:a])])"
    [true true true true 2 1 :nf 2 1 20 [1 2] 1]]
   ;; G2.4 FI-adapted fns: Clojure 1.12 adapts a fn passed where a Java functional interface is expected
   ;; (invokedynamic LambdaMetafactory -> FnInvokers in the emitted class)
   ["(.computeIfAbsent (java.util.HashMap.) :k (fn [k] 42))" 42]
   ["(let [l (java.util.ArrayList. [1 2 3 4])] (.removeIf l even?) (vec l))" [1 3]]
   ["(-> (java.util.ArrayList. [1 2 3]) .stream (.map (fn [x] (* x x))) (.reduce 0 (fn [a b] (+ a b))))" 14]
   ;; G2.8 MethodHandles from a :clj branch; values as the JVM's (checked on JDK 21 Clojure 1.12.0)
   ["(let [lk (java.lang.invoke.MethodHandles/lookup) up (.findVirtual lk String \"toUpperCase\" (java.lang.invoke.MethodType/methodType String)) vo (.findStatic lk String \"valueOf\" (java.lang.invoke.MethodType/methodType String Object)) mx (.findStatic lk Math \"max\" (java.lang.invoke.MethodType/methodType Long/TYPE (into-array Class [Long/TYPE Long/TYPE]))) ct (.findConstructor lk StringBuilder (java.lang.invoke.MethodType/methodType Void/TYPE String))] [(.invokeWithArguments up (object-array [\"abc\"])) (.invokeWithArguments vo (object-array [42])) (.invokeWithArguments mx (object-array [3 9])) (str (.invokeWithArguments ct (object-array [\"sb\"]))) (str (.type up)) (.parameterCount (.type mx)) (.invokeWithArguments (.bindTo up \"xyz\") (object-array [])) (try (.invokeExact up (object-array [\"abc\"])) (catch java.lang.invoke.WrongMethodTypeException e :wmte)) (try (.invoke up (object-array [\"abc\"])) (catch ClassCastException e :cce)) (try (.invokeExact (identity up) (object-array [\"abc\"])) (catch UnsupportedOperationException e :uoe))])"
    ["ABC" "42" 9 "sb" "(String)String" 2 "XYZ" :wmte :cce :uoe]]
   ;; array binary names at any depth, and array type hints (pin14)
   ["[(.getName (Class/forName \"[[[J\")) (.getName (Class/forName \"[[Ljava.lang.String;\")) (.getName (.getComponentType (Class/forName \"[Lclojure.lang.Keyword;\"))) (try (Class/forName \"[V\") (catch ClassNotFoundException e :cnfe))]"
    ["[[[J" "[[Ljava.lang.String;" "clojure.lang.Keyword" :cnfe]]
   ["(let [^\"[Ljava.lang.Class;\" a (into-array Class [Long/TYPE Long/TYPE])] (str (java.lang.invoke.MethodType/methodType Long/TYPE a)))" "(long,long)long"]
   ;; pin17: each run-time fn class is its own Class (JVM parity): (class f), forName, arrays, isInstance, protocols
   ["(defn ff [x] x)" nil]
   ["(defn gg [x] x)" nil]
   ["(let [c (class ff)] [(.getName c) (= c (Class/forName (.getName c))) (not= c (class gg)) (instance? c ff) (instance? c gg) (= clojure.lang.AFunction (.getSuperclass c)) (.getName (class (into-array c [ff]))) (= c (.getComponentType (Class/forName (str \"[L\" (.getName c) \";\"))))])"
    ["u.o$ff" true true true false true "[Lu.o$ff;" true]]
   ["(let [mk (fn [n] (fn [] n)) a (mk 1) b (mk 2)] [(= (class a) (class b)) (not= (class a) (class mk)) (a) (b)])" [true true 1 2]]
   ["(extend (class ff) Shape {:area (fn [f] :ff) :label (fn [f p] p)})" nil]
   ["(extend clojure.lang.AFunction Shape {:area (fn [f] :afn) :label (fn [f p] p)})" nil]
   ["[(area ff) (area gg) (satisfies? Shape ff) (satisfies? Shape gg)]" [:ff :afn true true]]
   ;; pin18: a fn declaring a prim signature implements its IFn$<sig> (instance?, getInterfaces, direct .invokePrim)
   ["(defn pp ^long [^long x] (inc x))" nil]
   ["[(.getName (class pp)) (instance? clojure.lang.IFn$LL pp) (instance? clojure.lang.IFn$LO pp) (boolean (some #{clojure.lang.IFn$LL} (.getInterfaces (class pp)))) (.invokePrim ^clojure.lang.IFn$LL pp 41) (pp (pp 1)) (instance? clojure.lang.IFn$LL ff)]"
    ["u.o$pp" true false true 42 3 false]]
   ["(let [f (fn [^double x] (* 2.0 x))] [(instance? clojure.lang.IFn$DO f) (.invokePrim ^clojure.lang.IFn$DO f 1.5)])" [true 3.0]]])

(defn- open-proof []
  (let [bad (atom [])]
    (doseq [[s want] open-forms]
      (let [t0 (System/nanoTime)]
        (try
          (let [v (eval (read-string s))]
            (println (str "OPEN " s " => " (pr-str v) " us=" (quot (- (System/nanoTime) t0) 1000)))
            (when (and (some? want) (not= v want))
              (println (str "OPEN-MISMATCH want " (pr-str want)))
              (swap! bad conj s)))
          (catch Throwable t
            (println (str "OPEN-FAIL " s))
            (loop [t t i 0]
              (when (and t (< i 8))
                (println (str "OPEN-CAUSE " i " " (.getName (class t)) " | " (.getMessage t)))
                (recur (.getCause t) (inc i))))
            (swap! bad conj s)))))
    (println (if (empty? @bad) "OPEN-PROOF PASS" (str "OPEN-PROOF FAIL " (count @bad))))))

(defn- chain [^Throwable t]
  (loop [t t i 0]
    (when (and t (< i 8))
      (println (str "REPL-CAUSE " i " " (.getName (class t)) " | " (.getMessage t)))
      (recur (.getCause t) (inc i)))))

(defn handler [x] (+ x 1))
(defn handler2 [n] (reduce + (range n)))
(defn- now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn- bench-shapes [rep]
  ;; E7 eval bench (teavm/bench/src/evalbench.clj), handler fns in this ns
  [["eval-call"      200 (fn [i] (str "(lateu.repl/handler " i ")"))]
   ["eval-literal"   200 (fn [i] (str "{:a " i "}"))]
   ["eval-fn-literal" 200 (fn [i] (str "(reduce + (mapv #(* " (inc i) " %) (range 10)))"))]
   ["eval-defn-call" 200 (fn [i] (let [g (symbol (str "g" rep "-" i))]
                                   (str "(do (defn " g " [x] (+ x " i ")) (" g " 1))")))]
   ["eval-loop-1e5"  20  (fn [i] "(loop [i 0 acc 0] (if (< i 100000) (recur (inc i) (+ acc i)) acc))")]
   ["eval-handler-big" 20 (fn [i] "(lateu.repl/handler2 100000)")]])

(defn- bench
  "G2.1/G2.2: ROW <shape> <rep> <batch-ms> <us-per-form> <checksum>; checksums must equal the JVM's."
  [reps]
  (doseq [r (range reps) [nm nforms gen] (bench-shapes r)]
    (let [t (now-ms)
          v (reduce (fn [acc i]
                      (let [res (eval (read-string (gen i)))]
                        (+ acc (if (number? res) (long res) (count (str res))))))
                    0 (range nforms))
          ms (- (now-ms) t)]
      (println (str "ROW " nm " " r " " (format "%.2f" ms) " " (format "%.1f" (/ (* 1000.0 ms) nforms)) " " v))))
  (println "EVALBENCH DONE"))

(defn- life
  "G2.6: n fresh-class evals ({:a i} literals); LIFE lines every n/10."
  [n]
  (let [step (max 1 (quot n 10)) t (now-ms)]
    (dotimes [i n]
      (eval (read-string (str "{:a " i "}")))
      (when (zero? (mod (inc i) step))
        (println (str "LIFE " (inc i) " ms=" (format "%.0f" (- (now-ms) t))))))
    (println "LIFE DONE")))

(defn -main [& args]
  (binding [*ns* (create-ns 'user)]
   (case (first args)
    "bench" (bench (Long/parseLong (or (second args) "3")))
    "life" (life (Long/parseLong (or (second args) "100000")))
    "open" (open-proof)
    (let [forms (if (seq args) args proof-forms)
          results (atom {})]
      (doseq [s forms]
        (let [t0 (System/nanoTime)]
          (try
            (let [v (eval (read-string s))]
              (swap! results assoc s v)
              (println (str "REPL " s " => " (pr-str v) " us=" (quot (- (System/nanoTime) t0) 1000))))
            (catch Throwable t
              (println (str "REPL-FAIL " s))
              (chain t)))))
      (when-not (seq args)
        (let [r @results
              want {"(f 41)" 42 "(g 1 2 3)" 6 "(vec (map f [1 2 3]))" [2 3 4]
                    "(let [a (atom 0)] (dotimes [_ 5] (swap! a f)) @a)" 5
                    "(let [n (atom 0)] (twice (swap! n inc)) @n)" 2
                    "(try (/ 1 0) (catch ArithmeticException e :caught))" :caught
                    "(reduce + (range 1000))" 499500 "(r/f 99)" 100}
              bad (remove (fn [[k v]] (= v (get r k ::missing))) want)]
          (println (str "REPL-F41 " (pr-str (get r "(f 41)" ::missing))))
          (println (if (empty? bad) "REPL-PROOF PASS" (str "REPL-PROOF FAIL " (count bad) " " (pr-str (map first bad)))))))))))
