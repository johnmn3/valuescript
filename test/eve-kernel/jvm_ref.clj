;; jvm_ref.clj — the reference answers for kernel_eve.py: eve.hamt-util on the JVM, eve's reference host, through eve's
;; own JVM adapters (eve/hosts.edn :jvm — core/clojure, completion/clojure, int32/jvm). One line a case of
;; hamt_util.cases: `<case> => <answer>`.
;;
;;   cd eve && clojure -Sdeps '{:paths ["src" "adapters/core/clojure/src" "adapters/completion/clojure/src"
;;                                        "adapters/int32/jvm/src"]}' -M ../vs/test/eve-kernel/jvm_ref.clj \
;;            < ../vs/test/eve-kernel/hamt_util.cases > ../vs/test/eve-kernel/hamt_util.expected
;; Standalone script (run alone: clojure -M <this file>). The duplicate-require ignore below covers an
;; analyzer artifact: ns-less scripts are analyzed as one shared namespace, so a sibling script's own
;; require of the same lib reads as a duplicate of this file's. This require is this file's own.
#_{:clj-kondo/ignore [:duplicate-require]}
(require '[eve.hamt-util :as hu] '[clojure.string :as str])
(doseq [line (line-seq (java.io.BufferedReader. *in*))
        :when (not (str/blank? line))]
       (let [[f & args] (str/split line #" ")
             n (mapv #(Long/parseLong %) args)
             r (case f
                     "popcount32" (hu/popcount32 (n 0))
                     "mask-hash" (hu/mask-hash (n 0) (n 1))
                     "bitpos" (hu/bitpos (n 0) (n 1))
                     "has-bit?" (hu/has-bit? (n 0) (n 1))
                     "node-bit" (hu/node-bit (n 0) (n 1) (n 2) (n 3))
                     "get-index" (hu/get-index (n 0) (n 1)))]
            (println line "=>" r)))
