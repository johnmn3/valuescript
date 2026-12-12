(ns veil.app.search
  "In-file search for the Veil editor.

   Operates on plain strings (the editor's :doc is a JS string, not a
   slab-backed veil.text). Produces match ranges and a tiny set of
   pure transitions (next/prev/replace-one/replace-all).

   Phase 22 of the Veil code editor.")

;; ── Match finding ────────────────────────────────────────────────

(defn- word-char?
  "Identifier-like character classification used for the 'whole word'
   flag. Matches [A-Za-z0-9_]."
  [ch]
  (let [c (.charCodeAt ch 0)]
    (or (and (>= c 48) (<= c 57))
        (and (>= c 65) (<= c 90))
        (and (>= c 97) (<= c 122))
        (= c 95))))

(defn- word-boundary?
  "True when position `p` in `doc` is a word boundary (outside the
   string counts as a boundary)."
  [doc p]
  (let [n (vs.core/byte-count doc)]
    (cond
      (<= p 0) true
      (>= p n) true
      :else
      (not= (word-char? (vs.core/byte-subs doc (dec p) p))
            (word-char? (vs.core/byte-subs doc p (inc p)))))))

(defn- escape-regex [s]
  (.replace s (js/RegExp. "[.*+?^${}()|\\[\\]\\\\]" "g") "\\$&"))

(defn find-literal
  "Find every occurrence of `query` in `doc`. Respects the options:
     :case-sensitive — default true
     :whole-word     — default false
   Returns a vector of {:from :to} with 0-based offsets."
  [doc query opts]
  (if (or (nil? query) (= "" query) (nil? doc))
    []
    (let [case-sensitive (not= false (:case-sensitive opts))
          whole-word     (= true (:whole-word opts))
          haystack (if case-sensitive doc (.toLowerCase doc))
          needle   (if case-sensitive query (.toLowerCase query))
          nlen     (vs.core/byte-count needle)]
      (loop [start 0 out []]
        (let [idx (or (vs.core/byte-index-of haystack needle start) -1)]
          (if (< idx 0)
            out
            (let [to (+ idx nlen)
                  ok? (or (not whole-word)
                          (and (word-boundary? doc idx)
                               (word-boundary? doc to)))]
              (recur (+ idx 1)
                     (if ok? (conj out {:from idx :to to}) out)))))))))

(defn find-regex
  "Find every regex match of `pattern` in `doc`. `flags` is the usual
   JS regex-flags string ('g' is implied). Returns match ranges."
  [doc pattern opts]
  (if (or (nil? pattern) (= "" pattern) (nil? doc))
    []
    (let [case-sensitive (not= false (:case-sensitive opts))
          flags (str "g" (when (not case-sensitive) "i"))
          re (try (js/RegExp. pattern flags) (catch :default _ nil))]
      (if (nil? re)
        []
        (loop [out []]
          (let [m (.exec re doc)]
            (if (nil? m)
              out
              ;; Avoid infinite loops on zero-width matches.
              (let [from (.-index m)
                    matched (aget m 0)
                    to (+ from (vs.core/byte-count matched))]
                (when (= from to) (set! (.-lastIndex re) (inc from)))
                (recur (conj out {:from from :to to}))))))))))

(defn find-matches
  "Return all match ranges for `query` in `doc` using `opts`.
   opts: {:case-sensitive bool :whole-word bool :regex bool}"
  [doc query opts]
  (if (:regex opts)
    (find-regex doc query opts)
    (find-literal doc query opts)))

;; ── Match navigation ─────────────────────────────────────────────

(defn next-index
  "Given the currently-active match index and a direction (+1 or -1),
   wrap through the match list. Returns -1 when the list is empty."
  [matches cur dir]
  (let [n (count matches)]
    (cond
      (zero? n) -1
      (nil? cur) (if (pos? dir) 0 (dec n))
      :else (mod (+ cur dir n) n))))

(defn match-nearest
  "Index of the first match at or after `pos` (for 'Ctrl+F at cursor
   → first match after the cursor' UX). Returns -1 when nothing."
  [matches pos]
  (let [n (count matches)]
    (if (zero? n)
      -1
      (loop [i 0]
        (cond
          (>= i n) 0
          (>= (:from (nth matches i)) pos) i
          :else (recur (inc i)))))))

;; ── Replace ──────────────────────────────────────────────────────

(defn replace-one
  "Replace the match at `idx` in `doc` with `repl`. Returns
   {:doc :cursor :matches} with the new doc, the cursor at end of the
   replacement, and the match list recomputed from the original query
   + opts."
  [doc matches idx repl query opts]
  (if (or (< idx 0) (>= idx (count matches)))
    {:doc doc :cursor (vs.core/byte-count doc) :matches matches}
    (let [m (nth matches idx)
          from (:from m)
          to (:to m)
          new-doc (str (vs.core/byte-subs doc 0 from) repl (vs.core/byte-subs doc to))
          new-cursor (+ from (vs.core/byte-count repl))
          new-matches (find-matches new-doc query opts)]
      {:doc new-doc :cursor new-cursor :matches new-matches})))

(defn replace-all
  "Replace all matches in `doc` with `repl`. Returns
   {:doc :cursor :matches :count} — matches after replace (will be
   the replacement text's matches, if any)."
  [doc matches repl query opts]
  (if (zero? (count matches))
    {:doc doc :cursor 0 :matches [] :count 0}
    ;; Walk from right to left so earlier offsets stay valid.
    (let [len (count matches)
          new-doc (loop [i (dec len) d doc]
                    (if (< i 0)
                      d
                      (let [m (nth matches i)]
                        (recur (dec i)
                               (str (vs.core/byte-subs d 0 (:from m)) repl (vs.core/byte-subs d (:to m)))))))
          new-matches (find-matches new-doc query opts)]
      {:doc new-doc :cursor 0 :matches new-matches :count len})))
