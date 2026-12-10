;; src_eval.vs — `vs src! --eval` and `vs src! update-in` (ns vs.src-eval): the REPL's evaluator (vs.repl.session —
;; the compiler's reader and analyzer, an interpreter over them) with the runtime-bound src API installed, as
;; installSrcApi bound src / src-defs / src-raw / src! on a runtime and src_cmd.js evaluated against it.
;;
;; Its own program (vs/scripts/src-eval.vs): the evaluator links over the builder (the compiler's namespaces), which
;; the core-linked `vs src` program does not carry — the launcher runs this one only for --eval and update-in.
(ns vs.src-eval {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.repl.session :as rs]
            [vs.repl.eval :as ev]
            [vs.src-api :as api]))

(defn- -last-nl
  "the byte index of the last newline of s, or -1 (the output is bytes: .slice cuts it there)"
  [s]
  (loop [i (dec (.-length s))] (cond (< i 0) -1 (= 10 (.charCodeAt s i)) i :else (recur (dec i)))))

(defn -vocab!
  "the evaluator's vocabulary, installed once — never over one a host installed (the nREPL engine's, with its
   classpath) — with the project's classpath (VS_REPL_PATH, then deps.edn :paths under the working directory): a
   buffer's requires load from there (their files, not their buffers)"
  []
  (if (empty? @ev/vocab) (rs/install! (rs/project-classpath)) nil))

(defn -session
  "a fresh REPL session with no output cap (a pr-str the REPL caps at *output-limit* would cut a printed value)"
  []
  (assoc (rs/new-session) :output-limit nil))

(defn -eval-forms
  "evaluates text in a fresh session; out-fn sees its output -> the results (vs.repl.session/eval-input's)"
  [text out-fn]
  (nth (rs/eval-input (-session) "vs-src" text out-fn) 1))

(defn install-src-api!
  "binds src, src-defs, src-raw and src! over registry reg — and the buffer's src-save!, src-revert!, src-dirty and
   src-eval — as vars of the user namespace, known to every namespace's context (vs.repl.eval/host-names), as
   installSrcApi bound them on a runtime. src! edits a file's buffer (vs.src-api THE BUFFER); (src-eval 'ns/name &
   path) evaluates that def of the buffer, after its ns form, in this instance (load-string), (src-eval 'ns) the whole
   buffer; (src-save! 'ns) writes the buffer to the file, then, given one, calls on-save with the file and its text (the
   nREPL host evaluates it into the instance when VS_SRC_EVAL_ON_SAVE is set)"
  ([reg] (install-src-api! reg nil))
  ([reg on-save]
  (-vocab!)
  (let [opts {:pr-str (get @ev/vocab "pr-str") :read-string (get @ev/vocab "read-string")}
        load-string (get @ev/vocab "load-string")
        fns [["src" (fn [& args] (api/src reg args))]
             ["src-defs" (fn [nsn] (api/src-defs reg nsn))]
             ["src-raw" (fn [& args] (api/src-raw reg args))]
             ["src!" (fn [& args] (api/src! reg opts args))]
             ["src-save!" (fn [& args]
                            (let [r (api/src-save! reg args)]
                              (if (and (:saved? r) (not (nil? on-save)))
                                (on-save (:file r) (api/entry-source reg (api/key-of-file reg (:file r))))
                                nil)
                              r))]
             ["src-revert!" (fn [& args] (api/src-revert! reg args))]
             ["src-dirty" (fn [] (api/src-dirty reg))]
             ["src-eval" (fn [& args] (load-string (api/src-eval-text reg args)))]]]
    (rs/nsc-for "user")
    (doseq [[n f] fns]
      (swap! ev/globals assoc (str "user/" n) f)
      (swap! ev/host-names (fn [v] (if (some (fn [x] (= x n)) v) v (conj v n))))
      (doseq [[_ c] @rs/namespaces] (vs.analyzer-scope/nsc-add-def! c n)))
    nil)))

(defn eval-expr
  "--eval: evaluates expr with the src API over reg, its output to ctx's :out line by line; nil when every form
   evaluated, else the first error's text"
  [reg ctx expr]
  (install-src-api! reg)
  (let [buf (atom "")
        out (fn [t]
              (let [s (str @buf t)
                    i (-last-nl s)]
                (if (< i 0)
                  (reset! buf s)
                  (do (doseq [l (str/split (.slice s 0 i) #"\n" -1)] ((:out ctx) l))
                      (reset! buf (.slice s (inc i)))))))
        rs1 (-eval-forms expr out)]
    (if (= @buf "") nil ((:out ctx) @buf))
    (some (fn [r] (if (:error r) (:error r) nil)) rs1)))

(defn update-in-text
  "update-in's value transform (runUpdateInCli): (fn-src (read-string text)) printed with pr-str, evaluated by the
   REPL evaluator; throws with the evaluation's error"
  [text fn-src]
  (-vocab!)
  (let [rs1 (-eval-forms (str "(pr-str (" fn-src " (read-string " (pr-str text) ")))") (fn [t] nil))
        bad (some (fn [r] (if (:error r) r nil)) rs1)]
    (if (not (nil? bad))
      (throw (ex-info (:error bad) {}))
      (let [v (:value (last rs1))]
        (if (string? v) v (throw (ex-info "driver did not produce a string" {})))))))

(defn eval-text
  "vs src! eval (and save under VS_SRC_EVAL_ON_SAVE): every form of text evaluated in a fresh session, its output to
   ctx's :out line by line -> {:value <the last form's value, printed>} or {:error <the first error's text>}. at?
   (eval of the form at point: text is the buffer, then the form): only the last form's error is the evaluation's —
   the buffer's forms that fail are counted, {:value … :skipped <n> :skipped-error <the first one's text>}, as an
   editor's eval of a form needs only the forms it uses"
  ([ctx text] (eval-text ctx text false))
  ([ctx text at?]
  (-vocab!)
  (let [buf (atom "")
        out (fn [t]
              (let [s (str @buf t)
                    i (-last-nl s)]
                (if (< i 0)
                  (reset! buf s)
                  (do (doseq [l (str/split (.slice s 0 i) #"\n" -1)] ((:out ctx) l))
                      (reset! buf (.slice s (inc i)))))))
        rs1 (-eval-forms text out)]
    (if (= @buf "") nil ((:out ctx) @buf))
    (if (and at? (not (empty? rs1)))
      (let [r (last rs1)
            skipped (filter (fn [r] (:error r)) (butlast rs1))]
        (if (:error r)
          {:error (:error r)}
          {:value (:printed r) :skipped (count skipped)
           :skipped-error (if (empty? skipped) nil (:error (first skipped)))}))
      (let [bad (some (fn [r] (if (:error r) r nil)) rs1)]
        (if (nil? bad)
          {:value (if (empty? rs1) nil (:printed (last rs1)))}
          {:error (:error bad)}))))))

(defn evaluator
  "the context's :eval for vs.src-cmd"
  []
  {:eval-expr eval-expr :update-in update-in-text :eval-text eval-text})
