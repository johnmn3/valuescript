(ns shelf.top (:require [shelf.util :as u]))

(defn all-pairs [] (u/pairs u/words))
(defn size [] (u/total (map first (all-pairs))))
