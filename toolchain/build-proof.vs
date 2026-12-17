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
     build-proof --package <root>
         THE PACKAGING PATH (W4-D, §3.6): Layer-1 budgets (a library over budget is a compile error), then per
         target per leg prove → drift rule (proven ⊆ inferred, else FAIL naming the capability and the import)
         → Layer-2 budget re-check (libraries); writes <root>/caps.proof.edn only when every leg passes. Inputs:
         <root>/bazel.vs.edn, caps.inferred.edn, caps.modules.edn (see the --package section below).
   Paths are read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ build-proof.wasm <args>
   Exit 0 · 1 as above · 2 usage."
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.sha256 :as sha]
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
        (let [n (vs.core/byte-count r)
              [acc c] (loop [k 0 acc acc c nil]
                        (if (> (+ k 24) n)
                          [acc c]
                          (let [nl (+ (.charCodeAt r (+ k 16)) (* 256 (.charCodeAt r (+ k 17))))]
                            (if (> (+ k 24 nl) n)
                              [acc c]
                              (let [nm (vs.core/byte-subs r (+ k 24) (+ k 24 nl))]
                                (recur (+ k 24 nl) (if (or (= nm ".") (= nm "..")) acc (conj acc nm)) (u64-at r k)))))))]
          (if (or (< n 16384) (nil? c)) acc (recur c acc)))))))

(defn- dir? [p] (= 3 (stat-type p)))

(defn- mkdirs! [p]
  (when-not (dir? p)
    (let [i (loop [i (dec (vs.core/byte-count p))] (cond (<= i 0) 0 (= (.charCodeAt p i) 47) i :else (recur (dec i))))]
      (when (> i 0) (mkdirs! (vs.core/byte-subs p 0 i)))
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
            (println (str (vs.core/byte-subs (:bytes m) (first (:module imp)) (second (:module imp))) "	"
                          (vs.core/byte-subs (:bytes m) (first (:name imp)) (second (:name imp))) "	"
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
    (mkdirs! (vs.core/byte-subs out-path 0 (loop [i (dec (vs.core/byte-count out-path))] (cond (<= i 0) 0 (= (.charCodeAt out-path i) 47) i :else (recur (dec i))))))
    (write-bytes! out-path body)
    (println (str "build-proof: " (count rows) " artifacts · " n-imports " imports · "
                  n-unknown " unknown · " n-refused " refused -> " out-path))
    (if (> n-unknown 0) 1 0)))

;; ── --package: THE PACKAGING PATH (W4-D; IMPL-PLAN §3.6 drift rule + D2 budgets) ───────────────────
;;
;; <root>/bazel.vs.edn       the project's build description: per-target :caps budgets and :kind
;; <root>/caps.inferred.edn  Layer-1 inferred sets, {label {sister #{name …}}} — the taggers' output
;;                           (the jank leg carries none: its inferred slot is its DECLARED budget)
;; <root>/caps.modules.edn   the built leg modules, {label {sister "path/relative/to/root.wasm"}}; a
;;                           shared-runtime leg (lpy) names {:runtime "<runtime.wasm>" :observed "<edn>"}
;;                           instead (build_proof/package-unit-leg!: proven = the runtime's full import reach,
;;                           John's ruling 2026-11-29 6:04 PM ET; the observed set is information only)
;; -> <root>/caps.proof.edn  {label {sister {:proven #{…} :inferred #{…} :headroom #{…} :budget #{…}|nil
;;                           :kind … :module "…" :digest "<sha256>" :imports n}}}, canonical EDN. Written
;;                           only when every leg passed; this is the manifest build-lock caps reads.
;; Order: Layer 1 first (check-analysis-budgets!: a library over budget is a compile error before any
;; module is read), then per leg prove → drift → Layer-2 budget re-check (package-leg!).

(defn- read-text [p] (try (slurp p) (catch Exception _ nil)))

(defn- read-edn-file [p what]
  (let [t (read-text p)]
    (when (nil? t) (throw (ex-info (str "no " what " at " p) {:path p})))
    (read-string t)))

(defn- leg-inferred [config inferred label leg]
  (if (= leg :jank)
    (let [d (model/leg-budget config label :jank)]
      (when (nil? d)
        (throw (ex-info (str "jank leg of " label " declares no :caps in bazel.vs.edn — its declared set is its inferred set")
                        {:label label})))
      d)
    (get-in inferred [label leg])))

(defn- package-root [root]
  (let [config (model/read-config (let [t (read-text (str root "/bazel.vs.edn"))] (if (nil? t) (throw (ex-info (str "no bazel.vs.edn at " root) {})) t)))
        inferred (read-edn-file (str root "/caps.inferred.edn") "caps.inferred.edn")
        modules (read-edn-file (str root "/caps.modules.edn") "caps.modules.edn")]
    (model/check-analysis-budgets! config inferred)
    (doseq [[label legs] inferred leg (keys legs)]
      (when (nil? (get-in modules [label leg]))
        (throw (ex-info (str "UNMAPPED " label " leg " leg ": no module or runtime for its full-reach proof in caps.modules.edn"
                             " (nothing runs in VS without its capabilities mapped)") {:label label :leg leg}))))
    ;; every declared target is mapped (John 6:22 PM ET): no target ships without a full-reach proof of its legs
    (doseq [t (:targets config)]
      (when (nil? (get modules (:label t)))
        (throw (ex-info (str "UNMAPPED " (:label t) ": no module or runtime for its full-reach proof in caps.modules.edn"
                             " (nothing runs in VS without its capabilities mapped)") {:label (:label t)}))))
    (let [manifest
          (reduce
           (fn [m [label leg]]
             (let [entry (get-in modules [label leg])
                   inf (leg-inferred config inferred label leg)
                   _ (when (nil? inf) (throw (ex-info (str "no inferred set for " label " leg " leg " in caps.inferred.edn") {:label label :leg leg})))
                   budget (model/leg-budget config label leg)
                   kind (model/target-kind config label)
                   need (fn [rel what]
                          (let [b (read-bytes (str root "/" rel))]
                            (when (nil? b) (throw (ex-info (str "cannot read " what " " rel " of " label " leg " leg) {:label label :leg leg})))
                            b))]
               (if (map? entry)
                 ;; a shared-runtime leg: {:runtime "<runtime.wasm>" :observed "<the sister prover's edn, :proven #{…}>"}
                 (let [rb0 (read-bytes (str root "/" (:runtime entry)))
                       pin-problem (proof/runtime-pin-problem label leg entry (when rb0 (sha/hex rb0)))
                       _ (when pin-problem (throw (ex-info pin-problem {:label label :leg leg :pin (:pin entry)})))
                       rb (need (:runtime entry) "runtime module")
                       ob (read-string (need (:observed entry) "observed-set file"))
                       ;; :provisional — a reach past inferred/budget packages as :status :unproven (never passing),
                       ;; John's 6:04 PM ET ruling (ii) reconciled with the Coordinator's 6:15 PM ET reply
                       r (proof/package-unit-leg! {:label label :leg leg :runtime-bytes rb :runtime-digest (sha/hex rb)
                                                   :observed (:proven ob) :inferred inf :budget budget :kind kind
                                                   :provisional true :grant (:grant entry)})]
                   (assoc-in m [label leg]
                             (merge
                              {:proven (set (:proven r)) :inferred (set inf) :headroom (set (:headroom r))
                               :budget (when (some? budget) (set budget)) :kind kind :proof :runtime-reach
                               :status (:status r) :ceiling (set (:ceiling r)) :grant (:grant r)
                               :runtime (:runtime entry) :digest (sha/hex rb)
                               :runtime-sha256 (:runtime-sha256 r) :imports (:imports r)
                               :observed-from (:observed entry) :observed (set (:observed r))}
                              (when (seq (:runtime-excess r)) {:runtime-excess (:runtime-excess r)})
                              (when (seq (:grant-excess r)) {:grant-excess (:grant-excess r)}))))
                 (let [bytes (need entry "module")
                       r (proof/package-leg! {:label label :leg leg :bytes bytes :inferred inf :budget budget :kind kind})]
                   (assoc-in m [label leg]
                             {:proven (set (:proven r)) :inferred (set inf) :headroom (set (:headroom r))
                              :budget (when (some? budget) (set budget)) :kind kind :module entry
                              :digest (sha/hex bytes) :imports (:imports r)})))))
           {}
           (for [label (sort (keys modules)) leg (sort-by str (keys (get modules label)))] [label leg]))
          out (str root "/caps.proof.edn")]
      (write-bytes! out (str ";; caps.proof.edn — generated by toolchain/build-proof.vs --package (W4-D packaging path):\n"
                             ";; per target per leg, the Layer-2 proven set (what ships), the Layer-1 inferred set it was\n"
                             ";; held to (drift rule: proven ⊆ inferred), the headroom (inferred − proven), the D2 budget\n"
                             ";; and the module digest. A shared-runtime leg: :ceiling (the runtime's full reach), :grant (the\n"
                             ";; cohost harness's spawn grant, default the budget, :enforced false until enforcement exists),\n"
                             ";; proven = ceiling ∩ grant, :status — anything but :proven is red, never a passing leg. Do not edit; regenerate: build-proof --package <root>\n"
                             (model/render-edn manifest) "\n"))
      (let [unproven (for [[label legs] (sort-by key manifest) [leg row] (sort-by (fn [e] (str (key e))) legs)
                           :when (and (some? (:status row)) (not= :proven (:status row)))] [label leg row])]
        (println (str "build-proof: " (if (seq unproven) "PACKAGED PROVISIONALLY " "PACKAGED ")
                      (reduce + 0 (map count (vals manifest))) " legs of " (count manifest) " targets · "
                      (if (seq unproven)
                        (str (count unproven) " leg(s) UNPROVEN/OVER-GRANT (red, not passing) · every other leg: drift holds, library budgets hold")
                        "drift holds on every leg · library budgets hold (program legs: lockfile gate)")
                      " -> " out))
        (doseq [[label leg row] unproven]
          (println (str "build-proof: " (proof/unproven-line label leg (:runtime-sha256 row) (:runtime-excess row) row)))))
      (doseq [[label legs] (sort-by key manifest) [leg row] (sort-by (fn [e] (str (key e))) legs)]
        (println (str "  " label " " leg " proven " (pr-str (vec (sort (:proven row))))
                      (when (seq (:headroom row)) (str " headroom " (pr-str (vec (sort (:headroom row))))))
                      (when (= :runtime-reach (:proof row))
                        (str " [shared runtime " (subs (:digest row) 0 8) "…: ceiling " (count (:ceiling row))
                             " caps; proven = ceiling ∩ spawn grant " (pr-str (vec (sort (:caps (:grant row)))))
                             " (:enforced " (:enforced (:grant row)) "); observed "
                             (pr-str (vec (sort (:observed row)))) ", information only · "
                             (str/upper-case (name (:status row))) "]")))))
      ;; non-zero overall while any leg is UNPROVEN: the manifest is written (provisional), the build does not pass
      (if (some (fn [[_ legs]] (some (fn [[_ row]] (and (some? (:status row)) (not= :proven (:status row)))) legs)) manifest) 1 0))))

(defn- package! [root]
  (try (package-root root)
       (catch Exception e
         (println (str "build-proof: FAIL " (ex-message e)))
         1)))

(defn- run [a]
  (cond
    (and (= (count a) 2) (= (get a 0) "--imports")) (imports-of (abs-path (get a 1)))
    (and (= (count a) 1) (not= (get a 0) "--tree")) (prove-one (abs-path (get a 0)))
    (and (= (count a) 2) (= (get a 0) "--package")) (package! (abs-path (get a 1)))
    (and (= (count a) 3) (= (get a 0) "--tree")) (prove-tree (abs-path (get a 1)) (abs-path (get a 2)))
    :else
    (do (binding [*out* *err*]
          (println "usage: build-proof <module.wasm> · build-proof --imports <module.wasm> · build-proof --tree <root> <out.edn> · build-proof --package <root>"))
        2)))

(System/exit
 (try
   (run (vec *command-line-args*))
   (catch Exception e
     (binding [*out* *err*] (println (str "build-proof: " (ex-message e))))
     1)))
