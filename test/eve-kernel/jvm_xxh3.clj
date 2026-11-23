;; jvm_xxh3.clj — the JVM's answers for kernel_xxh3.py: eve.net.xxh3/xxh3-128 on eve's reference host, one line a case of
;; xxh3.cases (`<length> <seed>`): `<length> <seed> => <32 hex digits>`. A case's bytes are b_i = (i*167 + seed*13 + 7)
;; mod 256, as kernel_xxh3.py makes them.
;;
;;   cd eve && clojure -Sdeps '{:paths ["src"]}' -M ../vs/test/eve-kernel/jvm_xxh3.clj \
;;            < ../vs/test/eve-kernel/xxh3.cases > ../vs/test/eve-kernel/xxh3.expected
;; Standalone script (run alone: clojure -M <this file>). The duplicate-require ignore below covers an
;; analyzer artifact: ns-less scripts are analyzed as one shared namespace, so a sibling script's own
;; require of the same lib reads as a duplicate of this file's. This require is this file's own.
#_{:clj-kondo/ignore [:duplicate-require]}
(require '[eve.net.xxh3 :as x] '[clojure.string :as str])
(doseq [line (line-seq (java.io.BufferedReader. *in*))
        :when (not (str/blank? line))]
       (let [[n seed] (mapv #(Long/parseLong %) (str/split line #" "))
             bs (mapv (fn [i] (mod (+ (* i 167) (* seed 13) 7) 256)) (range n))]
            (println line "=>" (apply str (map #(format "%02x" %) (x/xxh3-128 bs))))))
