(ns vs.tool.build-proof
  "build-proof — the Layer-2 import proof tool (vs.toolchain.build-proof; Bazel build-out IMPL-PLAN §3.6):
     build-proof <module.wasm>
         print the module's proof as EDN: {:proven [registry names, sorted] :unknown [\"module/name\" …]}.
         Exit 1 when an import is unknown (the unknowns are named on stderr) or the file is not a module
         (the reader's refusal, on stderr).
     build-proof --imports <module.wasm>
         print the module's import list, one "module<TAB>name<TAB>kind" line an import (the raw list the
         wasm-tools cross-check diffs against). Exit 1 when the file is not a module.
     build-proof --tree <root> <out.edn>
         prove every .wasm under <root> (the records/ tree excluded — its per-definition modules are the
         records corpus, not shipped artifacts), write the per-artifact map to <out.edn> as EDN (one line
         an artifact: {:proven […] :imports n}, plus :unknown […] when any, or {:refused \"…\"} when the
         reader refuses the bytes), and print a one-line summary. Exit 1 when any artifact carries an
         unknown import.
   Paths are read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ build-proof.wasm <args>
   Exit 0 · 1 as above · 2 usage."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.wasm :as wasm]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

;; ── the file system, one wasi arm each (as vs.toolchain.records carries them) ───────────────────────

(defn- read-bytes "the file's bytes, or nil" [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- stat-type "3 a directory, 4 a regular file, … — nil when it cannot be stat'ed" [p]
  (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- list-dir
  "the names in the directory p (without . and ..) in the directory's own order, or nil"
  [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (if (= cookie 0) nil acc)
        (let [n (count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl) (if (or (= nm ".") (= nm "..")) acc (conj acc nm)) (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) acc (recur c acc)))))))

(defn- dir? [p] (= 3 (stat-type p)))

(defn- mkdirs! [p]
  (when-not (dir? p)
    (let [i (loop [i (dec (count p))] (cond (<= i 0) 0 (= (.charCodeAt p i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (subs p 0 i)))
      (wasi/path-create-directory p))))

(defn- write-bytes! "writes s to p; throws ex-info on a nonzero errno" [p s]
  (let [e (wasi/path-write p s 0)] (when-not (= e 0) (throw (ex-info (str "cannot write " p " (errno " e ")") {})))))

;; ── EDN out (sorted, byte-stable) ───────────────────────────────────────────────────────────────────

(defn- q [s] (pr-str s))

(defn- edn-str-vec [xs] (str "[" (str/join " " (map q xs)) "]"))

(defn- unknown-names [p] (mapv (fn [r] (str (:module r) "/" (:name r))) (:unknown p)))

(defn- proof-edn [p]
  (str "{:proven " (edn-str-vec (sort (:proven p)))
       " :unknown " (edn-str-vec (unknown-names p)) "}"))

;; ── the verbs ───────────────────────────────────────────────────────────────────────────────────────

(defn- walk-files [root rel acc]
  (reduce (fn [acc nm]
            (if (or (= nm "records") (= nm ".git"))
              acc
              (let [r (if (= rel "") nm (str rel "/" nm))
                    t (stat-type (str root "/" r))]
                (cond (= t 3) (walk-files root r acc)
                      (and (= t 4) (str/ends-with? nm ".wasm")) (conj acc r)
                      :else acc))))
          acc (or (list-dir (if (= rel "") root (str root "/" rel))) [])))

(defn- imports-of [path]
  (let [b (read-bytes path)]
    (if (nil? b)
      (do (binding [*out* *err*] (println (str "build-proof: cannot read " path))) 1)
      (try
        (let [m (wasm/parse b)]
          (doseq [imp (:imports m)]
            (println (str (subs (:bytes m) (first (:module imp)) (second (:module imp))) "	"
                          (subs (:bytes m) (first (:name imp)) (second (:name imp))) "	"
                          (:kind imp))))
          0)
        (catch Exception e
          (binding [*out* *err*] (println (str "build-proof: " (ex-message e)))) 1)))))

(defn- prove-one [path]
  (let [b (read-bytes path)]
    (if (nil? b)
      (do (binding [*out* *err*] (println (str "build-proof: cannot read " path))) 1)
      (try
        (let [p (proof/prove-module b)]
          (println (proof-edn p))
          (if (seq (:unknown p))
            (do (binding [*out* *err*] (println (str "build-proof: unknown import(s): " (str/join ", " (unknown-names p))))) 1)
            0))
        (catch Exception e
          (binding [*out* *err*] (println (str "build-proof: " (ex-message e)))) 1)))))

(defn- wasm-paths
  "every .wasm path under root, relative to root, sorted; the records/ and .git/ trees are not descended"
  [root]
  (sort (walk-files root "" [])))

(defn- prove-tree [root out-path]
  (let [paths (wasm-paths root)
        rows (mapv (fn [rel]
                     (let [b (read-bytes (str root "/" rel))]
                       (if (nil? b)
                         [rel {:refused "cannot read"}]
                         (try
                           (let [p (proof/prove-module b)]
                             [rel {:proven (sort (:proven p)) :imports (count (:imports p))
                                   :unknown (unknown-names p)}])
                           (catch Exception e [rel {:refused (ex-message e)}])))))
                   paths)
        n-unknown (reduce (fn [n [_ r]] (+ n (count (get r :unknown [])))) 0 rows)
        n-refused (count (filter (fn [[_ r]] (contains? r :refused)) rows))
        n-imports (reduce (fn [n [_ r]] (+ n (get r :imports 0))) 0 rows)
        body (str ";; build/proof.edn — generated by toolchain/build-proof.vs (vs.toolchain.build-proof):\n"
                  ";; every shipped wasm artifact's Layer-2 proof — :proven is the capability set in the\n"
                  ";; vs.cap registry's vocabulary; :unknown names imports no table maps; :refused is the\n"
                  ";; reader's refusal of bytes that are not a module (the reader fixtures carry such bytes\n"
                  ";; on purpose). Regenerate: build-proof --tree <tree-root> build/proof.edn\n"
                  "{\n"
                  (str/join "\n"
                            (map (fn [[rel r]]
                                   (str (q rel) " "
                                        (if (contains? r :refused)
                                          (str "{:refused " (q (:refused r)) "}")
                                          (str "{:proven " (edn-str-vec (:proven r))
                                               " :imports " (:imports r)
                                               (when (seq (:unknown r))
                                                 (str " :unknown " (edn-str-vec (:unknown r))))
                                               "}"))))
                                 rows))
                  "\n}\n")]
    (mkdirs! (subs out-path 0 (loop [i (dec (count out-path))] (cond (<= i 0) 0 (= (.charCodeAt out-path i) 47) i :else (recur (dec i))))))
    (write-bytes! out-path body)
    (println (str "build-proof: " (count rows) " artifacts · " n-imports " imports · "
                  n-unknown " unknown · " n-refused " refused -> " out-path))
    (if (> n-unknown 0) 1 0)))

(defn- run [a]
  (cond
    (and (= (count a) 2) (= (get a 0) "--imports")) (imports-of (abs-path (get a 1)))
    (and (= (count a) 1) (not= (get a 0) "--tree")) (prove-one (abs-path (get a 0)))
    (and (= (count a) 3) (= (get a 0) "--tree")) (prove-tree (abs-path (get a 1)) (abs-path (get a 2)))
    :else
    (do (binding [*out* *err*]
          (println "usage: build-proof <module.wasm> · build-proof --imports <module.wasm> · build-proof --tree <root> <out.edn>"))
        2)))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (binding [*out* *err*] (println (str "build-proof: " (ex-message e))))
     1)))
