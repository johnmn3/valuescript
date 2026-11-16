(ns lateu.census
  "Open world (G2.4) census shapes. AOT'd with the app so the bridge census covers the base members
   run-time deftype / reify / defrecord / protocol bodies reach. Not called at run time. Its own ns
   (not lateu.repl): lateu.repl is a :gen-class class, and a class named lateu.repl would shadow a
   package lateu.repl, leaving lateu.repl.CensusR un-nameable in the generated Java bridges.")

(definterface ICensus (cz [x]))
(defprotocol PCensus (pc [x]))
(defrecord CensusR [a b] PCensus (pc [_] a))
(deftype CensusT [a] ICensus (cz [_ x] (+ a x)) PCensus (pc [_] a))
(extend-protocol PCensus Long (pc [n] n) String (pc [s] (count s)))
(defn census-shapes [x]
  [(->CensusR 1 2) (map->CensusR {:a 1}) (:a (->CensusR 1 2)) (assoc (->CensusR 1 2) :c 3) (dissoc (->CensusR 1 2) :a)
   (pr-str (->CensusR 1 2)) (hash (->CensusR 1 2)) (= (->CensusR 1 2) x) (seq (->CensusR 1 2)) (count (->CensusR 1 2))
   (.cz ^ICensus (CensusT. 1) 2) (pc x) (satisfies? PCensus x) (instance? ICensus x)
   @(reify clojure.lang.IDeref (deref [_] x)) (class x)])

;; G2.4 (plan): a deftype implementing IFn, ILookup, Counted + a protocol (its host shape), and the JDK members
;; the FI-adapted fn forms call (HashMap.computeIfAbsent, ArrayList.removeIf/stream, Stream.map/reduce)
(deftype CensusBag [m]
  clojure.lang.IFn (invoke [_ k] (get m k)) (applyTo [this args] (clojure.lang.AFn/applyToHelper this args))
  clojure.lang.ILookup (valAt [_ k] (get m k)) (valAt [_ k nf] (get m k nf))
  clojure.lang.Counted (count [_] (count m))
  PCensus (pc [_] m))
(defn census-fi [x]
  (let [b (CensusBag. {:a x})
        l (java.util.ArrayList. [1 2 3 4])]
    (.removeIf l even?)
    [(count b) (get b :a) (b :a) (:a b) (mapv b [:a]) (apply b [:a])
     (.computeIfAbsent (java.util.HashMap.) :k (fn [k] x)) (vec l)
     (-> (java.util.ArrayList. [1 2 3]) .stream (.map (fn [y] (* y y))) (.reduce 0 (fn [a c] (+ a c))))]))

;; G2.8 (plan): MethodHandles from a :clj branch (lookup, findVirtual/findStatic/findConstructor, methodType,
;; invokeWithArguments, type, bindTo; invokeExact refused from Clojure as on the JVM)
(defn census-mh [s]
  (let [lk (java.lang.invoke.MethodHandles/lookup)
        up (.findVirtual lk String "toUpperCase" (java.lang.invoke.MethodType/methodType String))
        vo (.findStatic lk String "valueOf" (java.lang.invoke.MethodType/methodType String Object))
        mx (.findStatic lk Math "max" (java.lang.invoke.MethodType/methodType Long/TYPE ^"[Ljava.lang.Class;" (into-array Class [Long/TYPE Long/TYPE])))
        ct (.findConstructor lk StringBuilder (java.lang.invoke.MethodType/methodType Void/TYPE String))]
    [(.invokeWithArguments up (object-array [s])) (.invokeWithArguments vo (object-array [42]))
     (.invokeWithArguments mx (object-array [3 9])) (str (.invokeWithArguments ct (object-array ["sb"])))
     (str (.type up)) (.parameterCount (.type mx)) (.invokeWithArguments (.bindTo up s) (object-array []))
     (try (.invokeExact up (object-array [s])) (catch java.lang.invoke.WrongMethodTypeException e :wmte)) (try (.invoke up (object-array [s])) (catch ClassCastException e :cce))
     (Math/max (long 3) (long 9)) (.toUpperCase ^String s) (String/valueOf ^Object s) (StringBuilder. ^String s)]))
