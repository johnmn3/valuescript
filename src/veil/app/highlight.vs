(ns veil.app.highlight
  "Syntax highlighting tokenizer for the Veil code editor.

   Provides regex-based tokenization for Clojure/ValueScript and JavaScript/TypeScript.
   Each tokenizer takes a line of text and returns a vector of token maps:
     {:text \"...\" :type :keyword/:string/:comment/:number/:special/:paren/:symbol/:operator}

   Phase 19 of the Veil code editor."
  (:require [clojure.string :as str]))

;; ── Language detection ───────────────────────────────────────────

(defn detect-language
  "Detect the language of a file based on its extension.
   Returns :clojure or :javascript."
  [file-path]
  (if (nil? file-path)
    :clojure
    (let [ext (last (str/split file-path #"\." -1))]
      (case ext
        "vs"  :clojure
        "clj"  :clojure
        "cljs" :clojure
        "cljc" :clojure
        "edn"  :clojure
        "js"   :javascript
        "ts"   :javascript
        "mjs"  :javascript
        "cjs"  :javascript
        "jsx"  :javascript
        "tsx"  :javascript
        :clojure))))

;; ── Clojure special forms ────────────────────────────────────────

(def ^:private clj-specials
  #{"def" "defn" "defn-" "defmacro" "defmulti" "defmethod" "defonce"
    "defprotocol" "defrecord" "deftype" "deftest"
    "fn" "let" "loop" "recur" "do" "if" "when" "cond" "case"
    "ns" "require" "import" "use" "refer"
    "try" "catch" "finally" "throw"
    "quote" "var" "set!" "new" "monitor-enter" "monitor-exit"
    "for" "doseq" "dotimes" "while"
    "and" "or" "not" "nil?" "some?" "true?" "false?"
    "atom" "deref" "swap!" "reset!" "compare-and-set!"
    "assoc" "dissoc" "get" "get-in" "assoc-in" "update" "update-in"
    "conj" "into" "concat" "map" "filter" "reduce" "apply"
    "first" "rest" "next" "last" "nth" "count"
    "str" "println" "prn" "pr-str"
    "testing" "is" "are"
    "->>" "->" "as->"})

;; ── Clojure tokenizer ────────────────────────────────────────────

(defn tokenize-clj
  "Tokenize a single line of Clojure/ValueScript source code.
   Returns a vector of {:text \"...\" :type <keyword>} maps.

   Token types: :keyword :string :comment :number :special :paren :symbol :operator"
  [line-text]
  (let [len (.-length line-text)]
    (if (= 0 len)
      []
      (loop [pos 0 tokens []]
        (if (>= pos len)
          tokens
          (let [ch (vs.core/byte-subs line-text pos (inc pos))]
            (cond
              ;; Comment — rest of line
              (= ";" ch)
              (conj tokens {:text (vs.core/byte-subs line-text pos) :type :comment})

              ;; String literal
              (= "\"" ch)
              (let [end (loop [i (inc pos) escaped false]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (cond
                                escaped (recur (inc i) false)
                                (= "\\" c) (recur (inc i) true)
                                (= "\"" c) (inc i)
                                :else (recur (inc i) false)))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :string})))

              ;; Keyword (starting with :)
              (= ":" ch)
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (if (or (= " " c) (= ")" c) (= "]" c) (= "}" c)
                                      (= "(" c) (= "[" c) (= "{" c)
                                      (= "," c) (= "\n" c) (= "\t" c))
                                i
                                (recur (inc i))))))]
                (if (> end (inc pos))
                  (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :keyword}))
                  (recur (inc pos) (conj tokens {:text ":" :type :symbol}))))

              ;; Parens and brackets
              (or (= "(" ch) (= ")" ch)
                  (= "[" ch) (= "]" ch)
                  (= "{" ch) (= "}" ch))
              (recur (inc pos) (conj tokens {:text ch :type :paren}))

              ;; Whitespace — preserve as symbol (unstyled)
              (or (= " " ch) (= "\t" ch))
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (if (or (= " " c) (= "\t" c))
                                (recur (inc i))
                                i))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :symbol})))

              ;; Number (starts with digit, or negative number)
              (or (and (>= (.charCodeAt ch 0) 48) (<= (.charCodeAt ch 0) 57))
                  (and (= "-" ch) (< (inc pos) len)
                       (let [nc (.charCodeAt (vs.core/byte-subs line-text (inc pos) (+ pos 2)) 0)]
                         (and (>= nc 48) (<= nc 57)))))
              (let [end (loop [i (inc pos) has-dot false]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))
                                  cc (.charCodeAt c 0)]
                              (cond
                                (and (>= cc 48) (<= cc 57)) (recur (inc i) has-dot)
                                (and (= "." c) (not has-dot)) (recur (inc i) true)
                                :else i))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :number})))

              ;; Thread macros and other operators
              (and (or (= "-" ch) (= ">" ch))
                   (< (inc pos) len)
                   (let [nc (vs.core/byte-subs line-text (inc pos) (+ pos 2))]
                     (or (= ">" nc) (= ">" ch))))
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (if (or (= ">" c) (= "-" c))
                                (recur (inc i))
                                i))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :operator})))

              ;; Hash dispatch (#)
              (= "#" ch)
              (recur (inc pos) (conj tokens {:text ch :type :paren}))

              ;; Quote, unquote, deref
              (or (= "'" ch) (= "`" ch) (= "~" ch) (= "@" ch) (= "^" ch))
              (recur (inc pos) (conj tokens {:text ch :type :operator}))

              ;; Symbol / identifier
              :else
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (if (or (= " " c) (= "\t" c)
                                      (= "(" c) (= ")" c)
                                      (= "[" c) (= "]" c)
                                      (= "{" c) (= "}" c)
                                      (= "\"" c) (= ";" c)
                                      (= "," c) (= "\n" c))
                                i
                                (recur (inc i))))))
                    text (vs.core/byte-subs line-text pos end)
                    typ (if (contains? clj-specials text) :special :symbol)]
                (recur end (conj tokens {:text text :type typ}))))))))))

;; ── JavaScript special forms ─────────────────────────────────────

(def ^:private js-specials
  #{"const" "let" "var" "function" "return" "if" "else" "for" "while"
    "do" "switch" "case" "break" "continue" "default"
    "class" "extends" "new" "this" "super"
    "import" "export" "from" "as" "default"
    "try" "catch" "finally" "throw"
    "async" "await" "yield"
    "typeof" "instanceof" "in" "of" "delete" "void"
    "true" "false" "null" "undefined" "NaN" "Infinity"})

;; ── JavaScript tokenizer ─────────────────────────────────────────

(defn tokenize-js
  "Tokenize a single line of JavaScript/TypeScript source code.
   Returns a vector of {:text \"...\" :type <keyword>} maps.

   Token types: :keyword :string :comment :number :special :paren :symbol :operator"
  [line-text]
  (let [len (.-length line-text)]
    (if (= 0 len)
      []
      (loop [pos 0 tokens []]
        (if (>= pos len)
          tokens
          (let [ch (vs.core/byte-subs line-text pos (inc pos))]
            (cond
              ;; Line comment (//)
              (and (= "/" ch) (< (inc pos) len)
                   (= "/" (vs.core/byte-subs line-text (inc pos) (+ pos 2))))
              (conj tokens {:text (vs.core/byte-subs line-text pos) :type :comment})

              ;; Block comment start (/* — treat rest of line as comment for simplicity)
              (and (= "/" ch) (< (inc pos) len)
                   (= "*" (vs.core/byte-subs line-text (inc pos) (+ pos 2))))
              (conj tokens {:text (vs.core/byte-subs line-text pos) :type :comment})

              ;; Double-quoted string
              (= "\"" ch)
              (let [end (loop [i (inc pos) escaped false]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (cond
                                escaped (recur (inc i) false)
                                (= "\\" c) (recur (inc i) true)
                                (= "\"" c) (inc i)
                                :else (recur (inc i) false)))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :string})))

              ;; Single-quoted string
              (= "'" ch)
              (let [end (loop [i (inc pos) escaped false]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (cond
                                escaped (recur (inc i) false)
                                (= "\\" c) (recur (inc i) true)
                                (= "'" c) (inc i)
                                :else (recur (inc i) false)))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :string})))

              ;; Template literal (backtick)
              (= "`" ch)
              (let [end (loop [i (inc pos) escaped false]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (cond
                                escaped (recur (inc i) false)
                                (= "\\" c) (recur (inc i) true)
                                (= "`" c) (inc i)
                                :else (recur (inc i) false)))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :string})))

              ;; Number
              (and (>= (.charCodeAt ch 0) 48) (<= (.charCodeAt ch 0) 57))
              (let [end (loop [i (inc pos) has-dot false]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))
                                  cc (.charCodeAt c 0)]
                              (cond
                                (and (>= cc 48) (<= cc 57)) (recur (inc i) has-dot)
                                (and (= "." c) (not has-dot)) (recur (inc i) true)
                                (or (= "x" c) (= "X" c) (= "b" c) (= "B" c)
                                    (= "o" c) (= "O" c) (= "e" c) (= "E" c)
                                    (= "n" c))
                                  (recur (inc i) has-dot)
                                (and (>= cc 97) (<= cc 102)) (recur (inc i) has-dot) ;; a-f hex
                                (and (>= cc 65) (<= cc 70)) (recur (inc i) has-dot)  ;; A-F hex
                                :else i))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :number})))

              ;; Parens and brackets
              (or (= "(" ch) (= ")" ch)
                  (= "[" ch) (= "]" ch)
                  (= "{" ch) (= "}" ch))
              (recur (inc pos) (conj tokens {:text ch :type :paren}))

              ;; Whitespace
              (or (= " " ch) (= "\t" ch))
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (if (or (= " " c) (= "\t" c))
                                (recur (inc i))
                                i))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :symbol})))

              ;; Operators
              (or (= "=" ch) (= "!" ch) (= "<" ch) (= ">" ch)
                  (= "+" ch) (= "-" ch) (= "*" ch) (= "/" ch)
                  (= "%" ch) (= "&" ch) (= "|" ch) (= "^" ch)
                  (= "~" ch) (= "?" ch) (= ":" ch))
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))]
                              (if (or (= "=" c) (= "!" c) (= "<" c) (= ">" c)
                                      (= "+" c) (= "-" c) (= "*" c) (= "/" c)
                                      (= "%" c) (= "&" c) (= "|" c) (= "^" c)
                                      (= "?" c))
                                (recur (inc i))
                                i))))]
                (recur end (conj tokens {:text (vs.core/byte-subs line-text pos end) :type :operator})))

              ;; Semicolon, comma, dot
              (or (= ";" ch) (= "," ch) (= "." ch))
              (recur (inc pos) (conj tokens {:text ch :type :symbol}))

              ;; Identifier / keyword
              :else
              (let [end (loop [i (inc pos)]
                          (if (>= i len)
                            i
                            (let [c (vs.core/byte-subs line-text i (inc i))
                                  cc (.charCodeAt c 0)]
                              (if (or (and (>= cc 97) (<= cc 122))   ;; a-z
                                      (and (>= cc 65) (<= cc 90))    ;; A-Z
                                      (and (>= cc 48) (<= cc 57))    ;; 0-9
                                      (= "_" c) (= "$" c))
                                (recur (inc i))
                                i))))
                    text (vs.core/byte-subs line-text pos end)
                    typ (if (contains? js-specials text) :special :symbol)]
                (recur end (conj tokens {:text text :type typ}))))))))))
