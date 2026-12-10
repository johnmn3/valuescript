(ns vs.tool.build-lock
  "build-lock <write|caps|verify|caps-diff> … — the bazel.lock.edn tool (Bazel build-out W1-A, :caps by W4-D;
   the library is vs.toolchain.build-model, IMPL-PLAN §3.2, §3.6):

     write <root>   cut the Wave-1 skeleton lock for the project at <root>: read
                    <root>/build/census.edn, stamp its sha256 as :generated-digest,
                    and write <root>/bazel.lock.edn in the canonical text. REFUSES
                    when bazel.lock.edn already exists — a lockfile is never
                    clobbered by the tool; replacing one is a deliberate act
                    (delete it yourself, then write).
     caps <root>    populate :caps (W4-D, item 4): read the packaging manifest
                    <root>/caps.proof.edn (toolchain/build-proof.vs --package) and write
                    its proven sets per leg into :caps — the proven set is what ships —
                    with each target's headroom in the lock census (:targets <label>
                    :headroom). This is the tool's own write path: it rewrites an
                    existing lock only when that lock is the canonical text of its data
                    (one the tool wrote) and REFUSES a hand-edited one; with no lock yet
                    it starts from the skeleton (:generated-digest = sha256 of
                    build/census.edn, else of bazel.vs.edn — the generator's input).
     verify <root>  check <root>/bazel.lock.edn (build-model/verify-lock): canonical
                    text; :generated-digest against its source; :caps against
                    caps.proof.edn and the modules' digests; registry names; and the D2
                    PROGRAM GATE — a program leg whose :caps widens past its declared
                    budget fails, naming the capability. Exit 0 PASS, 1 FAIL.
     caps-diff <old-lock> <root>
                    the CI diff of :caps (D2 program gate): print every capability the
                    lock at <root> adds or drops against <old-lock>, then fail (exit 1)
                    when the new lock fails verify.

   Paths are read against $PWD. Run compiled, `/` preopened as `/`:
     wasmtime run -W threads=y -W shared-memory=y -W exceptions=y -W max-wasm-stack=67108864 \\
       --env PWD=$PWD --dir /::/ build-lock.wasm <args>
   Exit codes: 0 ok · 1 refusal/failure · 2 usage."
  {:vs/lang true}
  (:require [System :as System] [clojure.string :as str]
            [vs.toolchain.build-model :as model]
            [vs.toolchain.sha256 :as sha]))

(def ^:private pwd (or (System/getenv "PWD") "/"))

(defn- abs-path [p] (if (and (> (count p) 0) (= (.charCodeAt p 0) 47)) p (str pwd "/" p)))

(defn- read-or-nil [path] (let [r (wasi/path-read path)] (if (number? r) nil r)))

(defn- write! [p s]
  (let [e (wasi/path-write p s 0)] (when-not (= e 0) (throw (ex-info (str "cannot write " p " (errno " e ")") {})))))

(defn root-texts
  "everything verify-lock reads at root"
  [root]
  (let [manifest-text (read-or-nil (str root "/caps.proof.edn"))
        manifest (when manifest-text (vs.core/read-string manifest-text))
        mods (distinct (for [[_ legs] manifest [_ row] legs] (or (:module row) (:runtime row))))]
    {:lock-text (read-or-nil (str root "/bazel.lock.edn"))
     :config-text (read-or-nil (str root "/bazel.vs.edn"))
     :census-text (read-or-nil (str root "/build/census.edn"))
     :manifest-text manifest-text
     :module-digests (into {} (keep (fn [m] (let [b (read-or-nil (str root "/" m))]
                                              (when b [m (sha/hex b)])))
                                    mods))}))

(defn- verify [root]
  (let [problems (model/verify-lock (root-texts root))]
    (if (empty? problems)
      (do (println (str "build-lock: PASS " root "/bazel.lock.edn")) 0)
      (do (doseq [p problems] (println (str "build-lock: FAIL " root "/bazel.lock.edn: " p))) 1))))

(defn- caps! [root]
  (let [lock-path (str root "/bazel.lock.edn")
        text (read-or-nil lock-path)
        manifest-text (read-or-nil (str root "/caps.proof.edn"))
        source (or (read-or-nil (str root "/build/census.edn")) (read-or-nil (str root "/bazel.vs.edn")))]
    (cond
      (nil? manifest-text)
      (do (println (str "build-lock: ERROR no packaging manifest at " root "/caps.proof.edn"
                        " — run build-proof --package " root " first")) 1)

      (and (some? text) (not= text (model/lock->text (model/read-lock text))))
      (do (println (str "build-lock: REFUSED " lock-path " is not the canonical text of its data"
                        " — the tool never clobbers a lockfile it did not write")) 1)

      (and (nil? text) (nil? source))
      (do (println (str "build-lock: ERROR no build/census.edn or bazel.vs.edn at " root)) 1)

      :else
      ;; the lock is regenerated from the CURRENT sources: :generated-digest is re-stamped from build/census.edn
      ;; (else bazel.vs.edn) every time — DEFECT fixed 2026-11-29 15:29 ET (W4-D, own tool): caps kept the old stamp
      ;; after bazel.vs.edn changed, so its own verify then failed on :generated-digest.
      (let [base (if text
                   (cond-> (model/read-lock text) source (assoc :generated-digest (sha/hex source)))
                   (model/skeleton-lock source))
            lock (model/lock-with-caps base (vs.core/read-string manifest-text))]
        (write! lock-path (model/lock->text lock))
        (println (str "build-lock: :caps <- caps.proof.edn (" (count (:caps lock)) " targets, "
                      (reduce + 0 (map count (vals (:caps lock)))) " legs) -> " lock-path))
        0))))

(defn- caps-diff [old-path root]
  (let [old (read-or-nil old-path)
        new (read-or-nil (str root "/bazel.lock.edn"))]
    (if (or (nil? old) (nil? new))
      (do (println (str "build-lock: ERROR cannot read " (if (nil? old) old-path (str root "/bazel.lock.edn")))) 1)
      (let [d (model/caps-diff (:caps (model/read-lock old)) (:caps (model/read-lock new)))]
        (doseq [r (:added d)] (println (str "build-lock: caps + " (:label r) " " (:leg r) " " (:capability r))))
        (doseq [r (:removed d)] (println (str "build-lock: caps - " (:label r) " " (:leg r) " " (:capability r))))
        (println (str "build-lock: caps-diff " (count (:added d)) " added · " (count (:removed d)) " removed"))
        (verify root)))))

(defn run
  "build-lock <write|caps|verify|caps-diff> … -> exit code."
  [[mode a b]]
  (try
    (case mode
      "write"
      (let [root (abs-path a)
            lock-path (str root "/bazel.lock.edn")
            census (read-or-nil (str root "/build/census.edn"))]
        (cond
          (nil? census)
          (do (println (str "build-lock: ERROR no census at " root "/build/census.edn")) 1)

          (some? (read-or-nil lock-path))
          (do (println (str "build-lock: REFUSED " lock-path
                            " already exists — the tool never clobbers a lockfile"))
              1)

          :else
          (do (write! lock-path (model/lock->text (model/skeleton-lock census)))
              (println (str "build-lock: skeleton lock -> " lock-path))
              0)))

      "caps" (caps! (abs-path a))
      "verify" (verify (abs-path a))
      "caps-diff" (if (nil? b) (do (println "usage: build-lock caps-diff <old-lock> <root>") 2)
                      (caps-diff (abs-path a) (abs-path b)))

      (do (println "usage: build-lock <write|caps|verify> <root> · build-lock caps-diff <old-lock> <root>") 2))
    (catch Exception e
      (println (str "build-lock: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
