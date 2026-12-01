;; watcher_test.vs — vs.watcher: an external edit to a watched file re-reads it into a vs.src-api registry as a new
;; :version; the process's own writes are not re-read; pause!/resume! and record-write-hash! keep watcher.js's meaning.
;;
;; The cases are the retired watcher's own (dd4001732^:test/vs/phase_4_watcher_test.js — content-hash dedup,
;; pause/resume, JS/TS files announced only, the CST integration, src_api writeback not re-triggering), on the
;; compiled path: the watcher polls (WASI has no change events), so a test makes its change and then ticks it with
;; poll! instead of waiting on a timer. Changes keep a file's size moving, and a directory's are made a few
;; milliseconds after the baseline, so neither rests on the file system's timestamp grain.
(ns watcher-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]
            [vs.src-api :as api]
            [vs.watcher :as w]
            [java.io.File :as jf]))

(def root "/.vs-src-test/watcher")
(def dir (str root "/src"))

(defn rm-rf! [p]
  (let [st (api/stat p)]
    (cond (nil? st) nil
          (= 3 (:type st)) (do (doseq [n (or (api/list-dir p) [])] (rm-rf! (str p "/" n))) (jf/-hrmdir p))
          :else (api/delete-file! p))))

(defn fresh! [files]
  (rm-rf! root)
  (api/mkdirs! dir)
  (doseq [[name text] files] (api/write-file! (str dir "/" name) text)))

(defn watch!
  "[watcher events]: a watcher over dir (debounce 0: a change is reloaded on the tick that sees it), every on-change
   and on-error call collected as [:change abs r] / [:error abs e]"
  ([] (watch! (api/make-registry {:cwd root})))
  ([reg]
   (let [events (atom [])
         wt (w/start-watcher [dir] {:registry reg :debounce-ms 0
                                    :on-change (fn [abs r] (swap! events conj [:change abs r]))
                                    :on-error (fn [abs e] (swap! events conj [:error abs e]))})]
     (Thread/sleep 20)
     [wt events])))

;; ── content-hash dedup (recordWriteHash) ─────────────────────────────────────────────────────────────────────────

(deftest hash-dedup
  (fresh! [])
  (testing "a file whose content hashes to the recorded write is skipped"
    (let [[wt events] (watch!)
          p (str dir "/hash-dedup.vs")]
      (w/record-write-hash! wt p "(def x 1)\n")
      (api/write-file! p "(def x 1)\n")
      (is (= [] (w/poll! wt)))
      (is (= [] @events))
      (is (nil? (api/key-of-file (:registry wt) p)))
      (testing "once: the next change to it is read"
        (api/write-file! p "(def x 21)\n")
        (is (= [p] (w/poll! wt)))
        (is (= 1 (count @events))))))
  (testing "a file whose content does not match the recorded hash is read"
    (let [[wt events] (watch!)
          p (str dir "/hash-mismatch.vs")]
      (w/record-write-hash! wt p "(def x 1)\n")
      (api/write-file! p "(def x 2)\n")
      (is (= [p] (w/poll! wt)))
      (let [[kind abs r] (first @events)]
        (is (= :change kind))
        (is (= p abs))
        (is (= "(def x 2)\n" (:source r)))
        (is (= (api/content-hash "(def x 2)\n") (:hash r)))
        (is (= 0 (:version r))))))
  (rm-rf! root))

;; ── pause! / resume! (pauseWatcher / resumeWatcher) ──────────────────────────────────────────────────────────────

(deftest pause-resume
  (fresh! [])
  (testing "a paused watcher reloads nothing"
    (let [[wt events] (watch!)]
      (w/pause! wt)
      (is (w/paused? wt))
      (api/write-file! (str dir "/paused.vs") "(def paused-val 42)\n")
      (is (= [] (w/poll! wt)))
      (w/resume! wt)
      (is (not (w/paused? wt)))
      (is (= [] @events))))
  (testing "a resumed watcher picks up new changes"
    (let [[wt events] (watch!)
          p (str dir "/resumed.vs")]
      (w/pause! wt)
      (w/resume! wt)
      (api/write-file! p "(def resumed-val 99)\n")
      (is (= [p] (w/poll! wt)))
      (is (= 1 (count @events)))))
  (rm-rf! root))

;; ── JavaScript / TypeScript: announced, not parsed ───────────────────────────────────────────────────────────────

(deftest script-files
  (fresh! [])
  (let [[wt events] (watch!)
        js (str dir "/module.js")
        ts (str dir "/module.ts")]
    (api/write-file! js "export const x = 1;\n")
    (api/write-file! ts "const x: number = 1;\n")
    (is (= #{js ts} (set (w/poll! wt))))
    (let [by (into {} (map (fn [[_ abs r]] [abs r]) @events))]
      (is (= {:hash (api/content-hash "export const x = 1;\n") :source "export const x = 1;\n"} (get by js)))
      (is (= "const x: number = 1;\n" (:source (get by ts))))
      (is (nil? (:key (get by ts)))))
    (testing "nothing registered for them"
      (is (= {} @(api/registry-atom (:registry wt)))))
    (testing "other files are not watched"
      (api/write-file! (str dir "/notes.txt") "hello\n")
      (is (= [] (w/poll! wt)))))
  (rm-rf! root))

;; ── the CST integration: an external edit is a new version in the registry ───────────────────────────────────────

(deftest external-edit
  (fresh! [["a.vs" "(ns w.a)\n\n(defn x [] 1)\n"]])
  (let [reg (api/make-registry {:cache (str root "/cache") :cwd root})
        p (str dir "/a.vs")
        k (api/load-file! reg p)
        [wt events] (watch! reg)]
    (is (= "w.a" k))
    (is (= 0 (:version (api/entry reg k))))
    (is (= [] (w/poll! wt)) "an unchanged file is not a change")
    (api/write-file! p "(ns w.a)\n\n(defn x [] 2)\n\n(defn y [] 3)\n")
    (is (= [p] (w/poll! wt)))
    (let [e (api/entry reg k)]
      (is (= 1 (:version e)))
      (is (= "external change" (:cause e)))
      (is (= "(ns w.a)\n\n(defn x [] 2)\n\n(defn y [] 3)\n" (:source e)))
      (is (= ["x" "y"] (api/list-defs reg k)))
      (is (= "(defn y [] 3)" (api/read-at reg k "y" []))))
    (let [[kind abs r] (last @events)]
      (is (= [:change p "w.a" 1] [kind abs (:key r) (:version r)])))
    (testing "the version is in the cache: another registry loads it without parsing"
      (let [r2 (api/make-registry {:cache (str root "/cache") :cwd root})]
        (api/load-file! r2 p)
        (is (= 0 @(:parsed r2)))
        (is (= 1 (:version (api/entry r2 k))))))
    (testing "a file new in a new directory joins the watch"
      (api/mkdirs! (str dir "/sub"))
      (api/write-file! (str dir "/sub/b.vs") "(ns w.b)\n(def b 1)\n")
      (is (= [(str dir "/sub/b.vs")] (w/poll! wt)))
      (is (= ["b"] (api/list-defs reg "w.b"))))
    (testing "a file removed is not reloaded and is no error"
      (Thread/sleep 20)
      (api/delete-file! (str dir "/sub/b.vs"))
      (is (= [] (w/poll! wt)))
      (is (= [] (filter (fn [[kind]] (= kind :error)) @events)))))
  (rm-rf! root))

;; ── the process's own writes (src_api writeback) are not re-read ─────────────────────────────────────────────────

(deftest own-writes
  (fresh! [["no-re.vs" "(ns no-re)\n\n(defn bar [y]\n  (* y 2))\n"]])
  (let [reg (api/make-registry {:cwd root})
        p (str dir "/no-re.vs")
        k (api/load-file! reg p)
        [wt events] (watch! reg)]
    (api/write-at! reg k "bar" [3] "(* y 99)" "src! replace bar")
    (api/save! reg k false)
    (is (= "(ns no-re)\n\n(defn bar [y]\n  (* y 99))\n" (api/read-file p)))
    (is (= 1 (:version (api/entry reg k))))
    (is (= [] (w/poll! wt)) "the write is skipped: its hash was recorded")
    (is (= [] @events))
    (is (= 1 (:version (api/entry reg k))))
    (testing "an external edit after it is read"
      (api/write-file! p "(ns no-re)\n\n(defn bar [y]\n  (* y 100))\n")
      (is (= [p] (w/poll! wt)))
      (is (= 2 (:version (api/entry reg k))))))
  (rm-rf! root))

;; ── the rest of the surface ──────────────────────────────────────────────────────────────────────────────────────

(deftest debounce-and-run
  (fresh! [["d.vs" "(def d 1)\n"]])
  (let [events (atom [])
        p (str dir "/d.vs")
        wt (w/start-watcher [dir] {:debounce-ms 600000 :interval-ms 1
                                   :on-change (fn [abs r] (swap! events conj abs))})]
    (Thread/sleep 20)
    (api/write-file! p "(def d 22)\n")
    (testing "a change waits out the debounce"
      (is (= [] (w/poll! wt)))
      (is (contains? @(:pending wt) p)))
    (testing "then is reloaded once"
      (let [now0 (assoc wt :debounce-ms 0)]
        (is (= 1 (w/run! now0 3)))
        (is (= [p] @events))))
    (testing "close! stops run!"
      (w/close! wt)
      (is (= 0 (w/run! wt)))))
  (testing "a reload that cannot read its file goes to on-error"
    (let [[wt events] (watch!)
          gone (str dir "/gone.vs")]
      (is (nil? (w/reload! wt gone)))
      (is (= [:error gone] (vec (take 2 (first @events)))))))
  (testing "next-wait-ms: the interval while idle; a pending change waits only out its debounce"
    (let [wt (w/start-watcher [dir] {:debounce-ms 50 :interval-ms 250})
          p (str dir "/x.vs")]
      (is (= 250 (w/next-wait-ms wt 1000)))
      (swap! (:pending wt) assoc p [nil 1000])
      (is (= 50 (w/next-wait-ms wt 1000)))
      (is (= 20 (w/next-wait-ms wt 1030)))
      (is (= 1 (w/next-wait-ms wt 1050)))
      (is (= 1 (w/next-wait-ms wt 5000)))
      (swap! (:pending wt) assoc (str dir "/y.vs") [nil 1010])
      (is (= 20 (w/next-wait-ms wt 1030)))
      (is (= 250 (w/next-wait-ms (assoc wt :debounce-ms 600000) 1000)))))
  (testing "the watcher's defaults"
    (let [wt (w/start-watcher [dir] {})]
      (is (= [50 1000] [(:debounce-ms wt) (:interval-ms wt)]))
      (is (= [dir] (:roots wt)))
      (is (map? @(api/registry-atom (:registry wt))))))
  (rm-rf! root))
