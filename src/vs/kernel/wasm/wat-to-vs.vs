;; wat-to-vs.vs — convert a kernel .wat file to a canonical .vs source.
;;
;; Usage (from vs/, paths relative to it):
;;   vs compile src/vs/kernel/wasm/wat-to-vs.vs -o wat-to-vs.wasm
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y \
;;     -W max-wasm-stack=67108864 --dir .::/ wat-to-vs.wasm <input.wat> <output.vs>
;;
;; Derives the output namespace from `<output.vs>`'s path relative to
;; the search root: `src/vs/kernel/wasm/eval.vs` → `vs.kernel.wasm.eval`,
;; so `(require 'vs.kernel.wasm.eval)` from the project root loads it.
;; The .vs file exports `module-form` — a quoted (wasm/module …) DSL form
;; ready to hand to `vs.wasm.transpile/vs-to-wat`.

(ns vs.tool.wat-to-vs {:vs/lang true}
  (:require [vs.wasm.parse :as p]
            [clojure.string :as str]))

(def input (first *command-line-args*))
(def output (second *command-line-args*))

(defn- pp-form [form]
  (cond
    (and (seq? form)
         (or (= 'wasm/defn (first form)) (= 'wasm/defn- (first form))))
    (let [head (first form)
          fname (nth form 1)
          maybe-opts (nth form 2 nil)
          has-opts? (map? maybe-opts)
          opts (when has-opts? maybe-opts)
          params (nth form (if has-opts? 3 2))
          body (drop (if has-opts? 4 3) form)
          decl-line (if has-opts?
                      (str "(" head " " fname " " (pr-str opts) " " (pr-str params))
                      (str "(" head " " fname " " (pr-str params)))]
      (if (empty? body)
        (str decl-line ")")
        (str decl-line "\n"
             (str/join "\n"
               (map (fn [b] (str "    " (pr-str b))) body))
             ")")))
    :else
    (pr-str form)))

(defn- ns-from-output [path]
  ;; Strip the `src/` search-root prefix if present, drop the `.vs`
  ;; extension, swap `/` for `.`. `src/vs/kernel/wasm/eval.vs` →
  ;; `vs.kernel.wasm.eval`.
  (let [no-src (if (str/starts-with? path "src/")
                 (subs path 4)
                 path)
        no-ext (if (str/ends-with? no-src ".vs")
                 (subs no-src 0 (- (count no-src) 3))
                 no-src)]
    (str/replace no-ext "/" ".")))

(def src (slurp input))
(def dsl (p/wat->vs-raw src))   ;; raw: keeps the wasm/ prefixes and every fn
(def top-forms (rest dsl))
(def ns-name (ns-from-output output))

(def text
  (str ";; Auto-generated from " input ". Do not edit by hand.\n"
       ";; Regenerate: run wat-to-vs.vs (its header has the commands) on "
       input " " output "\n\n"
       "(ns " ns-name ")\n\n"
       "(def module-form\n"
       "  '(wasm/module\n"
       (str/join "\n\n"
         (map (fn [f] (str "     " (pp-form f))) top-forms))
       "))\n"))

(spit output text)
(println "wrote" output "ns:" ns-name)
