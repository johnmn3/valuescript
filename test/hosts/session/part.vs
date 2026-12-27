(ns session-part
  "`part` (boot.vs $ses_part): a session hands out what it made so far and goes on. The same requests are sent twice, to THE
   SESSION under the library mint's words (`session lazy macros library`): once with a `part` after each file, once with one
   `dump` at the end. The parts, one after the other, must be the dump: the records with their kinds, names and leaves, the
   closures, the modules, the arities (A rows) and the types (F rows, a name's last one). A file is loaded and its macro
   called after a part, and the last part holds nothing.

     <compiled part.wasm> \"<embedder words>\" <dev image> <work dir>
                                       run under a host serving vs.host's proc family: vs-aot --host --inherit-env --dir /::/ …

   Prints `HOST-TEST: session-part checks=N pass=P fail=F`; exit 0 only at F = 0 and N > 0.
   Before (dev image byform4): every `part` is an unknown op, `E <id> 0 0 0 0 0 -`."
  (:require [vs.host :as host]
            [clojure.string :as str]
            [vs.toolchain.records :as rec]))

(def files
  {"a.vs" "(ns part.a)
(defn plain [x] (+ x 1))
(defn rest-args [a & more] [a more])
(defn several ([a] a) ([a b] [a b]))
(defn ^:dynamic *dyn* [x] x)
(def table {:a 1 \"b\" [2 3] \\c nil})
(defn closes [n] (fn [x] (+ x n)))
(defmacro twice [x] `(do ~x ~x))
(defprotocol P (p1 [this]))
(defrecord R [f] P (p1 [_] f))
"
   "b.vs" "(ns part.b (:require [part.a :as a]))
(defn uses [x] (a/twice (a/plain x)))
(defn maps [xs] (mapv (fn [x] (a/p1 (a/->R x))) xs))
(def made (delay (a/closes 2)))
"})

(defn- req [op id text] (str op " " id " " (count text) "\n" text))
(defn- fields [l] (str/split l #" " 8))
(defn- num [l i] (parse-long (nth (fields l) i)))
(defn- of-tag [t rows] (filter (fn [l] (str/starts-with? l (str t " "))) rows))
(defn- arities "A rows as {record arity}" [rows] (into {} (map (fn [l] [(num l 2) (num l 3)]) (of-tag "A" rows))))
(defn- types "F rows as {name its last text}, a certificate's lines apart" [rows]
  (into {} (keep (fn [l] (let [[n t] (str/split (nth (fields l) 7) #" " 2)] (when-not (str/starts-with? t "cost ") [n t]))) (of-tag "F" rows))))
(defn- plain-recs "parse-prec's records without the addresses of their leaves, which are the session's own" [[recs clos]]
  [(mapv (fn [r] (assoc r :leaves (mapv second (:leaves r)))) recs) clos])

(let [[words img work] *command-line-args*
      ws (vec (remove (fn [x] (= x "")) (str/split words #" ")))
      run (fn [dir reqs]
            (let [d (str work "/" dir)]
              (host/proc-run ["mkdir" "-p" d] {:in :null})
              (doseq [[f t] files] (rec/write-bytes! (str d "/" f) t))
              (let [r (host/proc-run (vec (concat ws ["--dir" (str d "::/") img "session" "lazy" "macros" "library" "session.vs"]))
                                     {:in :text :in-text (apply str reqs) :out :capture :err :capture})]
                {:dir d :exit (:exit r) :rows (vec (str/split-lines (or (:out r) "")))})))
      parted (run "parts" [(req "load" 1 "a.vs") (req "emit" 2 "") (req "part" 3 "") (req "load" 4 "b.vs") (req "emit" 5 "") (req "part" 6 "")
                           (req "part" 7 "") (req "stat" 8 "") (req "quit" 9 "")])
      whole (run "whole" [(req "load" 1 "a.vs") (req "emit" 2 "") (req "load" 4 "b.vs") (req "emit" 5 "") (req "dump" 6 "")])
      prec (fn [s f] (rec/parse-prec (or (rec/read-bytes (str (:dir s) "/" f)) "")))
      ends (into {} (map (fn [l] [(num l 1) l]) (of-tag "D" (:rows parted))))
      [d3 d6 d7] (map ends [3 6 7])
      [p3 p6 p7] (map (fn [f] (prec parted f)) ["p3.rec" "p6.rec" "p7.rec"])
      all (prec whole "p.rec")
      n (count (first all))
      module (fn [s i] (rec/read-bytes (str (:dir s) "/m" i ".wasm")))
      checks [["no E row" (empty? (of-tag "E" (concat (:rows parted) (:rows whole))))]
              ["each part answered, the session after them too" (and d3 d6 d7 (seq (of-tag "S" (:rows parted))) (= 0 (:exit parted)))]
              ["a part begins where the one before it ended" (and d3 d6 d7 (= 0 (num d3 2)) (= (num d3 6) (num d6 2)) (= (num d6 6) (num d7 2) (num d7 6) n))]
              ["both files made records" (and (pos? (count (first p3))) (pos? (count (first p6))))]
              ["the parts are the dump" (= (plain-recs all) (plain-recs [(into (first p3) (first p6)) (into (second p3) (second p6))]))]
              ["the last part holds nothing" (= [[] []] p7)]
              ["the modules" (and (pos? n) (every? (fn [i] (let [m (module whole i)] (and m (= m (module parted i))))) (range n)))]
              ["the arities" (and (seq (arities (:rows whole))) (= (arities (:rows whole)) (arities (:rows parted))))]
              ["the types" (= (types (:rows whole)) (types (:rows parted)))]]
      p (count (filter second checks))]
  (doseq [[what ok] checks] (when-not ok (println "FAIL" what)))
  (when-not (= p (count checks))
    (println "parts" (pr-str [d3 d6 d7]) "records" (count (first p3)) (count (first p6)) (count (first p7)) "of" n)
    (println "E" (pr-str (vec (take 4 (of-tag "E" (concat (:rows parted) (:rows whole))))))))
  (println (str "HOST-TEST: session-part checks=" (count checks) " pass=" p " fail=" (- (count checks) p)))
  (System/exit (if (= p (count checks)) 0 1)))
