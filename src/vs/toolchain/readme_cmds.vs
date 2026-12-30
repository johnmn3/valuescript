(ns vs.toolchain.readme-cmds
  "The README command reader for the example projects (R6, docs/examples/): every ```console block of a README is a list of
   steps, read here and run by toolchain/check-examples.vs, so a README's commands are the test's commands.

   A block's step is a `$ ` line — the command — then the lines up to the next `$ ` line or the fence — its expected
   stdout. A command:
     · `cd <dir>` and `export NAME=value` are directives (the runner changes its directory / environment);
     · leading NAME=value words are that command's own environment;
     · a word starting with # ends it; a comment `# exit N` is the expected exit code (default 0);
     · a comment `# refused <text>` expects a refusal: the step holds when the command exits non-zero and <text> is
       in its stdout or its stderr (the exit code and the expected-stdout lines are not compared);
     · words split on blanks; '…' and \"…\" group; $NAME and ${NAME} expand outside single quotes.
   Expected stdout: none written = not compared; else line for line (trailing blanks ignored), where a line `...`
   matches any number of lines."
  (:require [clojure.string :as str]))

(defn- blank-char? [c] (or (= c " ") (= c "\t")))

(defn- name-char? [c]
  (let [k (.charCodeAt c 0)]
    (or (and (>= k 65) (<= k 90)) (and (>= k 97) (<= k 122)) (and (>= k 48) (<= k 57)) (= k 95))))

(defn- expand-var
  "s at i is a `$`: [the expansion, the index after it]"
  [s i lookup]
  (let [n (vs.core/byte-count s)]
    (if (and (< (inc i) n) (= "{" (vs.core/byte-subs s (inc i) (+ i 2))))
      (let [j (loop [j (+ i 2)] (if (or (>= j n) (= "}" (vs.core/byte-subs s j (inc j)))) j (recur (inc j))))]
        [(or (lookup (vs.core/byte-subs s (+ i 2) j)) "") (min n (inc j))])
      (let [j (loop [j (inc i)] (if (and (< j n) (name-char? (vs.core/byte-subs s j (inc j)))) (recur (inc j)) j))]
        (if (= j (inc i)) ["$" (inc i)] [(or (lookup (vs.core/byte-subs s (inc i) j)) "") j])))))

(defn tokenize
  "the command line s as {:words [..] :comment \"..\"|nil}: blanks split, quotes group, $NAME expands (lookup: a
   name -> its value or nil) outside single quotes; an unquoted word starting with # begins the comment"
  [s lookup]
  (let [n (vs.core/byte-count s)]
    (loop [i 0 words [] cur nil q nil]
      (if (>= i n)
        {:words (if cur (conj words cur) words) :comment nil}
        (let [c (vs.core/byte-subs s i (inc i))]
          (cond
            (= q "'") (if (= c "'") (recur (inc i) words cur nil) (recur (inc i) words (str cur c) q))
            (= q "\"") (cond (= c "\"") (recur (inc i) words cur nil)
                             (= c "$") (let [[v j] (expand-var s i lookup)] (recur j words (str cur v) q))
                             :else (recur (inc i) words (str cur c) q))
            (blank-char? c) (recur (inc i) (if cur (conj words cur) words) nil nil)
            (and (= c "#") (nil? cur)) {:words words :comment (str/trim (vs.core/byte-subs s (inc i)))}
            (or (= c "'") (= c "\"")) (recur (inc i) words (or cur "") c)
            (= c "$") (let [[v j] (expand-var s i lookup)] (recur j words (str cur v) nil))
            :else (recur (inc i) words (str cur c) nil)))))))

(defn- assignment
  "word NAME=value as [NAME value], else nil"
  [w]
  (let [k (vs.core/byte-index-of w "=")]
    (when (and k (pos? k) (every? name-char? (map str (vs.core/byte-subs w 0 k))))
      [(vs.core/byte-subs w 0 k) (vs.core/byte-subs w (inc k))])))

(defn- expected-exit [comment]
  (if (and comment (str/starts-with? comment "exit "))
    (let [v (parse-long (str/trim (subs comment 5)))] (if (number? v) v 0))
    0))

(defn- expected-refusal
  "the <text> of a `# refused <text>` comment, else nil (type-system unit 4: the caps example's compile refusal;
   written 2026-12-18, NOT BUILT, NOT TESTED)"
  [comment]
  (when (and comment (str/starts-with? comment "refused "))
    (let [t (str/trim (subs comment 8))] (when (seq t) t))))

(defn step
  "a command line (without its `$ `) read against lookup: {:cd dir} | {:export [NAME value]} |
   {:argv [..] :env {..} :exit n}, with :refused text when its comment is `# refused <text>`; nil for an empty line"
  [s lookup]
  (let [{:keys [words comment]} (tokenize s lookup)]
    (cond
      (empty? words) nil
      (= "cd" (first words)) {:cd (second words)}
      (= "export" (first words)) {:export (assignment (second words))}
      :else (let [env (into {} (map assignment (take-while assignment words)))
                  m {:argv (vec (drop-while assignment words)) :env env :exit (expected-exit comment)}
                  r (expected-refusal comment)]
              (if r (assoc m :refused r) m)))))

(defn- close
  "a step done: its trailing blank expected lines dropped (the blank before a fence is layout, not output)"
  [acc cur]
  (if cur
    (conj acc (assoc cur :out (vec (reverse (drop-while str/blank? (reverse (:out cur)))))))
    acc))

(defn blocks
  "the README text's console steps: [{:line n :cmd \"..\" :out [\"..\"]}] in order (n is 1-based)"
  [text]
  (let [lines (str/split-lines text)]
    (loop [i 0 in? false acc [] cur nil]
      (if (>= i (count lines))
        (close acc cur)
        (let [l (nth lines i)]
          (cond
            (and (not in?) (= "```console" (str/trim l))) (recur (inc i) true acc nil)
            (not in?) (recur (inc i) false acc nil)
            (str/starts-with? (str/trim l) "```") (recur (inc i) false (close acc cur) nil)
            (str/starts-with? l "$ ") (recur (inc i) true (close acc cur)
                                             {:line (inc i) :cmd (subs l 2) :out []})
            cur (recur (inc i) true acc (update cur :out conj l))
            :else (recur (inc i) true acc cur)))))))

(defn- match-from [exp act e a]
  (cond
    (>= e (count exp)) (>= a (count act))
    (= "..." (nth exp e)) (loop [k a] (cond (match-from exp act (inc e) k) true
                                            (>= k (count act)) false
                                            :else (recur (inc k))))
    (>= a (count act)) false
    (= (nth exp e) (nth act a)) (match-from exp act (inc e) (inc a))
    :else false))

(defn out-matches?
  "actual stdout against the expected lines: true when none are expected; else line for line, `...` any run"
  [expected actual]
  (or (empty? expected)
      (match-from (vec (map str/trimr expected)) (vec (map str/trimr (str/split-lines (or actual "")))) 0 0)))
