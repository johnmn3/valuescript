(ns em4.declares-seq
  "EM4's seed library (declare_value_ref.vs): a namespace that declares a name clojure.core also has — eve.core's
   (declare seq), adapters/coll/protocols core.clj, before its defn."
  (:refer-clojure :exclude [seq]))

(declare seq)
(defn seq [o] [:declares-seq o])
