(ns veil.app.core-worker
  "Veil's render-side sub-thread — the :core logic.

   The worker owns both
   `parse` and `render`. `appState` lives on main — the
   atom is slab-resident, so main and core hold the SAME Ref via
   transferable offsets. Main mutates; core reads; both threads see
   the same bytes because the atom sits on the shared SAB L2.

   Message protocol:
     init     { slabConfig, threadId, appStateOff, initSnap }
     parse    { id, path, text }            →  parse-result
     render   { id, stateLoc?|stateOff? }   →  render-result (wood hiccup)

   The render reply contains a plain-JS hiccup tree (wood) — main
   runs Replicant against it without any further slab reads.

   The Module-Worker entry is veil.app.core-worker-entry (core_worker_entry.vs,
   compiled standalone as the worker's entry module): the early
   message queue, the window alias, the hash-wasm shim, V.initWorker, the
   runtime + loader bring-up, the live-page attach, the message pump, and the
   platform object handed to `init!`:
     parse           (text) -> CST           generic PEG parse
     languageForExt  (path) -> lang|nil      per-language parser pick
     cstToEve        (cst)  -> metal CST
     cstType/cstRaw/cstLine/cstChildren/cstChildIter
     getSlab         () -> slab|nil          dirty-page flush
     isRef           (x) -> boolean          Eve-ref predicate
     cljToJs         (ref) -> plain JS       boundary conversion
     resolveStateRef (stateLoc) -> {ref}|{error}   pageCIDHex+offset → Ref
     derefAppState   () -> {ref}|{error}     main's appState atom deref
     now             () -> ms                performance.now
   Parse decisions, the line-token cache, wood conversion, and the
   render composition live here."
  (:require [veil.app :as app]))

(def state (js-obj))

(defn init!
  "Install the platform object; reset the per-file line-token cache.
   Called once by the shim after the runtime is up."
  [pf]
  (vs.core/aset state "platform" pf)
  (vs.core/aset state "fileLineCache" (new js/Map)))

(defn- platform [] (vs.core/aget state "platform"))
(defn- now [] ((vs.core/aget (platform) "now")))

;; ── parse ──────────────────────────────────────────────────────────

(defn- empty-cst-root [source]
  (js-obj "type" "root"
          "children" (js/Array.of)
          "raw" source
          "loc" (js-obj "line" 1 "col" 1
                        "startByte" 0 "endByte" (.-length source))))

(defn- add-to-line [lines n tok]
  (let [bucket (or (.get lines n)
                   (let [b (js/Array.of)] (.set lines n b) b))]
    (.push bucket tok)))

;; Walk the metal CST and bucket leaf tokens by line number — the
;; shape veil's editor-line renderer consumes via
;; veil.app/get-cst-line-tokens.
(defn- walk-cst [pf lines node]
  (when-not (nil? node)
    (let [children ((vs.core/aget pf "cstChildren") node)]
      (if-not (nil? children)
        (let [it ((vs.core/aget pf "cstChildIter") node)]
          (loop []
            (let [step (.next it)]
              (when-not (.-done step)
                (walk-cst pf lines (.-value step))
                (recur)))))
        (let [line ((vs.core/aget pf "cstLine") node)]
          (when-not (nil? line)
            (let [type ((vs.core/aget pf "cstType") node)]
              (when (not= type "newline")
                (let [raw ((vs.core/aget pf "cstRaw") node)]
                  (when (and raw (not= raw ""))
                    (if (.includes raw "\n")
                      ;; Multi-line trivia: per-line slices so the
                      ;; renderer doesn't bleed newlines across rows.
                      (let [parts (.split raw "\n")]
                        (loop [i 0]
                          (when (< i (.-length parts))
                            (let [part (vs.core/aget parts i)]
                              (when (not= part "")
                                (add-to-line lines (+ line i)
                                             (js-obj "raw" part "type" type))))
                            (recur (inc i)))))
                      (add-to-line lines line node))))))))))))

(defn- build-line-index [pf metal-cst]
  (let [lines (new js/Map)]
    (walk-cst pf lines metal-cst)
    lines))

(defn- round1 [ms] (js/Number (.toFixed ms 1)))

(defn get-cst-line-tokens
  "CST-token lookup for veil.app's editor-line renderer. nil when the
   file or line has no cached tokens."
  [file-path line-num]
  (let [cache (vs.core/aget state "fileLineCache")
        m     (and cache (.get cache file-path))
        nodes (and m (.get m line-num))]
    (when (and nodes (> (.-length nodes) 0))
      nodes)))

(defn on-parse
  "Parse `text`, cstToEve it into the shared L2, index tokens by
   line, cache the index, and return the parse-result message."
  [msg]
  (let [pf   (platform)
        id   (vs.core/aget msg "id")
        path (vs.core/aget msg "path")
        text (vs.core/aget msg "text")
        t0   (now)
        lang (when (and path (vs.core/aget pf "languageForExt"))
               ((vs.core/aget pf "languageForExt") path))
        cst0 (cond
               (and lang (fn? (vs.core/aget lang "parse")))
               (try ((vs.core/aget lang "parse") text) (catch :default _ nil))
               (nil? lang)
               (try ((vs.core/aget pf "parse") text) (catch :default _ nil))
               :else nil)
        cst  (or cst0 (empty-cst-root text))
        t1   (now)
        metal ((vs.core/aget pf "cstToEve") cst)
        t2   (now)
        line-index (build-line-index pf metal)
        t3   (now)]
    (.set (vs.core/aget state "fileLineCache") path line-index)
    ;; Flush dirty L1 pages to shared L2 so main's read sees the new
    ;; CST bytes. Plain-SAB pools have no flushDirty — that's fine.
    (try
      (let [sl ((vs.core/aget pf "getSlab"))]
        (when (and sl (vs.core/aget sl "flushDirty")) (.flushDirty sl)))
      (catch :default _ nil))
    (js-obj "type" "parse-result"
            "id" id
            "path" path
            "ok" true
            "lineCount" (.-size line-index)
            "stats" (js-obj "parseMs"    (round1 (- t1 t0))
                            "cstToEveMs" (round1 (- t2 t1))
                            "indexMs"    (round1 (- t3 t2))))))

;; ── render ─────────────────────────────────────────────────────────

;; Eve hiccup → plain-JS tree (wood). Replicant on main runs against
;; this directly — no further slab reads during DOM diff.
(defn- to-wood [pf h]
  (cond
    (nil? h) h
    ((vs.core/aget pf "isRef") h) ((vs.core/aget pf "cljToJs") h)
    (js/Array.isArray h)
    (let [out (js/Array.of)]
      (loop [i 0]
        (if (>= i (.-length h))
          out
          (do (.push out (to-wood pf (vs.core/aget h i)))
              (recur (inc i))))))
    ;; primitives + fns (event handlers) pass through untouched
    (or (string? h) (number? h) (boolean? h) (fn? h)) h
    :else
    (let [out (js-obj)
          ks  (js/Object.keys h)]
      (loop [i 0]
        (if (>= i (.-length ks))
          out
          (let [k (vs.core/aget ks i)]
            (vs.core/aset out k (to-wood pf (vs.core/aget h k)))
            (recur (inc i))))))))

(defn on-render
  "Reconstruct the state Ref (from its transportable form or main's
   appState atom), run veil.app/root-view against it, convert the
   hiccup to wood, and resolve to the render-result message."
  [msg]
  (let [pf        (platform)
        id        (vs.core/aget msg "id")
        state-loc (vs.core/aget msg "stateLoc")
        t0        (now)
        resolved  (if (and state-loc
                           (string? (vs.core/aget state-loc "pageCIDHex")))
                    ((vs.core/aget pf "resolveStateRef") state-loc)
                    ((vs.core/aget pf "derefAppState")))]
    (if (vs.core/aget resolved "error")
      (js/Promise.resolve
        (js-obj "type" "error" "id" id "error" (vs.core/aget resolved "error")))
      ;; Main sends the already-dereffed state Ref; no need to deref
      ;; again on this side.
      (let [st (vs.core/aget resolved "ref")
            t1 (now)
            h0 (app/root-view st)
            h  (js-await (js/Promise.resolve h0))
            t2 (now)
            wood (to-wood pf h)
            t3 (now)]
        (js-obj "type" "render-result"
                "id" id
                "hiccup" wood
                "stats" (js-obj "derefMs"    (round1 (- t1 t0))
                                "rootViewMs" (round1 (- t2 t1))
                                "woodMs"     (round1 (- t3 t2))))))))
