(ns shelf.util (:require [clojure.string :as str]))

(defmacro twice [x] `(let [x# ~x] [x# x#]))
(def words ["a" "b" "c"])
(defn shout [s] (str (str/upper-case s) "!"))
(defn pairs [xs] (mapv (fn [x] (twice (shout x))) xs))
(defn total [xs] (reduce + 0 (map count xs)))
