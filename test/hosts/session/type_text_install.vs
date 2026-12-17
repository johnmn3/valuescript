(ns session-type-text-install
  "THE INSTALL OF A LONG TYPE TEXT (boot.vs ses_install tag 11, U1 §2.6; b32915a4f3a). One THE SESSION per scenario: a
   bundle installed (`inst`), then `stat`. A scenario passes when the session answers both, the I row and the S row.

     <compiled type_text_install.wasm> \"<embedder words>\" <builder or its image> <work dir> [<records root>]
                                       run under a host serving vs.host's proc family: vs-aot --host --inherit-env --dir /::/ …
     (embedder words, e.g. \"wasmtime run -W exceptions=y -W shared-memory=y -W threads=y -W max-wasm-stack=67108864
      --allow-precompiled\" with a precompiled image)

   Scenarios: `t10216`, `t10217`, `t65498` — a bundle of one tag 11 entry whose text is that many bytes; `tree` (with a
   records root) — the tree's whole type table, unlimited, as vs.toolchain.records/bundle writes it for a builder whose
   .names lists program/leg!stext (eve.atom/jlog-checkpoint!, 10,250 B, among its 32 texts past 10,216 B).
   MEASURED before (2026-12-16, pair a0388bd6 = #19, a bare session through its precompiled image): t10216 answered; t10217,
   t65498 and the tree's table threw `RUN-TRIP form 0 throw … \"block 0000…0000 is a block by content this slab does not
   hold…\"` with no row — kernel string_intern answered -1 past 10,216 B and ses_install handed the -1 to ty-install! as
   the text. With program-runtime's leg!stext (a leaf at any length) every scenario answers.
   Prints `HOST-TEST: type-text-install checks=N pass=P fail=F`; exit 0 only at F = 0 and N > 0."
  (:require [vs.host :as host]
            [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as rec]))

(defn- req [op id text] (str op " " id " " (count text) "\n" text))

(defn- one-text-bundle
  "VSRB 1 · tag 11 · a name · a text of n bytes · tag 0"
  [n]
  (let [nm "user/type-text-install" t (apply str (repeat n "x"))]
    (b/join-bytes ["VSRB" (b/byte-str 1) (b/uleb 11) (b/uleb (count nm)) nm (b/uleb (count t)) t (b/uleb 0)])))

(defn- session
  "one THE SESSION in w over `inst b.vsrb`, `stat`, `quit` -> its stdout"
  [words img w]
  (let [in (str (req "inst" 1 "b.vsrb") (req "stat" 2 "") (req "quit" 3 ""))
        r (host/proc-run (vec (concat words ["--dir" (str w "::/") img "session" "x.vs"]))
                         {:in :text :in-text in :out :capture :err :capture})]
    [(or (:out r) "") (or (:err r) "")]))

(defn- scenario
  "[1 pass?] for one bundle: written into <work>/<label>/b.vsrb, installed, stat'ed"
  [words img work label write!]
  (let [w (str work "/" label)]
    (host/proc-run ["mkdir" "-p" w] {:in :null})
    (write! (str w "/b.vsrb"))
    (let [[out err] (session words img w)
          lines (str/split-lines out)
          ok (and (some (fn [l] (str/starts-with? l "I 1 ")) lines) (some (fn [l] (str/starts-with? l "S 2 ")) lines))]
      (when-not ok
        (println (str "FAIL " label ": want an I row and an S row · got " (pr-str (subs out 0 (min 200 (count out))))
                      " · stderr " (pr-str (subs err 0 (min 200 (count err)))))))
      (host/proc-run ["rm" "-rf" w] {:in :null})
      [1 (if ok 1 0)])))

(b/init-bytes!)

(let [[words img work records] *command-line-args*
      ws (vec (remove (fn [x] (= x "")) (str/split words #" ")))
      rs (concat (map (fn [n] (scenario ws img work (str "t" n) (fn [p] (rec/write-bytes! p (one-text-bundle n)))))
                      [10216 10217 65498])
                 (when records
                   [(scenario ws img work "tree"
                              (fn [p] (with-out-str (rec/bundle (str records "/..") records p p [] {:types true}))))]))
      n (reduce + (map first rs)) p (reduce + (map second rs))]
  (println (str "HOST-TEST: type-text-install checks=" n " pass=" p " fail=" (- n p)))
  (System/exit (if (and (> n 0) (= n p)) 0 1)))
