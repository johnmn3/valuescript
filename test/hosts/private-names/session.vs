(ns private-names.session
  "The names the compiler gives a function that has none of its own (src/vs/kernel/wasm/program_runtime.vs lf_name, hb_lift)
   come from the form and from nothing else: not from what the session compiled before it, not from how the file was handed
   over, not from a session beside it.
   It starts vs itself, so its host must run programs. From the root of the tree:
     bin/vs compile test/hosts/private-names/session.vs -o build/t.wasm
     src/engine/aot/out/vs-aot --host --inherit-env --dir /::/ $PWD/build/t.wasm

   It starts the compile session itself, one per row, so a row is seconds: a whole file (`load`, as a first launch compiles
   one), form by form (`eval`, as the by-form build does), other forms first, two sessions at once. The names are read from
   the records each session dumps. driver.vs and letfn.vs beside this file check the answers.

   MEASURED before (2026-12-29, the pair of 3ecb5486b): the same six forms, three ways, no name in common."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pwd (System/getenv "PWD"))
(def dir "a full path: under `--dir /::/` a relative one is taken from the root of the disk" (str pwd "/build/private-names-session-" (System/currentTimeMillis)))
(def image (or (System/getenv "VS_CLI_SESSION_IMAGE") (str pwd "/src/vs/kernel/wasm/valuescript-dev.wasm")))
(def embedder (or (System/getenv "VS_EMBED") (str pwd "/src/engine/aot/out/vs-embed-native")))
(def bad (atom 0))
(defn check! [what ok? said]
  (println (str (if ok? "ok   " "FAIL ") what (if ok? "" (str ": " said))))
  (when-not ok? (swap! bad inc)))

(defn start!
  "one compile session over requests [[op payload] …], in a folder of its own -> [its id, the folder]"
  [label file reqs]
  (let [d (str dir "/" label)
        stream (str/join (map-indexed (fn [i [op p]] (str op " " (inc i) " " (count p) "\n" p)) (conj (vec reqs) ["dump" ""])))]
    (fs/mkdirs d)
    (when-not (fs/write-file (str d "/a.vs") file) (throw (ex-info (str "not written: " d) {})))
    [(h/proc-spawn [embedder "--exec-load" "abi" "--dir" (str d "::/") image "session" "session.vs"]
                   {:in :text :in-text stream :out :null :err :null})
     d]))
(defn names
  "the private names in what the session of start! dumped, once it has ended"
  [[id d]]
  (let [r (h/proc-wait id)
        g (h/proc-run ["grep" "-raohE" "--include=*.rec" "(lfn|hb[a-z.]+/[a-z]+#)[0-9]+(-[0-9a-f]{8}-[0-9a-f]{16})?|lfn[0-9a-f]{8}" d]
                      {:in :null :out :capture :err :null})]
    (if (= 0 (:exit r)) (set (remove str/blank? (str/split-lines (or (:out g) "")))) #{(str "the session ended with " (:exit r))})))
(defn whole [label ns-form forms] (start! label (str (str/join "\n" (cons ns-form forms)) "\n") [["eval" ns-form] ["load" "a.vs"]]))
(defn by-form [label before ns-form forms] (start! label "" (map (fn [f] ["eval" f]) (concat before [ns-form] forms))))

(def k "(ns k.a)")
(def f "(defn f [n] (letfn [(g [x] (if (pos? x) (h (dec x)) :a1)) (h [x] (g x))] (g n)))")
(def b "(defn b [n] (if (pos? n) (do (defn inner [] :a2) (inner)) :no))")
(def twice "(swap! at conj (letfn [(g [] 7)] (g)))")
(def rest-of [b "(def at (atom []))" twice twice])
(def forms (into [f] rest-of))

(def one (names (whole "whole" k forms)))
;; f's two, b's one, and the text that stands twice: two functions, two names
(check! "five functions, five names" (and (= 5 (count one)) (every? (fn [n] (re-find #"[0-9]+-[0-9a-f]{8}-[0-9a-f]{16}$" n)) one)) (pr-str one))
(defn same! [what got] (check! what (= one got) (str (pr-str got) ", not " (pr-str one))))
(same! "the file compiled again" (names (whole "again" k forms)))
(same! "form by form" (names (by-form "forms" [] k forms)))
(let [z ["(ns k.z)" "(defn z [g] (fn zz [x] (g (g x))))" "(def zs (map (fn [x] (inc x)) [1 2 3]))"]]
  (same! "form by form, after another file's forms" (names (by-form "late" z k forms))))
(let [x (whole "beside-1" k forms) y (by-form "beside-2" [] k forms)]
  (same! "two sessions at once, the first" (names x))
  (same! "two sessions at once, the second" (names y)))

;; one sibling more, the two the other way round, one sibling again: f's names change with its text, no other form's do
(def others (names (whole "others" k rest-of)))
(def own (set (remove others one)))
(check! "f's own names are two" (= 2 (count own)) (pr-str own))
(defn edited! [what label text n]
  (let [got (names (whole label k (into [text] rest-of)))]
    (check! what (and (every? got others) (= (+ n (count others)) (count got)) (not-any? got own))
            (str (pr-str got) "; f's before " (pr-str own) ", the others' " (pr-str others)))))
(edited! "a sibling more" "more" "(defn f [n] (letfn [(e [x] [x]) (g [x] (if (pos? x) (h (dec x)) :a1)) (h [x] (g x))] (g n)))" 3)
(edited! "the siblings the other way round" "round" "(defn f [n] (letfn [(h [x] (g x)) (g [x] (if (pos? x) (h (dec x)) :a1))] (g n)))" 2)
(edited! "a sibling less" "less" "(defn f [n] (letfn [(g [x] (if (pos? x) (g (dec x)) :a1))] (g n)))" 1)
(same! "f as it was" (names (whole "back" k forms)))
(let [n 12
      many (str "(defn m [n] (letfn [" (str/join " " (map (fn [i] (str "(s" i " [x] [x])")) (range n))) "] [" (str/join " " (map (fn [i] (str "(s" i " n)")) (range n))) "]))")
      a (names (whole "many-1" k [many])) z (names (by-form "many-2" ["(ns k.z)" f] k [many]))]
  (check! "twelve siblings of one text, twelve names" (= n (count a)) (pr-str a))
  (check! "and the same twelve in another session" (every? z a) (str (pr-str a) ", then " (pr-str z))))
(let [other (names (whole "other-ns" "(ns k.b)" [f]))]
  (check! "one text in two namespaces, no name in common" (and (= 2 (count other)) (not-any? one other)) (pr-str other)))
;; the one thing of a session's past that a name does hold: a form that was replaced and comes back in the same session is a
;; second compile of its text, and its number goes on (3 and 4 here, 1 and 2 in a fresh session). It must: the first two are
;; still loaded. The same form again with nothing between is not compiled again
(same! "the file's forms, and one of them again unchanged" (names (by-form "again-form" [] k (conj forms f))))
(let [got (names (by-form "came-back" [] k [f "(defn f [n] 1)" f]))]
  (check! "a form replaced and brought back: two more names" (and (= 4 (count got)) (every? got own)) (pr-str got)))

;; the number's key in the var registry is its own. MEASURED in the first version of the fix (2026-12-28): it was written with
;; $fn_key's mark, 01 "fn:", under which the compiler keeps which names are functions. No program could show it (a program's
;; names carry their namespace, the key is eight hex digits), so it is held here, at the source
(let [t (or (fs/read-text (str pwd "/src/vs/kernel/wasm/program_runtime.vs")) "")
      body (fn [n] (let [i (str/index-of t (str "(wasm/defn- " n " ["))] (if i (subs t i (min (count t) (+ i 700))) "")))
      mark (second (re-find #"\(mklit ([0-9]+) 0 4\)" (body "form_nth")))
      fn-mark (second (re-find #"\(key_intern ([0-9]+) " (body "fn_key")))]
  (check! "the number's key has a mark no other key has"
          (and mark fn-mark (not= mark fn-mark) (= 2 (count (str/split t (re-pattern (str "\\(\\w+ " mark "[ )]"))))))
          (str "form_nth " (pr-str mark) ", fn_key " (pr-str fn-mark))))
(h/proc-run ["rm" "-rf" dir] {:in :null :out :null :err :null})
(println (str "RESULT: " (if (= 0 @bad) "PASS" (str "FAIL (" @bad ")"))))
(System/exit (if (= 0 @bad) 0 1))
