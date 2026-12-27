(ns session-held-defs
  "THE HELD VALUE DEF (boot.vs ses_hold, program_runtime.vs held_def, analyzer.vs ses-hold?). One THE SESSION under the
   library mint's words (`session lazy macros library`): a library whose defs compute, then a file whose macro calls
   read some of them. A computed def runs at its first read, once, in its own namespace, however it is read — by name in
   a macro, through a fn the macro calls, through `resolve`; one nothing reads never runs (`bad` would throw). A def whose init is for its effect (a fn named with a final `!`) or reads a cell runs at its place, as before.

     <compiled held_defs.wasm> \"<embedder words>\" <dev image> <work dir>
                                       run under a host serving vs.host's proc family: vs-aot --host --inherit-env --dir /::/ …

   Prints `HOST-TEST: held-defs checks=N pass=P fail=F`; exit 0 only at F = 0 and N > 0.
   MEASURED before (dev image f5e58ef8e00f64db-3c2cb01c0db57639): every def ran at its place, `unread` and `bad` too."
  (:require [vs.host :as host]
            [clojure.string :as str]
            [vs.toolchain.records :as rec]))

(def lib
  "(ns held.lib)
(def cell (atom 0))
(defn note [k] (println \"RAN\" k (str (ns-name *ns*))) [k])
(defn note! [k] (note k))
(defn boom [] (println \"RAN :bad\") (throw (ex-info \"boom\" {})))
(def unread (note :unread))
(def bad (boom))
(def by-name (note :by-name))
(def by-fn (note :by-fn))
(defn read-by-fn [] (first by-fn))
(def by-var (note :by-var))
(def chain (conj (note :chain) (first by-chain-dep)))
(def effect (note! :effect))
(def at-place (note @cell))
(reset! cell 1)
(defmacro m-name [] (println \"GOT\" by-name) nil)
(defmacro m-fn [] (println \"GOT\" (read-by-fn)) nil)
(defmacro m-var [] (println \"GOT\" @(resolve 'held.lib/by-var)) nil)
(defmacro m-chain [] (println \"GOT\" chain) nil)
")

(def lib* (str/replace lib "(def chain " "(def by-chain-dep (note :dep))\n(def chain "))

(def use
  "(ns held.use (:require [held.lib :as l]))
(l/m-name)
(l/m-name)
(l/m-fn)
(l/m-var)
(l/m-chain)
")

(def want
  ["RAN :effect held.lib" "RAN 0 held.lib"
   "RAN :by-name held.lib" "GOT [:by-name]" "GOT [:by-name]"
   "RAN :by-fn held.lib" "GOT :by-fn"
   "RAN :by-var held.lib" "GOT [:by-var]"
   "RAN :chain held.lib" "RAN :dep held.lib" "GOT [:chain :dep]"])

(defn- req [op id text] (str op " " id " " (count text) "\n" text))

(let [[words img work] *command-line-args*
      ws (vec (remove (fn [x] (= x "")) (str/split words #" ")))
      _ (host/proc-run ["mkdir" "-p" work] {:in :null})
      _ (rec/write-bytes! (str work "/lib.vs") lib*)
      _ (rec/write-bytes! (str work "/use.vs") use)
      in (str (req "load" 1 "lib.vs") (req "load" 2 "use.vs") (req "stat" 3 "") (req "quit" 4 ""))
      r (host/proc-run (vec (concat ws ["--dir" (str work "::/") img "session" "lazy" "macros" "library" "session.vs"]))
                       {:in :text :in-text in :out :capture :err :capture})
      lines (str/split-lines (or (:out r) ""))
      got (vec (filter (fn [l] (or (str/starts-with? l "RAN ") (str/starts-with? l "GOT "))) lines))
      errs (filter (fn [l] (str/starts-with? l "E ")) lines)
      checks [["what ran, and when" (= want got)]
              ["no E row" (empty? errs)]
              ["the session answered" (some (fn [l] (str/starts-with? l "S 3 ")) lines)]]
      p (count (filter second checks))]
  (when-not (= p (count checks))
    (println "want" (pr-str want))
    (println "got " (pr-str got) "·" (pr-str (vec (take 4 errs)))))
  (println (str "HOST-TEST: held-defs checks=" (count checks) " pass=" p " fail=" (- (count checks) p)))
  (System/exit (if (= p (count checks)) 0 1)))
