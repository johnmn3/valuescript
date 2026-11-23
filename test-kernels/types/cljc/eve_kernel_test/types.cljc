(ns eve-kernel-test.types
    "KE-3's measurement probe — test code, not eve's (lanes/KE3-protocols-types.md §1: a probe requiring eve.deftype that
   defines one eve-deftype with an ^:int32 field, EM4 §1's shape, and a protocol method on it): the type layer read from
   eve's tree as-is through the one front end, then (run i) answering each case as the JVM does
   (eve/test/eve/deftype/type_id_test.cljc is the same shape on every eve host)."
    (:require [eve.deftype :refer [eve-deftype]]))

(defprotocol IFruit
             (fruit [this]))

(eve-deftype Apple [^:int32 n label]
             IFruit
             (fruit [_] [:apple n label]))

(def cases
     ;; clj-kondo/ignore reason: Apple-type-id is defined by eve-deftype itself
     ;; (Eve's type layer mints a <Type>-type-id var per deftype); stock deftype,
     ;; which kondo is taught eve-deftype as, has no such product.
     [(fn [] #_{:clj-kondo/ignore [:unresolved-symbol]} Apple-type-id)
      (fn [] (fruit (->Apple 1 "one")))])

(defn run [i] ((nth cases i)))
