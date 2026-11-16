;; m7_spell.vs — HINTS DESIGN §5 item 1's pair-level census, cut for pair 7.
;; The pair-6 defect: f6-xf-stage-spell compared the SPEC's kind NAMES (strings) to
;; numbers, so f6-xf-spell answered "refuse" for every real site and f6-produce never
;; fired. On pair 7 the kinds ["map" "filter"] must spell a comp, not "refuse"; the
;; two chained hinted sites below must dispatch (units > 0) with exact answers.
(println "M7 xf-spell map/filter:" (vs.macros/f6-xf-spell ["map" "filter"] ['inc 'odd?]))
(js/kr.par_reset)
(def m7a (reduce ^{:combiner +} + 0 (map inc (range 100000))))
(println "M7 chained map-inc site:" m7a "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(js/kr.par_reset)
(def m7b (reduce ^{:combiner +} + 0 (filter odd? (range 100000))))
(println "M7 chained filter site:" m7b "units" (+ (js/kr.par_spawned) (js/kr.par_serial)))
(println "M7 DONE")
