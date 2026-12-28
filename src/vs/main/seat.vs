;; seat.vs — THE SEAT OF A PROGRAM (ns vs.main.seat): the Java classes of a program's class path, compiled by TeaVM into
;; one module the program's own process loads and calls (src/engine/sister-c, vs.cohost.sister), built when a run names one.

(ns vs.main.seat
  "The Java a program names and VS does not write itself. A run's sources are read for the classes they name (THE SCAN,
   vs.main.java); the ones no .vs file serves, and a class file on the class path (or, for a java.* / javax.* name, TeaVM's
   own library) does, are compiled into a seat: src/engine/sister-c/seat-build.vs writes the module and beside it the
   VS namespace of each class, which the compile then finds as it finds VS's own (VS_JAVA_ROOTS). Kept under
   <cache>/vs/seat/<key>, the key the classes, the members the program names, the class path and the builder's sources;
   a program that names no such class asks nothing and is what it was."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.build :as b]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.java :as j]
            [vs.toolchain.session :as ses]))

(defn- env [ctx k] (c/env ctx k))

(defn- roots-of [ctx k] (vec (remove (fn [d] (= d "")) (map fs/strip-one-slash (fs/colon-fields (or (env ctx k) ""))))))

(defn- vs-class?
  "a .vs file serves class `x`: under VS's own Java sources or a VS_JAVA_ROOTS folder"
  [ctx jroots x]
  (let [rel (str "/" (str/replace x "." "/") ".vs")]
    (boolean (some (fn [r] (c/file? ctx (str r rel))) jroots))))

(defn- class-file "the class file of `x` under the class path, or nil" [roots x]
  (let [rel (str "/" (str/replace x "." "/") ".class")]
    (some (fn [r] (let [p (str r rel)] (when (fs/file? p) p))) roots)))

(defn- jdk? [x] (or (str/starts-with? x "java.") (str/starts-with? x "javax.")))

(defn- ident-byte? [c]
  (or (and (>= c 65) (<= c 90)) (and (>= c 97) (<= c 122)) (and (>= c 48) (<= c 57)) (= c 95) (= c 36)))

(defn members-in
  "every name the text t spells after a `.`, a `.-` or a `/`"
  [t]
  (let [n (.-length t)]
    (loop [i 0 out #{}]
      (if (>= i n)
        (vec (sort out))
        (let [ch (.charCodeAt t i)]
          (if (or (= ch 46) (= ch 47))
            (let [a (if (and (< (inc i) n) (= 45 (.charCodeAt t (inc i)))) (+ i 2) (inc i))
                  e (loop [k a] (if (and (< k n) (ident-byte? (.charCodeAt t k))) (recur (inc k)) k))]
              (recur (max e (inc i)) (if (> e a) (conj out (.slice t a e)) out)))
            (recur (inc i) out)))))))

(defn- members-of
  "the names file f spells (members-in): its Java members (`(.m x)`, `(-> x .m)`, `C/m`), and more than
   those, which costs a served class or two and misses none. Kept per file (c/disk-lines)."
  [ctx f]
  (c/disk-lines ctx "seat-members-v1" f (fn [] (members-in (or (c/read-source ctx f) "")))))

(def ^:private head-and-name
  "an open list's first word and its second, metadata between them passed over"
  #"\(([^\s()\[\]{}\",;]+)\s+(?:\^(?:\{[^}]*\}|[^\s()\[\]{}]+)\s+)*([^\s()\[\]{}\",;^:#'`~@]+)")

(defn- class-name "a protocol's name as its interface is called (clojure.core/munge, of what such a name can hold)" [n]
  (reduce (fn [t [a b]] (str/replace t a b)) n
          [["-" "_"] ["?" "_QMARK_"] ["!" "_BANG_"] ["*" "_STAR_"] ["+" "_PLUS_"] [">" "_GT_"] ["<" "_LT_"] ["=" "_EQ_"]]))

(defn types-in
  "the classes a Clojure source text t makes in its namespace's package, by simple name: the name of every (def… Name …) —
   deftype, defrecord, defprotocol, definterface, and a macro over one. A type's class is called as it is written, a
   protocol's interface munged: both spellings are here"
  [t]
  (set (mapcat (fn [[_ h n]] (when (str/includes? h "def") [n (class-name n)])) (re-seq head-and-name t))))

(defn generated-in "the classes a source text t names to gen-class or gen-interface: each word after a :name" [t]
  (if (or (str/includes? t "gen-class") (str/includes? t "gen-interface"))
    (set (map second (re-seq #":name\s+\"?([A-Za-z_$][A-Za-z0-9_.$]*)" t)))
    #{}))

(defn- clojure-source "the Clojure source of the namespace whose class is x: one of files, or a file under roots; nil for none" [roots files x]
  (some (fn [ext]
          (let [rel (str "/" (str/replace x "." "/") ext)]
            (or (some (fn [f] (when (str/ends-with? f rel) f)) files)
                (some (fn [r] (when (fs/file? (str r rel)) (str r rel))) roots))))
        [".clj" ".cljc" ".vs"]))

(defn- source-made?
  "does Clojure source of the program make class `x`? A library's jar can hold the class files its sources compiled to beside
   the sources. Such a class is the type its namespace makes when it is loaded, never a Java class. MEASURED before
   (2026-12-27, usermanager): selmer's jar has selmer/node/TextNode.class and, of selmer.node's gen-class, selmer/node.class;
   both deftypes went to the seat, where javac reads selmer.node as that class and no package, so all 11 classes failed"
  [ctx roots files x]
  (let [text (fn [f] (or (c/own-text ctx f) ""))
        i (.lastIndexOf x ".")
        in (when (pos? i) (clojure-source roots files (.slice x 0 i)))
        own (clojure-source roots files x)]
    (boolean (or (and in (contains? (types-in (text in)) (.slice x (inc i) (.-length x))))
                 (and own (str/includes? (text own) "gen-class"))
                 (some (fn [f] (contains? (c/memo ctx [:seat-generated f] (fn [] (generated-in (text f)))) x)) files)))))

(defn wanted
  "the classes the files `fs` name that no .vs file serves -> {:classes [[class its-file-or-nil] …] :members #{…}}: one
   with a class file on the class path that no Clojure source makes (source-made?), or a JDK name the program itself (the last
   of `files`) spells. A library's JDK names
   are left as they were: it names many the program never reaches."
  [ctx files]
  (let [roots (roots-of ctx "VS_CLJ_ROOTS")
        jroots (cons (j/jsrc ctx) (roots-of ctx "VS_JAVA_ROOTS"))
        own (last files)
        found (reduce
               (fn [acc f]
                 (reduce (fn [acc l]
                           (let [[k a] (str/split l #" ")]
                             (cond (or (= k "F") (= k "I"))
                                   ;; clojure.lang is the language's own: VS's values are its classes, and a seat's copy of
                                   ;; one would know none of them. MEASURED before (2026-12-25): usermanager-example's
                                   ;; launch set out to compile clojure.lang.IFn, .ILookup, … from the class path's clojure
                                   (if (or (contains? (:seen acc) a) (str/starts-with? a "vs.") (str/starts-with? a "clojure.")) acc
                                       (let [p (class-file roots a)]
                                         (cond (and (or p (and (= f own) (jdk? a) (not (contains? (:builtin acc) a))))
                                                    (not (vs-class? ctx jroots a))
                                                    (not (and p (source-made? ctx roots files a))))
                                               (-> acc (update :seen conj a) (update :classes conj [a p]))
                                               p (update acc :seen conj a)
                                               :else acc)))
                                   :else acc)))
                         acc (j/scan-lines ctx f)))
               {:seen #{} :classes [] :builtin (set (j/java-builtin ctx))} files)]
    (if (empty? (:classes found))
      {:classes []}
      {:classes (vec (sort-by first (:classes found))) :members (into (sorted-set) (mapcat (fn [f] (members-of ctx f))) files)})))

(def ^:private builder-files
  ["seat-build.vs" "driver/sister/Build.java" "driver/sister/GenSeat.java" "driver/sister/SyncMethods.java"
   "seat/SisterSeat.java" "c/vsbridge.h"])

(defn- build!
  "the seat of `w` built into `d` (its folder made whole, then renamed into place) -> nil, or why it could not be"
  [ctx w cp d]
  (let [v (:vsroot ctx)
        tool (b/vs-tool-src ctx "seat-build" (str v "/src/engine/sister-c/seat-build.vs"))]
    (if-not tool
      "its builder did not compile"
      (let [t (str d "." (fs/unique))]
        (fs/mkdirs t)
        (fs/write-file (str t "/classes.txt") (str/join (map (fn [[x]] (str "? " x "\n")) (:classes w))))
        (fs/write-file (str t "/members.txt") (str/join (map (fn [m] (str m "\n")) (sort (:members w)))))
        (let [r (h/proc-run (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool v (str t "/classes.txt")
                                   (str t "/seat.wasm") (str "--members=" t "/members.txt") (str "--at=" d "/seat.wasm")] cp)
                            {:in :null :out :capture :err :capture})
              out (or (:out r) "")]
          (fs/write-file (str t "/build.log") (str out (or (:err r) "")))
          (if (and (= 0 (:exit r)) (fs/file? (str t "/seat.wasm")))
            (do (when-not (fs/rename t d) (fs/rm-rf t)) nil)
            (let [why (or (some (fn [l] (when (str/starts-with? l "SEAT FAIL ") (subs l 10))) (str/split-lines out))
                          (str "its builder exited " (:exit r)))
                  log (str d ".log")]
              (fs/write-file log (str out (or (:err r) "")))
              (fs/rm-rf t)
              (str why "\n(" log ")"))))))))

(defn- failed-lately? [log]
  (let [m (when (fs/file? log) (fs/mtime log))]
    (boolean (and m (< (- (System/currentTimeMillis) (/ m 1000000)) 3600000)))))

(defn with-seat
  "`ctx` with the namespaces of the Java classes the program `file` names (this ns's doc) on VS_JAVA_ROOTS: the seat kept
   for them, or built now, saying so. `ctx` itself when it names none; when the seat cannot be built, `ctx` with :seat-failed
   and a line on stderr naming the classes and why."
  [ctx file]
  (let [cp (roots-of ctx "VS_CLJ_ROOTS")
        files (conj (vec (remove (fn [l] (or (str/starts-with? l (str (:vsroot ctx) "/src/")) (str/starts-with? l (str (:vsroot ctx) "/vendor/"))))
                                 (c/lib-chain (b/table-ctx ctx) file)))
                    file)
        w (when-not (= "0" (env ctx "VS_SEAT")) (wanted ctx files))]
    (if (empty? (:classes w))
      ctx
      (let [sc (str (:vsroot ctx) "/src/engine/sister-c/")
            key (.slice (ses/sha (str "vs-seat 1\n"
                                      (str/join "\n" (map (fn [[x p]] (str x " " (if p (fs/stat-sig p) "jdk"))) (:classes w))) "\n"
                                      (str/join " " (sort (:members w))) "\n" (str/join "\n" cp) "\n"
                                      (str/join "\n" (map (fn [f] (b/file-sha ctx (str sc f))) builder-files))))
                        0 16)
            d (str (b/cache-home ctx) "/vs/seat/" key)
            names (str/join ", " (map first (:classes w)))
            on (fn [] (assoc-in ctx [:env "VS_JAVA_ROOTS"]
                                (str/join ":" (cons (str d "/seat.vs-src") (roots-of ctx "VS_JAVA_ROOTS")))))]
        (cond
          (fs/file? (str d "/seat.wasm"))
          (on)
          ;; a build that failed is not begun again for an hour: what it could not fetch it would ask for at every launch.
          ;; MEASURED before (2026-12-25 8:33 and 8:34 AM ET): each launch of a program asked Maven Central, which was
          ;; refusing this address, for the same jars again
          (failed-lately? (str d ".log"))
          (do (b/errln! ctx (str "vs: the Java classes this program names were not compiled (" names "), so a use of one is an error: "
                                 (or (some (fn [l] (when (str/starts-with? l "SEAT FAIL ") (subs l 10)))
                                           (str/split-lines (or (fs/read-text (str d ".log")) ""))) "their build failed")
                                 "\n(" d ".log: tried again an hour after it, or once that file is removed)"))
              (assoc ctx :seat-failed true))
          :else
          (do (b/errln! ctx (str "vs: compiling " (count (:classes w)) " Java classes this program names (once): " names))
              (if-let [why (build! ctx w cp d)]
                (do (b/errln! ctx (str "vs: the Java classes were not compiled, so a use of one is an error: " why)) (assoc ctx :seat-failed true))
                (on))))))))
