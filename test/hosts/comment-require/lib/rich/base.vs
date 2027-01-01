(ns rich.base (:require [rich.low :as low]))

(defmacro twice [x] `(let [x# ~x] [x# x#]))
(defmacro add-up [& xs] `(+ ~@xs))
(defn g [x] (low/h x))
