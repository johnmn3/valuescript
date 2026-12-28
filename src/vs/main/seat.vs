;; seat.vs — THE SEAT OF A PROGRAM (ns vs.main.seat): the Java classes of a program's class path, compiled by TeaVM into
;; one module the program's own process loads and calls (src/engine/sister-c, vs.cohost.sister), built when a run names one.

(ns vs.main.seat
  "The Java a program names and VS does not write itself. A run's sources are read for the classes they name (THE SCAN,
   vs.main.java); the ones no .vs file serves, and a class file on the class path (or, for a java.* / javax.* name, TeaVM's
   own library) does, are compiled into a seat: src/engine/sister-c/seat-build.vs writes the module and beside it the
   VS namespace of each class, which the compile then finds as it finds VS's own (VS_JAVA_ROOTS). Kept under
   <cache>/vs/seat/<key>/<names>, the key the classes, the class path and the builder's sources: a seat serves every
   program of its key that spells no member it was built without (kept-seat);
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


;; A SEAT IS BUILT BESIDE THE LAUNCH THAT ASKED FOR IT: what follows reads only its namespaces, which the builder writes first
;; and says (`SEAT-SRC`); javac, TeaVM, clang, the link and the native code go on while the program is planned and compiled, and
;; the program's start waits for them (whole!). MEASURED before (2026-12-27, usermanager's first launch): the launch stood
;; still from 18.4 s to 54.0 s, one proc-run for all of it.
;; Each build has a folder of its own, and the module gets its name there last: a folder without seat.wasm is no seat, whoever
;; was killed over it, and none is ever completed by a later launch, whose namespaces would be another run of GenSeat's.
(def ^:private at-work
  "seat folder -> what this launch started for it: {:seat <its key and name> :id :out :said the builder's child, its stdout's
   handle and what it wrote so far, :log the file a failure is kept in, :ended, :why it failed} or, of a seat kept from
   before, {:native the child asking for its native code}"
  (atom {}))

(defn- said? "a line of the builder's begins with w" [said w] (str/includes? (str "\n" said) (str "\n" w)))

(defn- hear!
  "reads what the builder of the seat in d writes, up to a line that begins with w, or (w nil) to its end; whether w came"
  [d w]
  (loop []
    (let [{:keys [out said]} (get @at-work d)]
      (if (and w (said? said w))
        true
        (if-let [t (h/net-read out 65536 :text)]
          (do (swap! at-work assoc-in [d :said] (str said t)) (recur))
          false)))))

(defn- settle!
  "waits for the build of the seat in d -> nil when the seat is whole, or why it is not. Asked again it answers the same"
  [d]
  (let [{:keys [id out log ended why]} (get @at-work d)]
    (cond
      (or ended (nil? id)) why
      :else
      (do (hear! d nil)
          (h/net-close out)
          (try (h/proc-wait id) (catch :default _ nil))   ;; reaped already by a loop that waits for whichever child ends (build.vs)
          (let [said (get-in @at-work [d :said])
                all (str said (or (fs/read-text (str d "/build.err")) ""))
                why (when-not (fs/file? (str d "/seat.wasm"))
                      (str (or (some (fn [l] (some (fn [w] (when (str/starts-with? l w) (subs l (count w)))) ["SEAT FAIL " "SEAT KILLED "]))
                                     (str/split-lines said))
                               "its builder ended before it was done")
                           "\n(" log ")"))]
            (if why
              (do (fs/write-file log all) (fs/rm-rf d))
              (do (fs/write-file (str d "/build.log") all) (fs/unlink log)))
            (swap! at-work update d assoc :ended true :why why)
            why)))))

(defn begin!
  "starts argv, the builder of the seat named seat, in its folder d -> nil as soon as the seat's namespaces stand, or why they
   never will"
  [argv seat d log]
  (let [ph (h/proc-open argv {:in :null :out :pipe :err :file :err-file (str d "/build.err")})]
    (swap! at-work assoc d {:seat seat :id (:id ph) :out (:out ph) :said "" :log log})
    (when-not (hear! d "SEAT-SRC ") (settle! d))))

(defn- build!
  "the build of the seat of w begun in the folder d (begin!)"
  [ctx w cp seat d log]
  (let [v (:vsroot ctx)
        tool (b/vs-tool-src ctx "seat-build" (str v "/src/engine/sister-c/seat-build.vs"))]
    (if-not tool
      "its builder did not compile"
      (do
        (fs/mkdirs d)
        (fs/write-file (str d "/classes.txt") (str/join (map (fn [[x]] (str "? " x "\n")) (:classes w))))
        (fs/write-file (str d "/members.txt") (str/join (map (fn [m] (str m "\n")) (sort (:members w)))))
        (begin! (into [(b/aot ctx) "--host" "--inherit-env" "--dir" "/::/" tool v (str d "/classes.txt") (str d "/seat.wasm")
                       (str "--members=" d "/members.txt") (str "--at=" d "/seat.wasm") (str "--native=" (b/aot ctx))] cp)
                seat d log)))))

;; A seat's build and the rest of the launch take their memory at once: where the machine has less left than this, the launch
;; waits for the build as it did before, and only then goes on. MEASURED 2026-12-27, usermanager's first launch, the machine's
;; MB left four times a second, both one after the other: 1,124 less while the seat was built (TeaVM's JVM 1,085), 2,015 less
;; at the worst moment from there to the program's start (the compile session 1,535); both worst moments at once, and some over
(def beside-mb "MB that must be left for a seat to be built beside the launch" 3500)

(defn- num-in "the number after k in the text t, or nil" [t k]
  (some (fn [l] (when (str/starts-with? l k) (some-> (re-find #"[0-9]+" (subs l (count k))) parse-long))) (str/split-lines (or t ""))))

(defn free-mb
  "MB the programs of this launch may still take: what Linux has left, less where a control group above them is nearer its
   limit (the file cache a group holds is given back when asked for); nil when the machine does not say. read: a file's text"
  [read]
  (when-let [left (num-in (read "/proc/meminfo") "MemAvailable:")]
    (let [up (fn [p] (take-while some? (iterate (fn [p] (when-not (or (= p "") (= p "/")) (fs/dirname p))) p)))
          groups (mapcat (fn [l] (let [[_ kind p] (str/split l #":" 3)]
                                   (cond (nil? p) nil
                                         (= kind "") (map (fn [p] [(str "/sys/fs/cgroup" (if (= p "/") "" p)) "/memory.max" "/memory.current" ["active_file " "inactive_file "]]) (up p))
                                         (some (fn [k] (= k "memory")) (str/split kind #","))
                                         (map (fn [p] [(str "/sys/fs/cgroup/memory" (if (= p "/") "" p)) "/memory.limit_in_bytes" "/memory.usage_in_bytes" ["total_active_file " "total_inactive_file "]]) (up p)))))
                         (str/split-lines (or (read "/proc/self/cgroup") "")))]
      (reduce (fn [mb [g most used files]]
                (let [most (num-in (read (str g most)) "") used (num-in (read (str g used)) "") stat (when (and most used) (read (str g "/memory.stat")))]
                  (if stat (min mb (quot (- (+ most (reduce + (map (fn [k] (or (num-in stat k) 0)) files))) used) 1048576)) mb)))
              (quot left 1024) groups))))

(defn- mac-mb "half of what a Mac has, as the native builds take it (aot/vs-aot.c), or nil" []
  (let [r (try (h/proc-run ["sysctl" "-n" "hw.memsize"] {:in :null :out :capture :err :null}) (catch :default _ nil))]
    (when (= 0 (:exit r)) (some-> (num-in (:out r) "") (quot 2097152)))))

(defn- room? [] (let [mb (or (free-mb fs/read-text) (mac-mb))] (and mb (>= mb beside-mb))))

(defn unspelled
  "the members the seat whose namespaces stand in the folder src was built without, as no file of its program spelled them
   (GenSeat's list): the only names that make it another seat. nil when it keeps no list"
  [src]
  (when-let [t (fs/read-text (str src "/vs/seat/unspelled.txt"))] (set (remove (fn [l] (= l "")) (str/split-lines t)))))

(defn kept-seat
  "the folder under base of a seat that serves a program spelling members: the one named own (built for these
   very names; a build adds a number of its own to it), else the first whose unspelled list holds none of them; nil for none. Before, a seat was keyed by every
   name after a `.` or a `/` in any file, so an edit that spelled a new one, str/upper-case say, built the seat again"
  [base own members]
  (let [own? (fn [n] (or (= n own) (str/starts-with? n (str own "-"))))
        ns (sort (remove (fn [n] (str/includes? n ".")) (or (fs/list-names base) [])))]
    (some (fn [n] (let [d (str base "/" n)]
                    (when (fs/file? (str d "/seat.wasm"))
                      (if (own? n) d
                          (let [without (unspelled (str d "/seat.vs-src"))]
                            (when (and without (not-any? (fn [m] (contains? without m)) members)) d))))))
          (concat (filter own? ns) (remove own? ns)))))

(defn- failed-lately?
  "the build log tells of failed within the hour by its own word: one a signal ended is begun again at once"
  [log]
  (let [m (when (fs/file? log) (fs/mtime log))]
    (boolean (and m (< (- (System/currentTimeMillis) (/ m 1000000)) 3600000) (said? (or (fs/read-text log) "") "SEAT FAIL ")))))

(defn with-seat
  "`ctx` with the namespaces of the Java classes the program `file` names (this ns's doc) on VS_JAVA_ROOTS: the seat kept
   for them, or one whose build is begun now, saying so (whole! waits for it). `ctx` itself when it names none; when the seat
   cannot be built, `ctx` with :seat-failed and a line on stderr naming the classes and why."
  [ctx file]
  (let [cp (roots-of ctx "VS_CLJ_ROOTS")
        files (conj (vec (remove (fn [l] (or (str/starts-with? l (str (:vsroot ctx) "/src/")) (str/starts-with? l (str (:vsroot ctx) "/vendor/"))))
                                 (c/lib-chain (b/table-ctx ctx) file)))
                    file)
        w (when-not (= "0" (env ctx "VS_SEAT")) (wanted ctx files))]
    (if (empty? (:classes w))
      ctx
      (let [sc (str (:vsroot ctx) "/src/engine/sister-c/")
            key (.slice (ses/sha (str "vs-seat 2\n"
                                      (str/join "\n" (map (fn [[x p]] (str x " " (if p (fs/stat-sig p) "jdk"))) (:classes w))) "\n"
                                      (str/join "\n" cp) "\n"
                                      (str/join "\n" (map (fn [f] (b/file-sha ctx (str sc f))) builder-files))))
                        0 16)
            base (str (b/cache-home ctx) "/vs/seat/" key)
            own (.slice (ses/sha (str/join " " (sort (:members w)))) 0 16)
            seat (str base "/" own)
            log (str base ".log")
            names (str/join ", " (map first (:classes w)))
            on (fn [d] (assoc-in ctx [:env "VS_JAVA_ROOTS"]
                                 (str/join ":" (cons (str d "/seat.vs-src") (roots-of ctx "VS_JAVA_ROOTS")))))
            failed (fn [why] (b/errln! ctx (str "vs: the Java classes this program names were not compiled (" names "), so a use of one is an error: " why))
                             (assoc ctx :seat-failed true))
            [mine {why :why}] (some (fn [[d a]] (when (= seat (:seat a)) [d a])) @at-work)]
        (cond
          mine (if why (assoc ctx :seat-failed true) (on mine))   ;; said already (whole!)
          (kept-seat base own (:members w)) (on (kept-seat base own (:members w)))
          ;; a build that failed is not begun again for an hour: what it could not fetch it would ask for at every launch.
          ;; MEASURED before (2026-12-25 8:33 and 8:34 AM ET): each launch of a program asked Maven Central, which was
          ;; refusing this address, for the same jars again
          (failed-lately? log)
          (failed (str (or (some (fn [l] (when (str/starts-with? l "SEAT FAIL ") (subs l 10))) (str/split-lines (or (fs/read-text log) ""))) "their build failed")
                       "\n(" log ": tried again an hour after it, or once that file is removed)"))
          :else
          (let [d (str seat "-" (fs/unique))]
            (b/errln! ctx (str "vs: compiling " (count (:classes w)) " Java classes this program names (once): " names))
            (if-let [why (or (build! ctx w cp seat d log) (when-not (room?) (settle! d)))]
              (failed why)
              (on d))))))))

;; THE SEAT'S NATIVE CODE is made by the launch, not by the program's first call into it: a build's last step, or, of a seat kept
;; from before, asked for here. MEASURED before (2026-12-27, a first launch of a program that decodes one Base32 text): the
;; program was running at 233 s, its first call began the build of seat.wasm then and got its answer 29 s later.
(defn- seat-of "the folder of the seat `ctx` runs with, or nil" [ctx]
  (some (fn [r] (when (str/ends-with? r "/seat.vs-src")
                  (let [d (.slice r 0 (- (.-length r) 12))] (when (or (contains? @at-work d) (fs/file? (str d "/seat.wasm"))) d))))
        (roots-of ctx "VS_JAVA_ROOTS")))

(defn native!
  "begins the build of the native code of a seat kept from before beside whatever `ctx` does next, once per seat; ctx. One
   that is built already is found at once by the child"
  [ctx]
  (when-let [d (seat-of ctx)]
    (when-not (contains? @at-work d)
      (swap! at-work assoc d {:native (h/proc-spawn [(b/aot ctx) "--build" (str d "/seat.wasm")] {:in :null :out :null :err :null})})))
  ctx)

(defn whole!
  "waits for all of the seat `ctx` runs with, before a launch is kept or a program that may call it starts -> true, or false
   when the seat never came about, which is said on stderr once: the launch is made again without it (run.vs run-program) and
   is not kept, so that the next one tries again. Native code that did not come about is
   asked for once more here, where its words are read; the first call into the seat asks again"
  [ctx]
  (if (:seat-failed ctx)
    false
    (if-let [d (seat-of ctx)]
      (if-let [why (settle! d)]
        (do (when-not (:told (get @at-work d))
              (swap! at-work update d assoc :told true)
              (b/errln! ctx (str "vs: the Java classes this program names were not compiled, so a use of one is an error: " why)))
            false)
        (let [{:keys [said native ready]} (get @at-work d)]
          (when-not (or ready (and said (said? said "SEAT-NATIVE ok"))
                        (and native (= 0 (:exit (try (h/proc-wait native) (catch :default _ nil))))))
            (let [r (b/aot-build ctx (str d "/seat.wasm"))]
              (when-not (= 0 (:exit r))
                (b/errln! ctx (str "vs: the Java classes this program names have no native code: " (str/trim (or (:err r) "")))))))
          (swap! at-work update d assoc :ready true)
          true))
      true)))

(defn finish!
  "waits for the seats still being built: the end of this process ends its children, and a launch that ended early (an error in
   the program's text) would leave the next one the whole build again"
  []
  (doseq [[d a] @at-work] (when (:id a) (settle! d))))
