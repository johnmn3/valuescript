(ns session-rest-flavor
  "THE SESSION ACROSS REQUESTS — a single-arity rest / wide defn's calling flavor (program_runtime.vs THE SESSION'S
   CALLING FLAVOR). Each scenario is one THE SESSION (vs-embed --exec-load abi <dev image> session exec lazy print), one
   request a form; a checked request prints `CHK <n> <answer>` and the answer is held to Clojure's.

     <compiled rest_flavor.wasm> <vs-embed> <dev image> <work dir> [<bundle.vsrb>]
                                       run under a host serving vs.host's proc family: vs-aot --host --inherit-env --dir /::/ …

   Scenarios: `declared` — the callers compiled in requests BEFORE their defns (a `declare`), through fn values and
   direct, then callers compiled after, value reads, var calls, apply, a redefinition; `defined` — the same defns first,
   the callers after (the shape that always worked); `linked` — a linked core rest defn (vs.core/vs-disj) redefined by a
   later request, its earlier session caller called again; `installed` (with a bundle: probe3's served-stream subset of
   eve's closure) — the bundle installed (`inst`), a caller of an installed rest defn (java.util.Arrays/asList, `[& xs]`)
   compiled, the defn redefined by a later request, the caller called again: the install's REST bit keeps the name RAW.
   MEASURED before (2026-11-24, the :redef dev image of /home/user/R/probe3): `declared` rows 1, 2, 5, 7 threw \"Wrong
   number of args (n)\", rows 3 and 10 answered [1 2 3], 19 [:v2b 1 3], rows 4, 6, 9, 11 trapped (no answer); `linked`
   row 2 trapped; `defined` and `installed` answered. On the first probe of the flavor (image aad0f92de62849c2) every
   `defined` row trapped `\\x01vauser/<name>`: under `lazy` the packed call's private leaf reached no pending definition
   (boot.vs $ses_nmatch, now taught the leaf). `linked-callers` holds a linked rest defn RAW for its LINKED callers (they
   pack): with linked names WRAPPER (image 140bbf65cb014710) it answered [:seen (nil)]. `linked` rows 2, 6 and 7 — a session
   caller compiled raw against a linked rest name (its args 3, its args at the rest's own count, a value read), called
   after a session request redefined the name — were red on probe3 and on the RAW-for-linked flavor alike (row 2 trapped
   `unreachable`, 6 answered [:new 3 1], 7 trapped); THE MEMBER now reads such a name's Var through `redef-vax`
   (program_runtime.vs THE SESSION'S RAW CALLERS OF A LINKED REST NAME), which greens 2 and 6. Row 7 is GREEN on the
   probe 726e80500e27dbad (2026-11-24): 40/40.
   ROW 7's TRACE (2026-11-24, probe3, VS_EMBED_TRAP_TRACE=1 — vs-embed traces a loaded record's trap; frames innermost
   first, image functions named from probe3's byform.names): `unreachable` at func 31 (+477) of the redefined vs-disj's
   record — its `invoke.d3` (a session fn module exports invoke.d0-d3 as funcs 28-31, a two-param row's d3 arm
   `unreachable`) — <- closures/clo-invoke3 <- program/leg:utility.apply-value-3 <- h0's body (func 31 +452) <- h0's
   $entry <- closures/clo-invoke0 <- apply-value-0 <- DIRECT/redef-0 (the member, `(user/h0)`): h0's read of the name,
   run after the redefinition, answered the Var's RAW ROW (two params, its rest packed). The read is NOT make-fn-value
   (the first change list's premise, measured wrong on the probe 6ff03c90b49e6d11, where it left row 7 trapping at the
   same frames): h0's record (its d2.rec) names `lookup-value`, and its module calls `i32.const <vs.core/vs-disj> ·
   i32.const <lookup-value> · call u.d1` — a LOADED record's value read, `prog:lookup-value/L` ($ld_value), whose
   qualified arm answered vr-find-str(name).
   THE FIX: $ld_value's qualified hit goes through $vl_val (appended) — for a vl: name whose Var holds the raw row its wl:
   'vfn ' wraps, that 'vfn ' (`redef-vax`'s gate); `prog:make-variadic-fn/2` ($f936) answers a 'vfn ' f of the same fixed
   count itself, since a read compiled after the redefinition is `(make-variadic-fn (lookup-value name) k)` ($sv_fix);
   `prog:make-fn-value/1` ($f614) reads through `redef-vax` too (the first list's item, kept: the image's own
   `(make-variadic-fn (make-fn-value name) k)` stays one pack under $f936).
   Prints `HOST-TEST: session checks=N pass=P fail=F`; exit 0 only
   at F = 0 and N > 0."
  (:require [vs.host :as host]
            [clojure.string :as str]))

(def declared
  [["(declare f9 f12 v2 v9 f3)"]
   ["(defn c9 [] (f9 1 2 3 4 5 6 7 8 9))"]
   ["(defn c12 [] (f12 1 2 3 4 5 6 7 8 9 10 11 12))"]
   ["(defn c3 [] (v2 1 2 3))"]
   ["(defn c2 [] (v2 1 2))"]
   ["(defn c10 [] (v2 1 2 3 4 5 6 7 8 9 10))"]
   ["(defn cv8 [] (v9 1 2 3 4 5 6 7 8))"]
   ["(defn cv11 [] (v9 1 2 3 4 5 6 7 8 9 10 11))"]
   ["(defn cf3 [] (f3 1 2 3))"]
   ["(defn run [f] (try (f) (catch Exception e (ex-message e))))"]
   ["(defn f9 [a b c d e f g h i] (+ a b c d e f g h i))"]
   ["(defn f12 [a b c d e f g h i j k l] [a i l (+ a b c d e f g h i j k l)])"]
   ["(defn v2 [a b & xs] [a b xs])"]
   ["(defn v9 [a b c d e f g h & xs] [a h xs])"]
   ["(defn f3 [a b c] (+ a b c))"]
   ["(println \"CHK\" 1 (run c9))" "45"]
   ["(println \"CHK\" 2 (run c12))" "[1 9 12 78]"]
   ["(println \"CHK\" 3 (run c3))" "[1 2 (3)]"]
   ["(println \"CHK\" 4 (run c2))" "[1 2 nil]"]
   ["(println \"CHK\" 5 (run c10))" "[1 2 (3 4 5 6 7 8 9 10)]"]
   ["(println \"CHK\" 6 (run cv8))" "[1 8 nil]"]
   ["(println \"CHK\" 7 (run cv11))" "[1 8 (9 10 11)]"]
   ["(println \"CHK\" 8 (run cf3))" "6"]
   ["(println \"CHK\" 9 (c9))" "45"]
   ["(println \"CHK\" 10 (c3))" "[1 2 (3)]"]
   ["(println \"CHK\" 11 (c10))" "[1 2 (3 4 5 6 7 8 9 10)]"]
   ["(defn d3 [] (v2 1 2 3))"]
   ["(defn d5 [] (v2 1 2 3 4 5))"]
   ["(defn d9 [] (f9 1 2 3 4 5 6 7 8 9))"]
   ["(println \"CHK\" 12 (run d3))" "[1 2 (3)]"]
   ["(println \"CHK\" 13 (run d5))" "[1 2 (3 4 5)]"]
   ["(println \"CHK\" 14 (run d9))" "45"]
   ["(println \"CHK\" 15 (apply v2 [1 2 3 4]))" "[1 2 (3 4)]"]
   ["(println \"CHK\" 16 (let [h v2] (h 1 2 3 4 5)))" "[1 2 (3 4 5)]"]
   ["(println \"CHK\" 17 ((var v2) 1 2 3))" "[1 2 (3)]"]
   ["(println \"CHK\" 18 (apply f9 (range 9)))" "36"]
   ["(defn v2 [a b & xs] [:v2b a xs])"]
   ["(println \"CHK\" 19 (run c3))" "[:v2b 1 (3)]"]
   ["(println \"CHK\" 20 (run d3))" "[:v2b 1 (3)]"]
   ["(println \"CHK\" 21 (run d5))" "[:v2b 1 (3 4 5)]"]])

(def defined
  [["(defn f9 [a b c d e f g h i] (+ a b c d e f g h i))"]
   ["(defn v2 [a b & xs] [a b xs])"]
   ["(defn v9 [a b c d e f g h & xs] [a h xs])"]
   ["(defn run [f] (try (f) (catch Exception e (ex-message e))))"]
   ["(defn c9 [] (f9 1 2 3 4 5 6 7 8 9))"]
   ["(defn c3 [] (v2 1 2 3))"]
   ["(defn c5 [] (v2 1 2 3 4 5))"]
   ["(defn c10 [] (v2 1 2 3 4 5 6 7 8 9 10))"]
   ["(defn cv11 [] (v9 1 2 3 4 5 6 7 8 9 10 11))"]
   ["(println \"CHK\" 1 (run c9))" "45"]
   ["(println \"CHK\" 2 (run c3))" "[1 2 (3)]"]
   ["(println \"CHK\" 3 (run c5))" "[1 2 (3 4 5)]"]
   ["(println \"CHK\" 4 (run c10))" "[1 2 (3 4 5 6 7 8 9 10)]"]
   ["(println \"CHK\" 5 (run cv11))" "[1 8 (9 10 11)]"]
   ["(println \"CHK\" 6 (c3))" "[1 2 (3)]"]
   ["(println \"CHK\" 7 (apply v2 [1 2 3 4]))" "[1 2 (3 4)]"]
   ["(println \"CHK\" 8 (let [h v2] (h 1 2 3 4 5)))" "[1 2 (3 4 5)]"]
   ["(println \"CHK\" 9 ((var v2) 1 2 3))" "[1 2 (3)]"]])

(def linked
  [["(defn t1 [] (vs.core/vs-disj #{1 2 3} 1 2))"]
   ["(defn t3 [] (vs.core/vs-disj #{1 2 3} 1))"]
   ["(defn h0 [] (let [h vs.core/vs-disj] (h #{1 2} 7 8)))"]
   ["(println \"CHK\" 1 (t1))" "#{3}"]
   ["(println \"CHK\" 5 (t3))" "#{2 3}"]
   ["(ns vs.core)"]
   ["(defn vs-disj [coll & ks] [:new (count coll) ks])"]
   ["(ns user)"]
   ["(defn run [f] (try (f) (catch Exception e (ex-message e))))"]
   ["(println \"CHK\" 2 (run user/t1))" "[:new 3 (1 2)]"]
   ["(defn t2 [] (vs.core/vs-disj #{1 2 3} 1 2))"]
   ["(println \"CHK\" 3 (run t2))" "[:new 3 (1 2)]"]
   ["(println \"CHK\" 4 (apply vs.core/vs-disj #{1} [5 6]))" "[:new 1 (5 6)]"]
   ["(println \"CHK\" 6 (run user/t3))" "[:new 3 (1)]"]
   ["(println \"CHK\" 7 (run user/h0))" "[:new 2 (7 8)]"]])

;; a linked rest defn redefined, called by its LINKED caller: vs.macros/readFusionFlags (the image's own body, compiled
;; by a file mint with the def-index's va: marks) calls `(-obj)` packed — its record: `i32.const 0 · call r.bn ·
;; global.get "seq-rest" · call u.d1 · global.get "vs.macros/-obj" · call u.d1` — through THE LINK's :redef route
(def linked-callers
  [["(ns vs.macros)"]
   ["(defn- -obj [& kvs] [:seen kvs])"]
   ["(ns user)"]
   ["(println \"CHK\" 1 (pr-str (vs.macros/readFusionFlags nil)))" "[:seen nil]"]])

(def installed
  [["(defn u1 [] (java.util.Arrays/asList 1 2 3))"]
   ["(println \"CHK\" 1 (some? (u1)))" "true"]
   ["(ns java.util.Arrays)"]
   ["(defn asList [& xs] [:al xs])"]
   ["(ns user)"]
   ["(println \"CHK\" 2 (user/u1))" "[:al (1 2 3)]"]])

(defn- chk-lines
  "{n answer} from the `CHK <n> <answer>` lines of a session's stdout"
  [out]
  (reduce (fn [m l]
            (if (str/starts-with? l "CHK ")
              (let [t (subs l 4) i (str/index-of t " ")]
                (if i (assoc m (subs t 0 i) (subs t (inc i))) m))
              m))
          {} (str/split-lines (or out ""))))

;; one request of the session's own seam: `<op> <id> <n>\n` + n bytes (every form here is ASCII: n is its length)
(defn- req [op id text] (str op " " id " " (count text) "\n" text))

(defn- session
  "one THE SESSION over `ops` ([op text] pairs, then `quit`) in `work` -> {n answer}"
  [embed img work ops]
  (let [in (str (apply str (map-indexed (fn [i [op t]] (req op (inc i) t)) ops)) (req "quit" (inc (count ops)) ""))
        r (host/proc-run [embed "--exec-load" "abi" "--dir" (str work "::/") img "session" "exec" "lazy" "print" "x.vs"]
                         {:in :text :in-text in :out :capture :err :null})]
    (chk-lines (:out r))))

(defn- score [label got reqs]
  (let [want (keep (fn [[r a]] (when a [(second (re-find #"\"CHK\" (\d+) " r)) a])) reqs)]
    (reduce (fn [[n p] [k a]]
              (let [g (get got k)]
                (if (= g a)
                  [(inc n) (inc p)]
                  (do (println (str "FAIL " label " " k ": want " a " · got " (if (nil? g) "(no answer)" g)))
                      [(inc n) p]))))
            [0 0] want)))

(defn- scenario [embed img work label reqs bundle]
  (let [w (str work "/" label)]
    (host/proc-run ["mkdir" "-p" w] {:in :null})
    (when bundle (host/proc-run ["cp" bundle (str w "/b.vsrb")] {:in :null}))
    (score label (session embed img w (concat (when bundle [["inst" "b.vsrb"]]) (map (fn [[f]] ["eval" f]) reqs))) reqs)))

(let [[embed img work bundle] *command-line-args*
      rs (concat [(scenario embed img work "declared" declared nil)
                  (scenario embed img work "defined" defined nil)
                  (scenario embed img work "linked" linked nil)
                  (scenario embed img work "linked-callers" linked-callers nil)]
                 (when bundle [(scenario embed img work "installed" installed bundle)]))
      n (reduce + (map first rs)) p (reduce + (map second rs))]
  (println (str "HOST-TEST: session checks=" n " pass=" p " fail=" (- n p)))
  (System/exit (if (and (> n 0) (= n p)) 0 1)))
