(ns rvs.encoding-probe
  "encoding_probe.vs — the spec stand-in's canonical EDN (rvs.spec-keys/canon) against W1-B's real one
   (vs.toolchain.build-keys/canonical-edn) on the fixture's key-input shape and on encoding edges. One row per
   value: same | DIFF, with both encodings on a DIFF. Run from rules_vs/tools' parent so both namespaces resolve."
  {:vs/lang true}
  (:require [vs.toolchain.build-keys :as bk]
            [rvs.spec-keys :as k]))

(def probes
  [["vs_library key input (mini.core shape)"
    (k/vs-leg-key-input {:label "//src/mini:mini.core" :ns "mini.core" :unit :ns :tool-digest "00"
                         :own-unit "aa" :dep-units ["bb" "cc"]})]
   ["string with U+0001" (str "a" (char 1) "b")]
   ["string with quote, backslash, newline, tab" "q\"b\\n\nt\t"]
   ["namespaced keyword + symbol" [:vs/compile 'mini.core/f]]
   ["nested set of maps" #{{:b 2 :a 1} {:a 0}}]
   ["env as [k v] pairs (build-keys action-key takes pairs)" [["B" "2"] ["A" "1"]]]
   ["integer" 42]])

(doseq [[nm v] probes]
  (let [s (k/canon v) r (bk/canonical-edn v)]
    (println (str (if (= s r) "same " "DIFF ") nm (if (= s r) "" (str "\n   spec: " s "\n   real: " r))))))
(println (str "encoding-probe: " (count (filter (fn [[_ v]] (= (k/canon v) (bk/canonical-edn v))) probes)) "/"
              (count probes) " same"))
