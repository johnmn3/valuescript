;; working_set_no_unit_test.vs: A WORKING SET SMALLER THAN WHAT A PROGRAM HOLDS, IN A PROGRAM THAT OPENS NO UNIT.
;; Whom it concerns: a program that reads a value through a page tier, bounds its memory with working-set! (or
;; VS_HEAP_CAPACITY) and opens no unit. There the policy runs from the read rows, one entry in 4,096, while the program is
;; still building (docs/semantics.md, "The working set"). What a map or a vector stores holds no page, so the policy gives
;; a page away that a value just built still reads, the page's place is taken by another, and the value reads that one's
;; bytes: a wrong value, not always an exception.
;; What to do instead: no bound; or do the work in units (rt-unit-begin ... rt-unit-end, as vs.base.http-server/serve does
;; for each request), and the policy waits for the end of the unit. The first two tests are these two, and pass; the third
;; is the program without units: of its six rounds three stop inside nth, on a row that is no row.
;; gaps: WORKING-SET-1
(ns working-set-no-unit-test
  (:require [clojure.test :refer [deftest is]]
            [vs.base.bin :as bin]
            [vs.base.net.pages :as tier]))
(def ^:private MIB 1048576)
(def ^:private N 1200)
(defn- text "a text of its own for row i" [i] (apply str (repeat 100 (str "row " i ", "))))
(defn- row [i] {:n i :text (text i) :more {:at [i (text (+ i N))] :in {:n i}}})
(defn- far "a row that lies in another page than row i" [i] (mod (+ (* i 577) 401) N))
(defn- joined "a new row out of r and s, the pieces taken in the manner k" [k r s]
  (case k
    0 (assoc r :more (:more s))
    1 (update r :more (fn [m] (assoc m :at (:at (:more s)))))
    2 (merge r {:other (:more s) :in [r (:more r)]})
    3 {:n (:n r) :both [(:more r) (:more s)] :texts [(:text s) (:text r)]}))
(def ^:private store (atom {}))
(defn- pages! "v written as pages, and no page of it in memory: its root" [v]
  (let [w (tier/write-pages v #{} (bin/join (repeat 8 (bin/u32le 7))))]
    (reset! store (into {} (:pages w)))
    (doseq [k (range (:regions (tier/stats)))] (vs.core/rt-region-release! (+ 65536 (* k tier/page-bytes))))
    (tier/install! (fn [cid] (get @store cid)))
    (:root w)))
(def ^:private root (pages! {:rows (mapv row (range N))}))
(defn- round
  "every row of the stored value joined with a far one, gathered in a vector, then compared with the same made without
   pages: [right wrong stopped]"
  [q]
  (let [rows (:rows (tier/root-value root))
        out (loop [i 0 o []] (if (= i N) o (recur (inc i) (conj o (joined (mod (+ i q) 4) (nth rows i) (nth rows (far i)))))))]
    (loop [i 0 right 0 wrong 0 stopped 0]
      (if (= i N)
        [right wrong stopped]
        (let [a (try (= (nth out i) (joined (mod (+ i q) 4) (row i) (row (far i)))) (catch Exception e :stopped))]
          (recur (inc i) (if (true? a) (inc right) right) (if (false? a) (inc wrong) wrong) (if (= :stopped a) (inc stopped) stopped)))))))
(defn- in-a-unit [f] (let [u (vs.core/rt-unit-begin)] (try (f) (finally (vs.core/rt-unit-end u)))))
(defn- answer [f] (try (f) (catch Exception e [:stopped-while-gathering (ex-message e)])))
(def ^:private BOUND (* 4 MIB))
(deftest without-a-bound
  (println "pages" (count @store))
  (is (< 8 (count @store)) "the value is larger than the bound of the tests below")
  (dotimes [q 6] (is (= [N 0 0] (answer (fn [] (round q)))))))
(deftest with-a-bound-and-units
  (tier/working-set! BOUND)
  (dotimes [q 6] (is (= [N 0 0] (answer (fn [] (in-a-unit (fn [] (round q))))))))
  (println "in units" (tier/tier-stats))
  (tier/working-set! nil))
(deftest with-a-bound-and-no-unit
  (tier/working-set! BOUND)
  (dotimes [q 6] (is (= [N 0 0] (answer (fn [] (round q))))))
  (println "no unit" (tier/tier-stats))
  (tier/working-set! nil))
