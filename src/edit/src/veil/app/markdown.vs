(ns veil.app.markdown
  "Tiny markdown → hiccup renderer for the Phase 30 preview pane.

   Supports the subset that covers most README files:
     - ATX headings (# .. ######)
     - Paragraphs (blank-line separated)
     - Fenced code blocks (```lang ... ```)
     - Inline code `x`
     - Bold **x** and italic *x*
     - Inline links [text](url)
     - Bullet lists (- or *)
     - Horizontal rules (---)

   Everything else passes through as plain text.
   No escaping of literal HTML — we emit hiccup, Replicant handles
   text-node safety.")

;; ── Inline helpers ────────────────────────────────────────────────

(defn- split-on [s re]
  (let [parts (.split s re)]
    (loop [i 0 out []]
      (if (>= i (.-length parts))
        out
        (recur (inc i) (conj out (vs.core/aget parts i)))))))

(defn- render-inline
  "Very small inline renderer. Consumes `text` and returns a vector
   of hiccup nodes (strings + [:code …] / [:strong …] / [:em …] /
   [:a {:href …} …])."
  [text]
  (if (or (nil? text) (= "" text))
    [""]
    ;; The regex captures one of: `code`, **bold**, *italic*, [t](u).
    (let [re (js/RegExp. "(`[^`]+`|\\*\\*[^\\*]+\\*\\*|\\*[^\\*]+\\*|\\[[^\\]]+\\]\\([^\\)]+\\))" "g")
          parts []]
      (loop [pos 0 out []]
        (let [m (.exec re text)]
          (if (nil? m)
            (if (< pos (.-length text))
              (conj out (.slice text pos))
              out)
            (let [start (.-index m)
                  matched (vs.core/aget m 0)
                  before (if (< pos start) (.slice text pos start) nil)
                  tok (cond
                        (.startsWith matched "`")
                          [:code {:class "md-code-inline"}
                            (.slice matched 1 (dec (.-length matched)))]
                        (.startsWith matched "**")
                          [:strong (.slice matched 2 (- (.-length matched) 2))]
                        (.startsWith matched "*")
                          [:em (.slice matched 1 (dec (.-length matched)))]
                        (.startsWith matched "[")
                          (let [close-text (__vs-rt-str-find matched "]" 0)
                                t (.slice matched 1 close-text)
                                url (.slice matched (+ close-text 2) (dec (.-length matched)))]
                            [:a {:href url :target "_blank" :rel "noopener"} t])
                        :else matched)
                  out2 (if before (conj out before) out)]
              (recur (.-lastIndex re) (conj out2 tok)))))))))

;; ── Block rendering ──────────────────────────────────────────────

(defn- heading-level [line]
  (loop [i 0]
    (if (and (< i (.-length line)) (= "#" (.slice line i (inc i))))
      (recur (inc i))
      i)))

(defn- is-fence? [line]
  (and line (.startsWith (.trim line) "```")))

(defn- is-rule? [line]
  (let [t (.trim line)]
    (or (= t "---") (= t "***") (= t "___"))))

(defn- is-bullet? [line]
  (let [t (.trim line)]
    (or (.startsWith t "- ") (.startsWith t "* "))))

(defn- bullet-text [line]
  (let [t (.trim line)]
    (.slice t 2)))

(defn render
  "Render a markdown string to a vector of hiccup block elements."
  [text]
  (if (or (nil? text) (= "" text))
    []
    (let [lines (.split text "\n")
          n (.-length lines)]
      (loop [i 0 out []]
        (if (>= i n)
          out
          (let [line (vs.core/aget lines i)]
            (cond
              ;; Fenced code block
              (is-fence? line)
              (let [lang (.trim (.slice (.trim line) 3))
                    ;; Consume lines until next ``` or EOF.
                    block-end (loop [j (inc i)]
                                (cond
                                  (>= j n) j
                                  (is-fence? (vs.core/aget lines j)) j
                                  :else (recur (inc j))))
                    body (loop [k (inc i) bs []]
                           (if (>= k block-end)
                             bs
                             (recur (inc k) (conj bs (vs.core/aget lines k)))))]
                (recur (inc block-end)
                       (conj out
                         [:pre {:class (str "md-pre"
                                            (when (not= "" lang)
                                              (str " md-lang-" lang)))}
                           [:code (.join (vs.core/into-array body) "\n")]])))

              ;; Horizontal rule
              (is-rule? line)
              (recur (inc i) (conj out [:hr]))

              ;; ATX heading
              (> (heading-level line) 0)
              (let [level (min 6 (heading-level line))
                    rest  (.trim (.slice line level))
                    tag   (cond (= level 1) :h1
                                (= level 2) :h2
                                (= level 3) :h3
                                (= level 4) :h4
                                (= level 5) :h5
                                :else       :h6)]
                (recur (inc i)
                       (conj out (vec (cons tag (render-inline rest))))))

              ;; Bullet list — consume contiguous bullet lines.
              (is-bullet? line)
              (let [list-end (loop [j i]
                               (cond
                                 (>= j n) j
                                 (is-bullet? (vs.core/aget lines j)) (recur (inc j))
                                 :else j))
                    items (loop [k i bs []]
                            (if (>= k list-end)
                              bs
                              (recur (inc k)
                                     (conj bs
                                       (vec (cons :li
                                              (render-inline (bullet-text (vs.core/aget lines k)))))))))]
                (recur list-end (conj out (vec (cons :ul items)))))

              ;; Blank line — skip
              (= "" (.trim line))
              (recur (inc i) out)

              ;; Paragraph — consume until blank line or known block start.
              :else
              (let [para-end (loop [j i]
                               (cond
                                 (>= j n) j
                                 (= "" (.trim (vs.core/aget lines j))) j
                                 (is-bullet? (vs.core/aget lines j)) j
                                 (is-fence? (vs.core/aget lines j)) j
                                 (> (heading-level (vs.core/aget lines j)) 0) j
                                 :else (recur (inc j))))
                    body-lines (loop [k i bs []]
                                 (if (>= k para-end)
                                   bs
                                   (recur (inc k) (conj bs (vs.core/aget lines k)))))
                    joined (.join (vs.core/into-array body-lines) " ")]
                (recur para-end
                       (conj out (vec (cons :p (render-inline joined)))))))))))))
