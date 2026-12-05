;; watcher.vs — the file watcher (ns vs.watcher): an external edit to a watched file re-reads it into a vs.src-api
;; registry as a new :version, and is announced — the retired watcher.js (dd4001732^:src/vs/watcher.js) on the compiled
;; path.
;;
;; WASI has no file-change events, so the watcher polls. A tick stats every watched file and directory (one
;; wasi/path-filestat each: the 64-byte filestat; two agree when their size and mtime bytes do — the comparison reads
;; bytes and allocates nothing, and leaves out atime, which a reload's own read moves) and re-lists a directory only
;; when its own stat changed (a file added, removed or renamed in it). A changed file is reloaded once it has stood still for the debounce (watcher.js's, 50 ms by
;; default — an editor writes a file in several steps).
;;
;; THE OLD SEMANTICS KEPT: pause! / resume! (pauseWatcher / resumeWatcher: a paused watcher reloads nothing) and
;; record-write-hash! (recordWriteHash: a file whose new content hashes to what it was told is skipped, once) — both on
;; the registry's own fields, which every vs.src-api write sets around its file write, so the watcher never re-reads its
;; own process's writes. The CST integration (cstIntegration) is the registry itself: a reload is vs.src-api/load-file!,
;; which re-parses the file into the registry as a new version (cause "external change") and persists it to the cache.
;; on-change sees (abs {:key :version :hash :source}); on-error sees (abs exception). watcher.js's other source files —
;; JavaScript and TypeScript (its SOURCE_EXTENSIONS) — are watched too and, as there, only announced: on-change sees
;; (abs {:hash :source}), and nothing is parsed or registered.
;;
;; MEMORY (MEASURED 2026-10-06): wasi/path-filestat keeps ~0.5 KB of slab per call (its staging blocks are not
;; released; 1M calls: 514 MB), and a compiled program frees nothing else, so a watch costs ~0.5 KB per watched path per
;; tick — 100 paths at the default 1 s interval, ~180 MB an hour. The nREPL host rebuilds an engine whose slab runs
;; out (vs/repl/REPL-DECISIONS.md ruling 2); a standalone loop is bounded by :interval-ms and its roots.
(ns vs.watcher
  (:require [System :as System] [Thread :as Thread] [clojure.string :as str]
            [vs.src-api :as api]))

(defn source-file?
  "is the path one the watcher watches — watcher.js's SOURCE_EXTENSIONS: a Clojure-family file
   (vs.src-api/clojure-file?), or a JavaScript / TypeScript one (vs.src-api/script-file?: announced, never parsed)"
  [p]
  (or (api/clojure-file? p) (api/script-file? p)))

(defn -fstat
  "the path's 64-byte filestat (interned), or nil"
  [p]
  (let [r (wasi/path-filestat p)] (if (number? r) nil r)))

(defn -dir-stat? [st] (= 3 (.charCodeAt st 16)))

(defn -same?
  "do two filestats agree on size (@32) and mtime (@48)? — not atime (@40): a reload's own read moves it"
  [a b]
  (cond (identical? a b) true
        (or (nil? a) (nil? b)) false
        :else (loop [i 32]
                (cond (>= i 56) true
                      (and (>= i 40) (< i 48)) (recur 48)
                      (= (.charCodeAt a i) (.charCodeAt b i)) (recur (inc i))
                      :else false))))

(defn -scan-into!
  "walks p into files / dirs: every source file (source-file?), and every directory (dotfiles and node_modules
   skipped, as vs.src-api/walk-files)"
  [p files dirs]
  (let [st (-fstat p)]
    (cond
      (nil? st) nil
      (-dir-stat? st)
      (do (vs.core/conj! dirs p)
          (doseq [nm (or (api/list-dir p) [])]
            (if (or (= (.indexOf nm ".") 0) (= nm "node_modules"))
              nil
              (-scan-into! (if (= p "/") (str "/" nm) (str p "/" nm)) files dirs))))
      (source-file? p) (vs.core/conj! files p)
      :else nil)))

(defn -scan-roots
  "[files dirs] under the roots (arrays)"
  [roots]
  (let [files (vs.core/make-array 0) dirs (vs.core/make-array 0)]
    (doseq [r roots] (-scan-into! r files dirs))
    [files dirs]))

(defn start-watcher
  "a watcher over the absolute paths `roots` (directories or files). opts — :registry (a vs.src-api registry; one is
   made, memory only, when absent), :on-change, :on-error, :debounce-ms (50), :interval-ms (1000). Files present now
   are its baseline: only a later change is a change"
  [roots opts]
  (let [[files dirs] (-scan-roots roots)
        stats (vs.core/make-array (vs.core/alength files))
        dstats (vs.core/make-array (vs.core/alength dirs))]
    (loop [i 0] (if (< i (vs.core/alength files)) (do (vs.core/aset stats i (-fstat (vs.core/aget files i))) (recur (inc i))) nil))
    (loop [i 0] (if (< i (vs.core/alength dirs)) (do (vs.core/aset dstats i (-fstat (vs.core/aget dirs i))) (recur (inc i))) nil))
    {:roots roots
     :registry (or (:registry opts) (api/make-registry {}))
     :on-change (:on-change opts)
     :on-error (:on-error opts)
     :debounce-ms (or (:debounce-ms opts) 50)
     :interval-ms (or (:interval-ms opts) 1000)
     :files (atom files) :stats (atom stats)
     :dirs (atom dirs) :dstats (atom dstats)
     :pending (atom {})        ;; abs -> [filestat when last seen changing, ms then]
     :open (atom true)}))

(defn pause! "pauseWatcher" [w] (reset! (:paused (:registry w)) true) nil)
(defn resume! "resumeWatcher" [w] (reset! (:paused (:registry w)) false) nil)
(defn paused? [w] @(:paused (:registry w)))

(defn record-write-hash!
  "recordWriteHash: the next reload of abs is skipped when its content is `text`"
  [w abs text]
  (swap! (:written (:registry w)) assoc abs (api/content-hash text))
  nil)

(defn close! "stops run!" [w] (reset! (:open w) false) nil)

(defn reload!
  "watcher.js's reload: nothing while paused; the file read, its content hash checked against a recorded write (once);
   then a Clojure-family file is loaded into the registry (a new version when its content changed) and on-change
   called — a script file only announced; an error goes to on-error. Answers the registry key (the path, for a script
   file), or nil when skipped or failed"
  [w abs]
  (if (paused? w)
    nil
    (let [reg (:registry w)
          src (try (api/read-file abs) (catch :default e (if (:on-error w) ((:on-error w) abs e) nil) nil))]
      (if (nil? src)
        nil
        (let [h (api/content-hash src)
              known (get @(:written reg) abs)]
          (cond
            (= known h)
            (do (swap! (:written reg) dissoc abs) nil)
            (not (api/clojure-file? abs))
            (do (if (:on-change w) ((:on-change w) abs {:hash h :source src}) nil) abs)
            :else
            (try
              (let [k (api/load-file! reg abs)
                    e (api/entry reg k)]
                (if (:on-change w) ((:on-change w) abs {:key k :version (:version e) :hash h :source src}) nil)
                k)
              (catch :default x (if (:on-error w) ((:on-error w) abs x) nil) nil))))))))

(defn -rescan!
  "re-lists the roots: new files join the watch (a file new since the last scan is a change), gone ones leave it"
  [w now]
  (let [[files dirs] (-scan-roots (:roots w))
        old-files @(:files w)
        old-stats @(:stats w)
        stats (vs.core/make-array (vs.core/alength files))
        dstats (vs.core/make-array (vs.core/alength dirs))
        known (atom {})]
    (loop [i 0] (if (< i (vs.core/alength old-files)) (do (swap! known assoc (vs.core/aget old-files i) (vs.core/aget old-stats i)) (recur (inc i))) nil))
    (loop [i 0]
      (if (< i (vs.core/alength files))
        (let [f (vs.core/aget files i)]
          (if (contains? @known f)
            (vs.core/aset stats i (get @known f))
            (do (vs.core/aset stats i nil)
                (swap! (:pending w) assoc f [(-fstat f) now])))
          (recur (inc i)))
        nil))
    (loop [i 0] (if (< i (vs.core/alength dirs)) (do (vs.core/aset dstats i (-fstat (vs.core/aget dirs i))) (recur (inc i))) nil))
    (reset! (:files w) files) (reset! (:stats w) stats)
    (reset! (:dirs w) dirs) (reset! (:dstats w) dstats)
    nil))

(defn poll!
  "one tick: a changed directory re-lists the roots; a changed file goes pending; a pending file whose stat has not
   moved for the debounce is reloaded. Answers the paths reloaded (a vector; not those reload! skipped)"
  [w]
  (let [now (System/currentTimeMillis)
        dirs @(:dirs w) dstats @(:dstats w)
        dir-changed (loop [i 0]
                      (if (< i (vs.core/alength dirs))
                        (if (-same? (-fstat (vs.core/aget dirs i)) (vs.core/aget dstats i)) (recur (inc i)) true)
                        false))]
    (if dir-changed (-rescan! w now) nil)
    (let [files @(:files w) stats @(:stats w)]
      (loop [i 0]
        (if (< i (vs.core/alength files))
          (let [st (-fstat (vs.core/aget files i))]
            (if (-same? st (vs.core/aget stats i))
              nil
              (do (vs.core/aset stats i st)
                  (swap! (:pending w) assoc (vs.core/aget files i) [st now])))
            (recur (inc i)))
          nil)))
    (let [due (if (empty? @(:pending w))
                []
                (vec (keep (fn [[p [st t]]]
                             (if (and (>= (- now t) (:debounce-ms w)) (-same? st (-fstat p))) p nil))
                           @(:pending w))))
          done (vs.core/make-array 0)]
      (doseq [p due]
        (swap! (:pending w) dissoc p)
        (if (and (some? (-fstat p)) (some? (reload! w p))) (vs.core/conj! done p) nil))
      (vec done))))

(defn next-wait-ms
  "how long to wait before the next tick, at `now` (ms): :interval-ms while nothing is pending; while a change is
   pending, only until the earliest pending file's debounce runs out (at least 1 ms, at most :interval-ms), so a
   change is reloaded debounce-ms after it was seen, not a whole interval later"
  [w now]
  (let [pend @(:pending w)]
    (if (empty? pend)
      (:interval-ms w)
      (let [left (reduce (fn [m [_ [_ t]]] (min m (- (+ t (:debounce-ms w)) now))) (:interval-ms w) pend)]
        (max 1 (min (:interval-ms w) left))))))

(defn run!
  "polls until close! (or, given, `ticks` ticks), waiting next-wait-ms between ticks; answers the number of reloads"
  ([w] (run! w -1))
  ([w ticks]
   (loop [n 0 reloads 0]
     (if (or (not @(:open w)) (= n ticks))
       reloads
       (let [r (count (poll! w))]
         (Thread/sleep (next-wait-ms w (System/currentTimeMillis)))
         (recur (inc n) (+ reloads r)))))))
