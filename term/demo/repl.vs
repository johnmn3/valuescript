(ns vs-term-demo
  "The terminal layer's demo loop: read a line with full editing -> respond -> print, on whatever host runs it.

     vs/bin/vs compile vs/term/demo/repl.vs -o repl.wasm
     vs/term/hosts/wasmtime/vs-term repl.wasm          # a terminal: the line editor (raw mode, byte pump)
     printf '(+ 1\\n 2)\\n' | vs/term/hosts/wasmtime/vs-term repl.wasm     # a pipe: plain lines, no escapes

   The response is an ECHO of the accepted input (its text quoted, so a multi-line form shows its newlines),
   not an evaluation: a linked program carries no compiler (evaluation needs the builder), a per-line `vs -e` would
   need process spawning, which WASI does not have, and would move the session to the host. The real eval loop is
   the REPL project's (vs/term/SCOPE-DECISIONS.md, the demo's eval). Commands: :help :size :history :quit.

   The input is grouped into complete forms the same way in every mode (vs.term.lineedit/balanced?): in raw mode by
   the editor's Enter, in plain mode by joining lines — so a piped script and a typed session see the same inputs."
  (:require [vs.term.io :as io]
            [vs.term.lineedit :as le]
            [clojure.string :as str]))

(def esc (vs.core/byte 27))

;; the completion seam's stub: a fixed word list (the VS-var source is the REPL project's)
(def core-words
  ["and" "apply" "assoc" "assoc-in" "atom" "butlast" "case" "comp" "concat" "cond" "conj" "cons" "count" "dec"
   "def" "defn" "defmacro" "deref" "dissoc" "do" "doseq" "dotimes" "drop" "empty?" "every?" "filter" "first" "fn"
   "for" "get" "get-in" "identity" "if" "if-let" "inc" "interpose" "into" "keys" "keyword" "last" "let" "letfn"
   "list" "loop" "map" "mapcat" "mapv" "max" "merge" "min" "nil?" "not" "nth" "or" "partial" "partition" "pr-str"
   "println" "quot" "range" "recur" "reduce" "reductions" "repeat" "reset!" "rest" "reverse" "second" "seq" "some"
   "sort" "sort-by" "str" "subs" "swap!" "take" "take-while" "update" "update-in" "vals" "vec" "vector" "when"
   "when-let" "zipmap"])

(defn complete
  [prefix]
  (if (= 0 (count prefix)) [] (filter (fn [w] (str/starts-with? w prefix)) core-words)))

(def help
  (str "the VS terminal layer demo — the input is echoed, not evaluated\n"
       "  keys: arrows, Home/End, C-a C-e C-b C-f, M-b M-f, C-w M-Backspace M-d C-k C-u C-y C-t,\n"
       "        Up/Down (lines, then history), C-p C-n, Tab (completion), M-Enter (newline), C-l, C-c, C-d\n"
       "  :size  the terminal size the host reported    :history  this session's history    :quit"))

(defn quote-text
  "the input as a double-quoted literal, \\ \" and newline escaped — byte by byte, because `pr-str` would print a
   `:`-led string as the keyword it is in VS"
  [s]
  (loop [i 0 out ["\""]]
    (if (>= i (.-length s))                             ;; byte by byte: .-length / .substring (count / subs read chars, UP1 A1)
      (apply bytes (conj out "\""))
      (let [b (.charCodeAt s i)]
        (recur (inc i) (conj out (cond (= b 92) "\\\\" (= b 34) "\\\"" (= b 10) "\\n" :else (.substring s i (inc i)))))))))

(defn respond
  "the answer to one complete input: a string to print, or :quit"
  [input rows cols history]
  (let [t (str/trim input)]
    (cond
      (= t "") nil
      (or (= t ":quit") (= t ":exit")) :quit
      (= t ":help") help
      (= t ":size") (if (nil? rows) "no terminal: plain mode" (str rows " rows x " cols " columns"))
      (= t ":history") (if (= 0 (count history)) "(no history)"
                           (str/join "\n" (map (fn [i] (str "  " (inc i) "  " (quote-text (nth history i))))
                                               (range (count history)))))
      :else (str "echo: " (quote-text input)))))

(defn raw-loop
  "the editor session: the host keeps the contract (raw input, byte pump, in-band size)"
  []
  (let [[rows cols] (io/size)
        host {:read (fn [] (io/read-chunk)) :write io/write!}]
    (io/write! (str "VS terminal layer demo — " esc "[1m:help" esc "[0m for keys, C-d to leave\n"))
    (loop [ed (le/make-editor {:prompt (str esc "[1;32mvs=>" esc "[0m ") :prompt2 "  .. "
                               :complete complete :rows rows :cols cols})]
      (let [[ed kind r] (le/read-line! ed host)]
        (cond
          (= kind :eof) (io/write! "bye\n")
          (= kind :interrupt) (recur ed)
          :else (let [out (respond r (:rows ed) (:cols ed) (:history ed))]
                  (cond (= out :quit) (io/write! "bye\n")
                        (nil? out) (recur ed)
                        :else (do (io/write! (str out "\n")) (recur ed)))))))))

(defn plain-loop
  "no editor: complete inputs from plain lines; a prompt only on a cooked terminal, never an escape sequence"
  [prompt?]
  (loop [acc nil history []]
    (when prompt? (io/write! (if (nil? acc) "vs=> " "  .. ")))
    (let [line (io/next-line)]
      (if (nil? line)
        (when (some? acc) (let [out (respond acc nil nil history)] (when (string? out) (io/write! (str out "\n")))))
        (let [input (if (nil? acc) line (str acc "\n" line))]
          (if (le/balanced? input)
            (let [out (respond input nil nil history)
                  history (if (str/blank? input) history (conj history input))]
              (cond (= out :quit) nil
                    (nil? out) (recur nil history)
                    :else (do (io/write! (str out "\n")) (recur nil history))))
            (recur input history)))))))

(case (io/mode)
  :raw (raw-loop)
  :tty (plain-loop true)
  (plain-loop false))
