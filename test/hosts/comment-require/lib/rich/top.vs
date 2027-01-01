(ns rich.top (:require [rich.base :as b :refer [twice]]))

(defn all [] [(twice 7) (b/g 5)])
