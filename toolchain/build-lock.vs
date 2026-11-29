(ns vs.tool.build-lock
  "build-lock <write|verify> <root> — the bazel.lock.edn tool (Bazel build-out W1-A;
   the library is vs.toolchain.build-model, IMPL-PLAN §3.2):

     write <root>   cut the Wave-1 skeleton lock for the project at <root>: read
                    <root>/build/census.edn, stamp its sha256 as :generated-digest,
                    and write <root>/bazel.lock.edn in the canonical text. REFUSES
                    when bazel.lock.edn already exists — a lockfile is never
                    clobbered by the tool; replacing one is a deliberate act
                    (delete it yourself, then write).
     verify <root>  read <root>/bazel.lock.edn back and check it against the
                    canonical text of its own data: exit 0 (PASS) when the file
                    is byte-identical to a fresh render, 1 when not or unreadable.

   Exit codes: 0 ok · 1 refusal/failure · 2 usage."
  {:vs/lang true}
  (:require [vs.toolchain.build-model :as model]))

(defn- read-or-nil [path] (try (slurp path) (catch Exception _ nil)))

(defn run
  "build-lock <write|verify> <root> -> exit code."
  [[mode root]]
  (try
    (case mode
      "write"
      (let [lock-path (str root "/bazel.lock.edn")
            census (read-or-nil (str root "/build/census.edn"))]
        (cond
          (nil? census)
          (do (println (str "build-lock: ERROR no census at " root "/build/census.edn")) 1)

          (some? (read-or-nil lock-path))
          (do (println (str "build-lock: REFUSED " lock-path
                            " already exists — the tool never clobbers a lockfile"))
              1)

          :else
          (do (spit lock-path (model/lock->text (model/skeleton-lock census)))
              (println (str "build-lock: skeleton lock -> " lock-path))
              0)))

      "verify"
      (let [lock-path (str root "/bazel.lock.edn")
            text (read-or-nil lock-path)]
        (cond
          (nil? text)
          (do (println (str "build-lock: ERROR no lockfile at " lock-path)) 1)

          (= text (model/lock->text (model/read-lock text)))
          (do (println (str "build-lock: PASS " lock-path)) 0)

          :else
          (do (println (str "build-lock: FAIL " lock-path
                            " is not the canonical text of its data"))
              1)))

      (do (println "usage: build-lock <write|verify> <root>") 2))
    (catch Exception e
      (println (str "build-lock: ERROR " (ex-message e)))
      1)))

(System/exit (run (vec *command-line-args*)))
