;; interop_view_cache_test.vs — `=`, `hash` and `assoc` of a record or a deftype instance ask vs.interop for the asked
;; clojure.lang method, each time (interop.vs -iface-method). A record whose class declares no such interface is answered at
;; once; for a deftype instance the walk over its class's line is made once per (class, method) (-clojure-view, the -views
;; cache). MEASURED before (2026-12-30 ET, 9edf17551b9 against 958fa00a9e2, a program that loads vs.interop): 2,000
;; (swap! a assoc :x i) on a record 78 to 85 ms against 38 to 41, because each ask walked the class's whole line and merged
;; its infos. A class registered later is seen: register-class! empties the cache.
(ns interop-view-cache-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i])
  (:import (java.util ArrayList HashMap)))

(defrecord Pt [x y])
(deftype Plain [v])
(deftype Counts [v] clojure.lang.Counted (count [_] v))

(defn asked "the methods the cache holds for class cn, with whether a view was found" [cn]
  (into {} (map (fn [[m f]] [m (not (false? f))]) (get @i/-views cn))))

(deftest an-ask-is-computed-once-a-miss-too
  (let [cn (i/class-name-of (Plain. 1))]
    (is (nil? (i/-iface-method (Plain. 1) "clojure.lang.Associative" "no-such")))
    (is (= false (get (asked cn) "no-such")))
    (testing "asked again, the cache is read and not written"
      (let [before @i/-views]
        (is (nil? (i/-iface-method (Plain. 2) "clojure.lang.Associative" "no-such")))
        (is (identical? before @i/-views))))
    (testing "a view that is found is kept too"
      (is (fn? (i/-clojure-view "java.util.ArrayList" "count")))
      (is (= true (get (asked "java.util.ArrayList") "count")))
      (is (fn? (i/-clojure-view "java.util.ArrayList" "count"))))))

(deftest a-record-is-not-looked-up
  (let [cn (i/class-name-of (->Pt 1 2))]
    (is (nil? (i/-iface-method (->Pt 1 2) "clojure.lang.Associative" "assoc")))
    (is (nil? (get (asked cn) "assoc")))))

(deftest a-class-registered-later-is-seen
  (i/register-class! "view.cache.Late" {:super "java.lang.Object" :methods {}})
  (is (nil? (i/-clojure-view "view.cache.Late" "count")))
  (is (= false (get (asked "view.cache.Late") "count")))
  (i/register-class! "view.cache.Late" {:clj {"count" (fn [this] 7)}})
  (is (nil? (get @i/-views "view.cache.Late")))
  (is (= 7 ((i/-clojure-view "view.cache.Late" "count") nil)))
  (is (= 7 (count (i/new-opaque "view.cache.Late" {})))))

(deftest the-answers-stay
  (let [p (->Pt 1 2) al (ArrayList. [1 2 3]) hm (HashMap. {:a 1})]
    (dotimes [_ 3]
      (is (= (->Pt 1 2) p))
      (is (not= (->Pt 1 3) p))
      (is (= (hash (->Pt 1 2)) (hash p)))
      (is (= 5 (:x (assoc p :x 5))))
      (is (= 6 (:z (conj p [:z 6]))))
      (is (= 2 (count p)))
      (is (= 9 (count (Counts. 9))))
      (is (not= (Plain. 1) (Plain. 2)))
      (is (= [3 2 [1 2 3]] [(count al) (nth al 1) (vec al)]))
      (is (= [1 1 true] [(count hm) (get hm :a) (contains? hm :a)])))
    (is (= 200 (:x @(let [a (atom p)] (dotimes [i 201] (swap! a assoc :x i)) a))))))
