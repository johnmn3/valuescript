(ns veil.fold
  "Code folding — collapse/expand document ranges.

   Fold ranges are stored as a RangeSet of replace decorations.
   Folded content is hidden and replaced with a placeholder.

   Phase 14 of the Veil code editor." {:vs/lang true}
  (:require [veil.rangeset :as rs]))

(defn make-fold-range [from to]
  {:type :fold-range :from from :to to})

(defn fold-ranges->rangeset
  "Convert fold ranges to a RangeSet."
  [folds]
  (let [sorted (sort-by (fn [f] (:from f)) folds)]
    (rs/range-set-of
      (loop [i 0 result []]
        (if (>= i (count sorted))
          result
          (let [f (nth sorted i)]
            (recur (inc i)
                   (conj result {:from (:from f)
                                 :to (:to f)
                                 :val "folded"}))))))))

(defn make-fold-state []
  {:type :fold-state
   :folds []
   :range-set (rs/empty-range-set)})

(defn toggle-fold
  "Toggle fold at the given range. If already folded, unfold. Otherwise fold."
  [fold-state from to]
  (let [existing (:folds fold-state)
        ;; Check if already folded at this position
        already (loop [i 0]
                  (if (>= i (count existing))
                    false
                    (let [f (nth existing i)]
                      (if (and (= (:from f) from) (= (:to f) to))
                        true
                        (recur (inc i))))))]
    (if already
      ;; Unfold: remove the fold
      (let [new-folds (loop [i 0 result []]
                        (if (>= i (count existing))
                          result
                          (let [f (nth existing i)]
                            (recur (inc i)
                                   (if (and (= (:from f) from) (= (:to f) to))
                                     result
                                     (conj result f))))))]
        (assoc fold-state
          :folds new-folds
          :range-set (fold-ranges->rangeset new-folds)))
      ;; Fold: add the range
      (let [new-folds (conj existing (make-fold-range from to))]
        (assoc fold-state
          :folds new-folds
          :range-set (fold-ranges->rangeset new-folds))))))

(defn is-folded?
  "Check if a range is currently folded."
  [fold-state from to]
  (loop [i 0]
    (if (>= i (count (:folds fold-state)))
      false
      (let [f (nth (:folds fold-state) i)]
        (if (and (= (:from f) from) (= (:to f) to))
          true
          (recur (inc i)))))))

(defn fold-placeholder
  "Hiccup for a fold placeholder widget."
  [from to]
  [:span {:class "veil-fold-placeholder"
          :data-from from :data-to to}
    "..."])
