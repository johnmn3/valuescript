(ns flatuse.deftype
  "ONE eve-deftype type on ValueScript: the type-layer probe of the eve-kernel `types` set
   (test-kernels/types/cljc/eve_kernel_test/types.cljc), called from a program. A measurement probe (lane M eve-pin)."
  (:require [eve-kernel-test.types :as t]))

(println "USE Apple-type-id:" (t/run 0))
(println "USE (fruit (->Apple 1 \"one\")):" (t/run 1))
