(ns rvs.action
  "rvs.action — vs_library's VS-leg action and the persistent-worker protocol step, as a library (worker.vs is the
   process around it; the tests and the determinism harness call it in-process).

   The action: hash the srcs, roll the §3.3 unit digest, key the action — hashed by W1-B's vs.toolchain.build-keys over
   rvs.spec-keys's input maps (the converged engine-B shape) — tag the srcs with rvs.tagger (Layer 1), and write the
   five declared outputs: the leg artifact (STUB: the unit record; the real leg body comes from the session install
   path), the unit digest, the key, and the §3.7 jar-manifest pair META-INF/vs/artifact.edn + META-INF/vs/caps.edn
   (caps.edn: the tagger's inferred set per namespace, each direct dep's caps as leaf facts, the aggregate world).
   New namespace: no records."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [java.io.File :as jf]
            [vs.cljs.json :as json]
            [vs.toolchain.build-keys :as bk]
            [rvs.spec-keys :as k]
            [rvs.tagger :as tg]))

(defn- mkparents! [p]
  (let [parts (butlast (str/split p #"/"))]
    (loop [acc nil ps parts]
      (when (seq ps)
        (let [d (if (nil? acc) (first ps) (str acc "/" (first ps)))]
          (when (not (= d "")) (jf/-hmkdir d))
          (recur d (rest ps)))))))

(defn write! [p s] (mkparents! p) (spit p s))

(defn under
  "an exec-root-relative path, re-rooted under a request's sandboxDir (multiplex sandboxing) when Bazel sends one"
  [root p]
  (if (or (str/blank? root) (str/starts-with? p "/")) p (str root "/" p)))

(defn expand-args
  "a @flagfile argument becomes its lines (Bazel's multiline param file format)"
  [root args]
  (vec (mapcat (fn [a]
                 (if (str/starts-with? a "@")
                   (remove str/blank? (str/split-lines (slurp (under root (subs a 1)))))
                   [a]))
               args)))

(defn read-input
  "an input's text. A miss names the likely cause: the guest (WASI) cannot follow a symlink out of its preopen, and
   Bazel stages source inputs as symlinks — vs_library hands the worker real-file copies (defs.bzl _guest_copy)"
  [p]
  (try (slurp p)
       (catch Exception e
         (throw (ex-info (str (ex-message e) " [input " p ": a symlinked input whose target leaves the guest's preopen reads as missing]") {:path p})))))

(def multi #{"--src" "--src-path" "--dep-unit" "--dep-caps"})

(defn parse-flags [args]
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

(defn check-flags! [f]
  (let [missing (vec (remove #(get f %) required))]
    (when (seq missing) (throw (ex-info (str "missing flags " missing) {:missing missing})))
    (when (empty? (get f "--src" [])) (throw (ex-info "no --src" {})))
    (when (and (get f "--src-path") (not= (count (get f "--src-path")) (count (get f "--src"))))
      (throw (ex-info "--src-path count differs from --src count" {:src (get f "--src") :src-path (get f "--src-path")})))
    f))

(defn leg-manifest [label ns unit-d key art-d sister-version tool-d]
  {:vs/manifest 1
   :label label
   :legs {:vs {:action-key key :digest art-d :unit-digest unit-d
               :sister {:id :vs :version sister-version :platform :wasm32-wasi}
               :executor {:id "@rules_vs//tools:worker.vs" :digest tool-d}}}
   :identity [key]})

(defn run-action
  "one vs_library VS-leg action from its (expanded) arguments -> {:exit :output :key :unit}. root is the request's
   sandboxDir (nil/\"\" = the exec root): reads and writes are re-rooted under it, but every path that enters the
   key, the unit or a manifest stays the exec-root-relative one Bazel declared."
  ([args] (run-action nil args))
  ([root args]
   (let [at (fn [p] (under root p))
         f (check-flags! (parse-flags (expand-args root args)))
         label (get f "--label") ns (get f "--ns") unit (keyword (or (get f "--unit") "ns"))
         srcs (get f "--src") texts (mapv (fn [p] (read-input (at p))) srcs)
         src-ds (mapv bk/bytes-digest texts)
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
         art-d (k/sha artifact)
         tag (assoc (tg/tag-sources texts) :ns ns)
         leaf (tg/read-leaf-facts (mapv (fn [p] (read-input (at p))) (get f "--dep-caps" [])))
         caps (tg/caps-manifest label tag leaf)]
     (write! (at (get f "--out-artifact")) artifact)
     (write! (at (get f "--out-unit")) (str own "\n"))
     (write! (at (get f "--out-key")) (str (bk/canonical-edn {:label label :leg :vs :key key}) "\n"))
     (write! (at (get f "--out-artifact-manifest"))
             (str (bk/canonical-edn (leg-manifest label ns own key art-d sister-v tool-d)) "\n"))
     (write! (at (get f "--out-caps-manifest")) (str (bk/canonical-edn caps) "\n"))
     {:exit 0 :key key :unit own :caps (:aggregate-world caps)
      :output (str label " key=" key " unit=" own)})))

(defn handle-line
  "one persistent-worker stdin line -> the WorkResponse map to answer with ({:exitCode :output :requestId}), or nil
   for a blank line. stamp prefixes every output (the instance and request count: reuse is visible per response).
   A line that is not a WorkRequest is answered (requestId 0, exitCode 1), never fatal; an action that throws is
   answered exitCode 1 with the request's id."
  [stamp line]
  (when (not (str/blank? line))
    (let [req (try (json/read-str line) (catch Exception e {:rvs/bad-json (ex-message e)}))]
      (cond
        (:rvs/bad-json req) {:exitCode 1 :output (str stamp " ERROR bad WorkRequest JSON: " (:rvs/bad-json req)) :requestId 0}
        (not (map? req)) {:exitCode 1 :output (str stamp " ERROR a WorkRequest is a JSON object") :requestId 0}
        :else
        (let [rid (long (or (get req "requestId") 0))]
          (try
            (let [{:keys [exit output]} (run-action (get req "sandboxDir") (get req "arguments" []))]
              {:exitCode exit :output (str stamp " " output) :requestId rid})
            (catch Exception e
              {:exitCode 1 :output (str stamp " ERROR " (ex-message e)) :requestId rid})))))))
