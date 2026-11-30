(ns rl.app
  "Item 11 reload fixture: the dependent. derived is computed from rl.base/base when this namespace loads."
  {:vs/lang true}
  (:require [rl.base]))

(def derived (* 10 rl.base/base))

(defn go [] derived)
