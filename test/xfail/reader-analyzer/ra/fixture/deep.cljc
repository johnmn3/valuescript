(ns ra.fixture.deep (:require [ra.fixture.util :as u]))
(defn twice [] (str (u/hello) (u/hello)))
