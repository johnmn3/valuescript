(ns vs.repl.embed
  "vs.repl.embed — the REPL a program carries when it is compiled with it: `vs compile --repl` (or VS_REPL=1, or a
   program whose ns form carries ^{:vs/repl true}); `--no-repl` / VS_REPL=0 compiles the same source without it, the
   deploy's removal switch (UP1 C2; the ruling, 2026-10-06: static artifacts don't eval, REPL artifacts do —
   vs/scripts/vs-wasm-leg, THE REPL MODE).

   The launcher composes this namespace after the program's libraries and calls `start!` before the program's first
   form, which installs the REPL's runtime compiler (vs.repl.session/runtime-compiler) under the \" vs-repl\" var that
   vs.core's eval, load-string, load-file, macroexpand-1, macroexpand and in-ns call (core.vs prog-h-repl): a form the
   program builds at run time is read by the compiler's reader, analyzed by its analyzer and run by the REPL's
   evaluator, in the program's own instance and namespace. The program's top-level defs are readable from it by name
   (vs.repl.eval program-vars) and a def it evaluates is written where the program's code reads its vars (the var
   registry). The session has no output cap: what an evaluation prints is the program's output.

   `(repl-if-asked!)`, which `vs compile` appends to the program, starts an interactive REPL after the program's own
   forms when the module runs with VS_REPL_ATTACH=1 — clojure.main's `-r` after its `-i`: complete forms read from
   stdin, each evaluated in the session the program's evaluations used, its value or error printed; `:quit` or the end
   of input ends it.

   The Java model a compiled program reaches through its own spellings is composed here for every evaluation (L15
   C6/C8/C11/C14): the analyzer lowers `(.toUpperCase s)`, `(type x)`, `(class x)`, `(C. …)`, `(slurp f :encoding …)` to
   vs.interop's invoke / type-of / class-of / construct / -slurp / -spit, and a form the program builds at run time is
   not read by the launcher's Java scan — so vs.interop, clojure.java.io (its -slurp / -spit), and the String and Date
   classes are always loaded beside the engine.

   vs.fetch is loaded beside it too (L15 C25): the fetch alias at the REPL is vs.fetch/fetch (vs.repl.vocab/js-aliases),
   and a form typed or built at run time is not read by the launcher's alias scan. Over a builder whose link still lets
   a `vs.` namespace's def take a bare core name program-wide (vs.fetch defines VSv1's `get`; boot.vs $lk_nameeq before
   L15 round 3) the launcher leaves it out (vs-wasm-leg link_core_first) and the REPL answers `Unable to resolve
   symbol: vs.fetch/fetch` — MEASURED there: composing it tripped every REPL program at load, `RUN-TRIP form 152 …
   ClassCastException \"java.io.IOException\"`." {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.interop]
            [clojure.java.io]
            [java.lang.String]
            [java.util.Date]
            [vs.fetch]
            [vs.repl.eval :as ev]
            [vs.repl.read :as rd]
            [vs.repl.session :as rs]
            [vs.term.io :as io]))

(defn start!
  "installs the runtime compiler. ns-form: the program's ns form as data (nil: the program is in user), its context
   made without loading what it requires (the program carries its libraries compiled); defs: the program's top-level
   defs as the launcher read them, [\"ns/name\" \"value\"|\"fn\" …] — each namespace they name counts as loaded"
  [ns-form defs fnvals]
  ;; fnvals: ["ns/name" <the fn, referred by symbol in compiled code> …] for the program's rest-param fn definitions
  ;; (vs-wasm-leg program_defs, "fnv"): the value the REPL calls, in place of the Var's by-name one
  (loop [i 0]
    (when (< (inc i) (count fnvals))
      (swap! ev/program-fns assoc (nth fnvals i) (nth fnvals (inc i)))
      (recur (+ i 2))))
  (rs/install! (rs/project-classpath))
  (reset! ev/mirror-defs? true)
  (let [nm (if (nil? ns-form) "user" (rs/adopt-ns! ns-form))]
    (loop [i 0]
      (when (< (inc i) (count defs))
        (let [qn (nth defs i)
              sp (ev/split-name qn)
              nsp (nth sp 0)]
          (when nsp
            (swap! ev/program-vars assoc qn (if (or (= "fn" (nth defs (inc i))) (= "fnv" (nth defs (inc i)))) :fn :value))
            (swap! rs/loaded conj nsp)
            (vs.analyzer-scope/nsc-add-def! (rs/nsc-for nsp) (nth sp 1))))
        (recur (+ i 2))))
    (reset! ev/ctx (assoc (rs/new-session) :output-limit nil :ns nm))
    nil))

;; ── the attached REPL ───────────────────────────────────────────────────────────────────────────────────────

(defn- prompt [] (str (ev/current-ns) "=> "))

(defn- incomplete?
  "does text end inside a form (the REPL's reader check answers EOF), so another line is wanted"
  [text]
  (let [why (rd/check text)]
    (and (string? why) (str/starts-with? why "EOF"))))

(defn- eval-lines! [text]
  (let [[s2 results] (rs/eval-input (assoc @ev/ctx :output-limit nil) "embed" text (fn [s] (io/write! s)))]
    (reset! ev/ctx s2)
    (doseq [r results] (io/write! (str (if (:error r) (:error r) (:printed r)) "\n")))))

(defn repl!
  "reads complete forms from stdin until the end of input or :quit, evaluating each in the program's session"
  []
  (let [tty? (io/tty? 0)]
    (loop [acc nil]
      (when tty? (io/write! (if (nil? acc) (prompt) "  .. ")))
      (let [line (io/next-line)]
        (if (nil? line)
          (when (and (some? acc) (not (str/blank? acc))) (eval-lines! acc))
          (let [input (if (nil? acc) line (str acc "\n" line))]
            (cond
              (contains? #{":quit" ":exit" ":q"} (str/trim input)) nil
              (incomplete? input) (recur input)
              :else (do (when-not (str/blank? input) (eval-lines! input)) (recur nil)))))))))

(defn repl-if-asked!
  "the attached REPL, when VS_REPL_ATTACH=1"
  []
  (when (= "1" (io/getenv "VS_REPL_ATTACH")) (repl!))
  nil)
