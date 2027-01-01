;; vs-test-timeout: 180
(ns jar-consumer-caps-test
  "W7-A consumer side (IMPL-PLAN §3.7, W7-A gate; W4-D drift + budgets), RE-PROVEN (release-model-PLAN §11.2 G8):
   a dependency vs_wasm_jar's META-INF/vs/caps.edn is NOT taken as leaf facts. The jar is re-proven by
   vs.toolchain.release/prove-jar — its records by the record proof against its own caps.edn, its legs by the import
   proof — and only that proof enters a consumer (build-model/jar-leaf refuses a bare caps.edn). A caps.edn that
   understates the proof, or that nothing in the jar proves, is refused (fails closed). A dep update that widens its
   proven caps diffs in the consumer's bazel.lock.edn; a consumer program whose world widens past its budget fails the
   D2 lockfile gate naming the capability; verify-lock refuses a jar leaf that was not ingested re-proven, and one that
   no longer re-proves to the lock."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.build-jar :as jar]
            [vs.toolchain.release :as rel]))

(defn- thrown [f] (try (f) nil (catch Exception e e)))
(defn- thrown-type [f] (:type (ex-data (thrown f))))
(defn- thrown-msg [f] (let [e (thrown f)] (when e (ex-message e))))

(defn- has-sub [s sub]
  (let [i (str/index-of (str s) sub)] (and (not (nil? i)) (>= i 0))))

(def dep "//src/mini:mini.core")
(def app "//app:main")

;; ── the dependency jar: records under records/<name>/, a caps.edn claiming a :vs set ──────────────────────────────

(defn- rec-ents [nm leaves deps]
  (let [d (str "records/" nm)]
    {(str d "/record") (str "vs-record 1\nname " nm "\n"
                            (str/join (map-indexed (fn [i l] (str "leaf fn " i " \"" l "\"\n")) leaves)))
     (str d "/deps") (str (str/join "\n" deps) (if (seq deps) "\n" ""))}))

(defn- caps-edn [claimed] (jar/caps-bytes (jar/caps-manifest dep "mini.core" {:vs claimed})))

(defn- dep-jar
  "a dependency jar of entries ents and a caps.edn claiming claimed for the :vs leg (nil: no caps.edn)"
  [ents claimed]
  (jar/zip-store (map (fn [[n bs]] {:name n :bytes bs})
                      (if (nil? claimed) ents (assoc ents "META-INF/vs/caps.edn" (caps-edn claimed))))))

;; mini.core/f -> mini.core/g -> System/getenv; mini.core/out writes to stdout and to a file (vs.core/rt-write, spit). It
;; named wasi/fd-write, which the kernel does not export and the host-name table refuses (u4_labels_test.vs, release_test.vs)
(def v1-ents
  (merge (rec-ents "mini.core/g" ["System/getenv"] ["System/getenv"])
         (rec-ents "mini.core/f" ["mini.core/g"] ["mini.core/g"])
         (rec-ents "mini.core/out" ["vs.core/rt-write" "spit"] ["vs.core/rt-write" "spit"])))
(def v1-reach
  #{"wasi:cli/environment" "wasi:filesystem/types" "wasi:filesystem/preopens" "wasi:io/streams"
    "wasi:cli/stdout" "wasi:cli/stderr"})
;; v2 adds mini.core/net, which names js/fetch
(def v2-ents (merge v1-ents (rec-ents "mini.core/net" ["js/fetch"] ["js/fetch"])))
(def v2-reach (into v1-reach #{"wasi:http/outgoing-handler" "wasi:http/types"}))

(def jar-v1 (dep-jar v1-ents v1-reach))
(def jar-v2 (dep-jar v2-ents v2-reach))
(def proof-v1 (rel/prove-jar jar-v1))
(def proof-v2 (rel/prove-jar jar-v2))
(def dep-caps {:vs v1-reach})

(def leaf-v1 (model/jar-leaf proof-v1))
(def leaf-v2 (model/jar-leaf proof-v2))

;; a module leg: a wasm module importing wasi_snapshot_preview1/environ_get (wasi:cli/environment); one importing an
;; unknown module
(def wasm-env (b/bytes-of-ints [0 97 115 109 1 0 0 0 1 4 1 96 0 0 2 38 1 22 119 97 115 105 95 115 110 97 112 115 104 111 116 95 112 114 101 118 105 101 119 49 11 101 110 118 105 114 111 110 95 103 101 116 0 0]))
(def wasm-evil (b/bytes-of-ints [0 97 115 109 1 0 0 0 1 4 1 96 0 0 2 10 1 4 101 118 105 108 1 120 0 0]))
(defn- leg-jar [claimed leg-bytes]
  (jar/pack-jar {:caps {dep {:vs claimed}}} dep "mini.core" {:vs leg-bytes}))

;; ── the proof ──────────────────────────────────────────────────────────────────────────────────────────────────────

(deftest a-valid-proof-passes
  (testing "an honest record jar: the proof recomputes every record's reach and the jar's proven set"
    (is (= dep (:label proof-v1)))
    (is (= dep-caps (:caps proof-v1)))
    (is (= #{"wasi:cli/environment"} (get-in proof-v1 [:reach "mini.core/f"])))
    (is (= {:ok true :records 3 :modules 0} (:cap-verdict proof-v1)))
    (is (= [] (:warnings proof-v1))))
  (testing "a module leg is proven by its imports"
    (let [p (rel/prove-jar (leg-jar #{"wasi:cli/environment"} wasm-env))]
      (is (= {:vs #{"wasi:cli/environment"}} (:caps p)))
      (is (= {:ok true :records 0 :modules 1} (:cap-verdict p)))))
  (testing "the leaf is the PROOF's sets, pinned by the jar digest, with its verdict"
    (is (= dep (:label leaf-v1)))
    (is (= dep-caps (:caps leaf-v1)))
    (is (= (jar/jar-digest jar-v1) (:sha256 leaf-v1)))
    (is (= {:ok true :records 3 :modules 0} (:cap-verdict leaf-v1)))
    (is (not= (:sha256 leaf-v1) (:sha256 leaf-v2))))
  (testing "a caps.edn wider than the proof is a budget, not a lie: the leaf is the proven set, with a WARN row"
    (let [p (rel/prove-jar (dep-jar v1-ents (conj v1-reach "wasi:random/random")))]
      (is (= dep-caps (:caps p)))
      (is (= 1 (count (:warnings p))))
      (is (= :vs (:leg (first (:warnings p)))))
      (is (= ["wasi:random/random"] (:beyond-proof (first (:warnings p)))))
      (is (has-sub (:line (first (:warnings p))) "WARN: jar //src/mini:mini.core"))
      (is (has-sub (:line (first (:warnings p))) "beyond its proof"))
      (is (= [(:line (first (:warnings p)))] (rel/proof-warning-lines {dep p "//other:other" proof-v1}))))))

(deftest a-caps-edn-that-disagrees-with-the-proof-is-refused
  (testing "records reaching wasi:cli/environment under a caps.edn claiming {:vs #{}}: refused naming the path"
    (let [e (thrown #(rel/prove-jar (dep-jar v1-ents #{})))]
      (is (= :release/jar-refused (:type (ex-data e))))
      (is (has-sub (ex-message e) "JAR REFUSED"))
      (is (has-sub (ex-message e) "CAP REFUSED"))
      (is (has-sub (ex-message e) "wasi:cli/environment"))
      (is (has-sub (ex-message e) "mini.core/f -> mini.core/g -> System/getenv"))))
  (testing "a caps.edn naming only part of the reach: the record outside it is named"
    (let [m (thrown-msg #(rel/prove-jar (dep-jar v1-ents #{"wasi:cli/environment"})))]
      (is (has-sub m "CAP REFUSED: record mini.core/out"))
      (is (has-sub m "wasi:cli/stderr"))))
  (testing "a widened dependency whose caps.edn still claims the old set"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar v2-ents v1-reach))) "wasi:http/")))
  (testing "a module leg whose imports reach more than its caps.edn"
    (let [m (thrown-msg #(rel/prove-jar (leg-jar #{} wasm-env)))]
      (is (has-sub m "understates leg :vs"))
      (is (has-sub m "wasi:cli/environment"))))
  (testing "a module leg importing an unknown module: unknown = refused"
    (is (has-sub (thrown-msg #(rel/prove-jar (leg-jar #{} wasm-evil))) "evil/x")))
  (testing "a record of a namespace the jar does not own"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar (merge v1-ents (rec-ents "other.lib/x" [] [])) v1-reach)))
                 "owned by no library")))
  (testing "a dynamic Var reach in a jar that is not :dynamic"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar (merge v1-ents (rec-ents "mini.core/dyn" ["eval"] ["eval"])) v1-reach)))
                 "dynamic Var reach")))
  (testing "a host name no table maps"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar (merge v1-ents (rec-ents "mini.core/ll" ["System/loadLibrary"] ["System/loadLibrary"])) v1-reach)))
                 "does not map"))))

(deftest a-caps-edn-that-lacks-the-proof-is-refused
  (testing "a leg that is not a module: nothing proves its caps"
    (is (has-sub (thrown-msg #(rel/prove-jar (leg-jar v1-reach "mini.core.vs-leg"))) "is not a wasm module")))
  (testing "a caps.edn and nothing else"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar {} v1-reach))) "nothing in the jar proves it")))
  (testing "no caps.edn"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar v1-ents nil))) "has no META-INF/vs/caps.edn")))
  (testing "an entry that is neither a record nor a declared leg"
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar (assoc v1-ents "notes/x.wasm" "x") v1-reach))) "unproven content"))
    (is (has-sub (thrown-msg #(rel/prove-jar (dep-jar (assoc v1-ents "records/stray/f.wasm" "x") v1-reach))) "unproven content")))
  (testing "build-model takes no bare caps.edn as leaf facts"
    (is (= :build-model/unproven-jar (thrown-type #(model/jar-leaf (jar/jar-caps jar-v1) (jar/jar-digest jar-v1)))))
    (is (= :build-model/unproven-jar (thrown-type #(model/jar-leaf (jar/jar-caps jar-v1)))))
    (is (= :build-model/unproven-jar (thrown-type #(model/jar-leaf (assoc proof-v1 :cap-verdict {:ok false})))))
    (is (= :build-model/unproven-jar (thrown-type #(model/jar-leaf (assoc proof-v1 :sha256 "x"))))))
  (testing "a bad proof is refused, never guessed at"
    (is (= :build-model/bad-jar-caps (thrown-type #(model/jar-leaf (assoc proof-v1 :label "not a label")))))
    (is (= :build-model/bad-jar-caps (thrown-type #(model/jar-leaf (assoc proof-v1 :caps {})))))
    (is (= :build-model/unknown-capability (thrown-type #(model/jar-leaf (assoc proof-v1 :caps {:vs #{"wasi:nope/nope"}})))))))

(deftest a-dependency-over-the-consumer-budget-is-refused
  (let [m (thrown-msg #(rel/prove-jar jar-v1 #{"wasi:cli/stdout"}))]
    (is (has-sub m "CAP REFUSED"))
    (is (has-sub m "outside the consumer's budget"))
    (is (has-sub m "wasi:cli/environment")))
  (is (= dep-caps (:caps (rel/prove-jar jar-v1 v1-reach))))
  (is (= dep-caps (:caps (rel/prove-jar jar-v1 {:vs v1-reach})))))

;; ── the consumer ───────────────────────────────────────────────────────────────────────────────────────────────────

(def app-own {:vs #{"wasi:cli/stdout"}})
(def app-manifest {app {:vs {:proven (:vs app-own) :headroom #{}}}})
(def app-lock {:resolved {} :targets {} :caps {app app-own} :generated-digest "0"})
(def app-config
  {:bazel/version 1 :module {:name "consumer" :version "0"}
   :targets [{:label app :rule :vs_binary
              :caps {:vs (into (:vs app-own) (:vs dep-caps))}}]})

(def lock-v1 (model/lock-with-jar-deps app-lock [leaf-v1] {app [dep]}))
(def lock-v2 (model/lock-with-jar-deps app-lock [leaf-v2] {app [dep]}))

(defn- verify
  ([lock] (verify lock nil))
  ([lock jar-proofs]
   (model/verify-lock {:lock-text (model/lock->text lock) :manifest-text (pr-str app-manifest) :jar-proofs jar-proofs})))

(deftest consumer-world-includes-the-proven-jar-caps
  (testing "world = own proven ∪ the jar's proven sets, leg by leg"
    (let [w (model/consumer-world app-own {dep (:caps leaf-v1)} [dep])]
      (is (= (into (:vs app-own) (:vs dep-caps)) (:vs w)))
      (is (contains? (:vs w) "wasi:cli/stdout"))))
  (testing "an unknown jar dep is a hard error"
    (is (= :build-model/unresolved-dep
           (thrown-type (fn [] (model/consumer-world app-own {} [dep])))))))

(deftest consumer-lock-ingests-and-verifies
  (testing "the jar label's proven sets, digest and verdict enter the consumer lock; the consumer's :caps is its world"
    (is (= dep-caps (get-in lock-v1 [:caps dep])))
    (is (= {:jar-sha256 (:sha256 leaf-v1) :cap-verdict {:ok true :records 3 :modules 0}} (get-in lock-v1 [:resolved dep])))
    (is (= [dep] (get-in lock-v1 [:targets app :jar-deps])))
    (is (= (into (:vs app-own) (:vs dep-caps)) (get-in lock-v1 [:caps app :vs]))))
  (testing "check-build-lock's verification passes against the consumer's own packaging manifest"
    (is (= [] (model/lock-manifest-problems lock-v1 app-manifest)))
    (is (= [] (verify lock-v1)))
    (is (= [] (model/lock-caps-problems app-config (:caps lock-v1)))))
  (testing "build-lock verify's re-proof: the jar re-proves to the lock"
    (is (= [] (verify lock-v1 {dep proof-v1}))))
  (testing "a leaf ingested as caps.edn leaf facts (no verdict) fails verify, naming the jar"
    (let [ps (verify (assoc-in lock-v1 [:resolved dep] {:jar-sha256 (:sha256 leaf-v1)}))]
      (is (some (fn [p] (has-sub p (str "jar leaf " dep " carries no ok record-proof verdict"))) ps))
      (is (some (fn [p] (has-sub p "re-ingest with `build-lock jars`")) ps))))
  (testing "a jar that no longer re-proves to the lock, or is refused, or is absent, fails verify"
    (let [ps (verify lock-v1 {dep proof-v2})]
      (is (some (fn [p] (has-sub p "is not the lock's")) ps))
      (is (some (fn [p] (has-sub p "re-proves caps")) ps)))
    (is (some (fn [p] (has-sub p "REFUSED on re-proof: JAR REFUSED")) (verify lock-v1 {dep {:error "JAR REFUSED x"}})))
    (is (some (fn [p] (has-sub p "was not re-proven")) (verify lock-v1 {}))))
  (testing "a recorded jar dep with no leaf in the lock is a verify failure naming the dep"
    (let [bad (assoc-in app-lock [:targets app :jar-deps] [dep])
          ps (model/verify-lock {:lock-text (model/lock->text bad) :manifest-text (pr-str app-manifest)})]
      (is (some (fn [p] (has-sub p (str "jar dep " dep " has no jar leaf"))) ps)))))

(deftest dep-widening-diffs-in-consumer-lock
  (testing "the dep jar widening by js/fetch's caps shows under the jar label and under the consumer"
    (let [d (model/caps-diff (:caps lock-v1) (:caps lock-v2))]
      (is (= #{{:label app :leg :vs :capability "wasi:http/outgoing-handler"}
               {:label app :leg :vs :capability "wasi:http/types"}
               {:label dep :leg :vs :capability "wasi:http/outgoing-handler"}
               {:label dep :leg :vs :capability "wasi:http/types"}}
             (set (:added d))))
      (is (= 4 (count (:added d))))
      (is (= [] (:removed d)))))
  (testing "the consumer program's world now widens past its budget: the D2 lockfile gate names it"
    (is (= #{{:label app :leg :vs :capability "wasi:http/outgoing-handler" :problem :program-over-budget}
             {:label app :leg :vs :capability "wasi:http/types" :problem :program-over-budget}}
           (set (model/lock-caps-problems app-config (:caps lock-v2)))))
    (is (= [] (verify lock-v2)) "without the consumer's config the lock is self-consistent; the budget gate needs the config"))
  (testing "a stale consumer lock (v1 world, v2 jar leaf) is a caps-mismatch, not a silent pass"
    (let [stale (assoc-in lock-v1 [:caps dep] (:caps leaf-v2))]
      (is (= [:caps-mismatch] (mapv :problem (model/lock-manifest-problems stale app-manifest)))))))

;; ── re-proof from disk (build-lock verify, check-build-lock): release/lock-jar-proofs ─────────────────────────────

(def lock-v1-disk (assoc-in lock-v1 [:resolved dep :jar] "jars/mini.core.jar"))

(deftest jar-leaves-re-prove-from-disk
  (testing "the jar at :resolved :jar re-proves to the lock: verify passes"
    (let [ps (rel/lock-jar-proofs lock-v1-disk nil {"jars/mini.core.jar" jar-v1})]
      (is (= [dep] (keys ps)))
      (is (= (:caps proof-v1) (:caps (get ps dep))))
      (is (= [] (verify lock-v1-disk ps)))))
  (testing "the file replaced by a wider jar: verify fails on sha and caps"
    (let [ps (rel/lock-jar-proofs lock-v1-disk nil {"jars/mini.core.jar" jar-v2})]
      (is (some (fn [p] (has-sub p "is not the lock's")) (verify lock-v1-disk ps)))))
  (testing "the file replaced by a lying jar: the refusal is the verify failure"
    (let [ps (rel/lock-jar-proofs lock-v1-disk nil {"jars/mini.core.jar" (dep-jar v1-ents #{})})]
      (is (has-sub (:error (get ps dep)) "JAR REFUSED"))
      (is (some (fn [p] (has-sub p "REFUSED on re-proof")) (verify lock-v1-disk ps)))))
  (testing "the file absent, or no :jar recorded: not re-proven"
    (is (some (fn [p] (has-sub p "was not re-proven")) (verify lock-v1-disk (rel/lock-jar-proofs lock-v1-disk nil {}))))
    (is (some (fn [p] (has-sub p "was not re-proven")) (verify lock-v1 (rel/lock-jar-proofs lock-v1 nil {"jars/mini.core.jar" jar-v1})))))
  (testing "the consumer's budget for the dependency label (bazel.vs.edn :targets) holds on the re-proof"
    (let [cfg {:targets [{:label dep :caps {:vs #{"wasi:cli/stdout"}}}]}
          ps (rel/lock-jar-proofs lock-v1-disk cfg {"jars/mini.core.jar" jar-v1})]
      (is (has-sub (:error (get ps dep)) "outside the consumer's budget"))))
  (testing "a lock with no jar leaf has no proofs to make"
    (is (nil? (rel/lock-jar-proofs app-lock nil {})))))

;; ── the consumer's :cap-changes rows (PLAN §11.3) ─────────────────────────────────────────────────────────────────

(def widen-added {:vs #{"wasi:http/outgoing-handler" "wasi:http/types"}})
(def lock-v1-v2 (model/lock-with-jar-deps lock-v1 [leaf-v2] {app [dep]} {:why "the http client" :by "john"}))

(deftest a-widening-dependency-needs-a-cap-changes-row
  (testing "re-ingesting a widened jar without a reason is refused, naming the dependency and capabilities"
    (let [e (thrown #(model/lock-with-jar-deps lock-v1 [leaf-v2] {app [dep]}))]
      (is (= :build-model/unrecorded-widening (:type (ex-data e))))
      (is (has-sub (ex-message e) dep))
      (is (has-sub (ex-message e) "wasi:http/outgoing-handler"))
      (is (has-sub (ex-message e) "build-lock jars --why"))))
  (testing "with a reason, the lock gains the row and the new sets"
    (is (= [{:label dep :from-sha256 (:sha256 leaf-v1) :to-sha256 (:sha256 leaf-v2)
             :added widen-added :removed {} :why "the http client" :by "john"}]
           (:cap-changes lock-v1-v2)))
    (is (= (:caps leaf-v2) (get-in lock-v1-v2 [:caps dep])))
    (is (= (:sha256 leaf-v2) (get-in lock-v1-v2 [:resolved dep :jar-sha256]))))
  (testing "the row round-trips through the canonical lock text, and the lock still verifies"
    (is (= lock-v1-v2 (model/read-lock (model/lock->text lock-v1-v2))))
    (is (= [] (verify lock-v1-v2))))
  (testing "caps-diff's rule: the widening with its row passes; without one it fails naming the dependency"
    (is (= [] (model/cap-change-problems lock-v1 lock-v1-v2)))
    (let [ps (model/cap-change-problems lock-v1 lock-v2)]
      (is (= 1 (count ps)))
      (is (has-sub (first ps) (str "dependency " dep " widens by wasi:http/outgoing-handler, wasi:http/types")))
      (is (has-sub (first ps) "no :cap-changes row"))))
  (testing "rows are append-only"
    (is (has-sub (first (model/cap-change-problems lock-v1-v2 (assoc lock-v1-v2 :cap-changes []))) "append-only")))
  (testing "a narrowing re-ingest records a row without asking for a reason"
    (let [l (model/lock-with-jar-deps lock-v1-v2 [leaf-v1] {app [dep]})]
      (is (= {:label dep :added {} :removed widen-added :why "narrowed"}
             (select-keys (last (:cap-changes l)) [:label :added :removed :why])))
      (is (= [] (model/cap-change-problems lock-v1-v2 l)))))
  (testing "re-ingesting the same jar adds no row"
    (is (nil? (:cap-changes (model/lock-with-jar-deps lock-v1 [leaf-v1] {app [dep]}))))))

;; ── vs-install build proves its --lib jars before it creates anything ────────────────────────────────────────────────

(deftest lib-jars-are-proved-before-a-build-creates-anything
  (testing "honest jars: one row each, in order, with the proven union and the bytes to ship"
    (let [rows (rel/prove-lib-jars [{:path "a/good.jar" :bytes jar-v1} {:path "b/wide.jar" :bytes (dep-jar v1-ents (conj v1-reach "wasi:random/random"))}])]
      (is (= 2 (count rows)))
      (is (= v1-reach (:caps (first rows))))
      (is (= jar-v1 (:bytes (first rows))))
      (is (= [] (:warnings (first rows))))
      (is (= 1 (count (:warnings (second rows)))))
      (is (= v1-reach (:caps (second rows))))))
  (testing "a refused jar throws naming the jar and the capability, before any later jar is looked at"
    (let [e (thrown #(rel/prove-lib-jars [{:path "a/bad.jar" :bytes (dep-jar v1-ents #{})} {:path "b/never.jar" :bytes nil}]))]
      (is (= :release/jar-refused (:type (ex-data e))))
      (is (= "a/bad.jar" (:path (ex-data e))))
      (is (has-sub (ex-message e) "a/bad.jar: JAR REFUSED"))
      (is (has-sub (ex-message e) "wasi:cli/environment"))))
  (testing "an unreadable jar is a refusal naming its path"
    (is (has-sub (thrown-msg #(rel/prove-lib-jars [{:path "gone.jar" :bytes nil}])) "no library jar gone.jar")))
  (testing "no jars: nothing to prove"
    (is (= [] (rel/prove-lib-jars [])))))
