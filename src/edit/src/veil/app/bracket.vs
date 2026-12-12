(ns veil.app.bracket
  "Bracket matching for the Veil code editor.

   Given a document and cursor position, finds the matching bracket
   if the cursor is on a bracket character. Supports (), [], and {}.

   Phase 19 of the Veil code editor.")

;; ── Bracket pairs ────────────────────────────────────────────────

(def ^:private openers #{"(" "[" "{"})
(def ^:private closers #{")" "]" "}"})

(def ^:private matching
  {"(" ")" ")" "("
   "[" "]" "]" "["
   "{" "}" "}" "{"})

;; ── Find matching bracket ────────────────────────────────────────

(defn find-matching-bracket
  "If the cursor is on a bracket character, find its match.
   doc: the full document string.
   cursor-pos: 0-based character offset into the document.
   Returns {:open-pos N :close-pos M} or nil if not on a bracket or no match found."
  [doc cursor-pos]
  (let [len (vs.core/byte-count doc)]
    (when (and (>= cursor-pos 0) (< cursor-pos len))
      (let [ch (vs.core/byte-subs doc cursor-pos (inc cursor-pos))]
        (cond
          ;; Cursor is on an opening bracket — scan forward
          (contains? openers ch)
          (let [close-ch (get matching ch)]
            (loop [i (inc cursor-pos) depth 1]
              (if (>= i len)
                nil
                (let [c (vs.core/byte-subs doc i (inc i))]
                  (cond
                    (= c ch) (recur (inc i) (inc depth))
                    (= c close-ch)
                    (if (= depth 1)
                      {:open-pos cursor-pos :close-pos i}
                      (recur (inc i) (dec depth)))
                    :else (recur (inc i) depth))))))

          ;; Cursor is on a closing bracket — scan backward
          (contains? closers ch)
          (let [open-ch (get matching ch)]
            (loop [i (dec cursor-pos) depth 1]
              (if (< i 0)
                nil
                (let [c (vs.core/byte-subs doc i (inc i))]
                  (cond
                    (= c ch) (recur (dec i) (inc depth))
                    (= c open-ch)
                    (if (= depth 1)
                      {:open-pos i :close-pos cursor-pos}
                      (recur (dec i) (dec depth)))
                    :else (recur (dec i) depth))))))

          ;; Not on a bracket
          :else nil)))))
