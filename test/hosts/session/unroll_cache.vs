(ns session-unroll-cache
  "THE CACHE PAST AN UNROLL (boot.vs ses_unit, ses_span_put). One THE SESSION under the library mint's words loads a
   library twice: macro calls and a `do` stand between its defs. The second load compiles nothing whose text is the
   file's own — each def answers a C row — and compiles again what a macro's expansion or a `do` defines, which has no
   span of its own. Then the file with one def edited: that def and its caller compile, the others are served.

     <compiled unroll_cache.wasm> \"<embedder words>\" <dev image> <work dir>
                                       run under a host serving vs.host's proc family, as held_defs.vs

   Prints `HOST-TEST: unroll-cache checks=N pass=P fail=F`; exit 0 only at F = 0 and N > 0.
   MEASURED before (pair cfceda763b7e7369): the first unroll ended the request's cache, so nothing after it had an entry."
  (:require [vs.host :as host]
            [clojure.string :as str]
            [vs.toolchain.records :as rec]))

(def lib
  "(ns uc.lib)
(defn before [x] (+ x 1))
(defmacro two [a b] (list 'do (list 'defn a '[x] 1) (list 'defn b '[x] 2)))
(two made-a made-b)
(defn after-macro [x] (* x 2))
(do (def in-do 5) (def in-do-2 6))
(defn after-do [x] (- x 3))
(do)
(defn after-empty [x] (after-do x))
(two made-c made-d)
(defn- last-one [x] (made-c x))
")
(def edited (str/replace lib "(- x 3)" "(- x 4)"))

(defn- req [op id text] (str op " " id " " (count text) "\n" text))
(defn- names-of
  "the uc.lib definitions request `id` answered with a row of `kind`"
  [kind id lines]
  (set (keep (fn [l] (when (str/starts-with? l (str kind " " id " "))
                       (second (re-find #"uc\.lib/([A-Za-z0-9-]+)" l))))
             lines)))

(let [[words img work] *command-line-args*
      ws (vec (remove (fn [x] (= x "")) (str/split words #" ")))
      _ (host/proc-run ["mkdir" "-p" work] {:in :null})
      _ (rec/write-bytes! (str work "/lib.vs") lib)
      _ (rec/write-bytes! (str work "/edited.vs") edited)
      in (str (req "load" 1 "lib.vs") (req "load" 2 "lib.vs") (req "load" 3 "edited.vs") (req "quit" 4 ""))
      r (host/proc-run (vec (concat ws ["--dir" (str work "::/") img "session" "lazy" "macros" "library" "session.vs"]))
                       {:in :text :in-text in :out :capture :err :capture})
      lines (str/split-lines (or (:out r) ""))
      own #{"before" "two" "after-macro" "after-do" "after-empty" "last-one"}
      checks [["no E row" (empty? (filter (fn [l] (str/starts-with? l "E ")) lines))]
              ["the first load serves nothing" (= #{} (names-of "C" 1 lines))]
              ["the second serves every def but last-one, whose callee a macro defines" (= (disj own "last-one") (names-of "C" 2 lines))]
              ["one edit: it and its caller compile" (= #{"before" "two" "after-macro"} (names-of "C" 3 lines))]
              ["the session answered" (some (fn [l] (str/starts-with? l "D 3 ")) lines)]]
      p (count (filter second checks))]
  (when-not (= p (count checks))
    (doseq [[n ok] checks :when (not ok)] (println "FAIL" n))
    (doseq [l lines :when (re-find #"^[CKED] " l)] (println l)))
  (println (str "HOST-TEST: unroll-cache checks=" (count checks) " pass=" p " fail=" (- (count checks) p)))
  (System/exit (if (= p (count checks)) 0 1)))
