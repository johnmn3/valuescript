(ns rvs.worker
  "worker.vs — rules_vs's vs_library worker, W3-C PREP prototype (IMPL-PLAN §3.5).

   Speaks Bazel's persistent-worker JSON protocol (requires-worker-protocol=json): started once with
   --persistent_worker, it reads one WorkRequest JSON object per line on stdin
     {\"arguments\":[...], \"inputs\":[{\"path\",\"digest\"}...], \"requestId\":N}
   and answers each with one WorkResponse JSON line on stdout
     {\"exitCode\":0|1, \"output\":\"...\", \"requestId\":N}
   until stdin closes — one process, many actions, no restart per action. requestId 0 (or absent, proto3
   default) is singleplex; a nonzero id is multiplex and is echoed (answers go out in arrival order, which the
   multiplex protocol permits). Without --persistent_worker it runs ONE action from its arguments (a @flagfile
   is expanded), Bazel's non-worker fallback.

   The action (VS leg of vs_library): hash the srcs, roll the §3.3 unit digest, key the action — hashed by W1-B's REAL
   vs.toolchain.build-keys (landed on the integration branch @e26387fb via claude/bazel-w1-keys @fa9ac424; resolved from the @vs tree) over rvs.spec-keys's input
   maps — and write the five declared outputs: the leg artifact (STUB: the
   unit record; the real leg body comes from the session install path, W2-C), the unit digest, the key, and the
   §3.7 jar-manifest pair META-INF/vs/artifact.edn + META-INF/vs/caps.edn (caps leaf facts empty-but-present,
   :caps/status :pending-w4). Every response's output names this process's instance stamp and its request
   count, so reuse is visible from the responses as well as from the pid."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [java.io.File :as jf]
            [vs.cljs.json :as json]
            [vs.toolchain.build-keys :as bk]
            [rvs.spec-keys :as k]))

(def instance (str "vs-worker@" (System/nanoTime)))
(def served (atom 0))

(defn- mkparents! [p]
  (let [parts (butlast (str/split p #"/"))]
    (loop [acc nil ps parts]
      (when (seq ps)
        (let [d (if (nil? acc) (first ps) (str acc "/" (first ps)))]
          (when (not (= d "")) (jf/-hmkdir d))
          (recur d (rest ps)))))))

(defn- write! [p s] (mkparents! p) (spit p s))

(defn- under
  "an exec-root-relative path, re-rooted under a request's sandboxDir (multiplex sandboxing) when Bazel sends one"
  [root p]
  (if (or (str/blank? root) (str/starts-with? p "/")) p (str root "/" p)))

(defn- expand-args
  "a @flagfile argument becomes its lines (Bazel's multiline param file format)"
  [root args]
  (vec (mapcat (fn [a]
                 (if (str/starts-with? a "@")
                   (remove str/blank? (str/split-lines (slurp (under root (subs a 1)))))
                   [a]))
               args)))

(defn- read-input
  "an input's text. A miss names the likely cause: the guest (WASI) cannot follow a symlink out of its preopen, and
   Bazel stages source inputs as symlinks — vs_library hands the worker real-file copies (defs.bzl _guest_copy)"
  [p]
  (try (slurp p)
       (catch Exception e
         (throw (ex-info (str (ex-message e) " [input " p ": a symlinked input whose target leaves the guest's preopen reads as missing]") {:path p})))))

(def multi #{"--src" "--src-path" "--dep-unit"})

(defn- parse-flags [args]
  (loop [m {} as args]
    (if (empty? as)
      m
      (let [f (first as) v (second as)]
        (when (nil? v) (throw (ex-info (str "flag " f " has no value") {:flag f})))
        (if (contains? multi f)
          (recur (update m f (fnil conj []) v) (drop 2 as))
          (recur (assoc m f v) (drop 2 as)))))))

(def required ["--label" "--ns" "--tool-src" "--out-artifact" "--out-unit" "--out-key"
               "--out-artifact-manifest" "--out-caps-manifest"])

(defn- check-flags! [f]
  (let [missing (vec (remove #(get f %) required))]
    (when (seq missing) (throw (ex-info (str "missing flags " missing) {:missing missing})))
    (when (empty? (get f "--src" [])) (throw (ex-info "no --src" {})))
    f))

(defn- leg-manifest [label ns unit-d key art-d sister-version tool-d]
  {:vs/manifest 1
   :label label
   :legs {:vs {:action-key key :digest art-d :unit-digest unit-d
               :sister {:id :vs :version sister-version :platform :wasm32-wasi}
               :executor {:id "@rules_vs//tools:worker.vs" :digest tool-d}}}
   :identity [key]})

(defn- caps-manifest [label ns]
  {:vs/manifest 1
   :label label
   :caps/status :pending-w4
   :namespaces {(str ns) {:vs {:proven #{} :inferred #{}}}}
   :aggregate-world #{}
   :analyzers {:layer1 nil :layer2 nil}})

(defn run-action
  "one vs_library VS-leg action from its (expanded) arguments -> {:exit :output}. root is the request's
   sandboxDir (nil/\"\" = the exec root): reads and writes are re-rooted under it, but every path that enters the
   key, the unit or a manifest stays the exec-root-relative one Bazel declared."
  ([args] (run-action nil args))
  ([root args]
   (let [at (fn [p] (under root p))
         f (check-flags! (parse-flags (expand-args root args)))
         label (get f "--label") ns (get f "--ns") unit (keyword (or (get f "--unit") "ns"))
         srcs (get f "--src") src-ds (mapv (fn [p] (bk/bytes-digest (read-input (at p)))) srcs)
         lsrcs (or (get f "--src-path") srcs)
         own (bk/unit-digest (k/vs-leg-unit-input unit src-ds))
         deps (mapv (fn [p] (str/trim (read-input (at p)))) (get f "--dep-unit" []))
         tool-d (k/sha (read-input (at (get f "--tool-src"))))
         sister-v (if-let [p (get f "--sister-version-file")] (str/trim (read-input (at p))) "unpinned")
         proot (get f "--project-root")
         src-path (let [p (first lsrcs)] (if (and proot (str/starts-with? p (str proot "/"))) (subs p (inc (count proot))) p))
         key (bk/action-key (k/vs-leg-key-input {:unit unit :src-path src-path :own-unit own :dep-units deps}))
         artifact (bk/canonical-edn {:vs/leg-artifact :stub :label label :ns (symbol ns) :unit unit :unit-digest own
                                     :srcs (mapv (fn [p d] [p d]) lsrcs src-ds) :records []})
         art-d (k/sha artifact)]
     (write! (at (get f "--out-artifact")) artifact)
     (write! (at (get f "--out-unit")) (str own "\n"))
     (write! (at (get f "--out-key")) (str (bk/canonical-edn {:label label :leg :vs :key key}) "\n"))
     (write! (at (get f "--out-artifact-manifest"))
             (str (bk/canonical-edn (leg-manifest label ns own key art-d sister-v tool-d)) "\n"))
     (write! (at (get f "--out-caps-manifest")) (str (bk/canonical-edn (caps-manifest label ns)) "\n"))
     {:exit 0 :output (str label " key=" key " unit=" own)})))

(defn- respond! [rid exit output]
  (println (json/write-str {:exitCode exit :output output :requestId rid}))
  (flush))

(defn serve!
  "the persistent-worker loop: one WorkRequest line in, one WorkResponse line out, until stdin closes. A line that
   is not a WorkRequest is answered (requestId 0, exitCode 1) rather than killing the worker; cancel requests are
   never sent (supports-worker-cancellation is not declared)."
  []
  (loop []
    (let [line (read-line)]
      (when line
        (when (not (str/blank? line))
          (let [n (swap! served inc)
                req (try (json/read-str line) (catch Exception e {:rvs/bad-json (ex-message e)}))
                rid (long (or (get req "requestId") 0))]
            (if (:rvs/bad-json req)
              (respond! 0 1 (str instance " req#" n " ERROR bad WorkRequest JSON: " (:rvs/bad-json req)))
              (try
                (let [{:keys [exit output]} (run-action (get req "sandboxDir") (get req "arguments" []))]
                  (respond! rid exit (str instance " req#" n " " output)))
                (catch Exception e
                  (respond! rid 1 (str instance " req#" n " ERROR " (ex-message e))))))))
        (recur)))))

(let [args (vec *command-line-args*)]
  (if (some #(= % "--persistent_worker") args)
    (serve!)
    (let [{:keys [exit output]} (try (run-action args)
                                     (catch Exception e {:exit 1 :output (str "ERROR " (ex-message e))}))]
      (println output)
      (System/exit exit))))
