;; gaps: RAM-04 · constraints: L11/C13
(ns deftype-type-object-cljs-test
    "RAM-04, C13, the CLJS leg — `T` of a deftype names its type object
   (an interned Class value), and the CLJS lowering's readers of a class value take it: `(extend-type Alias P …)` of a var of
   this namespace holding a deftype keys its impls by the deftype's own key (vs.cljs/class-key), and `(instance? c x)` of a
   class value reaching it at run time answers by the type's class (vs.cljs/instance-of?).

   The L11-c13 take's test: measured on the unified tree with the other team's producer as cherry-picked, both deftests
   regressed from 3 passed / 0 failed (the string `T`) to 1 passed / 2 failed — the alias's impls keyed \"default\" (so an
   unrelated value found them) and a runtime class value matched nothing."
    (:require [clojure.test :refer [deftest is]]))

(defprotocol P (hi [this]))
(deftype Foo [a])
(deftype Baz [a])
(def Bar Foo)                       ; a var of this ns holding a deftype's class
(extend-type Bar P (hi [_this] :bar))

(deftest extend-type-of-a-var-holding-a-deftype
         (is (= :bar (hi (Foo. 1))))
         (is (= :threw (try (hi (Baz. 1)) (catch :default _e :threw))))
         (is (= :threw (try (hi 42) (catch :default _e :threw)))))

;; a class VALUE reaching instance? at run time (a local, a fn argument): the CLJS lowering, vs.cljs/instance-of?
(deftest instance-of-a-runtime-class-value
         (let [c Foo]
              (is (instance? c (Foo. 1)))
              (is (not (instance? c (Baz. 1)))))
         (is (= [true false] (map (fn [k] (instance? k (Foo. 1))) [Foo Baz]))))
