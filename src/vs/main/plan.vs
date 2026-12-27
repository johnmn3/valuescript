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

(def ^:private head "vs-run-plan 1")

(defn- lines [t] (remove (fn [l] (= l "")) (str/split-lines (or t ""))))
(defn- unit-file [rd logical kind] (str rd "/units/" logical kind))
(defn- put! [f t] (and (fs/write-file (str f ".tmp") t) (fs/rename (str f ".tmp") f)))

(defn drop! "no plan any more: said before the records change" [rd] (fs/unlink (str rd "/plan")))

(defn write!
  "the plan written: {:vars :use :session :java :dial :files [[signature path] …] :dirs [[signature path] …]
   :units [{:mark :nt :heads :tsha :quiet :ns :logical :path :all} …]}"
  [rd p]
  (let [opt (fn [k w] (when-let [v (get p k)] [(str w " " (if (true? v) "1" v))]))]
    (put! (str rd "/plan")
          (str (str/join "\n" (concat [head (str "vars " (:vars p))] (opt :use "use") (opt :session "session") (opt :java "java") (opt :dial "dial")
                                      (map (fn [[s f]] (str "f " s " " f)) (:files p))
                                      (map (fn [[s f]] (str "d " s " " f)) (:dirs p))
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
                      "d" (update p :dirs conj (two r))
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
   this does not cover. members?: the program runs with a seat, which is of the member names its files spell"
  [ctx path text members?]
  (when-not (or (= "cljs" (c/file-dialect ctx path)) (str/includes? text "register-class!"))
    [(vec (distinct (j/java-scan text)))
     (vec (distinct (j/made-classes text)))
     (rd/first-form-is-ns? text)
     (str/includes? text "clojure.test")
     (vec (distinct (map second (re-seq #"\((?:clojure\.java\.io|io)/resource\s+\"([^\"\\]+)\"" text))))
     (when (str/includes? text "js/") (vec (distinct (re-seq #"js/[A-Za-z0-9_.$-]+" text))))
     (filterv (fn [m] (str/includes? text (str m "/"))) c/default-modules)
     (when members? (seat/members-in text))]))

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
       (put! (unit-file rd logical ".deps") (records/unit-deps (str rd "/src") rec unit sha-of))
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
  "the definitions of a deps-part: [{:kind :dig :sha :entry :name} …]"
  [t]
  (loop [p (records/find-bytes t "\nN\t" 0) out []]
    (if (< p 0)
      out
      (let [e (records/find-bytes t "\n" (inc p))
            [_ kind dig sha entry name] (str/split (.slice t (inc p) e) #"\t" 6)]
        (recur (records/find-bytes t "\nN\t" e) (conj out {:kind kind :dig dig :sha sha :entry entry :name name}))))))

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

(defn dependents
  "the definitions built against one of names, and those built against these, over parts ([[logical deps-part] …])
   -> {name logical}; deep? false: the first step alone"
  [parts names deep?]
  (loop [work (vec names) seen (set names) out {}]
    (if (empty? work)
      out
      (let [n (peek work)
            hits (vec (mapcat (fn [[l t]] (map (fn [x] [x l]) (remove seen (built-on t n)))) parts))]
        (recur (if deep? (into (pop work) (map first hits)) (pop work)) (into seen (map first hits)) (into out hits))))))

(defn templates
  "the entry names of the definitions some record inlines, of the files in from (deps-parts)"
  [all from]
  (let [names (distinct (mapcat (fn [t] (loop [p (records/find-bytes t "\nI " 0) out []]
                                          (if (< p 0) out (let [e (records/find-bytes t "\n" (inc p))] (recur (records/find-bytes t "\nI " e) (conj out (.slice t (+ p 3) e)))))))
                                all))
        text (str/join from)
        entry (into {} (map (fn [d] [(:name d) (:entry d)]) (filter (fn [d] (not= "-" (:entry d))) (defs-in text))))]
    (vec (keep entry names))))

(defn install-part
  "the install entries of a file that stands as its records: those of its closures that no part before it had (have: an
   atom, their names), then its own. Made from its records once, and kept with what they were (its deps-part's digests)"
  [rd rec logical have]
  (let [own (unit-file rd logical ".own") cl (unit-file rd logical ".clos")
        defs (defs-in (deps-part rd logical)) closures (mapv first (:clos (run-part rd logical)))
        k (str "k " (ses/sha (str/join "\n" (concat (map (fn [d] (str (:sha d) " " (:name d))) defs) closures))) "\n")
        kept (fs/read-text cl)]
    (when-not (and kept (str/starts-with? kept k) (fs/file? own))
      (let [b (records/unit-body (str rd "/src") rec (mapv :name defs) closures)]
        (fs/unlink cl)
        (when-not (and (put! own (:own b)) (put! cl (str k (str/join (map (fn [[c t]] (str "c " c " " (.-length t) "\n" t)) (:clos b))) "r\n")))
          (throw (ex-info (str "cannot write " own) {})))))
    (let [[clos _] (chunks (let [t (fs/read-text cl)] (.slice t (.-length k) (.-length t))))]
      (concat (keep (fn [[c t]] (when-not (contains? @have c) (swap! have conj c) t)) clos) [(fs/read-text own)]))))
