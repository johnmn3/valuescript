;; deps.vs — the dependency resolver behind `vs`'s clojure command line: deps.edn files, aliases and -Sdeps to a basis
;; (libraries, class path roots), as tools.deps computes it. The rules are tools.deps 0.23's (EPL-1.0, Rich Hickey, Alex
;; Miller and contributors: clojure.tools.deps expand-deps / include-coord? / make-classpath-map, its extensions and
;; clojure.tools.gitlibs), written over the front's own file and process arms; a version's order is Maven's
;; (maven-resolver GenericVersion) and a pom's dependencies are its effective model's (parent, properties, managed
;; versions, imported boms, profiles, relocation). What is fetched lands where the JVM's tools put it (~/.m2/repository,
;; ~/.gitlibs), so either side reuses the other's. curl, git and unzip do the fetching, as programs of the host.
;; test/vs/cli_deps_test.vs holds it to the JVM's answers.

(ns vs.main.deps
  (:require [clojure.string :as str]
            [clojure.edn :as edn]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(defn fail
  ([msg] (fail msg nil))
  ([msg data] (throw (ex-info msg (or data {})))))

;; the resolution's context: {:env {…} :pwd dir :err (fn [line])}, bound once a resolution
(def ^:dynamic *ctx* nil)
(def ^:dynamic *memo* nil)

(defn env [k] (let [v (get (:env *ctx*) k)] (when-not (= v "") v)))
(defn- home [] (or (env "HOME") "/root"))
(defn say [& xs] ((:err *ctx*) (str/join " " xs)))

(defn- memo [k f]
  (let [m @*memo* v (get m k ::none)]
    (if (= v ::none) (let [v (f)] (swap! *memo* assoc k v) v) v)))

(defn canon-path [dir p] (fs/normalize (fs/absolute dir p)))
(defn- real-path [p] (or (fs/cd-pwd "/" p) p))

(defn run
  "a host program: {:exit n :out s :err s}"
  ([argv] (run argv {}))
  ([argv opts] (h/proc-run argv (merge {:out :capture :err :capture :in :null} opts))))

;; Text here is read by character: count, subs and str/index-of. .slice, .-length and .charCodeAt count bytes, so a place
;; found by the one and cut by the other is off for each é before it, and a pom with one in a name lost its dependencies.
(defn- index-from "the place of `x` in `s` from `from` on, or -1" [s x from] (or (str/index-of s x from) -1))
(defn- last-index "the last place of `x` in `s`, or -1" [s x] (or (str/last-index-of s x) -1))
(defn- index-of-any "the first place in `s` of one of the strings `xs`, or -1" [s xs]
  (reduce (fn [m x] (let [i (index-from s x 0)] (if (or (neg? i) (and (>= m 0) (< m i))) m i))) -1 xs))
(defn- at? "does `x` stand in `s` at `i`" [s i x] (let [e (+ i (count x))] (and (<= e (count s)) (= x (subs s i e)))))

;; ── versions: maven-resolver's GenericVersion ──────────────────────────────────────

(def ^:private qualifiers
  {"alpha" -5 "beta" -4 "milestone" -3 "cr" -2 "rc" -2 "snapshot" -1 "ga" 0 "final" 0 "release" 0 "sp" 1})

(defn- digit? [c] (and (>= c 48) (<= c 57)))

(defn- strip-zeros [s]
  (loop [i 0] (if (and (< i (dec (count s))) (at? s i "0")) (recur (inc i)) (subs s i))))

(defn- version-item
  "[kind value] of one token — kinds: 8 max, 5 a long number, 4 a number, 3 a word, 2 a qualifier, 0 min"
  [tok number? last? by-number?]
  (let [low (str/lower-case tok)]
    (cond
      number? (if (< (count tok) 10) [4 (parse-long tok)] [5 tok])
      (and last? (= low "min")) [0 nil]
      (and last? (= low "max")) [8 nil]
      (and by-number? (= low "a")) [2 -5]
      (and by-number? (= low "b")) [2 -4]
      (and by-number? (= low "m")) [2 -3]
      (contains? qualifiers low) [2 (get qualifiers low)]
      :else [3 low])))

(defn- item-number? [[k _]] (not (or (= k 2) (= k 3))))

(defn- cmp [a b] (cond (< a b) -1 (> a b) 1 :else 0))

(defn- item-pad [[k v]] (cond (= k 0) -1 (or (= k 2) (= k 4)) v :else 1))

(defn- item-compare [[ka va] [kb vb]]
  (cond (not= ka kb) (- ka kb)
        (or (= ka 0) (= ka 8)) 0
        (= ka 5) (let [d (cmp (count va) (count vb))] (if (zero? d) (compare va vb) d))
        (= ka 3) (compare va vb)
        :else (cmp va vb)))

(defn- version-tokens [s]
  (let [n (.-length s)] ; in bytes all through, as .charCodeAt and .slice are
    (loop [i 0 acc []]
      (if (>= i n)
        acc
        ;; state -2: nothing yet, -1: letters, 0: zeros, 1: digits
        (let [[start end nxt state by-number?]
              (loop [j i start i state -2]
                (if (>= j n)
                  [start n j state false]
                  (let [c (.charCodeAt s j)]
                    (cond
                      (or (= c 46) (= c 45) (= c 95)) [start j (inc j) state false]
                      (digit? c) (if (= state -1)
                                   [start j j state true]
                                   (recur (inc j) (if (= state 0) (inc start) start) (if (or (> state 0) (not= c 48)) 1 0)))
                      (>= state 0) [start j j state false]
                      :else (recur (inc j) start -1)))))]
          (recur nxt
                 (conj acc (if (> end start)
                             (version-item (.slice s start end) (>= state 0) (>= nxt n) by-number?)
                             [4 0]))))))))

(defn- version-trim [items]
  (loop [items items i (dec (count items)) end (dec (count items)) number nil]
    (if (<= i 0)
      items
      (let [it (nth items i)
            diff? (not= (item-number? it) number)
            number (if diff? (item-number? it) number)
            end (if diff? i end)]
        (if (and (= end i)
                 (or (= i (dec (count items))) (= (item-number? (nth items (dec i))) (item-number? it)))
                 (= 0 (item-pad it)))
          (recur (into (subvec items 0 i) (subvec items (inc i))) (dec i) (dec end) number)
          (recur items (dec i) end number))))))

(defn- parse-version [s] (version-trim (version-tokens s)))

(defn- pad-compare [items i number]
  (loop [i i]
    (if (>= i (count items))
      0
      (let [it (nth items i)]
        (if (and (some? number) (not= number (item-number? it)))
          0
          (let [r (item-pad it)] (if (zero? r) (recur (inc i)) r)))))))

(defn compare-versions
  "negative, 0 or positive as the Maven version string `a` is older than, the same as or newer than `b`"
  [a b]
  (let [as (parse-version a) bs (parse-version b)]
    (loop [i 0 number true]
      (cond
        (and (>= i (count as)) (>= i (count bs))) 0
        (>= i (count as)) (- (pad-compare bs i nil))
        (>= i (count bs)) (pad-compare as i nil)
        :else
        (let [x (nth as i) y (nth bs i)]
          (if (not= (item-number? x) (item-number? y))
            (if (= number (item-number? x)) (pad-compare as i number) (- (pad-compare bs i number)))
            (let [r (item-compare x y)] (if (zero? r) (recur (inc i) (item-number? x)) r))))))))

(defn- parse-ranges
  "a version range (`[1,2)`, `(,1.0],[1.2,)`) as [[low low-inclusive? high high-inclusive?] …]"
  [s]
  (loop [s s acc []]
    (let [i (index-of-any s ["[" "("])]
      (if (neg? i)
        acc
        (let [j (index-of-any s ["]" ")"])]
          (when (neg? j) (fail (str "Invalid version range " s)))
          (let [body (subs s (inc i) j)
                k (index-from body "," 0)
                lo (str/trim (if (neg? k) body (subs body 0 k)))
                hi (str/trim (if (neg? k) body (subs body (inc k))))]
            (recur (subs s (inc j))
                   (conj acc [(when-not (= lo "") lo) (at? s i "[") (when-not (= hi "") hi) (at? s j "]")]))))))))

(defn- in-range? [v [lo li hi hinc]]
  (and (or (nil? lo) (let [c (compare-versions v lo)] (or (pos? c) (and li (zero? c)))))
       (or (nil? hi) (let [c (compare-versions v hi)] (or (neg? c) (and hinc (zero? c)))))))

(defn- version-range? [v] (boolean (and v (re-find #"[\[(]" v))))

;; ── XML, as a pom uses it ───────────────────────────────────────────────

(defn- xml-text [s]
  (if (neg? (.indexOf s "&"))
    s
    (-> s (str/replace "&lt;" "<") (str/replace "&gt;" ">") (str/replace "&quot;" "\"") (str/replace "&apos;" "'") (str/replace "&amp;" "&"))))

(defn- xml-parse
  "the document element of the XML text `s` as [tag children text] (a tag without its prefix, attributes dropped)"
  [s]
  (loop [i 0 stack [["" [] ""]]]
    (let [j (index-from s "<" i)
          top (peek stack)
          text (fn [t] (if (= t "") top (assoc top 2 (str (nth top 2) t))))]
      (cond
        (neg? j) (first (nth (first stack) 1))
        (at? s j "<!--") (let [e (index-from s "-->" j)]
                                          (recur (if (neg? e) (count s) (+ e 3)) (conj (pop stack) (text (xml-text (subs s i j))))))
        (at? s j "<![CDATA[") (let [e (index-from s "]]>" j) e (if (neg? e) (count s) e)]
                                              (recur (+ e 3) (conj (pop stack) (text (str (xml-text (subs s i j)) (subs s (+ j 9) e))))))
        (or (at? s j "<?") (at? s j "<!")) (recur (inc (index-from s ">" j)) stack)
        :else
        (let [e (index-from s ">" j)
              e (if (neg? e) (count s) e)
              stack (conj (pop stack) (text (xml-text (subs s i j))))]
          (if (at? s (inc j) "/")
            (if (< (count stack) 2)
              (first (nth (first stack) 1))
              (let [el (peek stack) stack (pop stack) p (peek stack)]
                (recur (inc e) (conj (pop stack) (assoc p 1 (conj (nth p 1) el))))))
            (let [self? (at? s (dec e) "/")
                  head (subs s (inc j) (if self? (dec e) e))
                  k (index-of-any head [" " "\t" "\r" "\n"])
                  tag (if (neg? k) head (subs head 0 k))
                  c (index-from tag ":" 0)
                  tag (if (neg? c) tag (subs tag (inc c)))
                  el [tag [] ""]]
              (if self?
                (let [p (peek stack)] (recur (inc e) (conj (pop stack) (assoc p 1 (conj (nth p 1) el)))))
                (recur (inc e) (conj stack el))))))))))

(defn- kids [el tag] (when el (filter (fn [c] (= tag (nth c 0))) (nth el 1))))
(defn- kid [el & tags] (reduce (fn [e t] (first (kids e t))) el tags))
(defn- text-of [el & tags]
  (when-let [e (reduce (fn [e t] (first (kids e t))) el tags)]
    (let [t (str/trim (nth e 2))] (when-not (= t "") t))))

;; ── the repositories ───────────────────────────────────────────────────

(def standard-repos {"central" {:url "https://repo1.maven.org/maven2/"} "clojars" {:url "https://repo.clojars.org/"}})

(defn- settings
  "~/.m2/settings.xml: {:mirrors [[mirrorOf url id] …] :servers {id [user password]} :local-repo dir}"
  []
  (memo :settings
        (fn []
          (let [x (when-let [t (fs/read-text (str (home) "/.m2/settings.xml"))] (xml-parse t))
                v (fn [s] (when s (str/replace s #"\$\{env\.([^}]+)\}" (fn [[_ k]] (or (env k) "")))))]
            {:mirrors (mapv (fn [m] [(text-of m "mirrorOf") (v (text-of m "url")) (text-of m "id")]) (kids (kid x "mirrors") "mirror"))
             :servers (into {} (map (fn [m] [(text-of m "id") [(v (text-of m "username")) (v (text-of m "password"))]]) (kids (kid x "servers") "server")))
             :local-repo (v (text-of x "localRepository"))}))))

(defn local-repo [config] (or (:mvn/local-repo config) (str (home) "/.m2/repository")))

(defn- mirror-of [id url]
  (some (fn [[of murl mid]]
          (let [ps (map str/trim (str/split (or of "") #","))
                external? (not (re-find #"^(file:|https?://(localhost|127\.0\.0\.1))" url))]
            (when (and (not (some (fn [p] (= p (str "!" id))) ps))
                       (some (fn [p] (or (= p "*") (= p id) (and (= p "external:*") external?))) ps))
              [mid murl])))
        (:mirrors (settings))))

(defn- repos
  "the repositories in the order they are asked — central, clojars, then the others: [[id url user password] …]"
  [config]
  (memo [:repos (:mvn/repos config)]
        (fn []
          (let [rs (:mvn/repos config)
                order (concat [["central" (get rs "central")] ["clojars" (get rs "clojars")]] (dissoc rs "central" "clojars"))]
            (vec (for [[id c] order :when (:url c)]
                   (let [url (:url c)
                         _ (when (and (str/starts-with? url "http:") (nil? (env "CLOJURE_CLI_ALLOW_HTTP_REPO")))
                             (fail (str "Invalid repo url (http not supported): " url) c))
                         [mid murl] (mirror-of id url)
                         id (or mid id) url (or murl url)
                         [user pw] (get (:servers (settings)) id)]
                     [id (if (str/ends-with? url "/") url (str url "/")) user pw])))))))

(defn- threads [] (or (:threads *ctx*) 16))

(defn- curl-config [url out [_ _ user pw]]
  (let [q (fn [s] (str "\"" (str/replace (str/replace s "\\" "\\\\") "\"" "\\\"") "\""))]
    (if (str/starts-with? url "file:")
      (str "url = " (q url) "\noutput = " (q out) "\n")
      (str "url = " (q url) "\noutput = " (q out) "\n" (if (and user pw) (str "user = " (q (str user ":" pw)) "\n") "")))))

(defn- fetch-all!
  "each [url file repo] fetched at once into `<file>.part` and renamed when whole; the set of files that came. A file no
   repository has is simply absent, any other failure is curl's own words."
  [reqs]
  (if (empty? reqs)
    #{}
    (let [u (fs/unique)
          part (fn [f] (str f "." u ".part"))]
      (doseq [[_ f _] reqs] (fs/mkdirs (fs/dirname f)))
      (let [cfg (str/join "next\n"
                          (map (fn [[url f r]]
                                 (str "fail\nsilent\nshow-error\nlocation\nretry = 2\nconnect-timeout = 20\n" (curl-config url (part f) r))) reqs))
            r (run ["curl" "--parallel" "--parallel-max" (str (threads)) "--parallel-immediate" "-K" "-"] {:in :text :in-text cfg})
            came (set (keep (fn [[_ f _]] (when (and (fs/file? (part f)) (fs/rename (part f) f)) f)) reqs))]
        (doseq [[_ f _] reqs] (when (fs/file? (part f)) (fs/unlink (part f))))
        (when (and (not= 0 (:exit r)) (empty? came))
          (let [bad (remove (fn [l] (or (= l "") (re-find #"returned error: 40[0-9]" l) (re-find #"Couldn't open file" l))) (str/split (or (:err r) "") #"\n"))]
            (when (seq bad) (swap! *memo* assoc :net-error (first bad)))))
        came))))

(defn- fetch!
  "each wanted {:path p} (a repository path) brought into the local repository, asking the repositories in order; what
   was fetched is named on stderr as the JVM's tools name it"
  [config wants]
  (let [base (local-repo config)]
    (loop [wants (vec (distinct (remove (fn [p] (or (fs/file? (str base "/" p)) (contains? (get @*memo* :absent #{}) p))) wants)))
           rs (repos config)]
      (cond
        (empty? wants) nil
        (empty? rs) (swap! *memo* update :absent (fn [s] (into (or s #{}) wants)))
        :else
        (let [r (first rs)
              came (fetch-all! (mapv (fn [p] [(str (nth r 1) p) (str base "/" p) r]) wants))
              got? (fn [p] (contains? came (str base "/" p)))]
          (doseq [p wants :when (got? p)] (say "Downloading:" p "from" (nth r 0)))
          (recur (vec (remove got? wants)) (rest rs)))))))

(defn lib-names "[group artifact classifier] of a library's symbol" [lib]
  (let [[a c] (str/split (name lib) #"\$")] [(or (namespace lib) a) a c]))

(defn- metadata
  "the maven-metadata.xml documents of a repository directory `p`, one a repository that has it, a day old at most:
   [[repo document] …]"
  [config p]
  (memo [:metadata p]
        (fn []
          (let [base (local-repo config)
                rs (repos config)
                file (fn [r] (str base "/" p "/maven-metadata-" (nth r 0) ".xml"))
                old? (fn [f] (let [m (fs/mtime f)] (or (nil? m) (> (- (:now *ctx*) (/ m 1000000)) 86400000))))]
            (fetch-all! (vec (for [r rs :when (old? (file r))] [(str (nth r 1) p "/maven-metadata.xml") (file r) r])))
            (vec (for [r rs :let [t (fs/read-text (file r))] :when t] [r (xml-parse t)]))))))

(defn group-path [g] (str/replace g "." "/"))

(defn all-versions [lib config]
  (let [[g a] (lib-names lib)]
    (sort compare-versions
          (distinct (mapcat (fn [[_ x]] (map (fn [v] (str/trim (nth v 2))) (kids (kid x "versioning" "versions") "version")))
                            (metadata config (str (group-path g) "/" a)))))))

(defn- file-version
  "the version in a file's name: a snapshot's newest timestamp, else the version"
  [config g a v ext classifier]
  (if-not (str/ends-with? v "-SNAPSHOT")
    [v nil]
    (let [best (last (sort-by first
                              (for [[r x] (metadata config (str (group-path g) "/" a "/" v))
                                    :let [vs (kids (kid x "versioning" "snapshotVersions") "snapshotVersion")
                                          m (first (filter (fn [s] (and (= ext (text-of s "extension")) (= (or classifier nil) (text-of s "classifier")))) vs))
                                          ts (text-of x "versioning" "snapshot" "timestamp")
                                          bn (text-of x "versioning" "snapshot" "buildNumber")]
                                    :when (or m ts)]
                                [(or (when m (text-of m "updated")) (text-of x "versioning" "lastUpdated") "")
                                 (or (when m (text-of m "value")) (str (subs v 0 (- (count v) 8)) ts "-" bn))
                                 r])))]
      (if best [(nth best 1) (nth best 2)] [v nil]))))

(defn- artifact-path [g a v fv ext classifier]
  (str (group-path g) "/" a "/" v "/" a "-" fv (if classifier (str "-" classifier) "") "." ext))

(defn- procure-artifacts!
  "the artifacts [[g a v ext classifier] …] brought into the local repository (a snapshot's newest build under its plain name)"
  [config arts]
  (let [base (local-repo config)
        snap? (fn [[_ _ v]] (str/ends-with? v "-SNAPSHOT"))]
    (fetch! config (map (fn [[g a v ext c]] (artifact-path g a v v ext c)) (remove snap? arts)))
    (doseq [[g a v ext c] (distinct (filter snap? arts))]
      (let [[fv _] (file-version config g a v ext c)
            p (artifact-path g a v fv ext c)
            plain (str base "/" (artifact-path g a v v ext c))]
        (when-not (= fv v)
          (when-not (fs/file? (str base "/" p))
            (fetch! config [p])
            (when (fs/file? (str base "/" p)) (fs/copy-file (str base "/" p) plain)))
          (when (and (fs/file? (str base "/" p)) (not (fs/file? plain))) (fs/copy-file (str base "/" p) plain)))))))

(defn artifact-file [config [g a v ext c :as art]]
  (let [f (str (local-repo config) "/" (artifact-path g a v v ext c))]
    (when-not (fs/file? f) (procure-artifacts! config [art]))
    (when (fs/file? f) f)))

;; ── a pom's effective model ───────────────────────────────────────────────

(def ^:private java-props {"java.version" "21.0.0" "java.specification.version" "21" "java.home" "/usr/lib/jvm" "java.vendor" "ValueScript"
                           "file.separator" "/" "path.separator" ":" "line.separator" "\n" "user.dir" "." "project.basedir" "." "basedir" "."})

(defn- system-props []
  (memo :system-props
        (fn []
          (let [os (or (:os *ctx*) "linux") arch (or (:arch *ctx*) "x86_64")]
            (merge java-props {"os.name" (if (= os "macos") "Mac OS X" "Linux")
                               "os.arch" (cond (and (= os "macos") (= arch "arm64")) "aarch64" (= arch "x86_64") "amd64" (= arch "arm64") "aarch64" :else arch)
                               "user.home" (home)})))))

(defn- props-of [el] (into {} (map (fn [c] [(nth c 0) (str/trim (nth c 2))]) (when el (nth el 1)))))

(defn- jdk-active? [spec]
  (let [v (get (system-props) "java.version")
        neg (str/starts-with? spec "!")
        spec (if neg (subs spec 1) spec)
        r (if (re-find #"^[\[(]" spec) (boolean (some (fn [r] (in-range? "21" r)) (parse-ranges spec))) (str/starts-with? v spec))]
    (if neg (not r) r)))

(defn- os-active? [el]
  (let [p (system-props) os (str/lower-case (get p "os.name")) mac? (str/starts-with? os "mac")
        t (fn [spec f] (or (nil? spec) (if (str/starts-with? spec "!") (not (f (subs spec 1))) (f spec))))]
    (and (t (text-of el "family") (fn [f] (let [f (str/lower-case f)] (or (= f "unix") (and mac? (= f "mac"))))))
         (t (text-of el "name") (fn [n] (= (str/lower-case n) os)))
         (t (text-of el "arch") (fn [n] (= (str/lower-case n) (get p "os.arch"))))
         (nil? (text-of el "version")))))

(defn- prop-active? [el]
  (let [n (or (text-of el "name") "") neg (str/starts-with? n "!") n (if neg (subs n 1) n)
        v (or (get (system-props) n) (when (str/starts-with? n "env.") (env (subs n 4))))
        want (text-of el "value")]
    (cond neg (nil? v)
          (nil? want) (some? v)
          (str/starts-with? want "!") (not= v (subs want 1))
          :else (= v want))))

(defn- active-profiles [x]
  (let [ps (kids (kid x "profiles") "profile")
        act (fn [p] (let [a (kid p "activation")
                          cs (concat (when-let [j (text-of a "jdk")] [(jdk-active? j)])
                                     (when-let [o (kid a "os")] [(os-active? o)])
                                     (when-let [q (kid a "property")] [(prop-active? q)])
                                     (when-let [f (kid a "file")] [(boolean (text-of f "missing"))]))]
                      (and (seq cs) (every? true? cs))))
        on (filter act ps)]
    (if (seq on) on (filter (fn [p] (= "true" (text-of p "activation" "activeByDefault"))) ps))))

(defn- dep-of [el]
  (let [ex (kids (kid el "exclusions") "exclusion")]
    (cond-> {:g (text-of el "groupId") :a (text-of el "artifactId") :v (text-of el "version") :type (text-of el "type")
             :classifier (text-of el "classifier") :scope (text-of el "scope") :optional (text-of el "optional")}
      (seq ex) (assoc :ex (mapv (fn [e] [(text-of e "groupId") (text-of e "artifactId")]) ex)))))

(defn- dep-key [d] [(:g d) (:a d) (or (:type d) "jar") (:classifier d)])

(defn- merge-deps "own first; a dependency the parent names too is the child's" [own more]
  (let [ks (set (map dep-key own))] (into (vec own) (remove (fn [d] (contains? ks (dep-key d))) more))))

(defn- uniq-deps "one a key: the last written, where the first stood" [ds]
  (let [m (reduce (fn [m d] (assoc m (dep-key d) d)) {} ds)] (mapv m (distinct (map dep-key ds)))))

(defn- raw-model [x]
  (let [ps (active-profiles x)
        ds (fn [el] (map dep-of (kids (kid el "dependencies") "dependency")))
        ms (fn [el] (map dep-of (kids (kid el "dependencyManagement" "dependencies") "dependency")))
        par (kid x "parent")]
    {:g (text-of x "groupId") :a (text-of x "artifactId") :v (text-of x "version")
     :parent (when par {:g (text-of par "groupId") :a (text-of par "artifactId") :v (text-of par "version")
                        :rel (if-let [r (kid par "relativePath")] (str/trim (nth r 2)) "../pom.xml")})
     :props (apply merge (props-of (kid x "properties")) (map (fn [p] (props-of (kid p "properties"))) ps))
     :deps (uniq-deps (concat (ds x) (mapcat ds ps)))
     :managed (uniq-deps (concat (ms x) (mapcat ms ps)))
     :src (text-of x "build" "sourceDirectory")
     :resources (mapv (fn [r] (text-of r "directory")) (kids (kid x "build" "resources") "resource"))
     :licenses (mapv (fn [l] [(text-of l "name") (text-of l "url")]) (kids (kid x "licenses") "license"))
     :relocation (when-let [r (kid x "distributionManagement" "relocation")]
                   {:g (text-of r "groupId") :a (text-of r "artifactId") :v (text-of r "version")})}))

(defn- interpolate [props s]
  (if (or (nil? s) (neg? (.indexOf s "${")))
    s
    (loop [s s n 0]
      (let [r (str/replace s #"\$\{([^${}]+)\}" (fn [[whole k]] (or (get props k) (when (str/starts-with? k "env.") (env (subs k 4))) whole)))]
        (if (or (= r s) (> n 20) (neg? (.indexOf r "${"))) r (recur r (inc n)))))))

(declare pom-model)

(defn- effective
  "the model of a raw pom: its parent's under it, interpolated, its boms imported and its managed versions set"
  [config raw dir]
  (let [inherit (fn inherit [m dir seen]
                  (if-let [p (:parent m)]
                    (let [p (into {} (map (fn [[k v]] [k (interpolate (:props m) v)]) p))
                          local (when (and dir (not= "" (:rel p)))
                                  (let [f (canon-path dir (:rel p)) f (if (fs/directory? f) (str f "/pom.xml") f)
                                        r (when (fs/file? f) (raw-model (xml-parse (fs/read-text f))))]
                                    (when (and r (= (:a r) (:a p)) (= (or (:v r) (:v (:parent r))) (:v p))) [r (fs/dirname f)])))
                          [pm pdir] (or local
                                        (let [f (artifact-file config [(:g p) (:a p) (:v p) "pom" nil])]
                                          (when-not f (fail (str "Could not find artifact " (:g p) ":" (:a p) ":pom:" (:v p))))
                                          [(raw-model (xml-parse (fs/read-text f))) nil]))
                          _ (when (contains? seen (dissoc p :rel)) (fail (str "The parents form a cycle: " (:g p) ":" (:a p) ":" (:v p))))
                          pm (inherit pm pdir (conj seen (dissoc p :rel)))]
                      (assoc m
                             :g (or (:g m) (:g pm)) :v (or (:v m) (:v pm))
                             :parent-gav [(:g pm) (:a pm) (:v pm)]
                             :props (merge (:props pm) (:props m))
                             :deps (merge-deps (:deps m) (:deps pm))
                             :managed (merge-deps (:managed m) (:managed pm))
                             :src (or (:src m) (:src pm))
                             :resources (if (seq (:resources m)) (:resources m) (:resources pm))
                             :licenses (if (seq (:licenses m)) (:licenses m) (:licenses pm))))
                    m))
        m (inherit raw dir #{})
        [pg pa pv] (:parent-gav m)
        self (into {} (for [[k v] {"groupId" (:g m) "artifactId" (:a m) "version" (:v m) "parent.groupId" pg "parent.artifactId" pa "parent.version" pv}
                            pre ["project." "pom." ""]
                            :when (and v (or (not= pre "") (contains? #{"groupId" "artifactId" "version"} k)))]
                        [(str pre k) v]))
        props (merge self (system-props) (:props m) (into {} (filter (fn [[k _]] (str/includes? k ".")) self)))
        in (fn [s] (interpolate props s))
        fix (fn [d] (cond-> (assoc d :g (in (:g d)) :a (in (:a d)) :v (in (:v d)) :type (in (:type d)) :classifier (let [c (in (:classifier d))] (when-not (= c "") c))
                                   :scope (in (:scope d)) :optional (in (:optional d)))
                      (:ex d) (assoc :ex (mapv (fn [[g a]] [(in g) (in a)]) (:ex d)))))
        managed (map fix (:managed m))
        own (remove (fn [d] (= "import" (:scope d))) managed)
        managed (reduce (fn [acc d] (merge-deps acc (:managed (pom-model config [(:g d) (:a d) (:v d)]))))
                        (vec own) (filter (fn [d] (= "import" (:scope d))) managed))
        by-key (into {} (map (fn [d] [(dep-key d) d]) managed))]
    (assoc m
           :g (in (:g m)) :a (in (:a m)) :v (in (:v m)) :props props :managed managed
           :src (in (:src m)) :resources (mapv in (:resources m))
           :relocation (when-let [r (:relocation m)] {:g (or (in (:g r)) (in (:g m))) :a (or (in (:a r)) (in (:a m))) :v (or (in (:v r)) (in (:v m)))})
           :deps (mapv (fn [d] (let [d (fix d) md (get by-key (dep-key d))]
                                 (cond-> (assoc d :v (or (:v d) (:v md)) :scope (or (:scope d) (:scope md) "compile"))
                                   (and (nil? (:ex d)) (:ex md)) (assoc :ex (:ex md)))))
                       (:deps m)))))

(defn pom-model
  "the effective model of a repository artifact's pom, relocated as it says; nil when no repository has the pom"
  [config [g a v]]
  (memo [:pom g a v]
        (fn []
          (when-let [f (artifact-file config [g a v "pom" nil])]
            (let [m (effective config (raw-model (xml-parse (fs/read-text f))) nil)]
              (if-let [r (:relocation m)]
                (if (= [(:g r) (:a r) (:v r)] [g a v]) m (or (pom-model config [(:g r) (:a r) (:v r)]) m))
                m))))))

(defn- extension-of "a dependency type's file extension and classifier" [d]
  (let [t (or (:type d) "jar")]
    (cond (contains? #{"jar" "bundle" "ejb" "maven-plugin" "eclipse-plugin" "java-source" "javadoc"} t)
          ["jar" (or (:classifier d) (get {"java-source" "sources" "javadoc" "javadoc"} t))]
          (= t "test-jar") ["jar" (or (:classifier d) "tests")]
          (= t "ejb-client") ["jar" (or (:classifier d) "client")]
          :else [t (:classifier d)])))

(defn- model-deps
  "a model's dependencies a library brings with it, as [lib coord] rows: compile and runtime scope, not optional"
  [m drop-optional?]
  (vec (for [d (:deps m)
             :when (and (contains? #{"compile" "runtime"} (:scope d)) (not (and drop-optional? (= "true" (:optional d)))))]
         (let [[ext c] (extension-of d)]
           [(symbol (:g d) (if c (str (:a d) "$" c) (:a d)))
            (cond-> {:mvn/version (:v d)}
              (not= ext "jar") (assoc :extension ext)
              (seq (:ex d)) (assoc :exclusions (set (map (fn [[g a]] (symbol g a)) (:ex d)))))]))))

;; ── deps.edn ──────────────────────────────────────────────────────

(defn- canonical-lib [s file]
  (if (and (symbol? s) (nil? (namespace s)))
    (let [cs (symbol (name s) (name s))]
      (say "DEPRECATED: Libs must be qualified, change" (str s) "=>" (str cs) (if file (str "(" file ")") ""))
      cs)
    s))

(defn- canonical-deps [m file]
  (into {} (map (fn [[lib coord]]
                  [(canonical-lib lib file)
                   (if (and (map? coord) (some (fn [e] (and (symbol? e) (nil? (namespace e)))) (:exclusions coord)))
                     (assoc coord :exclusions (mapv (fn [e] (canonical-lib e file)) (:exclusions coord)))
                     coord)])
                m)))

(defn- canonical-syms [x file]
  (cond
    (map? x) (reduce (fn [m k] (if (map? (get m k)) (assoc m k (canonical-deps (get m k) file)) m))
                     (into {} (map (fn [[k v]] [(canonical-syms k file) (canonical-syms v file)]) x))
                     [:deps :default-deps :override-deps :extra-deps :classpath-overrides])
    (vector? x) (mapv (fn [y] (canonical-syms y file)) x)
    (set? x) (set (map (fn [y] (canonical-syms y file)) x))
    (seq? x) (doall (map (fn [y] (canonical-syms y file)) x))
    :else x))

(defn read-edn [s] (edn/read-string {:default tagged-literal} s))

(defn slurp-deps [file]
  (when-let [t (fs/read-text file)]
    (let [v (try (read-edn t)
                 (catch :default e
                   (let [m (or (ex-message e) (str e))]
                     (fail (if (str/starts-with? m "EOF") (str "Error reading edn, delimiter unmatched (" file ")") (str "Error reading edn. " m " (" file ")"))
                           {:path file}))))]
      (when-not (or (nil? v) (map? v)) (fail (str "Error reading deps " file ". Expected map, found " (type v)) {:path file}))
      (canonical-syms (or v {}) file))))

(def clojure-version "1.12.1")

(def root-deps
  {:paths ["src"]
   :deps {'org.clojure/clojure {:mvn/version clojure-version}}
   :aliases {:deps {:replace-paths [] :replace-deps {'org.clojure/tools.deps.cli {:mvn/version "0.11.93"}}
                    :ns-default 'clojure.tools.deps.cli.api :ns-aliases {'help 'clojure.tools.deps.cli.help}}
             :test {:extra-paths ["test"]}}
   :mvn/repos standard-repos})

(defn- merge-or-replace [a b] (if (and (map? a) (map? b)) (merge a b) (if (some? b) b a)))

(defn merge-edns [ms] (apply merge-with merge-or-replace (remove nil? ms)))

(defn- alias-rule [k v]
  (cond (contains? #{:deps :replace-deps :extra-deps :override-deps :default-deps :classpath-overrides :ns-aliases} k) merge
        (contains? #{:paths :replace-paths :extra-paths} k) (fn [a b] (vec (distinct (concat a b))))
        (= k :jvm-opts) (fn [a b] (vec (concat a b)))
        (contains? #{:main-opts :exec-fn :ns-default} k) (fn [a b] (if (some? b) b a))
        (= k :exec-args) merge-or-replace
        (map? v) merge
        :else (fn [_ b] b)))

(defn merge-aliases [ms]
  (reduce (fn [m a] (reduce (fn [m [k v]] (assoc m k ((alias-rule k v) (get m k) v))) m a)) {} ms))

;; ── git libraries: clojure.tools.gitlibs ─────────────────────────────────────────

(defn- gitlibs-dir [] (or (env "GITLIBS") (str (home) "/.gitlibs")))

(defn- git [& args]
  (run (into [(or (env "GITLIBS_COMMAND") "git")] args) {:env (if (= "true" (env "GITLIBS_TERMINAL")) {} {"GIT_TERMINAL_PROMPT" "0"})}))

(defn clean-url "the folder under _repos that tools.gitlibs keeps the repository `url` in" [url]
  (let [rel (fn [p] (if (str/starts-with? p "/") p (str "REL/" p)))
        [scheme host path]
        (cond
          (str/starts-with? url "file://") ["file" nil (rel (subs url 7))]
          (str/includes? url "://") (let [i (index-from url "://" 0) r (subs url (+ i 3)) j (index-from r "/" 0) j (if (neg? j) (count r) j)
                                          auth (subs r 0 j) auth (subs auth (inc (last-index auth "@"))) c (index-from auth ":" 0)]
                                      [(subs url 0 i) (if (neg? c) auth (subs auth 0 c)) (subs r j)])
          (str/includes? url ":") (let [i (index-from url ":" 0) h (subs url 0 i)]
                                    ["ssh" (subs h (inc (last-index h "@"))) (subs url (inc i))])
          :else ["file" nil (rel url)])
        path (-> path (str/replace #"\.git/?$" "") (str/replace "~" "_TILDE_"))]
    (str/join "/" (map (fn [p] (get {"." "_DOT_" ".." "_DOTDOT_"} p p))
                       (remove (fn [p] (or (nil? p) (= p ""))) (concat [scheme host] (str/split path #"/")))))))

(defn- git-dir [url]
  (memo [:git-dir url]
        (fn []
          (let [d (str (gitlibs-dir) "/_repos/" (clean-url url))]
            (when-not (fs/file? (str d "/config"))
              (say "Cloning:" url)
              (fs/mkdirs (fs/dirname d))
              (let [r (git "clone" "--quiet" "--mirror" url d)]
                (when-not (= 0 (:exit r)) (fail (str "Unable to clone " url " to " d ":\n" (str/trim (or (:err r) "")))))))
            d))))

(defn- git-fetch [url] (memo [:git-fetch url] (fn [] (git "--git-dir" (git-dir url) "fetch" "--quiet" "--all" "--tags" "--prune"))))

(defn- rev-parse [url rev]
  (let [r (git "--git-dir" (git-dir url) "rev-parse" (str rev "^{commit}"))] (when (= 0 (:exit r)) (str/trim (:out r)))))

(defn git-resolve "the full sha of `rev` in the repository at `url`, or nil" [url rev]
  (memo [:git-resolve url rev]
        (fn [] (or (rev-parse url rev)
                   (let [r (git-fetch url)]
                     (when-not (= 0 (:exit r)) (fail (str "Unable to fetch " (git-dir url) "\n" (str/trim (or (:err r) "")))))
                     (rev-parse url rev))))))

(defn git-tags [url]
  (memo [:git-tags url]
        (fn [] (git-fetch url)
          (remove (fn [s] (= s "")) (str/split (str/trim (or (:out (git "--git-dir" (git-dir url) "tag" "--sort=v:refname")) "")) #"\n")))))

(defn- git-procure [url lib sha]
  (memo [:git-procure lib sha]
        (fn []
          (let [d (str (gitlibs-dir) "/libs/" (namespace lib) "/" (name lib) "/" sha)]
            (if (fs/directory? d)
              d
              (when-let [full (git-resolve url sha)]
                (say "Checking out:" url "at" sha)
                (let [r (git "--git-dir" (git-dir url) "worktree" "add" "--force" "--detach" d full)]
                  (when-not (= 0 (:exit r)) (fail (str "Unable to checkout " full "\n" (str/trim (or (:err r) "")))))
                  d)))))))

(defn- git-ancestor? [url x y]
  (= 0 (:exit (git "--git-dir" (git-dir url) "merge-base" "--is-ancestor" x y))))

(defn- git-newer
  "which of two commits of `url` descends from the other, or nil"
  [url x y]
  (when (and (git-resolve url x) (git-resolve url y))
    (cond (= x y) x (git-ancestor? url x y) y (git-ancestor? url y x) x :else nil)))

(defn auto-git-url [lib]
  (let [g (or (namespace lib) "") p (name lib)]
    (some (fn [[re f]] (when-let [m (re-matches re g)] (f (nth m 1))))
          [[#"(?:com|io)\.github\.([^.]+)" (fn [o] (str "https://github.com/" o "/" p ".git"))]
           [#"(?:com|io)\.gitlab\.([^.]+)" (fn [o] (str "https://gitlab.com/" o "/" p ".git"))]
           [#"(?:org|io)\.bitbucket\.([^.]+)" (fn [o] (str "https://bitbucket.org/" o "/" p ".git"))]
           [#"(?:com|io)\.beanstalkapp\.([^.]+)" (fn [o] (str "https://" o ".git.beanstalkapp.com/" p ".git"))]
           [#"ht\.sr\.([^.]+)" (fn [o] (str "https://git.sr.ht/~" o "/" p))]])))

;; ── the coordinate types ────────────────────────────────────────────────

(defn coord-type [lib coord]
  (when-not (map? coord)
    (fail (if (nil? coord) (str "Bad coordinate for library " lib ", expected map: nil") (str "Bad coordinate for library " lib ", expected map: " (pr-str coord)))
          {:lib lib :coord coord}))
  (cond (contains? coord :mvn/version) :mvn
        (contains? coord :local/root) :local
        (some (fn [k] (contains? coord k)) [:git/url :git/sha :git/tag :sha]) :git
        (contains? coord :deps/manifest) :local
        :else (fail (str "Coord of unknown type for " lib ": " (pr-str coord)) {:lib lib :coord coord})))

(defn- full-sha? [s] (and s (= 40 (count s))))

(defn canonicalize
  "a coordinate as resolution uses it: a version range its newest version, a local root a real path, a git one its full sha"
  [lib coord config dir]
  (let [t (coord-type lib coord) err (fn [m] (fail m {:lib lib :coord coord}))]
    (cond
      (= t :mvn)
      (let [v (:mvn/version coord)
            one (when v (second (re-matches #"\[([^,]*)\]" v)))]
        (cond
          (nil? v) [lib coord]
          (contains? #{"RELEASE" "LATEST"} v)
          (let [vs (all-versions lib config) vs (if (= v "RELEASE") (remove (fn [x] (str/ends-with? x "-SNAPSHOT")) vs) vs)
                [g a] (lib-names lib)
                named (some (fn [[_ x]] (text-of x "versioning" (if (= v "RELEASE") "release" "latest"))) (metadata config (str (group-path g) "/" a)))]
            (if-let [best (or named (last vs))] [lib (assoc coord :mvn/version best)] (err (str "Unable to resolve " lib " version: " v))))
          one [lib (assoc coord :mvn/version one)]
          (version-range? v)
          (let [rs (parse-ranges v)
                best (last (filter (fn [x] (some (fn [r] (in-range? x r)) rs)) (all-versions lib config)))]
            (if best [lib (assoc coord :mvn/version best)] (err (str "Unable to resolve " lib " version: " v))))
          :else [lib coord]))
      (= t :local)
      (let [root (canon-path dir (:local/root coord))]
        (when-not (or (fs/file? root) (fs/directory? root)) (err (str "Local lib " lib " not found: " root)))
        [lib (assoc coord :local/root (if (fs/directory? root) (real-path root) root))])
      :else
      (let [{:keys [sha tag]} coord gsha (:git/sha coord) gtag (:git/tag coord)
            _ (when (nil? (namespace lib)) (err (str "Invalid lib name: " lib)))
            _ (when (and sha gsha) (err (str "git coord has both :sha and :git/sha for " lib)))
            _ (when (and tag gtag) (err (str "git coord has both :tag and :git/tag for " gtag)))
            s (or gsha sha) tg (or gtag tag) url (or (:git/url coord) (auto-git-url lib))
            std (fn [full] [lib (cond-> (dissoc (assoc coord :git/url url :git/sha full) :sha :tag) tg (assoc :git/tag tg))])]
        (when (nil? url) (err (str "Failed to infer git url for: " lib)))
        (when (and tg (not (some (fn [x] (= x tg)) (git-tags url)))) (err (str "Library " lib " has invalid tag: " tg)))
        (cond
          (nil? s) (err (str "Library " lib " has coord with missing sha"))
          tg (let [full (if (full-sha? s) s (git-resolve url s))]
               (when-not (= (git-resolve url s) (git-resolve url tg)) (err (str "Library " lib " has sha and tag that point to different commits")))
               (std full))
          (full-sha? s) (std s)
          :else (err (str "Library " lib " has prefix sha, use full sha or add tag")))))))

(defn- dep-id [lib coord]
  (let [t (coord-type lib coord)]
    (cond (= t :mvn) {:mvn/version (:mvn/version coord)}
          (= t :local) {:lib lib :root (:local/root coord)}
          :else {:git/url (:git/url coord) :git/sha (:git/sha coord)})))

(defn- root-of
  "a library's folder as a path: an override's :local/root stays as deps.edn spells it (clojure.tools.deps gives it to the
   file system so), and here the front's own folder is not the project's"
  [coord]
  (when-let [r (:deps/root coord)] (canon-path (:pwd *ctx*) r)))

(defn- detect-manifest [root]
  (cond (fs/file? (str (root-of {:deps/root root}) "/deps.edn")) {:deps/manifest :deps :deps/root root}
        (fs/file? (str (root-of {:deps/root root}) "/pom.xml")) {:deps/manifest :pom :deps/root root}
        :else {:deps/manifest nil :deps/root root}))

(defn manifest-type [lib coord]
  (let [t (coord-type lib coord)]
    (cond
      (= t :mvn) {:deps/manifest :mvn}
      (= t :local) (cond (:deps/manifest coord) {:deps/manifest (:deps/manifest coord) :deps/root (:local/root coord)}
                         (fs/file? (canon-path (:pwd *ctx*) (:local/root coord))) {:deps/manifest :jar :deps/root (:local/root coord)}
                         :else (detect-manifest (:local/root coord)))
      :else
      (let [{:git/keys [url sha]} coord d (git-procure url lib sha)
            _ (when-not d (fail (str "Commit not found for " lib " in repo " url " at " sha) {:lib lib :coord coord}))
            root (if-let [r (:deps/root coord)] (canon-path d r) d)]
        (if-let [m (:deps/manifest coord)] {:deps/manifest m :deps/root root} (detect-manifest root))))))

(defn coord-summary [lib coord]
  (let [t (coord-type lib coord)]
    (str lib " " (cond (= t :mvn) (:mvn/version coord)
                       (= t :local) (:local/root coord)
                       :else (or (:git/tag coord) (subs (:git/sha coord) 0 7))))))

(defn- newer? [lib x y]
  (let [tx (coord-type lib x) ty (coord-type lib y)]
    (cond
      (and (= tx :mvn) (= ty :mvn))
      (do (when-not (and (:mvn/version x) (:mvn/version y)) (fail (str "No :mvn/version specified for " lib)))
          (pos? (compare-versions (:mvn/version x) (:mvn/version y))))
      (and (= tx :local) (= ty :local))
      (if (= (:local/root x) (:local/root y))
        false
        (fail (str "No known ancestor relationship between local versions for " lib ": " (:local/root x) " and " (:local/root y))))
      (and (= tx :git) (= ty :git))
      (let [{xu :git/url xs :git/sha} x {yu :git/url ys :git/sha} y]
        (if (= xs ys)
          false
          (let [a (git-newer xu xs ys) d (if (= xu yu) a (when a (git-newer yu xs ys)))]
            (when (nil? d)
              (fail (str "No known ancestor relationship between git versions for " lib "\n  " xu " at " xs "\n  " yu " at " ys)))
            (= d xs))))
      :else (fail (str "Unable to compare versions for " lib ": " (pr-str x) " and " (pr-str y))))))

(defn- bad-manifest [lib coord]
  (fail (if-let [m (:deps/manifest coord)]
          (str "Manifest type " m " not loaded for " lib " in coordinate " (pr-str coord))
          (str "Manifest file not found for " lib " in coordinate " (pr-str coord)))
        {:lib lib :coord coord}))

(defn- deps-map [root] (memo [:deps-map root] (fn [] (merge-edns [root-deps (slurp-deps (str root "/deps.edn"))]))))

(defn mvn-gav [lib coord]
  (when (:classifier coord)
    (fail (str "Invalid library spec:\n  " lib " " (dissoc coord :deps/manifest) "\n:classifier in Maven coordinates is no longer supported.\n"
               "Use groupId/artifactId$classifier in lib names instead.")))
  (when (nil? (:mvn/version coord)) (fail (str "No :mvn/version specified for " lib)))
  (let [[g a c] (lib-names lib)] [g a (:mvn/version coord) c]))

(defn local-pom [root config]
  (memo [:local-pom root] (fn [] (effective config (raw-model (xml-parse (fs/read-text (str root "/pom.xml")))) root))))

(defn jar-pom
  "the model of the pom a jar carries, or nil"
  [jar config]
  (memo [:jar-pom jar]
        (fn []
          (let [names (str/split (or (:out (run ["unzip" "-Z1" jar])) "") #"\n")
                p (first (filter (fn [n] (and (str/starts-with? n "META-INF/") (str/ends-with? n "pom.xml"))) names))]
            (when p (effective config (raw-model (xml-parse (:out (run ["unzip" "-p" jar p])))) nil))))))

(defn- coord-deps
  "a library's own dependencies, [[lib coord] …], as its manifest names them"
  [lib coord config]
  (let [m (:deps/manifest coord) root (root-of coord)]
    (cond
      (= m :mvn) (let [[g a v] (mvn-gav lib coord)] (model-deps (pom-model config [g a v]) true))
      (= m :deps) (seq (:deps (deps-map root)))
      (= m :pom) (model-deps (local-pom root config) false)
      (= m :jar) (model-deps (jar-pom (canon-path (:pwd *ctx*) (:local/root coord)) config) false)
      :else (bad-manifest lib coord))))

(defn- external? [dir p] (let [c (canon-path dir p)] (not (or (= c dir) (str/starts-with? c (str (fs/strip-one-slash dir) "/"))))))

(defn coord-paths [lib coord config]
  (let [m (:deps/manifest coord) root (root-of coord)]
    (cond
      (= m :mvn) (let [[g a v c] (mvn-gav lib coord) ext (or (:extension coord) "jar")]
                   (when (= ext "jar")
                     (if-let [f (artifact-file config [g a v ext c])]
                       [f]
                       (fail (if-let [e (get @*memo* :net-error)]
                               (str "Could not transfer artifact " g ":" a ":" ext ":" (if c (str c ":") "") v " (" e ")")
                               (str "Could not find artifact " g ":" a ":" ext ":" (if c (str c ":") "") v " in "
                                    ;; the first repository alone, as Maven's message names it
                                    (let [[id url] (first (repos config))] (str id " (" url ")"))))
                             {:lib lib :coord coord}))))
      (= m :deps) (mapv (fn [p] (when (external? root p) (say "WARNING: Deprecated use of path" p "external to project" root))
                          (let [c (canon-path root p)] (if (fs/directory? c) (real-path c) c)))
                        (:paths (deps-map root)))
      (= m :pom) (let [pm (local-pom root config)]
                   (vec (distinct (map (fn [p] (canon-path root p))
                                       (concat [(or (:src pm) "src/main/java") "src/main/clojure"]
                                               (if (seq (:resources pm)) (:resources pm) ["src/main/resources"]))))))
      (= m :jar) [(:local/root coord)]
      :else (bad-manifest lib coord))))

(defn- manifest-file [coord]
  (let [m (:deps/manifest coord) root (root-of coord)]
    (cond (and (= m :deps) (fs/file? (str root "/deps.edn"))) (str root "/deps.edn")
          (= m :pom) (str root "/pom.xml"))))

(defn prep-info [coord]
  (when (= :deps (:deps/manifest coord))
    (let [d (deps-map (root-of coord))]
      (when-let [p (:deps/prep-lib d)]
        (if-let [a (get-in d [:aliases (:alias p) :exec-args])] (assoc p :exec-args a) p)))))

;; ── the expansion: clojure.tools.deps/expand-deps ───────────────────────────────────

(defn- base-lib [lib] (symbol (namespace lib) (first (str/split (name lib) #"\$"))))

(defn- excluded? [exclusions path lib]
  (let [b (base-lib lib)]
    (loop [p path] (cond (empty? p) false (contains? (get exclusions p) b) true :else (recur (pop p))))))

(defn- intersect [a b] (set (filter (fn [x] (contains? (or b #{}) x)) a)))
(defn- subtract [a b] (set (remove (fn [x] (contains? (or b #{}) x)) a)))

(defn- update-excl
  "[exclusions cut child-pred]: child-pred nil when this node's children are not looked at"
  [lib coord id path include reason exclusions cut]
  (let [ex (when-let [e (:exclusions coord)] (set e))]
    (cond
      include (if (nil? ex)
                [exclusions cut (fn [_] true)]
                [(assoc exclusions path ex) (assoc cut [lib id] ex) (fn [l] (not (contains? ex l)))])
      (= reason :same-version) (let [was (get cut [lib id]) now (intersect ex was) enq (subtract was now)]
                                 [(if (seq ex) (assoc exclusions path ex) exclusions) (assoc cut [lib id] now) (fn [l] (contains? enq l))])
      :else [exclusions cut nil])))

(defn- add-version [vmap lib coord path id]
  (let [e (get vmap lib)]
    (assoc vmap lib (assoc e :versions (assoc (:versions e) id coord)
                           :paths (assoc (:paths e) id (conj (or (get (:paths e) id) #{}) path))))))

(defn- select-version [vmap lib id top?]
  (assoc vmap lib (cond-> (assoc (get vmap lib) :select id) top? (assoc :top true))))

(defn- selected-paths [vmap lib] (let [e (get vmap lib)] (get (:paths e) (:select e))))

(defn- parent-missing? [vmap parent]
  (loop [path parent more nil]
    (if (empty? path)
      false
      (let [check (pop path) sel (selected-paths vmap (peek path))]
        (if (contains? (or sel #{}) check)
          (recur check (concat more (remove (fn [p] (= p check)) sel)))
          (if (seq more) (recur (first more) (rest more)) true))))))

(defn- deselect-orphans [vmap omitted]
  (reduce (fn [m [lib e]]
            (let [ps (get (:paths e) (:select e))]
              (if (every? (fn [p] (some (fn [o] (and (<= (count o) (count p)) (= o (subvec p 0 (count o))))) omitted)) ps)
                (assoc m lib (dissoc e :select))
                m)))
          vmap vmap))

(defn- include-coord? [vmap lib coord id path exclusions]
  (let [e (get vmap lib) sel (:select e)]
    (cond
      (empty? path) [true :new-top-dep (select-version (add-version vmap lib coord path id) lib id true)]
      (excluded? exclusions path lib) [false :excluded vmap]
      (:top e) [false :use-top vmap]
      (parent-missing? vmap path) [false :parent-omitted vmap]
      (nil? sel) [true :new-dep (select-version (add-version vmap lib coord path id) lib id false)]
      (= id sel) [false :same-version (add-version vmap lib coord path id)]
      (newer? lib coord (get (:versions e) sel))
      [true :newer-version
       (let [om (set (map (fn [p] (conj p lib)) (selected-paths vmap lib)))]
         (select-version (deselect-orphans (add-version vmap lib coord path id) om) lib id false))]
      :else [false :older-version vmap])))

(defn- prefetch-poms!
  "the poms the queued child lookups will read, fetched together (each a request of its own, one after another, took the
   sum of their round trips), then the parents and boms those name, till nothing new is named"
  [config coords]
  (let [gav (fn [[lib c]] (when (and (= :mvn (:deps/manifest c)) (:mvn/version c)) (let [[g a] (lib-names lib)] [g a (:mvn/version c)])))]
    (loop [want (distinct (keep gav coords)) seen #{}]
      (let [want (remove seen want)]
        (when (seq want)
          (procure-artifacts! config (map (fn [[g a v]] [g a v "pom" nil]) want))
          (recur (distinct
                  (mapcat (fn [[g a v]]
                            (when-let [t (fs/read-text (str (local-repo config) "/" (artifact-path g a v v "pom" nil)))]
                              (let [m (memo [:raw g a v] (fn [] (raw-model (xml-parse t)))) p (:parent m)
                                    plain (fn [d] (and (:g d) (:a d) (:v d) (neg? (.indexOf (str (:g d) (:a d) (:v d)) "${"))))]
                                (concat (when (and p (plain p)) [[(:g p) (:a p) (:v p)]])
                                        (for [d (:managed m) :when (and (= "import" (:scope d)) (plain d))] [(:g d) (:a d) (:v d)])))))
                          want))
                 (into seen want)))))))

(defn- expand-deps
  "the version map of the libraries `deps` ([[lib coord] …]) bring in, breadth first, and with `trace?` the log of
   every node looked at"
  [deps default-deps override-deps config trace?]
  (loop [pend nil q (mapv vector deps) qi 0 vmap nil exclusions nil cut nil log []]
    (cond
      (seq pend)
      (let [path (first pend) [lib coord] (peek path) parents (pop path) use-path (conj parents lib)
            over (get override-deps lib)
            coord* (cond over over coord coord :else (get default-deps lib))
            use-coord (merge coord* (manifest-type lib coord*))
            id (dep-id lib use-coord)
            [include reason vmap] (include-coord? vmap lib use-coord id parents exclusions)
            [exclusions cut pred] (update-excl lib use-coord id use-path include reason exclusions cut)]
        (recur (rest pend) (if pred (conj q {:lib lib :coord use-coord :path use-path :pred pred}) q) qi vmap exclusions cut
               (if trace?
                 (conj log (cond-> {:path parents :lib lib :coord use-coord :orig-coord coord :coord-id id :include include :reason reason}
                             over (assoc :override-coord over)))
                 log)))
      (>= qi (count q)) (with-meta (or vmap {}) (when trace? {:trace {:log log :vmap vmap :exclusions exclusions}}))
      :else
      (let [n (nth q qi)]
        (if (vector? n)
          (recur [n] q (inc qi) vmap exclusions cut log)
          (let [{:keys [lib coord path pred]} n
                _ (when-not (contains? @*memo* [:children lib coord])
                    (prefetch-poms! config (keep (fn [x] (when (map? x) [(:lib x) (:coord x)])) (subvec q qi))))
                kids (memo [:children lib coord]
                           (fn [] (let [dir (or (root-of coord) (:pwd *ctx*))]
                                    (mapv (fn [[l c]] (canonicalize l c config dir)) (coord-deps lib coord config)))))]
            (recur (map (fn [k] (conj path k)) (filter (fn [[l _]] (pred l)) kids)) q (inc qi) vmap exclusions cut log)))))))

(defn- lib-map [vmap]
  (reduce (fn [m [lib {:keys [select versions paths]}]]
            (if (nil? select)
              m
              (let [ps (get paths select) parents (vec (remove nil? (map peek ps)))]
                (assoc m lib (cond-> (get versions select)
                               (seq parents) (assoc :dependents parents)
                               (seq ps) (assoc :parents ps))))))
          {} vmap))

(defn resolve-deps
  "the libraries of the merged deps map `edn` under the alias map `args`, each with its class path entries"
  [edn args]
  (let [top (map (fn [[lib c]] (canonicalize lib c edn (:pwd *ctx*))) (merge (:deps edn) (:extra-deps args)))
        vmap (expand-deps top (:default-deps args) (:override-deps args) edn (:trace args))
        libs (lib-map vmap)]
    (procure-artifacts! edn (for [[lib c] libs :when (and (= :mvn (:deps/manifest c)) (= "jar" (or (:extension c) "jar")) (:mvn/version c))]
                              (let [[g a v cl] (mvn-gav lib c)] [g a v "jar" cl])))
    (with-meta (into {} (map (fn [[lib c]] [lib (assoc c :paths (coord-paths lib c edn))]) libs)) (meta vmap))))

;; ── the class path ───────────────────────────────────────────────────

(defn- chase [aliases k]
  (vec (mapcat (fn [x] (if (string? x) [[x {:path-key k}]] (chase aliases x))) (get aliases k))))

(defn sym-compare [a b]
  (let [n (compare (or (namespace a) "") (or (namespace b) ""))] (if (zero? n) (compare (name a) (name b)) n)))

(defn- path-compare "shorter first, then by the libraries on it" [a b]
  (if (not= (count a) (count b))
    (cmp (count a) (count b))
    (loop [i 0] (if (>= i (count a)) 0 (let [c (sym-compare (nth a i) (nth b i))] (if (zero? c) (recur (inc i)) c))))))

(defn classpath
  "{:classpath-roots [entry …] :classpath {entry where-from}}"
  [edn libs args]
  (let [als (assoc (:aliases edn) :paths (:paths edn) :extra-paths (:extra-paths args))
        own (concat (chase als :extra-paths) (chase als :paths))
        _ (doseq [[p _] own] (when (external? (:pwd *ctx*) p)
                               (say "WARNING: Use of :paths external to the project has been deprecated, please remove:" p)))
        libs (reduce (fn [m [lib p]] (cond (not (contains? m lib)) m
                                           (or (nil? p) (str/blank? p)) (dissoc m lib)
                                           :else (assoc m lib (assoc (get m lib) :paths [p]))))
                     libs (:classpath-overrides args))
        order (distinct (map peek (sort path-compare (mapcat (fn [[lib c]] (map (fn [p] (conj p lib)) (:parents c))) libs))))
        all (concat own (mapcat (fn [lib] (map (fn [p] [p {:lib-name lib}]) (:paths (get libs lib)))) order))]
    {:classpath-roots (mapv first all) :classpath (into {} (map vec all))}))

;; ── the basis: clojure.tools.deps/create-basis ────────────────────────────────────

(defn- tool-edn [project args]
  (let [{:keys [replace-deps replace-paths deps paths]} args
        rd (merge deps replace-deps) rp (vec (distinct (concat paths replace-paths)))]
    (cond-> project
      (or deps replace-deps) (merge {:deps rd})
      (or paths replace-paths) (merge {:paths rp}))))

(defn with-context
  "`(f)` under a resolution's context `ctx`: {:env {…} :pwd dir :err (fn [line]) :now ms :threads n :os s :arch s}"
  [ctx f]
  (binding [*ctx* ctx *memo* (atom {})] (f)))

(defn edn-maps
  "the deps maps a basis is merged from, {:root m :user m :project m :extra m}, one that is not there left out. A source is
   :standard, a file, a map or nil; :root is this file's root-deps and :project the folder's deps.edn unless they are given"
  [{:keys [extra] :as params} user-file]
  (let [pwd (:pwd *ctx*)
        pick (fn [k std] (let [x (if (contains? params k) (get params k) :standard)]
                           (cond (= x :standard) (std)
                                 (string? x) (slurp-deps (canon-path pwd x))
                                 (or (nil? x) (map? x)) x
                                 :else (fail (str "Unexpected dep source: " (pr-str x)) {:requested x}))))
        ms [[:root (pick :root (fn [] root-deps))]
            [:user (pick :user (fn [] (when user-file (slurp-deps user-file))))]
            [:project (pick :project (fn [] (slurp-deps (canon-path pwd "deps.edn"))))]
            [:extra (cond (string? extra) (slurp-deps (canon-path pwd extra)) (map? extra) (canonical-syms extra nil))]]]
    (into {} (filter (fn [[_ m]] (some? m)) ms))))

(defn create-basis
  "`params`: edn-maps's sources, :aliases [kw …], :args a last alias map; `user-file` the user's deps.edn"
  ([params] (create-basis params nil))
  ([{:keys [aliases args] :as params} user-file]
   (let [{:keys [root user project extra]} (edn-maps params user-file)
         als (apply merge-with merge (remove nil? (map :aliases [root user project extra])))
         argmap (merge-aliases (remove nil? (concat (map (fn [a] (get als a)) aliases) [args])))
         merged (merge-edns [root user (tool-edn project argmap) extra])
         cfg (cond-> (into {} (filter (fn [[_ v]] (some? v)) (select-keys params [:project :user :extra :args]))) (seq aliases) (assoc :aliases (vec aliases)))
         basis (if (:skip-cp argmap)
                 merged
                 (let [libs (resolve-deps merged argmap)] (merge merged {:libs libs} (classpath merged libs argmap))))]
     (cond-> (assoc basis :basis-config cfg) (seq argmap) (assoc :argmap argmap)))))

(defn undeclared [basis aliases] (vec (remove (fn [a] (contains? (:aliases basis) a)) (distinct aliases))))

(defn unprepped
  "the libraries whose prepared output is missing"
  [libs]
  (vec (keep (fn [[lib c]] (let [p (prep-info c)] (when (and p (:ensure p) (let [e (canon-path (root-of c) (:ensure p))] (not (or (fs/file? e) (fs/directory? e))))) lib))) libs)))

(defn manifests [libs] (vec (keep (fn [[_ c]] (manifest-file c)) libs)))

;; ── the tree: clojure.tools.deps.tree ──────────────────────────────────────────

(defn tree-lines
  "the lines -Stree prints of a resolution's trace; `opts` are print-tree's :indent and :hide-libs"
  ([trace] (tree-lines trace nil))
  ([trace opts]
  (let [log (:log trace)
        indent (or (:indent opts) 2)
        hide (if (contains? opts :hide-libs) (set (:hide-libs opts)) #{'org.clojure/clojure})
        n (count log)
        full (mapv (fn [s] (conj (:path s) (:lib s))) log)
        ;; a later :newer-version of a library marks its included nodes before it superseded
        newest (reduce (fn [m i] (let [s (nth log i)] (if (= :newer-version (:reason s)) (assoc m (:lib s) i) m))) {} (range n))
        at (reduce (fn [m i] (assoc m (nth full i) i)) {} (range n))
        reason (fn [i] (let [s (nth log i) k (get newest (:lib s))] (if (and (:include s) k (< i k)) :superseded (:reason s))))
        children (reduce (fn [m i] (if (= i (get at (nth full i))) (let [p (:path (nth log i))] (assoc m p (conj (or (get m p) []) i))) m)) {} (range n))
        pad (fn [k] (apply str (repeat k " ")))
        line (fn [i ind]
               (let [s (nth log i) r (reason i) sm (coord-summary (:lib s) (:coord s))]
                 (when (or (= r :new-top-dep) (not (contains? hide (:lib s))))
                   (cond (= r :new-top-dep) (str (pad ind) sm)
                         (or (= r :new-dep) (= r :same-version)) (str (pad ind) ". " sm)
                         (= r :newer-version) (str (pad ind) ". " sm " " r)
                         :else (str (pad ind) "X " sm " " r)))))
        walk (fn walk [p ind]
               (mapcat (fn [i] (let [l (line i ind)] (concat (when l [l]) (walk (nth full i) (+ ind indent))))) (get children p)))]
    (doall (walk [] 0)))))

(defn trace-tree
  "clojure.tools.deps.tree/trace->tree: the expansion a trace logs, as nested maps"
  [trace]
  (let [log (:log trace)
        newest (reduce (fn [m i] (let [s (nth log i)] (if (= :newer-version (:reason s)) (assoc m (:lib s) i) m))) {} (range (count log)))]
    (reduce (fn [t i]
              (let [s (nth log i) k (get newest (:lib s))
                    s (if (and (:include s) k (< i k)) (assoc s :include false :reason :superseded) s)
                    at (vec (mapcat (fn [l] [:children l]) (conj (:path s) (:lib s))))]
                (assoc-in t at (assoc s :step i))))
            {} (range (count log)))))
