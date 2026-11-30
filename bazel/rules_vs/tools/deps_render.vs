(ns rvs.deps-render
  "deps_render.vs <basis.edn> <cli-version> <out-dir> <cwd-abs> — the @deps bridge's renderer (IMPL-PLAN §3.5 resolver bridges,
   W3-C prep). Input: the tools.deps basis of a resolution (the .cpcache/<h>.basis the Clojure CLI writes; resolution
   is a LOCK-time act, never a build-time one). Output, into <out-dir>, byte-stable (sorted everywhere):
     maven.lock.edn   the §3.2 :resolved :maven pins  {<lib> {:version :digest \"sha256:<hex>\" :source <url>}}
     deps_lock.json   the same pins for Starlark (json.decode in rules_vs/vs/deps.bzl): name -> coord, version,
                      sha256, url, deps (rules_jvm_external naming: org.clojure/data.json -> org_clojure_data_json)
     deps.BUILD.bazel the @deps hub repo's BUILD file: one java_import per artifact over its pinned jar repo, its
                      resolved deps as deps — the module extension writes this text verbatim (one renderer, VS).
   Absolute local-repo paths in the basis are used only to hash the jars; nothing machine-local is emitted."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.cljs.json :as json]
            [rvs.spec-keys :as k]))

(defn rje-name [lib] (str/replace (str lib) #"[^A-Za-z0-9]" "_"))

(defn jar-url [repo lib version]
  (let [g (namespace lib) a (name lib)]
    (str repo (str/replace g "." "/") "/" a "/" version "/" a "-" version ".jar")))

(defn- local-path
  "a basis jar path made relative to root (the WASI preopen is the working directory, so an absolute path does
   not open)"
  [root p]
  (if (str/starts-with? p (str root "/")) (subs p (inc (count root))) p))

(defn artifacts [basis root]
  (let [libs (:libs basis)
        repo (get-in basis [:mvn/repos "central" :url])
        mvn (filter (fn [[_ v]] (= :mvn (:deps/manifest v))) libs)
        deps-of (fn [lib] (sort (map (comp rje-name first)
                                     (filter (fn [[_ v]] (some #(= % lib) (:dependents v))) mvn))))]
    (sort-by :name
             (map (fn [[lib v]]
                    (let [jar (first (:paths v))]
                      {:name (rje-name lib) :lib (str lib) :version (:mvn/version v)
                       :sha256 (k/sha (slurp (local-path root jar))) :url (jar-url repo lib (:mvn/version v))
                       :deps (vec (deps-of lib))
                       :direct (contains? (:deps basis) lib)}))
                  mvn))))

(defn render-lock-edn [arts cli]
  (str ";; rendered by rules_vs/tools/deps_render.vs from a tools.deps basis (Clojure CLI " cli "); do not edit\n"
       (k/canon {:resolved {:maven (into {} (map (fn [a] [(:lib a) {:version (:version a)
                                                                     :digest (str "sha256:" (:sha256 a))
                                                                     :source (:url a)}]) arts))}})
       "\n"))

(defn render-json [arts lock-digest]
  ;; keys written in sorted order by hand: JSON object order is part of byte stability
  (let [art (fn [a] (str "{\"coord\":" (json/write-str (str (:lib a) ":" (:version a)))
                         ",\"deps\":" (json/write-str (:deps a))
                         ",\"sha256\":" (json/write-str (:sha256 a))
                         ",\"url\":" (json/write-str (:url a)) "}"))]
    (str "{\"artifacts\":{"
         (str/join "," (map (fn [a] (str (json/write-str (:name a)) ":" (art a))) arts))
         "},\"direct\":" (json/write-str (vec (map :name (filter :direct arts))))
         ",\"lock_digest\":" (json/write-str lock-digest)
         ",\"version\":1}\n")))

(defn render-build [arts lock-digest]
  (str "# @deps hub — rendered by rules_vs/tools/deps_render.vs from maven.lock.edn sha256 " lock-digest "; do not edit.\n"
       "load(\"@rules_java//java:defs.bzl\", \"java_import\")\n\n"
       "package(default_visibility = [\"//visibility:public\"])\n"
       (str/join ""
                 (map (fn [a]
                        (str "\njava_import(\n"
                             "    name = \"" (:name a) "\",\n"
                             "    jars = [\"@deps_" (:name a) "//jar:file\"],\n"
                             "    tags = [\"maven_coordinates=" (:lib a) ":" (:version a) "\"],\n"
                             "    deps = [" (str/join ", " (map #(str "\":" % "\"") (:deps a))) "],\n"
                             ")\n"))
                      arts))))

(let [[basis-p cli out root] (vec *command-line-args*)
      basis (read-string (slurp basis-p))
      arts (artifacts basis root)
      lock (render-lock-edn arts cli)
      ld (k/sha lock)]
  (spit (str out "/maven.lock.edn") lock)
  (spit (str out "/deps_lock.json") (render-json arts ld))
  (spit (str out "/deps.BUILD.bazel") (render-build arts ld))
  (println (str "deps-render: " (count arts) " artifacts (" (count (filter :direct arts)) " direct) -> " out
                " · maven.lock.edn sha256 " ld))
  (doseq [a arts] (println (str "  " (:name a) " " (:lib a) ":" (:version a) " sha256 " (:sha256 a)))))
