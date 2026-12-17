(ns vs.tool.check-build-lock
  "check-build-lock — the W4 static gate (Bazel build-out IMPL-PLAN §4.3; W4-D): every bazel.lock.edn in
   the tree verifies against its sources + manifests, :caps included (vs.toolchain.build-model/verify-lock):
   canonical text of its own data; :generated-digest = sha256 of build/census.edn (else bazel.vs.edn);
   :caps = the packaging manifest caps.proof.edn's proven sets, leg for leg, each module still at its
   recorded digest; registry names only; and the D2 PROGRAM GATE — no program leg's :caps widens past its
   declared budget (the failure names the capability); and release-model G8: every jar leaf was ingested
   re-proven and re-proves now from its :resolved :jar (vs.toolchain.release/lock-jar-proofs), a caps.edn
   wider than its proof printed as a WARN line (not a failure).

     check-build-lock <tree-root>     TREE MODE: every dir under the tree carrying bazel.lock.edn
                                      (.git/, node_modules/ not descended; EXPECT-RED fixture dirs skipped — they
                                      are red on purpose). RECORDS MODE (docs/release-model-PLAN.md §11.2 G1): the
                                      tree's records/ IS searched — a lockfile under a record is verified like any
                                      other (a compiled record is no place for one, and none is skipped unseen) — and
                                      the summary counts the record directories searched
     check-build-lock --root <dir>    one lock root, EXPECT-RED or not (how a negative fixture is run)

   Paths are read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ check-build-lock.wasm <args>
   Exit 0 GREEN · 1 RED · 2 usage."
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.release :as release]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- read-or-nil [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- stat-type [p] (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- list-dir [p]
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

(def ^:private skip-dirs #{".git" "node_modules"})

(defn- lock-roots
  "{:roots [rel …] :red [rel …] :records n}: the dirs under root carrying bazel.lock.edn (records/ included: :records
   counts the directories searched under it); EXPECT-RED dirs not descended"
  [root rel acc]
  (let [dir (if (= rel "") root (str root "/" rel))
        names (or (list-dir dir) [])]
    (if (and (not= rel "") (some (fn [n] (= n "EXPECT-RED")) names))
      (update acc :red conj rel)
      (let [acc (if (some (fn [n] (= n "bazel.lock.edn")) names) (update acc :roots conj rel) acc)
            acc (if (some? (str/index-of (str "/" rel "/") "/records/")) (update acc :records inc) acc)]
        (reduce (fn [acc nm]
                  (if (contains? skip-dirs nm)
                    acc
                    (let [r (if (= rel "") nm (str rel "/" nm))]
                      (if (= 3 (stat-type (str root "/" r))) (lock-roots root r acc) acc))))
                acc names)))))

(defn- root-texts [root]
  (let [manifest-text (read-or-nil (str root "/caps.proof.edn"))
        manifest (when manifest-text (read-string manifest-text))
        mods (distinct (for [[_ legs] manifest [_ row] legs] (or (:module row) (:runtime row))))
        lock-text (read-or-nil (str root "/bazel.lock.edn"))
        config-text (read-or-nil (str root "/bazel.vs.edn"))]
    {:lock-text lock-text
     :config-text config-text
     ;; G8: the jar leaves re-proven from disk, as build-lock verify does
     :jar-proofs (when lock-text
                   (release/lock-jar-proofs (model/read-lock lock-text) (when config-text (read-string config-text))
                                            (fn [p] (read-or-nil (if (str/starts-with? p "/") p (str root "/" p))))))
     :census-text (read-or-nil (str root "/build/census.edn"))
     :manifest-text manifest-text
     :module-digests (into {} (keep (fn [m] (let [b (read-or-nil (str root "/" m))] (when b [m (sha/hex b)]))) mods))}))

(defn- check [tag root]
  (let [texts (try (root-texts root) (catch Exception e {:error (ex-message e)}))
        _ (doseq [w (release/proof-warning-lines (:jar-proofs texts))] (println (str "check-build-lock: " tag ": " w)))
        problems (if (:error texts)
                   [(str "ERROR " (:error texts))]
                   (try (model/verify-lock texts)
                        (catch Exception e [(str "ERROR " (ex-message e))])))
        lock (read-or-nil (str root "/bazel.lock.edn"))
        caps (when (and lock (empty? problems)) (:caps (model/read-lock lock)))]
    (if (empty? problems)
      (println (str "check-build-lock: PASS " tag " (" (count caps) " targets with :caps, "
                    (reduce + 0 (map count (vals caps))) " legs)"))
      (doseq [p problems] (println (str "check-build-lock: RED " tag ": " p))))
    problems))

(defn- run [a]
  (cond
    (and (= (count a) 2) (= (get a 0) "--root"))
    (if (empty? (check (get a 1) (abs-path (get a 1))))
      (do (println (str "check-build-lock: GREEN " (get a 1))) 0)
      (do (println (str "check-build-lock: RED " (get a 1))) 1))

    (= (count a) 1)
    (let [tree (abs-path (get a 0))
          {:keys [roots red records]} (lock-roots tree "" {:roots [] :red [] :records 0})
          bad (count (filter seq (map (fn [r] (check (if (= r "") "." r) (if (= r "") tree (str tree "/" r)))) roots)))]
      (if (= bad 0)
        (do (println (str "check-build-lock: GREEN " (get a 0) ": " (count roots) " lockfiles verify · "
                          records " directories under records/ searched · "
                          (count red) " EXPECT-RED fixture dirs skipped")) 0)
        (do (println (str "check-build-lock: RED " (get a 0) ": " bad " of " (count roots) " lockfiles fail")) 1)))

    :else (do (println "usage: check-build-lock <tree-root> · check-build-lock --root <dir>") 2)))

(System/exit
 (try (run (vec *command-line-args*))
      (catch Exception e (println (str "check-build-lock: ERROR " (ex-message e))) 1)))
