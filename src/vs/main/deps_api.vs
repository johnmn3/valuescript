;; deps_api.vs — the programs the Clojure CLI runs from its own libraries (ns vs.main.deps-api): `-X:deps f`
;; (clojure.tools.deps.cli.api 0.11.93) and `-Ttools f` (clojure.tools.tools.api 0.3.4), answered here from vs.main.deps,
;; so neither library, nor the Maven classes they are written over, is loaded for them.
(ns vs.main.deps-api
  "What `clojure -X:deps` and `clojure -Ttools` answer."
  (:require [clojure.edn :as edn]
            [clojure.string :as str]
            [vs.main.deps :as d]
            [vs.main.fs :as fs]))

(defn- plain [x] (binding [*print-namespace-maps* false] (pr-str x)))
(defn- fail ([msg] (fail msg nil)) ([msg data] (throw (ex-info msg (or data {})))))

;; how a program is run: {:out (fn [text]) :user-deps file :user it, or nil when it is not there :pprint (fn [value opts]), to :out or opts' :file :exec (fn [dir aliases f args] → exit)}
(def ^:dynamic *io* nil)
(defn- out [& xs] ((:out *io*) (str (str/join " " xs) "\n")))

(defn- in-dir "`(f)` with the folder `dir` for the working one" [dir f]
  (if dir (binding [d/*ctx* (assoc d/*ctx* :pwd (d/canon-path (:pwd d/*ctx*) dir))] (f)) (f)))

(defn- basis [params] (d/create-basis (select-keys params [:root :user :project :extra :aliases :args]) (:user *io*)))
(defn- config "the root and the user's deps, as the tools' lookups read them" []
  (d/create-basis {:project nil :args {:skip-cp true}} (:user *io*)))

(defn- tree [{:keys [file format] :or {format :print} :as opts}]
  (try
    (let [trace (if file
                  (d/read-edn (or (fs/read-text (d/canon-path (:pwd d/*ctx*) file)) (fail (str file " (No such file or directory)"))))
                  (:trace (meta (:libs (basis (assoc opts :args {:trace true}))))))]
      (case format
        :print (doseq [l (d/tree-lines trace opts)] (out l))
        :edn ((:pprint *io*) (d/trace-tree trace) {:ns-maps true})
        (fail (str "Unknown format " format)))
      0)
    (catch :default e (d/say "Error generating tree:" (ex-message e)) 1)))

(def ^:private cli-alias-keys
  #{:deps :replace-deps :extra-deps :override-deps :default-deps :paths :replace-paths :extra-paths :classpath-overrides
    :exec-fn :exec-args :ns-default :ns-aliases :main-opts :jvm-opts})

(defn- aliases [params]
  (let [ms (d/edn-maps params (:user *io*))
        srcs (filter (fn [k] (contains? ms k)) [:root :user :project :extra])
        named (fn [k] (sort (fn [a b] (compare (str a) (str b)))
                            (for [[a v] (:aliases (get ms k)) :when (and (map? v) (some cli-alias-keys (keys v)))] a)))]
    (doseq [a (distinct (mapcat named srcs))]
      (out a (str "(" (str/join ", " (map name (filter (fn [k] (contains? (:aliases (get ms k)) a)) srcs))) ")")))
    0))

(def ^:private license-abbrev
  {"3-Clause BSD License" "BSD-3-Clause-Attribution"
   "Apache 2.0" "Apache-2.0"
   "Apache License 2.0" "Apache-2.0"
   "Apache License Version 2.0" "Apache-2.0"
   "Apache License, Version 2.0" "Apache-2.0"
   "Apache Software License - Version 2.0" "Apache-2.0"
   "Apache v2" "Apache-2.0"
   "BSD 3-Clause License" "BSD-3-Clause-Attribution"
   "Eclipse Public License" "EPL-1.0"
   "Eclipse Public License (EPL)" "EPL-1.0"
   "Eclipse Public License - v 1.0" "EPL-1.0"
   "Eclipse Public License 1.0" "EPL-1.0"
   "Eclipse Public License, Version 1.0" "EPL-1.0"
   "Eclipse Public License 2.0" "EPL-2.0"
   "Eclipse Public License version 2" "EPL-2.0"
   "GNU Affero General Public License (AGPL) version 3.0" "AGPL-3.0"
   "GNU General Public License, version 2 (GPL2), with the classpath exception" "GPL-2.0-with-classpath-exception"
   "GNU General Public License, version 2 with the GNU Classpath Exception" "GPL-2.0-with-classpath-exception"
   "GNU General Public License, version 2" "GPL-2.0"
   "GNU Lesser General Public License (LGPL)" "LGPL"
   "JSON License" "JSON"
   "MIT License" "MIT"
   "MIT license" "MIT"
   "Mozilla Public License" "MPL"
   "The Apache Software License, Version 2.0" "Apache-2.0"
   "The BSD 3-Clause License (BSD3)" "BSD-3-Clause-Attribution"
   "The MIT License" "MIT"})

(defn- license-info [lib coord config]
  (let [m (:deps/manifest coord)
        model (cond (= m :mvn) (let [[g a v] (d/mvn-gav lib coord)] (d/pom-model config [g a v]))
                    (= m :pom) (d/local-pom (:deps/root coord) config)
                    (= m :jar) (d/jar-pom (:local/root coord) config))
        [n u] (first (:licenses model))]
    (when (or n u) (cond-> {} n (assoc :name n) u (assoc :url u)))))

(defn- deps-list [{:keys [license format] :or {license :short format :print} :as params}]
  (let [b (basis params)
        rows (for [lib (sort d/sym-compare (keys (:libs b)))]
               (let [c (get (:libs b) lib) i (license-info lib c b)] [lib (cond-> c i (assoc :license i))]))]
    (if (= format :edn)
      ((:pprint *io*) (into {} rows) {:sorted true})
      (doseq [[lib c] rows]
        (let [n (when (contains? #{:full :short} license) (:name (:license c)))
              n (if (and n (= license :short)) (get license-abbrev n n) n)]
          (out (d/coord-summary lib c) (if n (str " (" n ")") "")))))
    0))

(defn- git-url [lib coord] (or (:git/url coord) (d/auto-git-url lib)))

(defn- versions "every coordinate of type `t` (:mvn, :git) a library is published at, oldest first" [lib coord t config]
  (case t
    :mvn (for [v (d/all-versions lib config) :when (not (str/ends-with? v "-SNAPSHOT"))] {:mvn/version v})
    :git (when-let [url (and (namespace lib) (git-url lib coord))]
           (try (doall (for [t (d/git-tags url)] {:git/tag t :git/sha (subs (d/git-resolve url t) 0 7)})) (catch :default _ nil)))
    nil))

(defn- coord-kind [coord]
  (cond (:mvn/version coord) :mvn (:local/root coord) :local
        (some (fn [k] (contains? coord k)) [:git/url :git/tag :git/sha :sha :tag]) :git))

;; ── the installed tools: clojure.tools.deps.tool ────────────────────────────────────

(defn- tool-dir [] (str (fs/dirname (or (:user-deps *io*) "")) "/tools"))
(defn- tool-file [t] (str (tool-dir) "/" t ".edn"))
(defn resolve-tool "{:lib l :coord c} of an installed tool, or nil" [t]
  (when-let [s (and (fs/file? (tool-file t)) (fs/read-text (tool-file t)))] (d/read-edn s)))
(defn- tool-names []
  (sort (for [n (fs/list-names (tool-dir)) :when (str/ends-with? n ".edn")] (subs n 0 (- (count n) 4)))))

(def ^:private tools-tool
  "{:lib io.github.clojure/tools.tools\n :coord {:git/tag \"v0.3.4\"\n         :git/sha \"0e9e6c8b409ac916ad6f2ec5bc075bbcb09545c0\"}}\n")
(defn ensure-tools! "the script's first step: the user's tools folder holds the tool named tools" [user-deps]
  (let [d (str (fs/dirname user-deps) "/tools") f (str d "/tools.edn")]
    (when-not (fs/file? f) (fs/mkdirs d) (fs/write-file f tools-tool))))

(defn- tool-usage [lib coord config]
  (let [[lib c] (d/canonicalize lib coord config (:pwd d/*ctx*)) c (merge c (d/manifest-type lib c))]
    (when (= :deps (:deps/manifest c)) (:tools/usage (d/slurp-deps (str (:deps/root c) "/deps.edn"))))))

(defn tool-args
  "make-classpath2's resolve-tool-args: the alias arguments of the tool installed as `n`"
  [user-deps n]
  (binding [*io* {:user-deps user-deps}]
    (let [{:keys [lib coord]} (resolve-tool n)]
      (when-not lib (fail (str "Unknown tool: " n) {:tool n}))
      (if (= lib 'io.github.clojure/tools.tools)
        ;; answered here (program): its source is not fetched
        {:replace-deps {} :ns-default 'clojure.tools.tools.api :ns-aliases nil}
        (let [{:keys [ns-default ns-aliases]} (tool-usage lib coord {})]
          {:replace-deps {lib coord} :ns-default ns-default :ns-aliases ns-aliases})))))

(defn- install-tool [lib coord as]
  (let [cfg (config)
        c (merge coord (d/manifest-type lib coord))]
    (d/coord-paths lib c cfg)
    (fs/mkdirs (tool-dir))
    (when-not (fs/write-file (tool-file as) (str (plain {:lib lib :coord coord}) "\n"))
      (fail (str "cannot write " (tool-file as))))))

(defn- find-versions [{:keys [lib tool n] :or {n 8} :as args}]
  (let [cfg (config)
        cut (fn [xs] (if (= n :all) xs (take-last n xs)))
        groups (cond
                 tool (if-let [{:keys [lib coord]} (resolve-tool (name tool))]
                        [(versions lib coord (coord-kind coord) cfg)]
                        (fail (str "Unknown tool: " tool) {:tool tool}))
                 lib [(versions lib {} :mvn cfg) (versions lib {} :git cfg)]
                 :else (fail "Either :lib or :tool must be provided to find versions" args))]
    (doseq [g groups c (cut g)] (out (plain c)))
    0))

;; ── git-resolve-tags ───────────────────────────────────────────────────────

(defn- git-resolve-tags [_]
  (try
    (let [file (d/canon-path (:pwd d/*ctx*) "deps.edn")
          found (atom 0)
          one (fn [lib {untag :tag unsha :sha :git/keys [url tag sha] :as c}]
                (let [u (or url (d/auto-git-url lib)) t (or tag untag) s (or sha unsha)]
                  (if-let [full (when t (d/git-resolve u t))]
                    (if (= s full)
                      c
                      (do (d/say "Resolved" t "=>" full "in" u)
                          (swap! found inc)
                          (cond-> {:git/tag t :git/sha (subs full 0 7)} url (assoc :git/url url))))
                    c)))
          walk (fn walk [x]
                 (cond (map? x) (into {} (map (fn [[k v]]
                                                (let [v (walk v)]
                                                  [k (if (and (symbol? k) (map? v) (some (fn [q] (and (keyword? q) (= "git" (namespace q)))) (keys v))) (one k v) v)]))
                                              x))
                       (vector? x) (mapv walk x)
                       (set? x) (set (map walk x))
                       (list? x) (apply list (map walk x))
                       :else x))]
      (d/say "Resolving git tags in" "deps.edn" "...")
      (let [m (walk (d/slurp-deps file))]
        (if (= 0 @found)
          (d/say "No unresolved tags found.")
          ((:pprint *io*) m {:margin 100 :miser 80 :file file}))
        0))
    (catch :default e (d/say "Error resolving tags." (ex-message e)) 1)))

;; ── mvn-pom: clojure.tools.deps.gen.pom ──────────────────────────────────────────
;; An element is [tag children attribute-text], a child an element, a text (its bytes as the file has them) or a comment
;; [:comment text]. The whitespace between elements is the printer's.

(defn- esc [s] (-> (str s) (str/replace "&" "&amp;") (str/replace "<" "&lt;") (str/replace ">" "&gt;")))
(defn- el [tag & kids] [tag (vec (remove nil? kids)) ""])
(defn- txt [tag s] [tag [(esc s)] ""])

(defn- xml-read "the document element of the XML text `s`" [s]
  (loop [i 0 stack [["" [] ""]]]
    (let [j (or (str/index-of s "<" i) (count s))
          t (subs s i j)
          add (fn [st x] (conj (pop st) (update (peek st) 1 conj x)))
          stack (if (str/blank? t) stack (add stack t))
          at (fn [p] (str/starts-with? (subs s j (min (count s) (+ j (count p)))) p))
          end (fn [p] (let [e (str/index-of s p j)] (if e (+ e (count p)) (count s))))]
      (cond
        (= j (count s)) (first (filter (fn [x] (and (vector? x) (not= :comment (first x)))) (second (first stack))))
        (at "<!--") (let [e (end "-->")] (recur e (add stack [:comment (subs s (+ j 4) (- e 3))])))
        (at "<![CDATA[") (let [e (end "]]>")] (recur e (add stack (esc (subs s (+ j 9) (- e 3))))))
        (or (at "<?") (at "<!")) (recur (end ">") stack)
        (at "</") (recur (end ">") (if (next stack) (add (pop stack) (peek stack)) stack))
        :else (let [e (end ">") self? (= "/" (subs s (- e 2) (dec e)))
                    head (subs s (inc j) (- e (if self? 2 1)))
                    [_ tag attrs] (re-matches #"(?s)([^\s]+)(.*)" head)
                    x [tag [] (str/trimr attrs)]]
                (recur e (if self? (add stack x) (conj stack x))))))))

(defn- xml-lines [x ind]
  (let [pad (apply str (repeat ind " "))]
    (if (= :comment (first x))
      [(str pad "<!--" (second x) "-->")]
      (let [[tag kids attrs] x]
        (cond (empty? kids) [(str pad "<" tag attrs "/>")]
              (every? string? kids) [(str pad "<" tag attrs ">" (apply str kids) "</" tag ">")]
              :else (concat [(str pad "<" tag attrs ">")]
                            (mapcat (fn [k] (if (string? k) [(str pad "  " (str/trim k))] (xml-lines k (+ ind 2)))) kids)
                            [(str pad "</" tag ">")]))))))

(defn- put-in "`x` with the element at the path of tags replaced by `new`, or added last" [x [t & more] new]
  (let [kids (second x)
        i (first (keep-indexed (fn [i k] (when (and (vector? k) (= t (first k))) i)) kids))
        v (if more (put-in (if i (nth kids i) (el t)) more new) new)]
    (assoc x 1 (if i (assoc kids i v) (conj kids v)))))

(defn- dep-el [[lib {:keys [mvn/version exclusions optional] :as c}]]
  (if version
    (let [[g a cl] (d/lib-names lib)]
      (el "dependency" (txt "groupId" g) (txt "artifactId" a) (txt "version" version)
          (when cl (txt "classifier" cl))
          (when (seq exclusions)
            (apply el "exclusions" (map (fn [e] (el "exclusion" (txt "groupId" (or (namespace e) (name e))) (txt "artifactId" (name e)))) exclusions)))
          (when optional (txt "optional" "true"))))
    (do (d/say "Skipping coordinate:" (binding [*print-namespace-maps* false] (print-str c))) nil)))

(defn- repo-el [[n {:keys [url snapshots releases]}]]
  (let [policy (fn [t {:keys [enabled update checksum]}]
                 (el t (when (some? enabled) (txt "enabled" enabled))
                     (when update (txt "updatePolicy" (if (keyword? update) (name update) (str "interval:" update))))
                     (when checksum (txt "checksumPolicy" (name checksum)))))]
    (el "repository" (txt "id" n) (txt "url" url) (when releases (policy "releases" releases)) (when snapshots (policy "snapshots" snapshots)))))

(defn- paths-of "the basis's paths, an alias's among them spelled out" [b]
  (let [m (assoc (:aliases b) :paths (:paths b))]
    (loop [acc [] ps (list (:paths b))]
      (let [p (first ps) more (rest ps)]
        (cond (nil? p) acc
              (string? p) (recur (conj acc p) more)
              (keyword? p) (let [r (get m p)] (recur acc (if (coll? r) (concat r more) (cons r more))))
              :else (recur acc (concat more p)))))))

(defn- sync-pom
  "the pom.xml text of `b`'s deps, paths and repositories over the text `old`, or a new one for `lib` at `version`"
  [old {:keys [deps repos paths lib version]}]
  (let [[p & skipped] paths
        skip (fn [] (when (and p (seq skipped)) (apply d/say "Skipping paths:" skipped)))
        _ (when-not old (skip))
        deps (apply el "dependencies" (map dep-el deps))
        _ (when old (skip))
        src (when p (txt "sourceDirectory" p))
        repos (when (or (seq repos) (not old)) (apply el "repositories" (map repo-el repos)))
        x (if old
            (cond-> (put-in (xml-read old) ["dependencies"] deps)
              src (put-in ["build" "sourceDirectory"] src)
              repos (put-in ["repositories"] repos)
              lib (put-in ["groupId"] (txt "groupId" (namespace lib)))
              lib (put-in ["artifactId"] (txt "artifactId" (name lib)))
              lib (put-in ["name"] (txt "name" (name lib)))
              version (put-in ["version"] (txt "version" version)))
            [ "project"
             (vec (remove nil? [(txt "modelVersion" "4.0.0") (txt "packaging" "jar") (txt "groupId" (namespace lib)) (txt "artifactId" (name lib))
                                (txt "version" (or version "0.1.0")) (txt "name" (name lib)) deps (when src (el "build" src)) repos]))
             (str " xmlns=\"http://maven.apache.org/POM/4.0.0\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\""
                  " xsi:schemaLocation=\"http://maven.apache.org/POM/4.0.0 http://maven.apache.org/xsd/maven-4.0.0.xsd\"")])]
    (str "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" (str/join "\n" (xml-lines x 0)) "\n")))

(defn- mvn-pom [{:keys [argmaps] :as opts}]
  (try
    (let [b (basis (if argmaps (assoc opts :aliases (vec (concat argmaps (:aliases opts)))) opts))
          dir (:pwd d/*ctx*) file (str dir "/pom.xml") old (when (fs/file? file) (fs/read-text file)) n (fs/basename dir)]
      (fs/write-file file (sync-pom old {:deps (remove (fn [[_ c]] (seq (:dependents c))) (:libs b))
                                         :repos (remove (fn [[_ r]] (= "https://repo1.maven.org/maven2/" (:url r))) (:mvn/repos b))
                                         :paths (paths-of b) :lib (when-not old (symbol n n))}))
      0)
    (catch :default e (d/say "Error generating pom manifest:" (ex-message e)) 1)))

(defn- two [n] (if (< n 10) (str "0" n) (str n)))
(defn- stamp "a time in ms: [as Maven writes one, yyyyMMddHHmmss UTC; as java.util.Properties does]" [ms]
  (let [s (quot ms 1000) days (quot s 86400) t (rem s 86400)
        z (+ days 719468) era (quot z 146097) doe (rem z 146097)
        yoe (quot (- doe (quot doe 1460) (- (quot doe 36524)) (quot doe 146096)) 365)
        doy (- doe (- (+ (* 365 yoe) (quot yoe 4)) (quot yoe 100)))
        mp (quot (+ (* 5 doy) 2) 153) day (inc (- doy (quot (+ (* 153 mp) 2) 5))) mon (if (< mp 10) (+ mp 3) (- mp 9))]
    (let [y (+ yoe (* 400 era) (if (<= mon 2) 1 0)) hh (two (quot t 3600)) mm (two (quot (rem t 3600) 60)) ss (two (rem t 60))]
      [(str y (two mon) (two day) hh mm ss)
       (str (nth ["Thu" "Fri" "Sat" "Sun" "Mon" "Tue" "Wed"] (rem days 7)) " "
            (nth ["Jan" "Feb" "Mar" "Apr" "May" "Jun" "Jul" "Aug" "Sep" "Oct" "Nov" "Dec"] (dec mon)) " " (two day) " " hh ":" mm ":" ss " UTC " y)])))

(defn- mvn-install [{:keys [jar pom lib version classifier local-repo]}]
  (out "Installing" jar (if pom (str "and " pom) ""))
  (let [at (fn [p] (d/canon-path (:pwd d/*ctx*) (str p)))
        ids (fn [text] (let [x (xml-read text)
                             v (fn [x t] (when x (some (fn [k] (when (and (vector? k) (= t (first k))) k)) (second x))))
                             s (fn [t] (some (fn [e] (when-let [k (v e t)] (str/trim (apply str (second k))))) [x (when (not= t "artifactId") (v x "parent"))]))]
                         [(s "groupId") (s "artifactId") (s "version") text]))
        [g a v text] (cond
                       pom (if (fs/file? (at pom)) (ids (fs/read-text (at pom))) (fail (str "Pom file not found: " pom) {:class "FileNotFoundException" :at "clojure.tools.deps.cli.api/read-pom-file"}))
                       lib [(namespace lib) (name lib) version (sync-pom nil {:lib lib :version version})]
                       :else (if-not (and jar (fs/file? (at jar)))
                               (fail (str "Jar file not found: " jar) {:class "FileNotFoundException" :at "clojure.tools.deps.cli.api/read-pom-in-jar"})
                               (if-let [p (first (filter (fn [n] (and (str/starts-with? n "META-INF/") (str/ends-with? n "pom.xml")))
                                                         (str/split (or (:out (d/run ["unzip" "-Z1" (at jar)])) "") #"\n")))]
                                 (ids (:out (d/run ["unzip" "-p" (at jar) p])))
                                 (fail (str "Jar file does not contain pom: " jar) {:class "IOException" :at "clojure.tools.deps.cli.api/read-pom-in-jar"}))))
        base (or local-repo (d/local-repo (config)))
        ad (str base "/" (d/group-path g) "/" a) dir (str ad "/" v)
        jn (str a "-" v (if classifier (str "-" classifier) "") ".jar") pn (str a "-" v ".pom")
        meta-file (str ad "/maven-metadata-local.xml")
        known (when (fs/file? meta-file)
                (map second (re-seq #"<version>([^<]*)</version>" (or (second (str/split (fs/read-text meta-file) #"<versions>")) ""))))
        vs (sort d/compare-versions (distinct (concat known [v])))]
    (when-not (fs/file? (at jar)) (fail (str "Jar file not found: " jar)))
    (fs/mkdirs dir)
    (when-not (and (fs/copy-file (at jar) (str dir "/" jn)) (fs/write-file (str dir "/" pn) text)) (fail (str "cannot write " dir)))
    (fs/write-file (str dir "/_remote.repositories")
                   (str "#NOTE: This is a Maven Resolver internal implementation file, its format can be changed without prior notice.\n"
                        "#" (second (stamp (:now d/*ctx*))) "\n"
                        jn ">=\n" pn ">=\n"))
    (when-not (str/ends-with? v "-SNAPSHOT")
      (fs/write-file meta-file
                     (str "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
                          (str/join "\n" (xml-lines (el "metadata" (txt "groupId" g) (txt "artifactId" a)
                                                        (el "versioning" (txt "release" (last vs)) (apply el "versions" (map (fn [x] (txt "version" x)) vs))
                                                            (txt "lastUpdated" (first (stamp (:now d/*ctx*)))))) 0)) "\n")))
    (out "Installed to" dir)
    0))

;; ── prep ────────────────────────────────────────────────────────────────

(defn prep-libs!
  "clojure.tools.deps/prep-libs!: runs the prep function of each library of `libs` that needs one"
  [libs {:keys [force log current] :or {log :info}}]
  (let [here (:pwd d/*ctx*) info? (contains? #{:info :debug} log) debug? (= :debug log)]
    (doseq [[lib c] (cond-> (into [] libs) current (conj ["current project" {:local/root here :deps/manifest :deps :deps/root here}]))]
      (if-let [{f :fn :keys [alias ensure exec-args]} (d/prep-info c)]
        (let [root (:deps/root c)
              there? (when ensure (let [e (d/canon-path root ensure)] (or (fs/file? e) (fs/directory? e))))
              un? (and ensure (not there?))]
          (when debug? (out lib "-" (if un? "unprepped" "prepped")))
          (when (or force un?)
            (when info? (out "Prepping" lib "in" root))
            (let [x ((:exec *io*) root alias f exec-args)]
              (cond (= x 0) nil
                    (= x 1) (fail (str "Prep function could not be resolved: " f) {:lib lib})
                    :else (fail (str "Error building " lib) {:lib lib :exit x})))))
        (when debug? (out lib "- no prep"))))))

(defn- prep [params] (prep-libs! (:libs (basis params)) params) 0)

;; ── help: the programs' own documentation, read from the library's source ─────────────────

(defn- api-source [config]
  (let [[lib c] [(quote org.clojure/tools.deps.cli) (get-in d/root-deps [:aliases :deps :replace-deps 'org.clojure/tools.deps.cli])]
        [g a v] (d/mvn-gav lib c)
        jar (or (d/artifact-file config [g a v "jar" nil]) (fail (str "Could not find artifact " g ":" a ":jar:" v)))]
    (:out (d/run ["unzip" "-p" jar "clojure/tools/deps/cli/api.clj"]))))

(defn- api-docs "[ns-doc [[name arglists doc] …]] of a namespace's source text" [text]
  (let [form (fn [i] (edn/read-string {:default tagged-literal} (subs text i)))
        skip (fn [i] (loop [i i] (if (contains? #{" " "\n" "\t"} (subs text i (inc i))) (recur (inc i)) i)))
        str-end (fn [i] (loop [i (inc i)] (let [c (subs text i (inc i))] (cond (= c "\\") (recur (+ i 2)) (= c "\"") (inc i) :else (recur (inc i))))))
        doc-at (fn [i] (let [i (skip i)] (if (= "\"" (subs text i (inc i))) [(form i) (skip (str-end i))] [nil i])))
        ns-at (str/index-of text "(ns ")
        ns-doc (let [i (skip (+ ns-at 4))] (first (doc-at (+ i (count (str (form i)))))))]
    [ns-doc
     (loop [i 0 acc []]
       (if-let [j (str/index-of text "\n(defn " i)]
         (let [k (+ j 7) n (form k) [dc a] (doc-at (+ k (count (str n))))]
           (recur (inc j) (conj acc [(str n) (list (form a)) dc])))
         (sort (fn [a b] (compare (first a) (first b))) acc)))]))

(defn- print-doc [ns-name [n arglists doc]]
  (out "-------------------------")
  (out (str ns-name "/" n))
  (out (plain arglists))
  (when doc (out " " doc)))

(defn- help-dir [ns-name _] (doseq [[n] (second (api-docs (api-source (config))))] (out n)) 0)
(defn- help-doc [ns-name {f :fn}]
  (let [[nd fs] (api-docs (api-source (config)))]
    (if f
      (if-let [x (first (filter (fn [x] (= (name f) (first x))) fs))]
        (print-doc ns-name x)
        (fail (str "Unable to resolve " f)))
      (do (when-not (str/blank? nd) (out nd) (out ""))
          (doseq [x fs] (print-doc ns-name x))))
    0))

;; ── -Ttools: clojure.tools.tools.api ──────────────────────────────────────────────

(defn- installed [as lib coord & more] (apply out (str as ":") "Installed" (d/coord-summary lib coord) more))

(defn- tools-install [{:keys [as] :as args}]
  (let [lib (first (filter (fn [k] (and (symbol? k) (namespace k))) (keys args))) coord (get args lib)]
    (when-not (and lib coord as) (fail "Missing required args, syntax: clj -Ttools install lib-name coord :as tool-name" args))
    (let [url (git-url lib coord)
          coord (cond-> coord (and (:git/tag coord) (nil? (:git/sha coord))) (assoc :git/sha (d/git-resolve url (:git/tag coord))))
          [lib coord] (d/canonicalize lib coord (config) (:pwd d/*ctx*))]
      (when-not (and lib coord) (fail (str "Could not resolve tool: " (pr-str args)) args))
      (install-tool lib coord as)
      (installed as lib coord)
      0)))

(defn- release? [{:keys [git/tag mvn/version]}]
  (when-let [v (or tag version)] (let [v (str/lower-case v)] (not (some (fn [s] (str/includes? v s)) ["a" "b" "m" "rc" "cr"])))))

(defn- same-version? [lib a b cfg]
  (let [k (coord-kind a)]
    (and (= k (coord-kind b))
         (if (= k :mvn)
           (= 0 (d/compare-versions (:mvn/version a) (:mvn/version b)))
           (let [url (git-url lib a) sha (fn [c] (d/git-resolve url (or (:git/sha c) (:git/tag c))))] (= (sha a) (sha b)))))))

(defn- install-1 [lib coord as cfg]
  (let [current (resolve-tool as)
        coord (or coord (:coord current))
        kind (when coord (coord-kind coord))
        all (fn [k] (filter release? (versions lib coord k cfg)))
        found (if kind (all kind) (or (seq (all :git)) (all :mvn)))
        latest (let [l (last found)] (when (or coord l) (merge coord l)))]
    (cond (nil? latest) (out (str as ":") "Did not find versions for" lib)
          (and current (= lib (:lib current)) (same-version? lib (:coord current) latest cfg))
          (out (str as ":") "Skipping, newest installed" (d/coord-summary lib latest))
          :else (let [[_ c] (d/canonicalize lib latest cfg (:pwd d/*ctx*))]
                  (d/coord-paths lib (merge c (d/manifest-type lib c)) cfg)
                  (fs/mkdirs (tool-dir))
                  (fs/write-file (tool-file as) (str (plain {:lib lib :coord latest}) "\n"))
                  (installed as lib latest (plain latest))))))

(defn- install-latest [{:keys [lib tool as coord] :as args}]
  (let [cfg (config)]
    (cond (empty? args) (doseq [t (tool-names)]
                          (try (install-1 (:lib (resolve-tool t)) nil t cfg) (catch :default e (out (str t ":") "Failed:" (ex-message e)))))
          (and lib as) (install-1 lib coord as cfg)
          tool (if-let [i (resolve-tool tool)] (install-1 (:lib i) (:coord i) tool cfg) (fail (str "Tool not found: " tool)))
          :else (fail "Missing required args, install-latest requires either :tool or both :lib and :as" args))
    0))

(defn- tools-list [_]
  (let [rows (cons ["TOOL" "LIB" "TYPE" "VERSION"]
                   (for [t (tool-names)]
                     (let [{:keys [lib coord]} (resolve-tool t) sha (:git/sha coord)]
                       [t (str lib) (str (coord-kind coord)) (str (or (:mvn/version coord) (:git/tag coord) (when sha (subs sha 0 (min 7 (count sha))))))])))
        w (fn [i] (+ 2 (apply max (map (fn [r] (count (nth r i))) rows))))
        ws [(w 0) (w 1) (w 2)]
        pad (fn [s n] (str s (apply str (repeat (- n (count s)) " "))))]
    (doseq [r rows] (out (str (pad (nth r 0) (nth ws 0)) (pad (nth r 1) (nth ws 1)) (pad (nth r 2) (nth ws 2)) (nth r 3))))
    0))

(defn- tools-show [{:keys [tool] :as args}]
  (when (nil? tool) (fail "Missing required arg :tool" args))
  (if-let [{:keys [lib coord] :as info} (resolve-tool tool)]
    (let [{:keys [ns-default ns-aliases]} (tool-usage lib coord (config))]
      ((:pprint *io*) info nil)
      (out "Default namespace: " ns-default)
      (doseq [[a _] ns-aliases] (out "Namespace alias: " a)))
    (out (str "Tool not found: " tool)))
  0)

(defn- tools-remove [{:keys [tool] :as args}]
  (when (nil? tool) (fail "Missing required arg :tool" args))
  (out (if (and (fs/file? (tool-file tool)) (fs/unlink (tool-file tool))) "Tool removed" "Tool not found or could not be removed"))
  0)

(defn- not-found [f] (d/say "Namespace" (namespace f) "loaded but function not found:" (name f)) 1)

(defn program
  "the program the function symbol `f` names here, (fn [args] → exit), or nil when it is not one of these"
  [f args]
  (case (namespace f)
    "clojure.tools.deps.cli.api"
    (get {"tree" tree "list" deps-list "aliases" aliases "find-versions" find-versions "git-resolve-tags" git-resolve-tags
          "mvn-pom" mvn-pom "mvn-install" mvn-install "prep" prep} (name f) (fn [_] (not-found f)))
    "clojure.tools.deps.cli.help"
    (when (contains? #{nil 'clojure.tools.deps.cli.api} (:ns args))
      (let [n "clojure.tools.deps.cli.api"]
        (get {"doc" (fn [a] (help-doc n a)) "dir" (fn [a] (help-dir n a))} (name f) (fn [_] (not-found f)))))
    "clojure.tools.tools.api"
    (get {"install" tools-install "install-latest" install-latest "list" tools-list "show" tools-show "remove" tools-remove}
         (name f) (fn [_] (not-found f)))
    nil))

(defn run-program
  "`p` (program's answer) run over `args` under deps' context `ctx` and *io* `io` -> its exit code; a failure prints as
   clojure.main reports one"
  [ctx io f p args]
  (d/with-context ctx
    (fn []
      (binding [*io* io]
        (in-dir (:dir args)
                (fn []
                  (try (p args)
                       (catch :default e
                         (let [{:keys [class at]} (ex-data e)]
                           (d/say (str "Execution error (" (if (string? class) class "ExceptionInfo") ") at " (or at f) ".\n" (ex-message e))))
                         1))))))))
