(ns appbench
  "Application-scale rows for the C0 scoreboard (plan 6.0). This file
   carries the rows whose program is a self-contained workload:
     app-edn  : 2000 generated EDN documents, parse -> transform -> encode
     app-json : the same corpus as JSON via org.clojure/data.json
   The other app rows (Clojure test suite, cohost battery, Eve hotpath)
   are harness entries in harness.py's scoreboard that time existing
   external programs; their per-seat status is named there, and no
   number is banked for a row that did not run.
   Transform: increment every number in the document tree; checksum is
   the sum of all numbers after transform plus the encoded length."
  (:gen-class)
  (:require [clojure.edn :as edn]
            [clojure.walk :as walk]))

(defn now-ms [] (/ (double (System/nanoTime)) 1e6))

(defn doc [i]
  {:id i :name (str "item-" i) :tags ["a" "b" (str "t" (mod i 7))]
   :vals (vec (range (mod i 13))) :nested {:x i :y (* 2 i) :ok? true}})

(def corpus (mapv doc (range 2000)))
(def edn-texts (mapv pr-str corpus))

(defn xform [d]
  (walk/postwalk (fn [x] (if (number? x) (inc x) x)) d))

(defn checksum [d]
  (walk/postwalk (fn [acc x] (+ acc (if (number? x) (long x) 0))) 0 d))

(defn run-edn []
  (reduce (fn [acc s] (let [d (xform (edn/read-string s))]
                        (+ acc (checksum d) (count (pr-str d)))))
          0 edn-texts))

(defn -main [& args]
  (let [reps (if (>= (count args) 1) (Long/parseLong (first args)) 3)
        only (second args)
        warmups (if (>= (count args) 3) (Long/parseLong (nth args 2)) 1)]
    (when (or (nil? only) (= only "app-edn"))
      (dotimes [_ warmups] (run-edn))
      (dotimes [_ reps]
        (let [t (now-ms) v (run-edn)]
          (.println System/out (str "ROW app-edn " (format "%.2f" (- (now-ms) t)) " " v)))))
    (when (or (nil? only) (= only "app-json"))
      ;; data.json is required lazily so the EDN row and the TeaVM build
      ;; of this file are not held hostage to it; a seat without it
      ;; records the failure in the harness, verbatim.
      (try
        (let [json (requiring-resolve 'clojure.data.json/read-str)
              jsonw (requiring-resolve 'clojure.data.json/write-str)
              json-texts (mapv jsonw corpus)
              run-json (fn [] (reduce (fn [acc s]
                                        (let [d (xform (json s))]
                                          (+ acc (checksum d) (count (jsonw d)))))
                                      0 json-texts))]
          (dotimes [_ warmups] (run-json))
          (dotimes [_ reps]
            (let [t (now-ms) v (run-json)]
              (.println System/out (str "ROW app-json " (format "%.2f" (- (now-ms) t)) " " v)))))
        (catch Throwable e
          (.println System/out (str "ROW app-json FAILED " (.getMessage e))))))
    (.println System/out "APPBENCH DONE")))
