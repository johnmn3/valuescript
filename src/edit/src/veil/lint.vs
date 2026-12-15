(ns veil.lint
  "Lint — diagnostic display.

   Diagnostics are {:from :to :severity :message :actions} maps.
   Severity: :error :warning :info :hint.
   LintSource: (fn [state] diagnostics-vector).

   Phase 13 of the Veil code editor." {:vs/lang true}
  (:require [veil.rangeset :as rs]))

(defn make-diagnostic [from to severity message]
  {:type :diagnostic :from from :to to :severity severity :message message :actions []})

(defn diagnostics->rangeset
  "Convert diagnostics to a RangeSet for underline decorations."
  [diagnostics]
  (let [sorted (sort-by (fn [d] (:from d)) diagnostics)]
    (rs/range-set-of
      (loop [i 0 result []]
        (if (>= i (count sorted))
          result
          (let [d (nth sorted i)]
            (recur (inc i)
                   (conj result {:from (:from d)
                                 :to (:to d)
                                 :val (str "lint-" (name (:severity d)))}))))))))

(defn diagnostics->gutter-markers
  "Convert diagnostics to gutter markers (one per line with highest severity)."
  [diagnostics doc]
  ;; For each diagnostic, determine which line it starts on
  ;; Group by line, pick highest severity
  (let [severity-rank {:error 0 :warning 1 :info 2 :hint 3}]
    (loop [i 0 by-line {}]
      (if (>= i (count diagnostics))
        ;; Convert to marker list
        (let [line-nums (sort (keys by-line))]
          (loop [j 0 markers []]
            (if (>= j (count line-nums))
              markers
              (let [ln (nth line-nums j)
                    sev (get by-line ln)]
                (recur (inc j)
                       (conj markers {:line ln
                                      :class (str "lint-marker-" (name sev))
                                      :content (case sev :error "E" :warning "W" :info "I" :hint "H" "?")}))))))
        (let [d (nth diagnostics i)
              ;; Approximate line from position (TODO: use text-line-at)
              line 1]  ;; Simplified — real impl needs doc reference
          (let [existing (get by-line line)
                d-sev (:severity d)
                d-rank (get severity-rank d-sev 99)
                e-rank (if existing (get severity-rank existing 99) 99)]
            (recur (inc i)
                   (if (< d-rank e-rank)
                     (assoc by-line line d-sev)
                     by-line))))))))

(defn make-lint-state []
  {:type :lint-state
   :sources []
   :diagnostics []
   :range-set (rs/empty-range-set)})

(defn set-diagnostics
  "Update lint state with new diagnostics."
  [lint-state diagnostics]
  (assoc lint-state
    :diagnostics diagnostics
    :range-set (diagnostics->rangeset diagnostics)))

(defn lint-severity-class [severity]
  (case severity
    :error "veil-lint-error"
    :warning "veil-lint-warning"
    :info "veil-lint-info"
    :hint "veil-lint-hint"
    "veil-lint-unknown"))
