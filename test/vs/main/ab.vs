;; ab.vs — the A/B of vs.main's composition against the bash it replaces (BUILD-CUTOVER §5a group 2). A fixture of
;; main_test.vs's directory, not a test (.vs-test-fixtures): it is run by hand, with `/` preopened at `/`.
;;
;;   vs compile test/vs/main/ab.vs -o <ab.wasm>
;;   wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 --dir /::/ <ab.wasm> \
;;     <vsroot> <pwd> <oracle-dir> <list-file> <fn>…
;;
;; <oracle-dir>/<fn>.rec holds the bash function's answer for each file of <list-file> (one absolute path a line), one
;; record a file: `<<< <file> <bytes>\n<the function's stdout>\n>>> <its exit code>\n` — written by sourcing
;; scripts/vs-wasm-leg's functions (its dispatch stripped) and calling the function on each file with VS_SOURCE_DIR set
;; to the file's own directory (as `vs compile`, `vs run` and `vs test` set it), the working directory <pwd>, nothing
;; else of the front's environment set. For each <fn> the same answer is computed by vs.main and rendered as the bash
;; prints it; the two are compared byte for byte, exit code included. Printed: `AB <fn> files=<n> equal=<e>
;; differ=<d> missing=<m>` (missing: a file of the list with no record), then each difference (the first 40 a function)
;; as `DIFF <fn> <file>` and both answers, `pr-str`'d; an exception vs.main throws is its answer, exit code -2.
;;
;; The functions, and the record each answer is rendered as:
;;   file_dialect read_dialect   the dialect and a newline
;;   first_form_is_ns            nothing; exit 0 when the first form is an ns form, else 1
;;   ns_form_src code_text       the lines, each with its newline
;;   ns_requires                 the lines (an empty first one when the ns form names nothing, as the bash prints it)
;;   lib_roots foreign_dirs      the lines
;;   lib_path                    for each namespace ns_requires names: `<ns> <file_dialect>\t<lib_path's line>\n`
;;   lib_chain                   the lines
;;   git_deps                    `<ns>\t<repo>\t<pin>` a line
;;   carried_data                the text
;;   alias_libs default_libs     the lines
;;   java_scan java_libs         the lines
;;   cljs_libs                   the lines (the file alone)

(ns main-ab
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.main.read :as rd]
            [vs.main.compose :as c]
            [vs.main.java :as j]))

(defn- index-from
  "The index of the first `\\n` at or after `i` in `s`, or the length of `s`."
  [s i]
  (let [n (.-length s)]
    (loop [j i] (if (and (< j n) (not= 10 (.charCodeAt s j))) (recur (inc j)) j))))

(defn- parse-records
  "{file [stdout rc]} of a .rec file's text."
  [text]
  (let [n (.-length text)]
    (loop [i 0 acc {}]
      (if (>= i n)
        acc
        (let [nl (index-from text i)
              header (.slice text i nl)
              sp (loop [j (dec (.-length header))] (if (= 32 (.charCodeAt header j)) j (recur (dec j))))
              file (.slice header 4 sp)
              len (parse-long (.slice header (inc sp) (.-length header)))
              body (.slice text (inc nl) (+ (inc nl) len))
              k (+ (inc nl) len 1)
              nl2 (index-from text k)
              rc (parse-long (.slice text (+ k 4) nl2))]
          (recur (inc nl2) (assoc acc file [body rc])))))))

(defn- lines [xs] (str/join (map (fn [x] (str x "\n")) xs)))

(defn- answer
  "[stdout rc] of vs.main's answer to the bash function `fname` on `file`."
  [ctx fname file]
  (let [src (fn [] (or (c/read-source ctx file) ""))]
    (case fname
      "file_dialect" [(str (c/file-dialect ctx file) "\n") 0]
      "read_dialect" [(str (c/read-dialect ctx file) "\n") 0]
      "first_form_is_ns" ["" (if (rd/first-form-is-ns? (src)) 0 1)]
      "ns_form_src" [(lines (rd/ns-form-src (src))) 0]
      "code_text" [(lines (rd/code-lines (src))) 0]
      "ns_requires" [(lines (c/ns-requires-lines ctx file)) 0]
      "lib_roots" [(lines (c/lib-roots ctx)) 0]
      "foreign_dirs" [(lines (c/foreign-dirs ctx)) 0]
      "lib_path" (let [dl (c/file-dialect ctx file)]
                   [(str/join (map (fn [ns] (str ns " " dl "\t" (if-let [p (c/lib-path ctx ns dl file)] (str p "\n") "") "\n"))
                                   (c/requires-of ctx file)))
                    0])
      "lib_chain" [(lines (c/lib-chain ctx file)) 0]
      "git_deps" [(lines (map (fn [d] (str/join "\t" d)) (c/git-deps ctx file))) 0]
      "carried_data" [(c/carried-data ctx file) 0]
      "alias_libs" [(lines (c/alias-libs ctx file)) 0]
      "default_libs" [(lines (c/default-libs ctx file)) 0]
      "java_scan" [(lines (j/java-scan (src))) 0]
      "java_libs" [(lines (j/java-libs ctx file)) 0]
      "cljs_libs" [(lines (j/cljs-libs ctx [file])) 0]
      ["?" -1])))

(defn- run-ab [base oracle-dir files fname]
  (let [recs (parse-records (or (fs/read-text (str oracle-dir "/" fname ".rec")) ""))
        results (map (fn [file]
                       (if-let [want (get recs file)]
                         (let [ctx (-> base
                                       (assoc-in [:env "VS_SOURCE_DIR"] (fs/cd-pwd (:pwd base) (fs/dirname file)))
                                       (dissoc :roots)
                                       c/with-roots)
                               got (try (answer ctx fname file)
                                        (catch :default e [(str "EXCEPTION " (pr-str e)) -2]))]
                           [(if (= want got) :equal :differ) file want got])
                         [:missing file nil nil]))
                     files)
        tally (frequencies (map first results))]
    (println (str "AB " fname " files=" (count files) " equal=" (get tally :equal 0) " differ=" (get tally :differ 0)
                  " missing=" (get tally :missing 0)))
    (doseq [[kind file want got] (take 40 (filter (fn [r] (= :differ (first r))) results))]
      (println (str "DIFF " fname " " file))
      (println (str "  bash " (nth want 1) " " (pr-str (nth want 0))))
      (println (str "  vs   " (nth got 1) " " (pr-str (nth got 0)))))))

(let [[vsroot pwd oracle-dir list-file & fnames] *command-line-args*
      files (vec (remove (fn [l] (= l "")) (rd/source-lines (or (fs/read-text list-file) ""))))
      base (c/with-table (c/context vsroot pwd {})
                         (fs/read-text (str vsroot "/src/vs/kernel/wasm/valuescript.symtab")))]
  (doseq [fname fnames] (run-ab base oracle-dir files fname)))
