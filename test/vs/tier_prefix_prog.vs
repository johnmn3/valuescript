;; tier_prefix_prog.vs — the program vs/test/vs/tier_prefix_xslab.py runs (ExtCID v3 Phase B): it builds a value,
;; then prints every page this slab holds as vs.tier/page-text exports it — its region's prefix through the end of its
;; last allocated block — with the region's whole size beside it, and the value's root slot (vs.base.net.pages/root-text); the
;; driver adopts the pages into a second slab (a fresh kernel) and resolves and verifies the value there.
;;   `page <cid> <base> <prefix text>` per page · `root <root slot, base64>` · `value <count> <a probe key's text>`
(ns tier-prefix-prog
  (:require [vs.base.net.pages :as tier]))

(def value
  (into {} (map (fn [i] [(str "k" i) {:n i :s (str "the value of " i) :v (vec (range (mod i 9)))}]) (range 300))))

(def root (tier/root-text value))
(doseq [k (range (:regions (tier/stats)))]
  (let [cid (vs.core/rt-page-cid-at k)]
    (when cid
      (println "page" cid (+ 65536 (* k tier/page-bytes)) (tier/page-text cid)))))
(println "root" root)
(println "value" (count value) (get-in value ["k299" :s]))
