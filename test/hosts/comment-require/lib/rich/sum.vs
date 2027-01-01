(ns rich.sum (:require [rich.base :as b :refer [add-up]]))

(defn ten [] [(add-up 1 2 3 4) (b/g 5)])
