(ns k6-ksr-local-init-test
  (:require [clojure.test :refer [deftest is]]))

;; A reduce whose step is a defn the slot rewrite recognizes (two fixed params) and whose init is no literal map — a
;; local, a call — is analyzed as written: ksr-init-slots answers nil for it. MEASURED before (usermanager on the default
;; core, THE SESSION): selmer.filter-parser's compile-filter-body, `(reduce get-accessor context-map accessor)`, stopped
;; the compile with `E 5 2369 2 … page … is not resident and no tier serves it` — the analyzer read the symbol
;; context-map as a map's entries.

(defn get-accessor [m k] (get m k))

(defn read-path [m path] (reduce get-accessor m path))

(defn compile-accessor
  ([path] (compile-accessor path true))
  ([path escape?]
   (let [[head & more] path]
     (fn runtime-test [context-map]
       (let [v (reduce get-accessor context-map path)]
         (when (or (some? v) (seq more))
           (if escape? (str "<" v ">") v)))))))

(deftest a-reduce-over-a-local-init-reads-through
  (is (= 3 (read-path {:a {:b 3}} [:a :b])))
  (is (nil? (read-path {:a 1} [:z]))))

(deftest a-reduce-over-a-call-init-reads-through
  (is (= 5 (reduce get-accessor (assoc {} :k {:j 5}) [:k :j]))))

(deftest the-selmer-shape-compiles-and-runs
  (is (= "<7>" ((compile-accessor [:x]) {:x 7})))
  (is (= 7 ((compile-accessor [:x] false) {:x 7}))))

(deftest a-literal-map-init-still-reduces
  (is (= 2 (reduce get-accessor {:a {:b 2}} [:a :b]))))
