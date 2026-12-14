(ns vs.tool.check-caps-drift
  "check-caps-drift — the W4 static gate (Bazel build-out IMPL-PLAN §4.3; W4-D): every wasm artifact in
   the tree has a proven set on file, and proven ⊆ inferred holds on every leg of every target.

     check-caps-drift <tree-root>
         TREE MODE. (1) Every .wasm under the tree (.git/, node_modules/ not descended; dirs carrying an
         EXPECT-RED marker — the negative fixtures — skipped) has a proven set on file: it is a key of
         <tree-root>/build/proof.edn (the tree's Layer-2 census, build-proof --tree) or the module of a leg
         in a caps root's caps.proof.edn. The tree's own records/ (the compiled corpus, ~21,000 modules) are
         not census rows: they are proven in RECORDS MODE below. (2) Every CAPS ROOT (a dir carrying
         caps.modules.edn) passes the drift check below.
     check-caps-drift --records <tree-root>
         RECORDS MODE (docs/release-model-PLAN.md §11.2 G1, §11.3): the record proof over <tree-root>/records
         against the caps bundle <tree-root>/release/caps/*.caps.edn — every record's module imports through
         build-proof's classify-import (an unknown import is red), its host-bound names through the host-name
         table (an unknown one is red), and its reach over the callee closure within its library's caps
         (vs.toolchain.release/records-findings). Every finding is listed. TREE MODE runs it when
         <tree-root>/records exists.
     check-caps-drift --root <dir>
         ONE caps root, EXPECT-RED or not (how a negative fixture is run).

   The drift check, per caps root, per target per leg in caps.modules.edn: the module is proven FRESH on
   the pure-VS reader (vs.toolchain.build-proof; an unknown import is red); the inferred set is the
   manifest's recorded :inferred, else caps.inferred.edn's, else — the jank leg — its declared :caps in
   bazel.vs.edn; proven ⊄ inferred is RED, naming the capability and the import that proved it. With a
   caps.proof.edn on file the leg must be recorded there and the recorded :proven must equal the fresh
   proof (a module changed after packaging is red); without one the leg has no proven set on file (red).

   Paths are read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ check-caps-drift.wasm <args>
   Exit 0 GREEN · 1 RED · 2 usage."
  (:require [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-proof :as proof]
            [vs.toolchain.release :as rel]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- read-bytes [p] (let [r (wasi/path-read p)] (if (number? r) nil r)))

(defn- stat-type [p] (let [r (wasi/path-filestat p)] (if (number? r) nil (.charCodeAt r 16))))

(defn- u64-at [s k] (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- list-dir
  "the names in the directory p (without . and ..), or nil (build-proof.vs's reader)"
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

(def ^:private skip-dirs #{".git" "node_modules"})

(defn- walk
  "{:wasm [rel …] :caps-roots [rel …] :red-roots [rel …] :records [rel …]} under root; EXPECT-RED dirs are not descended
   (listed in :red-roots); a records/ dir — the tree's own, or any dir's with a release/ beside it — is not walked here:
   RECORDS MODE proves it (:records lists the dirs that hold one, \"\" the tree itself)"
  [root rel acc]
  (let [dir (if (= rel "") root (str root "/" rel))
        names (or (list-dir dir) [])]
    (cond
      (and (not= rel "") (some (fn [n] (= n "EXPECT-RED")) names))
      (update acc :red-roots conj rel)
      :else
      (let [acc (if (some (fn [n] (= n "caps.modules.edn")) names) (update acc :caps-roots conj rel) acc)
            records? (and (some (fn [n] (= n "records")) names) (or (= rel "") (some (fn [n] (= n "release")) names)))
            acc (if records? (update acc :records conj rel) acc)]
        (reduce (fn [acc nm]
                  (if (or (contains? skip-dirs nm) (and records? (= nm "records")))
                    acc
                    (let [r (if (= rel "") nm (str rel "/" nm))
                          t (stat-type (str root "/" r))]
                      (cond (= t 3) (walk root r acc)
                            (and (= t 4) (str/ends-with? nm ".wasm")) (update acc :wasm conj r)
                            :else acc))))
                acc names)))))

(defn- read-edn [p] (let [t (read-bytes p)] (when t (read-string t))))

(defn- norm
  "a/b/../c -> a/c (a manifest's module path joined to its root)"
  [p]
  (str/join "/" (reduce (fn [acc seg] (cond (and (= seg "..") (seq acc) (not= ".." (peek acc))) (pop acc) (or (= seg ".") (= seg "")) acc :else (conj acc seg)))
                        [] (str/split p #"/"))))

(defn check-root
  "the drift check over one caps root -> {:red [line …] :legs n :on-file #{tree-rel module paths}}"
  [tree root-rel]
  (let [root (if (= root-rel "") tree (str tree "/" root-rel))
        modules (read-edn (str root "/caps.modules.edn"))
        manifest (read-edn (str root "/caps.proof.edn"))
        inferred-file (read-edn (str root "/caps.inferred.edn"))
        config-text (read-bytes (str root "/bazel.vs.edn"))
        config (when config-text (model/read-config config-text))
        tag (if (= root-rel "") "." root-rel)
        rows (for [label (sort (keys modules)) leg (sort-by str (keys (get modules label)))] [label leg])
        results
        (mapv (fn [[label leg]]
                (let [entry (get-in modules [label leg])
                      shared? (map? entry)
                      rel (if shared? (:runtime entry) entry)
                      observed (when shared? (read-edn (str root "/" (:observed entry))))
                      on-file (get-in manifest [label leg])
                      inferred (or (:inferred on-file) (get-in inferred-file [label leg])
                                   (when (and config (= leg :jank)) (model/leg-budget config label :jank)))
                      b (read-bytes (str root "/" rel))
                      where (str tag " " label " " leg)]
                  (cond
                    (and (nil? b) (some? on-file) (some? inferred))
                    ;; not built in this checkout (e.g. the miniature's :vs legs, build outputs never committed):
                    ;; the proven set on file is held to the inferred set as recorded; re-proved when the module exists
                    (let [extra (vec (sort (filter (fn [c] (not (contains? (set inferred) c))) (:proven on-file))))]
                      {:manifest-only 1 :on-file (norm (str root-rel "/" rel))
                       :red (vec (concat
                                  (when (and (some? (:status on-file)) (not= :proven (:status on-file)))
                                    [(str "RED " where ": " (proof/unproven-line label leg (:runtime-sha256 on-file)
                                                                                  (:runtime-excess on-file) on-file))])
                                  (when (and shared? (nil? (:status on-file)) (not= :observed (:proof on-file)))
                                    [(str "RED " where ": UNPROVEN — a shared-runtime leg with no spawn-grant record (:status/:grant)"
                                          " on file; re-run build-proof --package")])
                                  (when (= :observed (:proof on-file))
                                    [(str "RED " where ": recorded on its OBSERVED set (runtime sha256 " (:digest on-file)
                                          ") — a shared-runtime leg's proven set is the runtime's full import reach"
                                          " (ruling 2026-11-29 6:04 PM ET); re-run build-proof --package")])
                                  (when (or (nil? (:status on-file)) (= :proven (:status on-file)))
                                    (mapv (fn [c] (str "RED " where ": drift on file — recorded proven " c " outside its inferred set")) extra))))})
                    (nil? b) {:red [(str "RED " where ": cannot read module " rel)]}
                    (nil? inferred) {:red [(str "RED " where ": no inferred set (caps.inferred.edn / declared jank :caps)")]}
                    (and shared? (nil? observed)) {:red [(str "RED " where ": cannot read observed set " (:observed entry))]}
                    :else
                    ;; a shared-runtime leg (lpy): its ceiling = the runtime's fresh full import reach; shipped proven =
                    ;; ceiling ∩ the cohost harness's spawn grant (John 6:24 PM ET); observed is information only
                    (let [c (proof/prove-module b)
                          p (if shared? (proof/unit-proof c (:proven observed)) c)
                          d (proof/drift p inferred)
                          r (when shared?
                              (try (proof/package-unit-leg! {:label label :leg leg :runtime-bytes b :runtime-digest (sha/hex b)
                                                             :observed (:proven observed) :inferred inferred
                                                             :budget (when config (model/leg-budget config label leg))
                                                             :kind (if config (model/target-kind config label) :library)
                                                             :provisional true :grant (:grant entry)})
                                   (catch Exception e {:status :error :message (ex-message e)})))
                          fresh (if shared? (set (:proven r)) (:proven p))]
                      {:on-file (when on-file (norm (str root-rel "/" rel)))
                       :red (vec (concat
                                  (map (fn [u] (str "RED " where ": unknown import " (:module u) "/" (:name u))) (:unknown p))
                                  (if shared?
                                    ;; UNPROVEN (grant not enforced) / OVER-GRANT (grant ⊄ budget): red, never a soft pass
                                    (cond (proof/runtime-pin-problem label leg entry (sha/hex b))
                                          [(str "RED " where ": " (proof/runtime-pin-problem label leg entry (sha/hex b)))]
                                          (= :error (:status r)) [(str "RED " where ": " (:message r))]
                                          (not= :proven (:status r))
                                          [(str "RED " where ": " (proof/unproven-line label leg (:runtime-sha256 r) (:runtime-excess r) r))]
                                          :else [])
                                    (map (fn [v] (str "RED " where ": drift — proves " (:capability v) " (import "
                                                      (str/join ", " (:imports v)) ") outside its inferred set"))
                                         (:violations d)))
                                  (cond (nil? manifest) [(str "RED " where ": no proven set on file (no caps.proof.edn; run build-proof --package)")]
                                        (nil? on-file) [(str "RED " where ": no proven set on file in caps.proof.edn")]
                                        (and shared? (not= :error (:status r)) (not= (:status on-file) (:status r)))
                                        [(str "RED " where ": the status on file " (:status on-file) " is not the fresh status " (:status r))]
                                        (not= (set (:proven on-file)) fresh)
                                        [(str "RED " where ": the proven set on file " (pr-str (vec (sort (:proven on-file))))
                                              " is not the module's fresh proof " (pr-str (vec (sort fresh))))]
                                        :else [])))}))))
              rows)
        ;; unmapped is red, never a soft pass (John 6:22 PM ET: nothing runs in VS without its capabilities mapped):
        ;; every bazel.vs.edn target and every caps.inferred.edn leg needs a module/runtime for its full-reach proof
        unmapped (concat
                  (for [t (:targets config) :let [label (:label t)] :when (nil? (get modules label))]
                    (str "RED " tag " " label ": UNMAPPED — no module or runtime for its full-reach proof in caps.modules.edn"
                         " (nothing runs in VS without its capabilities mapped)"))
                  (for [label (sort (keys inferred-file)) leg (sort-by str (keys (get inferred-file label)))
                        :when (and (nil? (get-in modules [label leg]))
                                   (not (and (nil? (get modules label)) (some (fn [t] (= label (:label t))) (:targets config)))))]
                    (str "RED " tag " " label " " leg ": UNMAPPED — an inferred set but no module or runtime for its"
                         " full-reach proof in caps.modules.edn (nothing runs in VS without its capabilities mapped)")))]
    {:red (vec (concat unmapped (mapcat :red results))) :legs (count rows) :on-file (set (keep :on-file results))
     :manifest-only (reduce + 0 (keep :manifest-only results))}))

(defn- report [label red legs]
  (doseq [l red] (println (str "check-caps-drift: " l)))
  (if (empty? red)
    (do (println (str "check-caps-drift: GREEN " label)) 0)
    (do (println (str "check-caps-drift: RED " label " (" (count red) " finding(s))")) 1)))

(defn- tree-entries
  "{rel bytes} of every file under <root>/<rel> (recursively): the records tree, read whole for rel/records-findings"
  [root rel]
  (reduce (fn [acc nm]
            (let [r (str rel "/" nm) t (stat-type (str root "/" r))]
              (cond (= t 3) (merge acc (tree-entries root r))
                    (= t 4) (assoc acc r (or (read-bytes (str root "/" r)) (throw (ex-info (str "cannot read " root "/" r) {}))))
                    :else acc)))
          {} (or (list-dir (str root "/" rel)) [])))

(defn- read-bundle
  "{lib caps-map} from <tree>/release/caps/<group>/<lib>.caps.edn (PLAN 11.3's layout, G4 2026-12-13; the same layout
   toolchain/release.vs reads): each file one library's map, its :library exactly <group>/<lib>, {} when there is none.
   A flat release/caps/<ns>.caps.edn (the census bootstrap's), a deeper directory or a misnamed file is refused (thrown,
   so records-mode reports it red), not skipped"
  [tree]
  (let [dir (str tree "/release/caps")]
    (into {} (mapcat (fn [g]
                       (let [gd (str dir "/" g)]
                         (cond
                           (= 3 (stat-type gd))
                           (keep (fn [nm]
                                   (let [p (str gd "/" nm)]
                                     (cond
                                       (= 3 (stat-type p))
                                       (throw (ex-info (str "REFUSED: release/caps/" g "/" nm " is a directory (the layout is release/caps/<group>/<lib>.caps.edn)") {}))
                                       (str/ends-with? nm ".caps.edn")
                                       (let [m (read-edn p) want (str g "/" (subs nm 0 (- (count nm) 9)))]
                                         (when-not (= (:library m) want)
                                           (throw (ex-info (str "REFUSED: release/caps/" g "/" nm " names library " (pr-str (:library m)) ", not " want) {})))
                                         [want m])
                                       :else nil)))
                                 (sort (or (list-dir gd) [])))
                           (str/ends-with? g ".caps.edn")
                           (throw (ex-info (str "REFUSED: release/caps/" g " is a flat caps file (the layout is release/caps/<group>/<lib>.caps.edn)") {}))
                           :else [])))
                     (sort (or (list-dir dir) []))))))

(defn records-mode
  "RECORDS MODE over <tree>/records -> {:red [line …] :checked n :libraries n}: the record proof (rel/records-findings)
   against the tree's caps bundle; a tree with records and no bundle is red (nothing to prove them against). `label`
   names the records dir in a line (records, or <dir>/records)"
  [tree label]
  (let [bundle (try (read-bundle tree) (catch Exception e {::refused (ex-message e)}))]
    (cond
      (::refused bundle)
      {:red [(str "RED " label ": " (::refused bundle))] :checked 0 :libraries 0}
      (empty? bundle)
      {:red [(str "RED " label ": " tree "/records has records and " tree "/release/caps has no <group>/<lib>.caps.edn bundle to prove them against")]
       :checked 0 :libraries 0}
      :else
      (let [f (try (let [b (rel/check-bundle! bundle)] (rel/records-findings b (tree-entries tree "records")))
                   (catch Exception e {:checked 0 :red [(ex-message e)]}))]
        {:red (mapv (fn [l] (str "RED " label ": " l)) (:red f)) :checked (:checked f) :libraries (count bundle)}))))

(defn- tree-mode [tree]
  (let [{:keys [wasm caps-roots red-roots records]} (walk tree "" {:wasm [] :caps-roots [] :red-roots [] :records []})
        census (or (read-edn (str tree "/build/proof.edn")) {})
        checks (mapv (fn [r] (check-root tree r)) caps-roots)
        on-file (reduce into (set (keys census)) (map :on-file checks))
        missing (vec (sort (filter (fn [w] (not (contains? on-file w))) wasm)))
        rrs (mapv (fn [r] (records-mode (if (= r "") tree (str tree "/" r)) (if (= r "") "records" (str r "/records")))) records)
        red (vec (concat (mapcat :red checks)
                         (map (fn [w] (str "RED " w ": wasm artifact with no proven set on file (build/proof.edn or a caps.proof.edn)")) missing)
                         (mapcat :red rrs)))]
    (report (str tree ": " (count wasm) " wasm artifacts" (if (empty? red) ", all with a proven set on file" "") " · "
                 (count caps-roots) " caps roots, " (reduce + 0 (map :legs checks)) " legs (" (reduce + 0 (map :manifest-only checks)) " manifest-only)" (if (empty? red) ", drift holds" "") " · "
                 (if (seq records) (str (reduce + 0 (map :checked rrs)) " records proven in " (count records) " records tree(s)") "no records/") " · "
                 (count red-roots) " EXPECT-RED fixture dirs skipped")
            red 0)))

(defn- run [a]
  (cond
    (and (= (count a) 2) (= (get a 0) "--root"))
    (let [r (check-root (abs-path (get a 1)) "")]
      (report (str (get a 1) ": " (:legs r) " legs (" (:manifest-only r) " manifest-only)" (if (empty? (:red r)) ", drift holds, every proven set on file" "")) (:red r) (:legs r)))
    (and (= (count a) 2) (= (get a 0) "--records"))
    (let [r (records-mode (abs-path (get a 1)) "records")]
      (report (str (get a 1) ": " (:checked r) " records proven against " (:libraries r) " libraries") (:red r) 0))
    (= (count a) 1) (tree-mode (abs-path (get a 0)))
    :else (do (println "usage: check-caps-drift <tree-root> · check-caps-drift --root <caps-root> · check-caps-drift --records <tree-root>") 2)))

(System/exit
 (try (run (vec *command-line-args*))
      (catch Exception e (println (str "check-caps-drift: ERROR " (ex-message e))) 1)))
