(defn f6-xf-stage-spell [kind fn]
  ;; one stage of the descriptor, spelled as the canonical XF language spells it (the inverse
  ;; reading of f6-stage-recipe's table; kind 19 is the stage fn itself). nil = unspellable.
  ;; HINTS (2026-11-14): the F1 SPEC's kinds are stage NAMES — f1-step-kind (analyzer.vs) answers
  ;; the head's reader-symbol-name, a string — never the numbers this table first tested, so every
  ;; string kind fell to :else and f6-produce refused every site (fermi STATUS, build 5's note,
  ;; re-derived at the pair-6 pin: the kind domain is exactly {"map" "filter" "remove" "keep"},
  ;; both f1-site arms). The string arms stand first; the numeric arms are kept for any caller
  ;; still spelling kinds in the older integer dialect (none at this pin — f1-emit is the only
  ;; caller of f6-produce, and it forwards f1-step-kind's strings).
  (cond (-val-eq kind "map")    (-list2 (-sym "map") fn)
        (-val-eq kind "filter") (-list2 (-sym "filter") fn)
        (-val-eq kind "remove") (-list2 (-sym "remove") fn)
        (-val-eq kind "keep")   (-list2 (-sym "keep") fn)
        (= kind 1)  (-list2 (-sym "map") fn)
        (= kind 2)  (-list2 (-sym "filter") fn)
        (= kind 3)  (-list2 (-sym "remove") fn)
        (= kind 4)  (-list2 (-sym "take") fn)
        (= kind 5)  (-list2 (-sym "drop") fn)
        (= kind 6)  (-list2 (-sym "keep") fn)
        (= kind 7)  (-list2 (-sym "mapcat") fn)
        (= kind 8)  (-list2 (-sym "take-while") fn)
        (= kind 9)  (-list2 (-sym "drop-while") fn)
        (= kind 11) (-list2 (-sym "partition-all") fn)
        (= kind 12) (-list2 (-sym "map-indexed") fn)
        (= kind 13) (-list2 (-sym "take-nth") fn)
        (= kind 14) (-list2 (-sym "interpose") fn)
        (= kind 15) (-list2 (-sym "partition-by") fn)
        (= kind 16) (-list1 (-sym "dedupe"))
        (= kind 17) (-list1 (-sym "distinct"))
        (= kind 18) (-list2 (-sym "keep-indexed") fn)
        (= kind 19) fn
        :else nil))
