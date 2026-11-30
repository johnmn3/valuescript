(ns rl.other
  "Item 11 reload fixture: an unrelated namespace. An edit of rl.base must never reload it (the action-log proof)."
  {:vs/lang true})

(def other :untouched)

(defn ping [] other)
