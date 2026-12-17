(ns veil.app.file-list
  "File list utilities for the Veil code editor quick-open feature.

   Provides tree flattening and fuzzy file path matching for the
   Ctrl+P quick-open palette.

   Phase 25 of the Veil code editor.")

;; ── Tree flattening ──────────────────────────────────────────────

(defn flatten-tree
  "Flatten a file tree (as returned by the server's scanDir) into a
   vector of relative file paths. Directories are traversed recursively;
   only files are included in the result."
  [tree]
  (reduce
    (fn [acc item]
      (if (= "dir" (:type item))
        (into acc (flatten-tree (or (:children item) [])))
        (conj acc (:path item))))
    []
    tree))

;; ── Fuzzy file matching ──────────────────────────────────────────

(defn fuzzy-file-match?
  "Fuzzy match for file paths. Characters in query must appear in order
   in the path (case-insensitive). E.g., \"mav\" matches \"src/main.vs\"."
  [query path]
  (if (or (nil? query) (= "" query))
    true
    (let [lq (.toLowerCase query)
          lp (.toLowerCase path)
          qlen (.-length lq)
          plen (.-length lp)]
      (loop [qi 0 pi 0]
        (cond
          (>= qi qlen) true
          (>= pi plen) false
          (= (vs.core/byte-subs lq qi (inc qi)) (vs.core/byte-subs lp pi (inc pi)))
          (recur (inc qi) (inc pi))
          :else
          (recur qi (inc pi)))))))

(defn fuzzy-file-score
  "Score a fuzzy file match. Lower is better.
   Prefers matches in the filename over directory parts.
   Returns 9999 for non-matches."
  [query path]
  (if (or (nil? query) (= "" query))
    0
    (if (not (fuzzy-file-match? query path))
      9999
      (let [lq (.toLowerCase query)
            lp (.toLowerCase path)
            ;; Score: position of first matching char, bonus for filename match
            fname (last (.split path "/"))
            lfname (.toLowerCase fname)
            fname-idx (or (vs.core/byte-index-of lfname lq) -1)]
        (if (>= fname-idx 0)
          fname-idx          ;; substring match in filename gets low score
          (+ 100 (or (vs.core/byte-index-of lp (vs.core/byte-subs lq 0 1)) -1))))))) ;; fuzzy match in full path

(defn filter-files
  "Filter file paths matching query, sorted by relevance."
  [file-paths query]
  (if (or (nil? query) (= "" query))
    file-paths
    (let [matches (filter (fn [p] (fuzzy-file-match? query p)) file-paths)
          scored (map (fn [p] {:path p :score (fuzzy-file-score query p)}) matches)
          sorted (sort-by :score scored)]
      (map :path sorted))))
