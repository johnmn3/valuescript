(ns vs.main.plan
  "THE PLAN: what `vs run` decided about a program, kept beside its records, so a launch decides again only what an edit
   touches (run.vs planned-run).

   <rd>/plan holds the decisions of the whole program: the served stream and the Java roots it runs with, every input's
   stat signature and every folder's an input was looked up in (THE LAUNCH's own list: run.vs launch-put!), and its files
   in load order, each with the marks that say when a decision about it or another file no longer stands. <rd>/units/<file>
   holds what the records of one file come to: `.run` its lines of the run list, `.deps` its definitions with what they
   were built against, `.types` its part of the type table, and, once a session has installed it, `.own` and `.clos` its
   install entries. All of it is written after the program was found whole in its records, is removed before a record is
   changed, and is worth nothing without them: with no plan a launch decides as a first one does.

   MEASURED before (2026-12-27, usermanager, 144 files, nothing to compile): 34.6 s of 46 s were the front deciding these
   again from every file and every record, and about 105 s after one function's text was edited."
  (:require [clojure.string :as str]
            [vs.main.compose :as c]
            [vs.main.fs :as fs]
            [vs.main.java :as j]
            [vs.main.read :as rd]
            [vs.main.seat :as seat]
            [vs.toolchain.records :as records]
            [vs.toolchain.session :as ses]))

(def ^:private head "vs-run-plan 3")

(defn- lines [t] (remove (fn [l] (= l "")) (str/split-lines (or t ""))))
(defn- unit-file [rd logical kind] (str rd "/units/" logical kind))
(defn- put! [f t] (and (fs/write-file (str f ".tmp") t) (fs/rename (str f ".tmp") f)))

(def ^:private rest-mark "what the name of a rest arm's record begins with" (records/va-name ""))
(def ^:private sym-mark "what a symbol's name begins with" (.slice rest-mark 0 1))
(defn- memo1 [f] (let [a (atom {})] (fn [x] (let [m @a] (if (contains? m x) (get m x) (let [v (f x)] (swap! a assoc x v) v))))))
(defn- memo2 [f] (let [a (atom {})] (fn [x y] (let [m @a k (str x " " y)] (if (contains? m k) (get m k) (let [v (f x y)] (swap! a assoc k v) v))))))

(defn drop! "no plan any more: said before the records change" [rd] (fs/unlink (str rd "/plan")))
(defn aside! "drop!, for a change that may not come about: back! has the plan again" [rd]
  (fs/unlink (str rd "/plan.aside"))
  (when (fs/file? (str rd "/plan")) (fs/rename (str rd "/plan") (str rd "/plan.aside"))))
(defn back! [rd] (when (fs/file? (str rd "/plan.aside")) (fs/rename (str rd "/plan.aside") (str rd "/plan"))))

(defn write!
  "the plan written: {:vars :use :session :java :dial :files [[signature path] …] :dirs [[signature stat path] …]
   :units [{:mark :nt :heads :tsha :quiet :ns :logical :path :all} …]}"
  [rd p]
  (let [opt (fn [k w] (when-let [v (get p k)] [(str w " " (if (true? v) "1" v))]))]
    (put! (str rd "/plan")
          (str (str/join "\n" (concat [head (str "vars " (:vars p))] (opt :use "use") (opt :session "session") (opt :java "java") (opt :dial "dial")
                                      (map (fn [[s f]] (str "f " s " " f)) (:files p))
                                      (map (fn [[s t f]] (str "d " s " " t " " f)) (:dirs p))
                                      (map (fn [u] (str "u " (str/join "\t" (concat [(:mark u) (:nt u) (:heads u) (:tsha u) (if (:quiet u) "1" "0") (:ns u) (:logical u) (:path u)]
                                                                                    (sort (:all u))))))
                                           (:units p))))
               "\n"))))

(defn read-plan
  "the plan kept in rd (write!'s map), or nil: none, or one decided under other variables than vars"
  [rd vars]
  (let [ls (lines (fs/read-text (str rd "/plan")))]
    (when (and (= head (first ls)) (= (str "vars " vars) (second ls)))
      (let [two (fn [r] (let [i (.indexOf r " ")] [(subs r 0 i) (subs r (inc i))]))]
        (reduce (fn [p l]
                  (let [[k r] (two l)]
                    (case k
                      "f" (update p :files conj (two r))
                      "d" (update p :dirs conj (let [[s r] (two r)] (into [s] (two r))))
                      "u" (let [[mark nt heads tsha quiet ns logical path & all] (str/split r #"\t" -1)]
                            (update p :units conj {:mark mark :nt nt :heads heads :tsha tsha :quiet (= quiet "1") :ns ns :logical logical :path path :all (vec all)}))
                      "use" (assoc p :use r)
                      "java" (assoc p :java r)
                      "session" (assoc p :session true)
                      "dial" (assoc p :dial true)
                      p)))
                {:vars vars :files [] :dirs [] :units []} (drop 2 ls))))))

(defn context
  "ctx as the plan's decisions leave it (build.vs served-ctx, seat.vs with-seat)"
  [ctx p]
  (-> ctx
      (assoc-in [:env "VS_EVE_STREAM_USE"] (:use p))
      (assoc-in [:env "VS_EVE_STREAM_SESSION"] (when (:session p) "1"))
      (cond-> (:java p) (assoc-in [:env "VS_JAVA_ROOTS"] (:java p)))))

(defn facts
  "what the choice of a program's files reads in the text of one of them beside its namespace forms (their marks cover
   those: run.vs meanings): two texts of the file at path with the same facts compose the same program. nil when it is of a kind
   this does not cover. java: the program's own folders of Java namespaces, the first its seat's when it runs with one,
   which is another seat's when a file spells a member it was built without"
  [ctx path text java]
  (when-not (or (= "cljs" (c/file-dialect ctx path)) (str/includes? text "register-class!"))
    [(vec (distinct (j/java-scan text)))
     (vec (distinct (j/made-classes text)))
     (rd/first-form-is-ns? text)
     (str/includes? text "clojure.test")
     (vec (distinct (map second (re-seq #"\((?:clojure\.java\.io|io)/resource\s+\"([^\"\\]+)\"" text))))
     (when (str/includes? text "js/") (vec (distinct (re-seq #"js/[A-Za-z0-9_.$-]+" text))))
     (filterv (fn [m] (str/includes? text (str m "/"))) c/default-modules)
     (when java
       (let [without (seat/unspelled (first (fs/colon-fields java)))]
         (filterv (fn [m] (or (nil? without) (contains? without m))) (seat/members-in text))))]))

;; ── a file's kept parts ──────────────────────────────────────────────────────────────────────────────────────────────

(defn keep-unit!
  "what the records of the file logical come to (records/file-unit's unit), kept for later launches; its install entries
   are of its records before, so they go (stands?: they are the same records). lim: the type table's limit"
  [rd rec logical unit at sha-of lim stands?]
  (fs/mkdirs (str rd "/units"))
  (when-not stands?
    (fs/unlink (unit-file rd logical ".own"))
    (fs/unlink (unit-file rd logical ".clos")))
  (and (put! (unit-file rd logical ".run") (str (str/join (map (fn [[c t]] (str "c " c " " (.-length t) "\n" t)) (:clos unit))) "r\n" (:run unit)))
       (put! (unit-file rd logical ".deps") (records/unit-deps (str rd "/src") rec unit at sha-of))
       (put! (unit-file rd logical ".types") (records/unit-types unit at lim))))

(defn- chunks
  "[[[name bytes] …] rest] of a text of `c <name> <length>\\n<bytes>` parts closed by a line `r`. Read by byte (.charCodeAt,
   .-length, .slice, records/find-bytes): `subs` and `count` index characters here. MEASURED before (2026-12-27,
   usermanager): two bytes of an install entry read as one character, the next part was looked for past its place and the
   front ended with a NullPointerException"
  [t]
  (loop [p 0 out []]
    (if (= 114 (.charCodeAt t p))
      [out (.slice t (+ p 2) (.-length t))]
      (let [e (records/find-bytes t "\n" p) i (records/find-bytes t " " (+ p 2)) n (parse-long (.slice t (inc i) e))]
        (recur (+ e 1 n) (conj out [(.slice t (+ p 2) i) (.slice t (inc e) (+ e 1 n))]))))))

(defn run-part "a file's {:clos :run} as records/run-order reads them, or nil when it is not kept" [rd logical]
  (when-let [t (fs/read-text (unit-file rd logical ".run"))]
    (let [[clos run] (chunks t)] {:clos clos :run run})))

(defn types-part [rd logical] (or (fs/read-text (unit-file rd logical ".types")) ""))

(defn deps-part "a file's definitions (records/unit-deps), each line after a newline" [rd logical]
  (str "\n" (or (fs/read-text (unit-file rd logical ".deps")) "")))

(defn defs-in
  "the definitions of a deps-part: [{:kind :flags :dig :sha :entry :name} …], kind v, f or -, flags what follows it (records/unit-deps)"
  [t]
  (loop [p (records/find-bytes t "\nN\t" 0) out []]
    (if (< p 0)
      out
      (let [e (records/find-bytes t "\n" (inc p))
            [_ kind dig sha entry name] (str/split (.slice t (inc p) e) #"\t" 6)]
        (recur (records/find-bytes t "\nN\t" e) (conj out {:kind (subs kind 0 1) :flags (subs kind 1) :dig dig :sha sha :entry entry :name name}))))))

(defn names-made
  "the names the definitions of a deps-part give namespace n, each once, in the order the file makes them: a definition's own
   (one with a rest arm alone stands as that arm's record, `\\x01va<ns>/<name>`), and before it each helper its form lifted out
   (records/cap-name?), a record or not. A namespace taken whole (:refer :all) writes its names in an order that depends on the one
   they were given in: MEASURED 2026-12-27, given sorted, selmer.tags' own ns record came out other than the first launch's"
  [t n]
  (let [own (str n "/")
        bare (fn [nm] (let [i (.indexOf nm own)]
                        (when (or (= i 0) (and (> i 0) (<= i 3) (str/ends-with? (.slice nm 0 i) "va"))) (.slice nm (+ i (count own)) (.-length nm)))))]
    (loop [ls (seq (str/split-lines t)) held [] at nil out []]
      (let [l (first ls)]
        (cond
          (nil? l) (vec (distinct (remove (fn [x] (str/starts-with? x "__form")) (keep bare (concat out held (when at [at]))))))
          (str/starts-with? l "N\t") (recur (next ls) [] (last (str/split l #"\t" -1)) (into out (concat held (when at [at]))))
          (and (str/starts-with? l "D ") (records/cap-name? l)) (recur (next ls) (conj held (.slice l 2 (.-length l))) at out)
          :else (recur (next ls) held at out))))))

(defn- built-on
  "the names of a deps-part's definitions that were built against the definition nm"
  [t nm]
  (let [line (str "\nD " nm "\n")]
    (loop [p (records/find-bytes t line 0) n 0 out []]
      (if (< p 0)
        (vec (distinct out))
        ;; the last definition's line before this one
        (let [n (loop [n (if (= n 0) (records/find-bytes t "\nN\t" 0) n)]
                  (let [m (records/find-bytes t "\nN\t" (inc n))] (if (or (< m 0) (> m p)) n (recur m))))
              e (records/find-bytes t "\n" (inc n))]
          (recur (records/find-bytes t line (inc p)) n (conj out (nth (str/split (.slice t (inc n) e) #"\t" 6) 5))))))))

(defn- names-besides
  "{a definition's name [the other names its modules stand under …]} of a deps-part: a type's constructor `->Box` stands in the
   record `Box--vs-shape` (records/unit-deps' R lines)"
  [t]
  (loop [p (records/find-bytes t "\nR " 0) n (records/find-bytes t "\nN\t" 0) out {}]
    (if (< p 0)
      out
      (let [n (loop [n n] (let [m (records/find-bytes t "\nN\t" (inc n))] (if (or (< m 0) (> m p)) n (recur m))))
            nm (nth (str/split (.slice t (inc n) (records/find-bytes t "\n" (inc n))) #"\t" 6) 5)
            e (records/find-bytes t "\n" (inc p)) e (if (< e 0) (.-length t) e)]
        (recur (records/find-bytes t "\nR " (inc p)) n (update out nm (fnil into []) (str/split (.slice t (+ p 3) e) "\t" -1)))))))

(defn- built-on-any
  "built-on for many names at once (names: a set), the part read once"
  [t names]
  (loop [n (records/find-bytes t "\nN\t" 0) out []]
    (if (< n 0)
      out
      (let [m (records/find-bytes t "\nN\t" (inc n)) end (if (< m 0) (.-length t) m)
            hit? (loop [p (records/find-bytes t "\nD " n)]
                   (if (or (< p 0) (>= p end))
                     false
                     (let [e (records/find-bytes t "\n" (inc p))]
                       (or (contains? names (.slice t (+ p 3) e)) (recur (if (= 68 (.charCodeAt t (inc e))) e end))))))]
        (recur m (if hit? (conj out (nth (str/split (.slice t (inc n) (records/find-bytes t "\n" (inc n))) #"\t" 6) 5)) out))))))

(def ^:private many "from so many names on, a part is read once for all of them" 16)

(defn dependents
  "the definitions built against one of names, and those built against these, over parts ([[logical deps-part] …])
   -> {name logical}; deep? false: the first step alone. One that names a type's constructor was built against the type.
   MEASURED before (2026-12-30): a type's method was edited, a macro of a second file called the function that makes one, and
   the third file, compiled through that macro, stood: `[2 :first]`, a first launch of the same text `[3 :first]`.
   Step by step, the names of a step together: MEASURED before (2027-01-01, usermanager's first launch with 49 of its 150 files
   stored), each of 4,000 names looked for in every part, 40 s of the launch"
  [parts names deep?]
  (let [besides (apply merge-with into {} (map (fn [[_ t]] (names-besides t)) parts))]
    (loop [work (set names) seen (set names) out {}]
      (let [asked (into work (mapcat (fn [n] (get besides n)) work))
            hits (if (empty? work)
                   []
                   (vec (mapcat (fn [[l t]] (map (fn [x] [x l]) (remove seen (if (< (count asked) many) (distinct (mapcat (fn [m] (built-on t m)) asked)) (built-on-any t asked))))) parts)))
            out (into out hits)]
        (if (and deep? (seq hits)) (recur (set (map first hits)) (into seen (map first hits)) out) out)))))

;; ── THE REACH: what a session that loads a file is given of the files before it ────────────────────────────
;; A compile reads of a definition before it what an install says of one (boot.vs ses_install): that it is a macro, how many
;; arguments its rest arm takes, its template. Only a macro runs. So the session installs the definitions the loaded files
;; name, as facts (their statements not run), and all that a macro they name reaches, as its own compile left it: what it
;; calls, to any depth, and each statement that may change what it reads. MEASURED before (2026-12-27, usermanager, one file
;; edited): 23,356 records installed for a file that names 43 definitions, 25.6 s of the launch; those 43 alone: 2.2 s, the
;; same 28 records.

(def ^:private changers
  "the functions that change what a macro may read"
  (set (mapcat (fn [n] [(str "cohost.core/" n) (str "vs.core/" n) (str "clojure.core/" n) n])
               ["swap!" "reset!" "swap-vals!" "reset-vals!" "vswap!" "vreset!" "compare-and-set!" "derive" "underive" "alter-var-root" "alter-meta!"
                "reset-meta!" "add-method" "remove-method" "prefer-method" "extend" "intern"])))

(def ^:private askers "records/look-ups, as code names them"
  (into records/look-ups (mapcat (fn [n] [(str "cohost.core/" n) (str "vs.core/" n) (str "clojure.core/" n)]) records/look-ups)))

;; THE CLASS REGISTRY is the one state of the compiler's own that a statement fills and a macro may read; register-class! is
;; its only writer (src/vs/interop.vs), and what is read of it is read by a class's name
(def ^:private registrar "vs.interop/register-class!")
(def ^:private registry-ns "vs.interop/")

(declare name-tables names-in-parts ns-form?)

(defn- find-in "the place of the first x in t at or after place p, or -1: the kernel's own search, places are bytes" [t x p] (if (>= p (.-length t)) -1 (let [i (vs.core/rt-str-find t x p)] (if (nil? i) -1 i))))
(defn- space-key
  "what names are looked up under: a name's namespace, a rest arm's record's that of its definition; empty for a name with none (a closure's)"
  [n]
  (let [a (if (str/starts-with? n rest-mark) 3 0) i (find-in n "/" a)] (if (> i a) (.slice n a i) "")))

(def ^:private group-mark "\nG ")
(def ^:private side-mark "\nE\n")

(defn- line-to "the end of the line of t that holds place p" [t p] (let [e (find-in t "\n" p)] (if (< e 0) (.-length t) e)))

(defn- tab-before "the place of the tab before place p of t" [t p] (loop [i (dec p)] (if (= 9 (.charCodeAt t i)) i (recur (dec i)))))
(defn- defined-at "the name in the N line of t that ends at e: the last but one of its words" [t e] (let [b (tab-before t e)] (.slice t (inc (tab-before t b)) b)))

(defn- sides-of
  "what is asked of a deps-part's definitions without their namespace, of its N line [p e) and what follows it to z: lines `S <name>` for a top-level
   form that is run, `V <name>` for another definition that takes the rest of its arguments, and `W <name>\t<the definition's>` for each
   other name its modules stand under that is of no namespace or of another"
  [t p e z nm k]
  (let [form? (str/includes? nm "/__form") tab (find-in t "\t" (+ p 2)) flags (.slice t (+ p 3) tab)
        out (cond-> [] (and form? (str/includes? flags "r")) (conj (str "S " nm "\n"))
                    (and (str/includes? flags "v") (not (and form? (str/includes? flags "r")))) (conj (str "V " nm "\n")))
        r (find-in t "\nR " (dec e))]
    (if (or (< r 0) (>= r z))
      out
      (reduce (fn [v x] (if (= k (space-key x)) v (conj v (str "W " x "\t" nm "\n")))) out (str/split (.slice t (+ r 3) (line-to t (inc r))) "\t" -1)))))

(defn- grouped
  "a deps-part with its definitions put together by namespace (space-key), each in the order it had: `G <namespace>` before each one's lines, then
   `E` and what is asked of them all (sides-of). A closure's line stays behind the definition it followed. A part that has it is not read where nothing is asked of a namespace"
  [t]
  (let [n (.-length t)]
    (loop [p (find-in t "\nN\t" 0) order [] by {} sides []]
      (if (< p 0)
        (str/join (concat ["\n"] (mapcat (fn [k] (cons (str "G " k "\n") (get by k))) order) ["E\n"] sides))
        (let [q (find-in t "\nN\t" (inc p)) q (if (< q 0) n q) e (line-to t (inc p))
              nm (defined-at t e) k (space-key nm)
              block (.slice t (inc p) (min n (inc q)))]
          (recur (if (= q n) -1 q) (if (contains? by k) order (conj order k)) (assoc by k (conj (get by k []) block)) (into sides (sides-of t (inc p) e q nm k))))))))

(defn- places
  "{:spaces {namespace [[from to] …]} the places in deps-part t of the definitions of each :sides its side lines (sides-of)}: read from what grouped
   wrote, else from each definition's first line"
  [t]
  (if (str/starts-with? t group-mark)
    (let [z (find-in t side-mark 0)]
      (loop [p 0 out {}]
        (let [e (line-to t (inc p)) q (find-in t group-mark e) to (if (or (< q 0) (> q z)) z q)
              out (assoc out (.slice t (+ p 3) e) [[e to]])]
          (if (= to z) {:spaces out :sides (.slice t (+ z 2) (.-length t))} (recur q out)))))
    (let [n (.-length t)]
      (loop [p (find-in t "\nN\t" 0) k nil from 0 out {} sides []]
        (let [put (fn [to] (if k (assoc out k (conj (get out k []) [from to])) out))]
          (if (< p 0)
            {:spaces (put n) :sides (str "\n" (str/join sides))}
            (let [q (find-in t "\nN\t" (inc p)) q (if (< q 0) n q) e (line-to t (inc p))
                  nm (defined-at t e) k2 (space-key nm)
                  sides (into sides (sides-of t (inc p) e q nm k2)) next-p (if (= q n) -1 q)]
              (if (= k k2) (recur next-p k from out sides) (recur next-p k2 p (put p) sides)))))))))

(defn- def-of "the definition of the words d of its line, at place at of part i, and what its rows said (defs-at)" [i at d [code classes deps inl also]]
  {:part i :pos at :name (nth d 4) :rec (nth d 5) :dig (nth d 2) :sha (nth d 3) :flags (subs (nth d 1) 1) :deps deps :code code :classes classes
   :inlines inl :also also})

(defn- defs-at
  "the definitions of part i's text t in [from to), from ending before a line: [{:part :pos :name :rec :dig :sha :flags :deps :code :classes :inlines :also} …], in order. pos: its
   place in the text; also: the other names its modules stand under"
  [i t from to]
  (let [split (fn [from to] (str/split (.slice t from to) "\t" -1))]   ;; no field is empty (records/tab-line). A string: a pattern is compiled at each call
    ;; d: the words of the definition's own line, code, classes, deps, inl and also its rows so far: its map is made once, when it is whole
    (loop [p (inc from) at 0 d nil code [] classes [] deps [] inl [] also [] out []]
      (if (>= p to)
        (if d (conj out (def-of i at d [code classes deps inl also])) out)
        (let [e (line-to t p) k (.charCodeAt t p)]
          (cond
            (= k 78) (recur (inc e) p (str/split (.slice t p e) "\t" 6) [] [] [] [] [] (if d (conj out (def-of i at d [code classes deps inl also])) out))
            (= k 68) (recur (inc e) at d code classes (conj deps (.slice t (+ p 2) e)) inl also out)
            (= k 73) (recur (inc e) at d code classes deps (conj inl (.slice t (+ p 2) e)) also out)
            (= k 76) (recur (inc e) at d (split (+ p 2) e) classes deps inl also out)
            (= k 67) (recur (inc e) at d code (split (+ p 2) e) deps inl also out)
            (= k 82) (recur (inc e) at d code classes deps inl (split (+ p 2) e) out)
            :else (recur (inc e) at d code classes deps inl also out)))))))

(defn- put-under "m with x at the end of what stands under k" [m k x] (assoc m k (if-let [v (get m k)] (conj v x) [x])))

(defn- stand-at
  "where text t of part i says in [from to) what each definition of namespace k is, read from their first lines alone, onto {:at {name [[part from to]
   …]}, places for defs-at, :in {a name of k modules stand under besides [name …]}}"
  [i t k from to {:keys [at in]}]
  (let [s (.slice t from to) n (- to from) next-of (fn [x p] (let [q (find-in s x p)] (if (< q 0) n q)))]   ;; a search ends with the slice, not with the stream
    (loop [p (next-of "\nN\t" 0) r (next-of "\nR " 0) at at in in]
      (cond
        (>= p n) {:at at :in in}
        (< r p) (recur p (next-of "\nR " (inc r)) at in)
        :else
        (let [e (line-to s (inc p)) nm (defined-at s e) q (next-of "\nN\t" e) at (put-under at nm [i (+ from p) (+ from q)])]
          (if (< r q)
            (let [[r in] (loop [r r in in]
                           (if (< r q)
                             (let [l (line-to s (inc r))]
                               (recur (next-of "\nR " l) (reduce (fn [m x] (if (= k (space-key x)) (put-under m x nm) m)) in (str/split (.slice s (+ r 3) l) "\t" -1))))
                             [r in]))]
              (recur q r at in))
            (recur q r at in)))))))

(defn- lines-of "what follows each of text t's lines that begin with w (`\nX `)" [t w]
  (let [k (.-length w)] (loop [p (find-in t w 0) out []] (if (< p 0) out (let [e (line-to t (inc p))] (recur (find-in t w e) (conj out (.slice t (+ p k) e))))))))

(defn index
  "what parts ([[logical deps-part] …], in load order) define, a namespace's read when a name of it is first asked for:
   {:parts :who {namespace [part …]} :in-space (a function: a namespace -> stand-at's) :named (a function: a name -> the definitions
   that have it, in load order) :part-defs (a function: a part's number -> its definitions, in its order) :sides {:run :rest [[part name] …]}, the top-level forms that are run and the others
   that take the rest of their arguments, :wide {name of another namespace than its definition's [name …]} :inlined (a delay) #{every name a definition inlines} :clo (a delay) {closure
   {:part its first :names [name …]}} :naming what a text's names are looked up in, made when first asked for}, a def (defs-at).
   MEASURED before (2026-12-31, usermanager after an edit of one function): the 22,078 definitions of all parts read for the 300 asked for, 1.7 to 2.0 s,
   and their names put by what they are less their namespace, 0.9 s; 19,165 of them are of the served stream, which no edit changes. Of a
   namespace asked for, every definition was made, the core's 1,700 for the few a file calls: 0.45 s of the same launch"
  [parts]
  (let [parts (vec parts) np (count parts) text (fn [i] (nth (nth parts i) 1))
        ps (mapv (fn [i] (places (text i))) (range np)) spaces (mapv :spaces ps)
        pick (fn [w] (reduce (fn [v i] (reduce (fn [v l] (conj v [i l])) v (lines-of (:sides (nth ps i)) w))) [] (range np)))
        who (reduce (fn [m i] (reduce (fn [m k] (put-under m k i)) m (keys (nth spaces i)))) {} (range np))
        in-space (memo1 (fn [k] (reduce (fn [m i] (reduce (fn [m [a z]] (stand-at i (text i) k a z m)) m (get (nth spaces i) k))) {:at {} :in {}} (get who k))))
        ix {:parts parts :who who :in-space in-space
            :named (memo1 (fn [nm] (reduce (fn [v [i a z]] (into v (defs-at i (text i) a z))) [] (get (:at (in-space (space-key nm))) nm))))
            :part-defs (memo1 (fn [i] (vec (sort-by :pos (reduce (fn [v [a z]] (into v (defs-at i (text i) a z))) [] (mapcat val (nth spaces i)))))))
            :sides {:run (pick "\nS ") :rest (pick "\nV ")}
            :wide (reduce (fn [m [_ l]] (let [i (.indexOf l "\t")] (put-under m (.slice l 0 i) (.slice l (inc i) (.-length l))))) {} (pick "\nW "))
            :inlined (delay (reduce (fn [s i] (into s (lines-of (text i) "\nI "))) #{} (range np)))
            ;; a closure is named by its content: one the served stream holds as well is the stream's, which stands first
            :clo (delay (reduce (fn [m i] (reduce (fn [m l] (let [w (str/split l "\t" -1) c (nth w 0)] (if (contains? m c) m (assoc m c {:part i :names (vec (rest w))})))) m (lines-of (text i) "\nK ")))
                                {} (range np)))}]
    (assoc ix :naming (delay (name-tables ix)))))

(defn part-defs "the definitions of part i of ix, in its order" [ix i] ((:part-defs ix) i))
(defn- defs-of "the definitions of ix named nm, in load order" [ix nm] ((:named ix) nm))
(defn- defined? [ix nm] (contains? (:at ((:in-space ix) (space-key nm))) nm))
(defn- under "the definitions whose modules stand under nm besides" [ix nm] (let [v (get (:in ((:in-space ix) (space-key nm))) nm) w (get (:wide ix) nm)] (if v (if w (into v w) v) w)))
(defn- clo-of "the closure n of a part, or nil; one that is a definition is none" [ix n]
  (when (str/starts-with? n "clo-") (when-let [c (get @(:clo ix) n)] (when-not (defined? ix n) c))))

;; What is asked of every definition and every name it holds is asked by a loop, never by a lazy sequence of a few items: MEASURED
;; before (2026-12-31, a second program over usermanager's libraries, 22,078 names, 39,613 edges): what stands under a name
;; took 127 us a name, of which its look-ups were 3
(defn everything "all that ix's parts define, as a reach" [ix]
  {:run (reduce (fn [s k] (into s (keys (:at ((:in-space ix) k))))) #{} (keys (:who ix)))
   :clo (set (remove (fn [c] (defined? ix c)) (keys @(:clo ix)))) :fact #{}})

(defn- all-of "[…] of each of the definitions ds under k, one after the other" [k ds]
  (if (= 1 (count ds)) (get (nth ds 0) k) (reduce (fn [v d] (into v (get d k))) [] ds)))
(defn- flag? [d c] (str/includes? (:flags d) c))
(defn- names-of [d] (into (:deps d) (:code d)))
(defn- any? "is one of the names xs in the set s?" [s xs] (reduce (fn [_ x] (if (contains? s x) (reduced true) false)) false xs))
(defn- onto "out with all of m at its end, which is mostly one" [out m] (if (= 1 (count m)) (conj out (nth m 0)) (into out m)))
(defn- once "v with x at its end, unless it holds it; for the few names one stands for" [v x]
  (let [n (count v)] (loop [i 0] (cond (= i n) (conj v x) (= x (nth v i)) v :else (recur (inc i))))))

(defn- stands
  "the definitions a name may mean: its own, that of its rest arm, where neither is one those among whose modules one stands under
   it (a type's constructor), and the same of a symbol's name less its mark"
  [ix n]
  (let [with (fn [v m] (if (defined? ix m) (once v m) (reduce once v (under ix m))))
        v (with (with (with [] n) (records/va-name n)) (str "va" n))]
    (if (= 1 (.charCodeAt n 0)) (with v (.slice n 1 (.-length n))) v)))

(defn- statement? [d] (and (flag? d "r") (str/includes? (:name d) "/__form")))

;; THE GRAPH: what stands under each name, and what each definition names, asked once a reach and carried through its walks
;; (g: {:means {name [definition ...]} :nodes {definition or closure: its node} :asked how many names were asked}). MEASURED before
;; (2026-12-27, a pack's first launch of three lines over instaparse): `stands` was asked again at every mention, 28.7 s of the
;; plan's 92.9 s
(def ^:private no-graph {:means {} :nodes {} :asked 0})

(defn- asked
  "[g with each of ns asked, what they mean, one after the other]: what stands under a name (stands), a closure itself"
  [ix g ns]
  (let [ns (vec ns) end (count ns)]
    (loop [i 0 means (:means g) k (:asked g) out []]
      (if (= i end)
        [(if (= k (:asked g)) g (assoc g :means means :asked k)) out]
        (let [n (nth ns i) m (get means n)]
          (if (nil? m)
            (let [m (if (clo-of ix n) [n] (stands ix n))] (recur (inc i) (assoc means n m) (inc k) (onto out m)))
            (recur (inc i) means k (onto out m))))))))

(defn- meant "asked, of names a text or a reach gives: no closure is one" [ix g ns]
  (let [[g out] (asked ix g ns)] [g (vec (distinct (remove (fn [n] (clo-of ix n)) out)))]))

(defn- class-word? "a name in a closure's row that is a class's" [x] (not (or (str/includes? x "/") (str/starts-with? x "clo-"))))

(defn- noded
  "g with the node of n, a definition or a closure: {:code what its code names :deps what else it was built against :near what
   stands under its own name besides it :of its code's classes' names (a closure's) :classes :clo?}"
  [ix g n]
  (if (contains? (:nodes g) n)
    g
    (let [node (if-let [c (clo-of ix n)]
                 (let [ns (:names c) [g code] (asked ix g (filterv (fn [x] (not (class-word? x))) ns)) cs (filterv class-word? ns) [g of] (asked ix g cs)]
                   [g {:clo? true :code code :deps [] :near [] :of of :classes cs}])
                 (let [ds (defs-of ix n) [g code] (asked ix g (all-of :code ds)) [g deps] (asked ix g (all-of :deps ds)) [g near] (asked ix g [n])]
                   [g {:clo? false :code code :deps deps :near (filterv (fn [m] (not= m n)) near) :of [] :classes (all-of :classes ds)}]))]
      (assoc (first node) :nodes (assoc (:nodes (first node)) n (second node))))))

(defn- changing
  "[g {:holders {a definition that is no function: #{the statements that may change it, by anything they call, to any depth}}
       :classes {a class: #{the statements that register it}}}]: walked from the statements down, as only what one calls to some
   depth is a change of its"
  [ix g]
  (let [stmts (set (map second (:run (:sides ix))))
        ;; ids: {what was walked: its number}, order: them in it, tos: what each names
        [g ids order tos]
        (loop [work (vec stmts) ids {} order [] tos [] g g]
          (if (empty? work)
            [g ids order tos]
            (let [n (peek work) work (pop work)]
              (if (contains? ids n)
                (recur work ids order tos g)
                (let [g (noded ix g n) nd (get (:nodes g) n) to (into (into (:code nd) (:deps nd)) (:of nd))]
                  (recur (into work to) (assoc ids n (count order)) (conj order n) (conj tos to) g))))))
        ;; who names each, as numbers: first[x] is x's first row, a row its caller and the next row. MEASURED before (2026-12-31, a second
        ;; program over usermanager's libraries, 10,526 walked, 31,885 callers): a map of name vectors, and sets of names for the 131 walks up it
        n-all (count order) rows (reduce (fn [a to] (+ a (count to))) 0 tos)
        first-of (int-array n-all) next-of (int-array (inc rows)) caller (int-array (inc rows))
        _ (loop [i 0 row 1]
            (when (< i n-all)
              (let [to (nth tos i) m (count to)]
                (recur (inc i) (loop [j 0 row row]
                                 (if (= j m) row
                                     (let [x (get ids (nth to j))]
                                       (aset caller row i) (aset next-of row (aget first-of x)) (aset first-of x row)
                                       (recur (inc j) (inc row)))))))))
        stmt? (int-array n-all) _ (doseq [s stmts] (aset stmt? (get ids s) 1))
        mark (int-array n-all) todo (int-array (inc n-all)) turn (atom 0)
        ;; the statements that call n, itself one of them, to any depth
        above (memo1 (fn [n]
                       (if-let [at (get ids n)]
                         (let [k (swap! turn inc)]
                           (aset todo 0 at) (aset mark at k)
                           (loop [top 1 up []]
                             (if (= top 0)
                               up
                               (let [x (aget todo (dec top))]
                                 (recur (loop [row (aget first-of x) top (dec top)]
                                          (if (= row 0) top
                                              (let [c (aget caller row)]
                                                (if (= (aget mark c) k) (recur (aget next-of row) top)
                                                    (do (aset mark c k) (aset todo top c) (recur (aget next-of row) (inc top)))))))
                                        (if (= 1 (aget stmt? x)) (conj up (nth order x)) up))))))
                         (if (contains? stmts n) [n] []))))
        no-fn? (fn [n] (and (seq (defs-of ix n)) (every? (fn [d] (flag? d "h")) (defs-of ix n)) (not (str/starts-with? n registry-ns))))
        [g holders]
        (loop [ds (seq (mapcat (fn [n] (defs-of ix n)) order)) g g m {}]
          (if (nil? ds)
            [g m]
            (let [d (first ds)]
              (if (or (any? changers (:deps d)) (any? changers (:code d)))
                ;; every definition seen was reached from a statement, so there is one above it; which, only a value it holds asks
                (let [[g hs] (meant ix g (names-of d)) hs (filterv no-fn? hs)]
                  (recur (next ds) g (if (seq hs) (let [ss (above (:name d))] (reduce (fn [m h] (assoc m h (into (get m h #{}) ss))) m hs)) m)))
                (recur (next ds) g m)))))]
    [g {:holders holders
        :classes (reduce (fn [m n]
                           (reduce (fn [m d] (reduce (fn [m c] (update m c (fn [v] (conj (or v #{}) n)))) m (if (flag? d "s") (take 1 (:classes d)) (:classes d))))
                                   m (defs-of ix n)))
                         {} (above registrar))}]))

(defn- asks
  "[g does what the definitions seeds run look a name up?]: what a macro runs is what its code names; a macro its records were
   only built against was run by their own compile"
  [ix g seeds]
  (loop [work (vec (remove askers seeds)) seen #{} g g]
    (if (empty? work)
      [g false]
      (let [n (peek work) work (pop work)]
        (cond (contains? seen n) (recur work seen g)
              (any? askers (or (:names (clo-of ix n)) (all-of :code (defs-of ix n)))) [g true]
              :else (let [g (noded ix g n) nd (get (:nodes g) n)] (recur (into (into work (:code nd)) (:of nd)) (conj seen n) g)))))))

(defn- closed "[g run clo classes] with work, definitions and closures, and all they name" [ix g work run clo classes]
  (loop [work (vec work) run run clo clo classes classes g g]
    (if (empty? work)
      [g run clo classes]
      (let [n (peek work) work (pop work)]
        (if (or (contains? run n) (contains? clo n))
          (recur work run clo classes g)
          (let [g (noded ix g n) nd (get (:nodes g) n) work (into (into (into work (:near nd)) (:code nd)) (:deps nd)) classes (into classes (:classes nd))]
            (if (:clo? nd) (recur work run (conj clo n) classes g) (recur work (conj run n) clo classes g))))))))

(defn reach
  "of the definitions of ix (index): {:run #{…} :fact #{…} :clo #{…}}. used: the names the loaded files name; deep: those among
   them that are run whatever they are (what the files' own macros and statements name). A macro is run, and what it reaches:
   every name it was built against or its code holds, the closures it makes, each statement that may change a value it
   reaches, and those that say what a class it names is, or one of the classes values have from the start (builtin: their
   names). A macro that looks a name up as it runs (askers) is given everything; one of the loaded files is not where their texts
   say each name (listed: look-ups-listed), which are among deep then. What is only named is a fact, and so are the definitions some record inlines or that take the rest of their
   arguments among those no text names, the compiler's own (own?: a def -> is it of the served stream)"
  [ix used deep builtin own? listed]
  (if (and (not listed) (some askers deep))
    (everything ix)
    (let [[g deep] (meant ix no-graph deep)
          [g used] (meant ix g used)
          seeds (into (set deep) (filter (fn [m] (some (fn [d] (flag? d "m")) (defs-of ix m))) used))
          [g asks?] (asks ix g seeds)]
      (if asks?
        (everything ix)
        (let [[g ch] (if (empty? seeds) [g nil] (changing ix g))
              [g run clo]
              (if (empty? seeds)
                [g #{} #{}]
                (loop [[g run clo classes] (closed ix g seeds #{} #{} builtin)]
                  (let [more (concat (mapcat (fn [n] (get (:holders ch) n)) run) (mapcat (fn [c] (get (:classes ch) c)) classes))
                        more (remove (fn [n] (contains? run n)) (distinct more))]
                    (if (empty? more) [g run clo] (recur (closed ix g more run clo classes))))))
              inlined @(:inlined ix)
              given (concat (keep (fn [[i n]] (when (own? {:part i :name n}) n)) (:rest (:sides ix)))
                            (filter (fn [n] (some (fn [d] (and (own? d) (not (statement? d)))) (defs-of ix n))) inlined))
              made (fn [ns] (filterv (fn [x] (str/starts-with? x "clo-")) ns))]
          ;; a fact's records are there too, so the closures their code makes are, and what those make; and a function a caller takes
          ;; in whole brings what its own code names, which stands in the caller's then
          (loop [work (into (vec given) used) fact #{} clo clo g g]
            (if (empty? work)
              (with-meta {:run run :clo clo :fact fact} {:asked (:asked g) :names (count (:means g))})
              (let [n (peek work) work (pop work)]
                (cond (or (contains? run n) (contains? fact n) (contains? clo n)) (recur work fact clo g)
                      (clo-of ix n) (recur (into work (made (:names (clo-of ix n)))) fact (conj clo n) g)
                      (empty? (defs-of ix n)) (recur work fact clo g)
                      (contains? inlined n) (let [[g to] (meant ix g (mapcat names-of (defs-of ix n)))] (recur (into work to) (conj fact n) clo g))
                      :else (recur (into work (made (all-of :code (defs-of ix n)))) (conj fact n) clo g))))))))))

(def ^:private byte-kinds
  "what a byte is to tokens: 0 ends a word, 1 is of one, 2 (# and ') is of one that began before it"
  (let [a (int-array 256)]
    (dotimes [i 256] (aset a i 1))
    (doseq [c [9 10 11 12 13 32 34 40 41 44 59 64 91 92 93 94 96 123 125 126]] (aset a c 0))
    (aset a 35 2) (aset a 39 2) a))

(defn- tokens
  "the words of a text: #{...}. MEASURED before (2026-12-29, the 106 files of usermanager that are not VS's own, 1.23 MB): by a
   regular expression 12.9 s, by its bytes 0.3 s, the same words"
  [t]
  (let [n (.-length t)]   ;; in bytes, as charCodeAt and slice are; count is in characters
    (loop [i 0 out (transient #{})]
      (cond (>= i n) (persistent! out)
            (= 1 (aget byte-kinds (.charCodeAt t i)))
            (let [e (loop [j (inc i)] (if (and (< j n) (pos? (aget byte-kinds (.charCodeAt t j)))) (recur (inc j)) j))]
              (recur (inc e) (conj! out (.slice t i e))))
            :else (recur (inc i) out)))))

(defn- spaces-in
  "the namespaces ix's parts define something in: {:all #{...} :class {a class's bare name [namespace ...]}}. A static method is
   called by its class's bare name, `(DateTimeFormatter/ofPattern x)`, whose namespace only an :import spells out"
  [ix]
  (let [all (set (keys (:who ix)))]
    {:all all
     :class (reduce (fn [m n] (let [c (.slice n (inc (.lastIndexOf n ".")) (.-length n))]
                                (if (and (> (.-length c) 0) (<= 65 (.charCodeAt c 0) 90)) (update m c (fn [v] (conj (or v []) n))) m)))
                    {} all)}))

(defn- token-named "of nss (spaces-in), those token t is: a namespace, one before a slash that is a class's bare name" [nss t]
  (let [i (.indexOf t "/") c (if (pos? i) (get (:class nss) (.slice t 0 i)) nil)]
    (if (contains? (:all nss) t) (into [t] c) (or c []))))

(defn- spaces-named "token-named, of tokens ts" [nss ts] (mapcat (fn [t] (token-named nss t)) ts))

(defn- dashed [n] (str/replace n "_" "-"))

(defn- token-spaces
  "the namespaces of nss token t names: what it is (token-named), as a file's name spells it, a class's package" [nss t]
  (let [i (.lastIndexOf t ".") all (:all nss)]
    (cond-> (token-named nss t)
      (contains? all (dashed t)) (conj (dashed t))
      (and (pos? i) (contains? all (dashed (.slice t 0 i)))) (conj (dashed (.slice t 0 i))))))

(defn- text-spaces "the namespaces of nss a text's ns form and its quoted requires name; ns-text: where its ns form is" [nss ns-text text]
  (into #{"cohost.core" "clojure.core" "vs.core"} (filter (:all nss) (concat (rd/requires ns-text "clj") (rd/top-level-requires text)))))

(defn- spaces-of
  "the namespaces a text names, of those (nss: spaces-in) something is defined in: its ns form's (rd/requires), a token that is
   one, a class's (spaces-named), a class's package"
  [nss text]
  (into (text-spaces nss text text) (mapcat (fn [t] (token-spaces nss t)) (tokens text))))

(defn- token-shorts "what token t may be the name of, less a namespace or alias before a slash" [t]
  (let [i (.indexOf t "/") s (if (and (pos? i) (> (.-length t) 1)) (.slice t (inc i) (.-length t)) t)
        s (if (and (> (.-length s) 1) (str/ends-with? s ".")) (.slice s 0 (dec (.-length s))) s)
        i (.lastIndexOf s ".") ty (when (pos? i) (.slice s (inc i) (.-length s)))]
    (cond-> [s (str "->" s)] ty (conj ty (str "->" ty)))))

(defn- shorts-of "what tokens ts may be the names of (token-shorts)" [ts] (set (mapcat token-shorts ts)))

(defn- name-tables
  "what a text's names are looked up in, of all of ix: {:spaces its spaces-in, :shorts (a function: a namespace -> #{the names something stands
   under (stands) in it, less the namespace})}. MEASURED before (2026-12-27, three lines over instaparse, 19 files loaded): every namespace
   a file names was put before every token of it and `stands` asked of each, 108,608 times for 9,522 names"
  [ix]
  (let [wide (group-by space-key (keys (:wide ix)))]
    {:spaces (spaces-in ix)
     :shorts (memo1 (fn [k]
                      (if (= k "")
                        #{}
                        (let [a (inc (.-length k)) less (fn [more] (fn [s n] (conj s (.slice n (+ a more (if (str/starts-with? n rest-mark) 3 0)) (.-length n)))))
                              x ((:in-space ix) k) y ((:in-space ix) (str "va" k))]
                          (reduce (less 2) (reduce (less 2) (reduce (less 0) (reduce (less 0) (reduce (less 0) #{} (keys (:at x))) (keys (:in x))) (get wide k)) (keys (:at y))) (keys (:in y)))))))}))

(defn- among
  "the names of asked (a set, less their namespace) in one of the namespaces spaces. MEASURED before (2026-12-29, usermanager, 18 files loaded):
   each of a text's words was put after each of its namespaces and looked up"
  [{:keys [shorts]} spaces asked]
  (let [n (count asked)]
    (reduce (fn [out k]
              (let [t (shorts k) few? (< (count t) n) has (if few? asked t)]
                (reduce (fn [out s] (if (contains? has s) (conj out (str k "/" s)) out)) out (if few? t asked))))
            [] (set spaces))))

(defn- referring
  "text t with only those names left that keep? takes, of the default core's that the front itself refers into its ns form (compose.vs
   core-surface-text): no word of the author's, and each file has all of them. MEASURED before (2026-12-31, one function of
   usermanager edited): every core function counted as named by the file, so 1,728 definitions of the core were installed for it,
   and each of 13 files read again for what it says of its definitions took 0.1 s to refer 518 names, of which it held 0 to 18"
  [t keep?]
  (let [lead (str c/core-surface-marker " (:require [cohost.core :refer [") i (records/find-bytes t lead 0)]
    (if (neg? i)
      t
      (let [a (+ i (.-length lead)) b (records/find-bytes t "]" a)]
        (str (.slice t 0 a) (str/join " " (filterv keep? (str/split (.slice t a b) #" "))) (.slice t b (.-length t)))))))

(defn said
  "a text read once (less what the front wrote into it: referring): {:text :forms (a delay) [{:text a top-level form :toks (a delay) #{its tokens}} ...] :toks (a delay) those of all
   of it, of what stands between its forms too}, itself when it is one. MEASURED before (2026-12-29, usermanager's first launch, no library
   stored: 155 files loaded): every word of every file was collected, 17.3 s, and no launch in which a macro looks a name up asks
   for them (reach: it is given everything)"
  [t]
  (if (map? t)
    t
    (let [read (delay (loop [fs (seq (ses/split-forms t)) p 0 forms [] rest-of []]
                        (if (nil? fs)
                          {:forms forms :rest (str/join " " (conj rest-of (.slice t p (.-length t))))}
                          (let [f (first fs) i (records/find-bytes t f p)]
                            (recur (next fs) (+ i (.-length f)) (conj forms {:text f :toks (delay (tokens (if (ns-form? f) (referring f (fn [_] false)) f)))}) (conj rest-of (.slice t p i)))))))]
      {:text t :forms (delay (:forms @read)) :toks (delay (reduce into (tokens (:rest @read)) (map (fn [f] @(:toks f)) (:forms @read))))})))

(defn- some-forms "forms of a text (said), as one" [forms]
  {:text nil :forms (delay (vec forms)) :toks (delay (reduce into #{} (map (fn [f] @(:toks f)) forms)))})

(defn- token-says "what token t says of the definitions of ix: {:shorts [...] :spaces [...]}, nil for nothing" [ix t]
  (let [nm @(:naming ix) shorts (token-shorts t) spaces (token-spaces (:spaces nm) t)]
    (when (or (seq shorts) (seq spaces)) {:shorts shorts :spaces spaces})))

(defn knowing
  "ix that keeps what each token says (:says), each asked once however many texts and forms hold it. MEASURED
   before (2026-12-27, three lines over instaparse, 19 files): names-in was asked of each of the 216 forms an eval may be
   handed, its file's ns form read again and its tokens looked up again each time, 25.3 s"
  [ix]
  (assoc ix :says (memo1 (fn [t] (token-says ix t)))))

(defn- says-of [ix t] (if-let [says (:says ix)] (says t) (token-says ix t)))

(defn names-in
  "the definitions of ix that a text may name: each of its tokens, less a namespace or alias before a slash, in every namespace
   it names (its ns form's: rd/requires; a token that is one) and in the default core's. A macro's expansion is not among
   them: what it names, its code holds. head: the ns form of a text that is a part of its file, which says what namespaces the
   part names and names nothing itself"
  ([ix text]
   (let [x (said text) nm @(:naming ix) says (keep (fn [t] (says-of ix t)) @(:toks x)) nsf (some (fn [f] (when (ns-form? (:text f)) (:text f))) @(:forms x))]
     (among nm (into (text-spaces (:spaces nm) (or nsf (:text x)) (:text x)) (mapcat :spaces says)) (reduce (fn [m e] (reduce conj m (:shorts e))) #{} says))))
  ([ix head text] (names-in-parts ix [[head text]])))

(defn names-in-parts
  "names-in of parts ([[head text] ...]), each name once: what a head says of its file's parts is asked once"
  [ix parts]
  (let [nm @(:naming ix) nss (:spaces nm)
        by (reduce (fn [m [h t]] (assoc m h (conj (get m h []) (said t)))) {} parts)]
    (vec (distinct (mapcat (fn [h]
                             (let [base (spaces-of nss h)
                                   each (map (fn [x] (let [says (keep (fn [t] (says-of ix t)) @(:toks x))]
                                                       [(set (mapcat :shorts says))
                                                        (set (remove base (concat (mapcat :spaces says) (filter (:all nss) (mapcat (fn [f] (rd/top-level-requires (:text f))) @(:forms x))))))]))
                                             (get by h))]
                               (concat (among nm base (reduce into #{} (map first each)))
                                       (mapcat (fn [[shorts more]] (when (seq more) (among nm more shorts))) each))))
                           (distinct (map first parts)))))))

(defn- white? "is byte c white space, as a pattern's \\s is" [c] (or (= c 32) (<= 9 c 13)))

(defn- opens?
  "does form t open with one of words, white space after it? Only its first bytes are read. A pattern anchored at the start
   reads a text that does not match to its end, and is compiled again at each call (program_runtime.vs re_one, pk_run), and
   needs asks this of a definition's text many times"
  [t words]
  (let [n (.-length t)]
    (and (> n 0) (= 40 (.charCodeAt t 0))
         (let [s (loop [i 1] (if (and (< i n) (white? (.charCodeAt t i))) (recur (inc i)) i))
               e (loop [i s] (if (and (< i n) (not (white? (.charCodeAt t i)))) (recur (inc i)) i))]
           (and (< e n) (contains? words (.slice t s e)))))))

(def ^:private fn-words #{"defn" "defn-"})
(def ^:private made-words #{"defn" "defn-" "defprotocol"})
(def ^:private one-root-words #{"def" "defonce" "defmacro"})
(def ^:private value-words #{"def" "defonce"})
(def ^:private quiet-words #{"ns" "comment" "declare" "defn" "defn-"})
(def ^:private ns-word #{"ns"})
(def ^:private declare-word #{"declare"})
(def ^:private macro-word #{"defmacro"})
(def ^:private comment-word #{"comment"})

;; ── THE FACTS: what a compile knows of a definition whose record stands ─────────────────────────────────────
;; A record says that its definition is a macro and what its rest arm takes. Its template (what a caller takes in whole) and the
;; kind of value it holds the compiler has from the text alone, stages 2 and 3 of it, as it has them of a form it compiles. So
;; the session is given that text: a definition whose record stands is answered from it (a C row), its text analysed where it is
;; marked (install tag 9), and nothing of it is emitted. Three rules make the result the first launch's, each measured on
;; usermanager's records of the first launch (2026-12-27):
;;   · a text is analysed whole only when each name in it resolves (one that does not ends its analysis, silently), so the
;;     names a marked text names are given too, unmarked;
;;   · THE FORM ORDER (program_runtime.vs il_late): a template goes into a definition only when its root number in its file is
;;     no greater than the caller's in the caller's file, so each stands at its own number, `nil`s before it;
;;   · a value's kind comes from the values it is made of, and a value's def answered from its record counts its records for a
;;     root number, so the values stand in a source of their own, before the functions.
(defn- roots-of "how many root numbers a form takes: a function's var and its def, a value's or macro's def, else one a statement (n: its records)" [t n]
  (cond (opens? t fn-words) 2
        (str/starts-with? t "#vs/") 0   ;; the tag of the form after it (the dialect line a laid-out file begins with)
        (opens? t one-root-words) 1
        :else (max 1 n)))

(defn- value-form? [t] (opens? t value-words))
(defn- ns-form? [t] (opens? t ns-word))

(defn- numbered "text's forms, defs its definitions: {:forms [{:text :dig :root its first root's number :roots how many} ...] :end :by {digest form}}" [text defs]
  (let [n (frequencies (map :dig defs))]
    (loop [ts (seq (map first (records/form-texts text))) k 0 out []]
      (if-let [t (first ts)]
        (let [h (records/sha t) c (roots-of t (get n h 1))] (recur (next ts) (+ k c) (conj out {:text t :dig h :root k :roots c})))
        {:forms out :end k :by (into {} (map (fn [f] [(:dig f) f]) (reverse out)))}))))

(defn- held "the names ns of a definition's code, and those its closures' code holds, to depth" [ix ns depth]
  (into (set ns) (when (pos? depth) (mapcat (fn [c] (held ix (:names (clo-of ix c)) (dec depth))) (filter (fn [n] (str/starts-with? n "clo-")) ns)))))

(defn- gone-in
  "the names definition d of ix was compiled against that neither its code nor its closures' hold: those it took in whole,
   whether its record says so or not (a function of several arities does not)"
  [ix d]
  (when (seq (:deps d)) (remove (held ix (:code d) 8) (:deps d))))

(defn turned
  "the definitions {name logical} that a compile of the texts as they are now builds otherwise than their records stand, though
   nothing they name changed: a function is taken in whole only by a definition whose root has a number not below its own
   (program_runtime.vs $il_late, across files too), and a form that came or went above it, or above its caller, moved one of the
   two. parts: [[logical deps-part] ...]; was, now: logical -> its text, equal for a file not edited (edited: #{logical})"
  [parts edited was now]
  (let [of (into {} parts)
        at (memo1 (fn [l] (let [ds (defs-in (get of l)) o (numbered (was l) ds) n (if (contains? edited l) (numbered (now l) ds) o)]
                              (into {} (keep (fn [d] (let [a (get (:by o) (:dig d)) b (get (:by n) (:dig d))]
                                                       (when (and a b (not (str/includes? (:name d) "/__form"))) [(:name d) [(:root a) (:root b)]])))
                                             ds)))))
        moves? (fn [[a b]] (not= a b))
        ;; a pair of a callee and a caller, one of them moved, whose order turned
        turns (distinct
               (concat (for [l edited [f [fo fz]] (at l) :when (not= fo fz) [p t] parts :when (not= p l) c (built-on t f)
                             :let [[co cn] (get (at p) c)] :when (and co (not= (<= fo co) (<= fz cn)))]
                         [f c p (<= fo co)])
                       (for [p edited :let [t (get of p) mine (at p)] :when (some moves? (vals mine))
                             d (part-defs (index [[p t]]) 0) :let [[co cn] (get mine (:name d))] :when (and co (not= co cn))
                             f (:deps d) l (map first parts) :when (and (not= l p) (contains? (at l) f))
                             :let [[fo fz] (get (at l) f)] :when (not= (<= fo co) (<= fz cn))]
                         [f (:name d) p (<= fo co)])))]
    (if (empty? turns)
      {}
      (let [ix (index parts)
            took (memo1 (fn [c] (set (mapcat (fn [d] (gone-in ix d)) (defs-of ix c)))))
            ;; may f be taken in whole at all? Some definition did, or none that could have calls it
            may? (memo1 (fn [f] (let [by (mapcat (fn [[p t]] (map (fn [c] [c (first (get (at p) c))]) (built-on t f))) parts)
                                        fo (some (fn [[p _]] (first (get (at p) f))) parts)
                                        could (filter (fn [[_ co]] (and co (<= fo co))) by)]
                                    (or (empty? could) (some (fn [[c _]] (contains? (took c) f)) could)))))]
        (into {} (keep (fn [[f c p before?]] (when (if before? (contains? (took c) f) (may? f)) [c p])) turns))))))

(defn- plain "a definition's name less its namespace, a constructor's as its type's: `m/map->R` is R" [n]
  (let [s (if (or (= n "/") (str/ends-with? n "//")) "/" (.slice n (inc (.lastIndexOf n "/")) (.-length n)))]
    (cond (str/starts-with? s "map->") (.slice s 5 (.-length s)) (and (> (.-length s) 2) (str/starts-with? s "->")) (.slice s 2 (.-length s)) :else s)))

(defn callers
  "of a file's forms (texts), the names of the definitions whose text names one of changed (names), itself or through others of the
   file. made: a form -> the names of the definitions its records hold. A caller can hold a copy of its loop's or its reduce's step
   function (analyzer.vs, the keyed-state pass, which copies within a namespace alone), and its record keeps no stamp of it.
   MEASURED before (2026-12-30): a step edited from 0.5 to 2.0 to 4.0, the file printed 5.0 all three times, exit 0. A name in a
   string or a comment counts: that can only compile more"
  [forms made changed]
  (loop [new (set (map plain changed)) hit #{}
         todo (into [] (keep (fn [f] (let [ns (made f)] (when (seq ns) [(set (map plain (shorts-of (tokens f)))) ns])))) forms)]
    (let [names? (fn [[words _]] (some new words))
          more (into [] (comp (filter names?) (mapcat second)) todo)]
      (if (empty? more) hit (recur (set (map plain more)) (into hit more) (vec (remove names? todo)))))))

(def ^:private tail-heads
  "the heads whose last form is their value, as the compiler's fresh bit reads them (analyzer.vs lu-tail-fresh?)"
  #{"defn" "defn-" "do" "let" "let*" "loop" "loop*" "when" "when-not" "when-let" "when-some" "if" "if-not" "if-let" "if-some" "cond" "case"})

(defn- fresh-tail
  "what the last value of function text t is: true, a collection it makes or none (the compiler may then say the function's
   answer is its caller's alone, to drop once it is read: analyzer.vs A3 THE FRESH BIT); a name, what that answers; or false"
  [t]
  (loop [t (str/trim t)]
    (cond
      (or (= t "nil") (some (fn [h] (str/starts-with? t h)) ["[" "{" "#{"])) true
      (str/starts-with? t "(")
      (let [kids (mapv first (records/form-texts (.slice t 1 (dec (.-length t))))) h (first kids)]
        (cond (nil? h) false
              (= h "recur") true
              (or (contains? tail-heads h) (str/starts-with? h "[")) (if (> (count kids) 1) (recur (peek kids)) true)
              :else h))
      :else false)))

(defn needs
  "what the files of parts loaded (#{part}) are given of the definitions of the files before the last of them, their sources
   (text-of part): {:names, for reach :marks, those whose texts are analysed :facts {part [the values' source, the functions'],
   either nil}}. used: the names the loaded files name"
  [ix text-of loaded used]
  (let [top (apply max loaded)
        own (fn [i] (when (pos? i) (part-defs ix i)))
        forms (memo1 (fn [i] (numbered (text-of i) (own i))))
        ;; a declared name that no text of its own defines (a macro's `(defn ...)` in a `do`) stands under its declare; what it is
        ;; says the statement whose own records name it
        said (memo1 (fn [i] (reduce (fn [m d] (if (str/includes? (:name d) "/__form") (reduce (fn [m n] (if (contains? m n) m (assoc m n (:dig d)))) m (:code d)) m)) {} (own i))))
        form (fn [d] (let [by (:by (forms (:part d))) f (get by (:dig d))]
                       (if (and f (opens? (:text f) declare-word)) (or (get by (get (said (:part d)) (:name d))) f) f)))
        end (apply max (map (fn [i] (:end (forms i))) loaded))
        ;; what a name means, asked once however many records and texts name it (as reach's graph has it)
        means (memo1 (fn [x] (vec (stands ix x))))
        stood? (fn [d] (and (pos? (:part d)) (< (:part d) top) (not (contains? loaded (:part d))) (not (str/includes? (:name d) "/__form"))))
        ;; a macro's record says all of it (its rest arm's record does not say macro: the text does)
        macro? (fn [d] (or (flag? d "m") (opens? (or (:text (form d)) "") macro-word)))
        fact? (fn [d] (and (stood? d) (not (macro? d))))
        some-def (fn [ok? x] (some ok? (defs-of ix x)))
        fact-name? (memo1 (fn [x] (boolean (some-def fact? x))))
        stood-name? (memo1 (fn [x] (boolean (some-def stood? x))))
        text? (fn [ok? d] (when-let [f (and (fact? d) (form d))] (ok? f)))
        inlined @(:inlined ix)
        ;; is x one of them, or meant by one? Only the names that may mean it are asked what they mean
        known (memo1 (fn [x] (or (contains? inlined x)
                                 (let [less (fn [n k] (.slice n k (.-length n))) ns (into [x] (mapcat :also (defs-of ix x)))
                                       ns (into ns (concat (keep (fn [n] (when (str/starts-with? n rest-mark) (less n 3))) ns) (keep (fn [n] (when (str/starts-with? n "va") (less n 2))) ns)))]
                                   (boolean (some (fn [n] (or (and (contains? inlined n) (some (fn [m] (= m x)) (means n)))
                                                              (let [n (str sym-mark n)] (and (contains? inlined n) (some (fn [m] (= m x)) (means n)))))) ns))))))
        ;; what may be taken in whole: of the names used, and of what those bring
        whole (loop [work (vec (mapcat means (concat used (mapcat :inlines (mapcat (fn [i] (own i)) loaded))))) seen #{}]
                (if (empty? work)
                  seen
                  (let [x (peek work) work (pop work) ds (filter fact? (defs-of ix x))]
                    (if (or (contains? seen x) (empty? ds))
                      (recur work seen)
                      (recur (-> work (into (filter known (mapcat means (mapcat names-of ds)))) (into (mapcat means (mapcat (fn [d] (gone-in ix d)) ds)))) (conj seen x))))))
        nss (:spaces @(:naming ix))
        spaces (memo1 (fn [i] (into (spaces-of nss (or (some (fn [f] (when (ns-form? (:text f)) (:text f))) (:forms (forms i))) ""))
                                      (map (fn [d] (let [nm (:name d) nm (if (= 1 (.charCodeAt nm 0)) (.slice nm 3 (.-length nm)) nm)] (.slice nm 0 (max 0 (.indexOf nm "/")))))
                                           (own i)))))
        text-names (memo2 (fn [i t] (let [ts (tokens t)] (among @(:naming ix) (into (spaces i) (spaces-named nss ts)) (shorts-of ts)))))
        ;; what the records and the text of x name, each once; it is asked of a name three times (facts, macros of its file, all that stands)
        named (memo1 (fn [x] (vec (distinct (mapcat means (mapcat (fn [d] (concat (names-of d) (when-let [f (form d)] (text-names (:part d) (:text f)))))
                                                                  (filter stood? (defs-of ix x))))))))
        naming (fn [xs ok?] (filter ok? (mapcat named xs)))
        ;; may a function answer a value that is its caller's alone? The compiler knows it from the text (fresh-tail), and drops
        ;; such a value after its last read. MEASURED 2026-12-27: vs.http.net/serve, compiled with vs.host/net-listen known from
        ;; its record alone, kept the map net-listen made for it
        fresh? (fn fresh? [x depth]
                 (some-def (fn [d] (text? (fn [f] (when (opens? (:text f) fn-words)
                                                    (let [v (fresh-tail (:text f))]
                                                      (if (string? v)
                                                        (and (pos? depth) (boolean (some (fn [y] (and (not= y x) (fresh? y (dec depth)))) (text-names (:part d) v))))
                                                        v))))
                                          d))
                           x))
        fresh (memo1 (fn [x] (boolean (fresh? x 4))))
        ;; of a function of the language's own (vs.*) it knows which arguments are only read, too (C4)
        told? (fn [x] (or (fresh x) (and (str/starts-with? x "vs.") (some-def (fn [d] (text? (fn [f] (str/starts-with? (:text f) "(defn")) d)) x))))
        ;; a text the session analyses: one taken in whole that some file loaded can take, one whose answer or whose arguments the
        ;; compiler may drop, a value's, and that of a type, which no cache answers. Whatever it names is given too, to any depth: a name it cannot resolve ends its analysis, silently
        read? (fn [x] (or (told? x)
                          (and (contains? whole x) (some-def (fn [d] (text? (fn [f] (<= (:root f) end)) d)) x))
                          (some-def (fn [d] (text? (fn [f] (not (opens? (:text f) fn-words))) d)) x)
                          (some-def (fn [d] (and (stood? d) (macro? d) (= 1 (.charCodeAt (:name d) 0)))) x)))
        near (loop [near (into (into whole (naming whole fact-name?)) (filter told? (mapcat means used))) work (vec (filter read? near))]
               (if (empty? work)
                 near
                 (let [more (remove near (distinct (concat (naming work fact-name?)
                                                           ;; a macro of the file itself, which it calls by its bare name
                                                           (mapcat (fn [x] (let [ps (set (map :part (defs-of ix x)))]
                                                                             (naming [x] (fn [y] (some-def (fn [d] (and (contains? ps (:part d)) (stood? d) (macro? d))) y)))))
                                                                   work))))]
                   (recur (into near more) (vec (filter read? more))))))
        marks (vec (filter read? near))   ;; (a macro with a rest arm is compiled: the cache does not answer it)
        by (reduce (fn [m d] (update m (:part d) (fn [v] (conj (or v #{}) (:dig (or (form d) d)))))) {} (filter stood? (mapcat (fn [x] (defs-of ix x)) near)))
        ;; the words of the macros these texts may call, and of those they may: an expansion may hold a name of the core that no text does
        macro-words (delay (loop [work (filterv (fn [x] (some-def (fn [d] (and (stood? d) (macro? d))) x)) (into near (naming marks stood-name?))) seen #{} ws #{}]
                             (if (empty? work)
                               ws
                               (let [x (peek work) work (pop work)]
                                 (if (contains? seen x)
                                   (recur work seen ws)
                                   (recur (into work (naming [x] (fn [y] (some-def (fn [d] (and (stood? d) (macro? d))) y)))) (conj seen x)
                                          (reduce (fn [m d] (if-let [f (form d)] (into m (tokens (:text f))) m)) ws (defs-of ix x))))))))
        source (fn [nsf ts] (when (seq ts)
                              (let [t (str/join "\n" ts) ws (reduce into (tokens t) [(tokens (referring nsf (fn [_] false))) @macro-words])]
                                (str (referring nsf (fn [n] (contains? ws n))) "\n" t "\n"))))]
    {:names (into near (naming marks stood-name?))
     :marks (vec (sort (distinct (mapcat (fn [x] (map :name (filter fact? (defs-of ix x)))) marks))))
     :facts (into {} (keep (fn [[i want]]
                             (let [fs (:forms (forms i)) nsf (first (filter (fn [f] (ns-form? (:text f))) fs))
                                   after? (fn [f] (> (:root f) (:root nsf)))
                                   ;; from its first line on, so that every form has its own number
                                   head (when nsf (str/join "\n" (map :text (take-while (fn [f] (<= (:root f) (:root nsf))) fs))))
                                   given (when (and nsf (some (fn [f] (and (contains? want (:dig f)) (after? f))) fs))
                                           ;; with the file's declares: a type's form is no definition the cache answers, it is
                                           ;; compiled here, and names what the file defines after it
                                           (filter (fn [f] (and (or (contains? want (:dig f)) (opens? (:text f) declare-word)) (after? f))) fs))]
                               (when (seq given)
                                 [i [;; a value may name the functions and protocols of its file, which come after it here
                                     (source head
                                             (let [vs (map :text (filter (fn [f] (value-form? (:text f))) given))
                                                   fns (keep (fn [f] (when (opens? (:text f) made-words) (ses/def-head (:text f)))) given)]
                                               (if (and (seq vs) (seq fns)) (cons (str "(declare " (str/join " " fns) ")") vs) vs)))
                                     (source head
                                             (loop [gs (seq (remove (fn [f] (value-form? (:text f))) given)) at (+ (:root nsf) (:roots nsf)) out []]
                                               (if-let [g (first gs)]
                                                 (recur (next gs) (+ (:root g) (:roots g)) (conj out (str (str/join (repeat (- (:root g) at) "nil\n")) (:text g))))
                                                 out)))]])))
                           by))}))

(def ^:private said-look-up "a look-up of one quoted name" #"\((?:clojure\.core/)?(?:resolve|requiring-resolve|find-var)\s+'([^\s()\[\]{}\"`~@^,;\\']+)\s*\)")
(def ^:private given-eval "an eval of a macro's argument or of a local" #"\((?:clojure\.core/)?eval\s+[^\s()\[\]{}\"`~@^,;\\':]+\s*\)")

(defn- bare [t] (let [i (.lastIndexOf t "/")] (if (and (pos? i) (> (.-length t) 1)) (.slice t (inc i) (.-length t)) t)))

(defn look-ups-listed
  "what the loaded files look up by name while they are compiled, when their texts say each name, else nil (every definition could be
   meant then): {:names, those looked up :runs [[head text (said)] ...], what an eval of theirs may run}. macros: their macro-texts; texts:
   [head, a file's ns form, and its text (or said)], the whole files. A look-up of a quoted name says it. An eval of a macro's argument runs
   what a caller wrote: a form that names the macro (or one that names it in turn), or a definition such a form names; those are
   asked the same, and no other form is, as none is handed to an eval. An ns form names and calls nothing. MEASURED before
   (2026-12-27, a pack's first launch of three lines over instaparse, whose auto-flatten-seq evals (resolve
   'clojure.core/mix-collection-hash)): all 14,224 records installed for it"
  [macros texts]
  (let [plain (fn [t] (map bare (tokens (str/replace (str/replace t said-look-up " ") given-eval " "))))
        ;; a form none of whose names is one of words is not read again without its look-ups
        none-of (fn [es words] (not-any? (fn [e] (and (some words (:says e)) (some words (plain (:text e))))) es))
        looked (fn [es] (mapcat (fn [e] (when (some #{"resolve" "requiring-resolve" "find-var"} (:says e)) (map second (re-seq said-look-up (:text e))))) es))
        still? (fn [f] (or (ns-form? (:text f)) (opens? (:text f) comment-word)))
        entry (fn [head f] {:head head :text (:text f) :form f :name (when (re-find #"^\(\s*def" (:text f)) (ses/def-head (:text f))) :says (mapv bare @(:toks f))})
        entries (fn [head t] (mapv (fn [f] (entry head f)) (remove still? @(:forms (said t)))))
        run (vec (mapcat (fn [m] (entries nil m)) macros))
        evals (filterv (fn [e] (and (some #{"eval"} (:says e)) (re-find given-eval (:text e)))) run)]
    (when (and (none-of run records/look-ups) (every? :name evals))
      (if (empty? evals)
        {:names (vec (distinct (looked run))) :runs []}
        (let [handed (loop [to (set (map :name evals))]
                       (let [more (into to (keep (fn [e] (when (some to (:says e)) (:name e))) run))]
                         (if (= (count more) (count to)) to (recur more))))
              all (vec (mapcat (fn [[head t]] (entries head t)) texts))
              by (reduce (fn [m e] (if (:name e) (update m (:name e) (fn [v] (conj (or v []) e))) m)) {} all)
              asked (loop [work (vec (filter (fn [e] (some handed (:says e))) all)) seen #{} out []]
                      (if (empty? work) out
                          (let [e (peek work)]
                            (if (contains? seen (:text e)) (recur (pop work) seen out)
                                (recur (into (pop work) (mapcat by (:says e))) (conj seen (:text e)) (conj out e))))))]
          (when (none-of asked (into #{"symbol" "intern" "read-string" "read"} records/look-ups))
            {:names (vec (distinct (looked (concat run asked))))
             :runs (mapv (fn [e] [(:head e) (some-forms [(:form e)])]) asked)}))))))

(defn macro-text
  "the part of a text its own compile may run: nil when the file has no macro (own: its definitions as they stood, nil for
   none), else its macros, its statements and its values, and the functions of the file these name, to any depth (said)"
  [text own]
  (when (or (str/includes? (if (map? text) (:text text) text) "defmacro") (some (fn [d] (flag? d "m")) own))
    (let [forms @(:forms (said text))
          fns (into {} (keep (fn [f] (when (opens? (:text f) fn-words) (when-let [n (ses/def-head (:text f))] [n f]))) forms))
          still? (fn [f] (or (opens? (:text f) quiet-words) (not (str/starts-with? (:text f) "("))))]
      (loop [work (vec (remove still? forms)) seen #{} out []]
        (if (empty? work)
          (some-forms out)
          (let [f (peek work) more (remove seen (filter (fn [t] (contains? fns t)) @(:toks f)))]
            (recur (into (pop work) (map fns more)) (into seen more) (conj out f))))))))

(defn- entry-text
  "a definition's install entries (records/def-entry), made on first need and kept beside its record while that is the one
   they were made of (head: a word that says which)"
  [rd rec nm head]
  (let [f (str rec "/" (records/def-rel nm) "/entry") t (fs/read-text f)]
    (if (and t (str/starts-with? t (str head " ")))
      t
      (let [t (records/def-entry (str rd "/src") rec head nm)] (put! f t) t))))

;; what a session is given of the served stream, said apart from its bytes: [from to run?] a definition, in the stream's order. A
;; session started before the plan (run.vs ahead-start!) was given the takes of the launch before; takes-lacking says what is
;; still to give it
(defn stream-bundle-of "the takes of the served stream (its bytes) as one bundle" [stream takes]
  (records/install-bundle (mapcat (fn [[a z run?]] (records/stream-entries stream a z run?)) takes)))

(defn takes-text "the takes of the stream whose file has the signature sig, a line each after it" [sig takes]
  (str sig "\n" (str/join (map (fn [[a z run?]] (str a "-" z (if run? " run\n" "\n"))) takes))))

(defn takes-lacking
  "what a session given the takes of text t lacks of takes, or nil when they are another stream's or it was given one of them as
   a fact that is to run"
  [t sig takes]
  (let [[s & ls] (str/split-lines t)
        had (reduce (fn [m l] (if (str/ends-with? l " run") (assoc m (subs l 0 (- (count l) 4)) true) (assoc m l false))) {} ls)]
    (loop [i 0 out (when (= s sig) [])]
      (if (or (nil? out) (>= i (count takes))) out
        (let [[a z run? :as x] (nth takes i) h (get had (str a "-" z))]
          (cond (nil? h) (recur (inc i) (conj out x))
                (and run? (not h)) nil
                :else (recur (inc i) out)))))))

(defn unit-bundle-of "the takes of a file that stands ([record's name, its text's head, run?] each) as one bundle" [rd rec takes]
  (records/install-bundle (mapcat (fn [k [n head run?]] (records/entry-parts (entry-text rd rec n head) k run?)) (range) takes)))

;; what a session that a NEW program starts before its plan was given of the libraries, by the last program over them (run.vs
;; ahead-start!), said apart from its bytes, and what this one's plan asks for besides. More than it asks for changes no record
(defn asked-text "the takes of a file that stands, a line each" [takes]
  (str/join (map (fn [[n head run?]] (str (if run? "run " "fact ") head " " n "\n")) takes)))

(defn asked-lacking
  "the takes that are not in the text t (asked-text), or nil when one of them was given as a fact that is to run, or was given
   under its name as another record"
  [t takes]
  (let [cut (fn [l] (let [i (.indexOf l " ")] [(.slice l 0 i) (.slice l (inc i) (.-length l))]))
        had (reduce (fn [m l] (if (= l "") m (let [[w l] (cut l) [head n] (cut l)] (update m n (fn [v] (assoc (or v {}) head (= w "run"))))))) {} (str/split-lines t))]
    (loop [i 0 out []]
      (if (>= i (count takes)) out
          (let [[n head run? :as x] (nth takes i) v (get had n)]
            (cond (nil? v) (recur (inc i) (conj out x))
                  (not (contains? v head)) nil
                  (and run? (not (get v head))) nil
                  :else (recur (inc i) out)))))))

(defn facts-lacking
  "of the text t of facts (needs :facts, the functions' one), what a session given the text had of the same file lacks, every form
   at its own root number; \"\" when nothing, nil when t holds no ns form"
  [had t]
  (let [fs (map first (records/form-texts t)) has (set (map first (records/form-texts had)))
        head (take-while (complement ns-form?) fs) [n & gs] (drop (count head) fs) lacks? (fn [f] (not (contains? has f)))]
    (when n
      (if (not-any? lacks? gs) ""
          (str (str/join "\n" (concat head [n] (mapcat (fn [f] (if (lacks? f) [f] (repeat (roots-of f 1) "nil"))) gs))) "\n")))))

(defn- declared "the names the declare forms of fs declare" [fs]
  (mapcat (fn [f] (remove (fn [w] (or (= w "") (str/starts-with? w "(") (= w "declare"))) (str/split (str/replace f ")" " ") #"\s+"))) (filter (fn [f] (opens? f declare-word)) fs)))

(defn values-lacking
  "of the text t of a file's values (needs :facts, the first), what a session given the texts had of the file, its values' (or nil)
   and its functions' (hadf, or nil), lacks; \"\" when nothing, nil when t holds no ns form. A function t declares that the session
   has is not declared again: that would drop what the session knows of it"
  [had hadf t]
  (let [fs (map first (records/form-texts t)) hs (map first (records/form-texts (or had ""))) has (set hs)
        head (take-while (complement ns-form?) fs) [n & gs] (drop (count head) fs)
        more (remove (fn [f] (or (contains? has f) (opens? f declare-word))) gs)]
    (when n
      (if (empty? more) ""
          (let [known (into (set (declared hs)) (keep (fn [f] (when (opens? f made-words) (ses/def-head f))) (map first (records/form-texts (or hadf "")))))
                new (remove known (declared gs))]
            (str (str/join "\n" (concat head [n] (when (seq new) [(str "(declare " (str/join " " new) ")")]) more)) "\n"))))))

(defn names-file?
  "may the text t name the namespace of the file `logical` (run.vs lib%<path>)? Its last word stands in t alone, as in an import or a
   prefix list, or after the folder it is in"
  [t logical]
  (let [ps (str/split (str/replace logical "_" "-") #"%") end (peek ps) dot (.lastIndexOf end ".")
        w (if (pos? dot) (.slice end 0 dot) end) under (if (> (count ps) 1) (str (peek (pop ps)) ".") "")
        in-word? (fn [c] (or (<= 48 c 57) (<= 65 c 90) (<= 97 c 122) (contains? #{33 36 37 38 42 43 45 46 60 61 62 63 95} c)))]   ;; ! $ % & * + - . < = > ? _
    (loop [p 0]
      (let [i (records/find-bytes t w p) z (+ i (.-length w))]
        (cond (neg? i) false
              (and (< z (.-length t)) (in-word? (.charCodeAt t z))) (recur (inc i))
              (or (= i 0) (not (in-word? (.charCodeAt t (dec i))))) true
              (and (>= i (.-length under)) (= under (.slice t (- i (.-length under)) i))) true
              :else (recur (inc i)))))))

(defn install-parts
  "what a session installs of the files before those it loads: {part its bundle's bytes}, for the parts of ix that stand
   (stand?) but the stream's, in load order. r: reach's; stream: the served stream's bundle, part 0, or nil. A definition that is run does what its
   own compile did, a fact runs nothing. Of the stream it says besides, under :takes, which entries those are (stream-bundle-of), and of
   the files, under :units, which records ({part takes}, unit-bundle-of)"
  [rd rec ix r stand? stream]
  (let [clos (reduce (fn [m c] (let [i (loop [i (:part (clo-of ix c))] (if (or (stand? i) (>= i (count (:parts ix)))) i (recur (inc i))))]
                                 (update m i (fn [v] (conj (or v []) c)))))
                     {} (sort (:clo r)))
        at (fn [d] (if (and stream (= 0 (:part d))) (parse-long (first (str/split (:sha d) "-"))) (:pos d)))   ;; the stream's own order is that of its entries
        by-part (reduce (fn [m n] (reduce (fn [m d] (if (stand? (:part d)) (update m (:part d) (fn [v] (conj (or v []) d))) m)) m (defs-of ix n))) {} (into (set (:run r)) (:fact r)))
        by-part (into {} (map (fn [[i ds]] [i (sort-by at ds)]) by-part))
        takes (when stream (mapv (fn [d] (let [[a z] (str/split (:sha d) #"-")] [(parse-long a) (parse-long z) (contains? (:run r) (:name d))])) (get by-part 0 [])))
        is (sort (distinct (concat (keys by-part) (filter stand? (keys clos)))))
        units (into {} (keep (fn [i] (when-not (and stream (= i 0))
                                       [i (into (mapv (fn [c] [c "clo" true]) (get clos i []))
                                                (map (fn [d] [(:rec d) (:sha d) (contains? (:run r) (:name d))]) (get by-part i)))])) is))]
    (into {:takes takes :units units}
          (map (fn [[i u]] [i (unit-bundle-of rd rec u)]) units))))

(defn stream-part
  "the served stream's bundle f as a deps-part, by namespace (grouped): made once and kept beside it, of what stands there as its
   bundle-deps (served.vs writes it with the bundle), else of its bytes"
  [f bytes]
  (let [k (str f ".names")]
    (or (fs/read-text k) (let [t (grouped (str "\n" (or (fs/read-text (str f ".deps")) (records/bundle-deps bytes))))] (put! k t) t))))

(defn taken-in "the names that some definition of ix, or of the other deps-parts, takes in whole" [ix others]
  (reduce (fn [s t] (into s (lines-of t "\nI "))) @(:inlined ix) others))

(defn lacking
  "of the names a session's new records name (names), the definitions of the parts that stand it was not given (r: reach's) and
   a compile asks something of: a macro, one that takes the rest of its arguments, one some record inlines"
  [ix r stand? names]
  (let [inlined @(:inlined ix)]
    (vec (distinct (filter (fn [n] (and (not (contains? (:run r) n)) (not (contains? (:fact r) n))
                                        (some (fn [d] (and (stand? (:part d)) (or (flag? d "m") (flag? d "v") (contains? inlined n)))) (defs-of ix n))))
                           (mapcat (fn [n] (stands ix n)) names))))))
