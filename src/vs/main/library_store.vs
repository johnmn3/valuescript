(ns vs.main.library-store
  "THE LIBRARY STORE: the records of a library's files, kept for every program of this machine.

   A program keeps its records under its own path (run.vs run-incremental). Nothing in a library file's record says which
   program compiled it: a record is judged by its form's text, by the records it was built against (its stamps) and by what
   the names in its file mean (run.vs meanings). So a file's records are given to the store when a program has compiled the
   whole of it, and another program takes them before it compiles: its own rules (vs.toolchain.session partition-set,
   records/program-run) then judge each one as they judge its own after an edit, and what does not stand is compiled.

   <store>/<the file, `/` spelled `%`>/<its mark, 16 digits>/<version>/ holds the definitions' directories and `meta`.
   <store> is of the compiler's image (run.vs's records key). A version is named by the file's text and by the stamps that
   name another file's records, so two versions of a library stand side by side; a version is written beside its place and
   renamed into it, and never changed after.

   Beside them, `parts/` holds what plan.vs keep-unit! made of the file's records (its run lines, what a launch judges it by, its
   types), which are of the records alone: a program all of whose libraries stand here is planned from these (whole), and
   opens no record of theirs. MEASURED before (2026-12-31, usermanager's copy in another folder, its libraries in the store, 4
   cores): 13.6 s to copy and judge 5,500 records, 11.9 s to make 151 files' parts again, equal byte for byte, 11.8 s to
   read the records twice more after the session, of 123.9 s to the first page."
  (:require [clojure.string :as str]
            [vs.main.fs :as fs]
            [vs.toolchain.records :as records]
            [vs.toolchain.session :as ses]))

(defn- lines [t] (vec (remove (fn [l] (= l "")) (str/split-lines (or t "")))))
(defn- after [s c] (subs s (inc (.indexOf s c))))
(defn- form-digest "the digest of the form a record comes from, or nil" [r]
  (when-let [s (or (:span r) (:of r))] (after s ":")))

(def ^:private part-ends "the files keep-unit! writes of one file, by their ends" [".run" ".deps" ".types"])

(defn- copy-dir! [from to]
  (fs/mkdirs to)
  (doseq [n (or (fs/list-names from) [])]
    (let [a (str from "/" n) z (str to "/" n)]
      (if (fs/directory? a)
        (copy-dir! a z)
        (when-not (fs/copy-file a z) (throw (ex-info (str "library store: cannot copy " a " to " z) {})))))))

(defn- read-meta
  "a version's `meta`: {:text digest :form #{digest} :empty [digest] :stamp #{stamp} :name [stamp] :def [[digest path]]}"
  [f]
  (reduce (fn [m l]
            (let [i (.indexOf l " ") k (subs l 0 i) v (subs l (inc i))]
              (case k
                "form" (update m :form conj v)
                "empty" (update m :empty conj v)
                "stamp" (update m :stamp conj v)
                "text" (assoc m :text v)
                "name" (update m :name conj v)
                "def" (let [j (.indexOf v " ")] (update m :def conj [(subs v 0 j) (subs v (inc j))]))
                m)))
          {:form #{} :empty [] :stamp #{} :name [] :def []} (lines (fs/read-text f))))

(defn take!
  "the stored records of units ([{:logical :mark :forms}], in load order: library files this program's tree rec has none
   of) copied into rec -> {:taken [logical] :empty [\"<digest> <logical>\"]}. Of a file's versions the one that holds most
   of its forms is taken, then the one built against most of what was taken before it; of that, the records of forms the
   file has. A closure's record that stands in rec already stays: its name is its content"
  [store rec units]
  (loop [us units have #{} taken [] empties []]
    (if (empty? us)
      {:taken taken :empty empties}
      (let [{:keys [logical mark forms]} (first us)
            base (str store "/" logical "/" (subs mark 0 16))
            now (set (map ses/sha forms))
            in (fn [xs s] (count (filter (fn [x] (contains? s x)) xs)))
            best (reduce (fn [b v]
                           (let [m (read-meta (str base "/" v "/meta")) n (in (:form m) now) s (+ (* 1000000 n) (in (:stamp m) have))]
                             (if (and (pos? n) (or (nil? b) (> s (:score b)))) {:at (str base "/" v) :meta m :score s} b)))
                         nil (sort (remove (fn [n] (str/starts-with? n ".")) (or (fs/list-names base) []))))]
        (if (nil? best)
          (recur (rest us) have taken empties)
          (let [m (:meta best)]
            (doseq [[d rel] (:def m) :when (contains? now d)]
              (let [to (str rec "/" rel)]
                (when-not (and (str/starts-with? rel "_/clo-") (fs/file? (str to "/record")))
                  (fs/rm-rf to)
                  (copy-dir! (str (:at best) "/" rel) to))))
            (recur (rest us) (into have (:name m)) (conj taken logical)
                   (into empties (map (fn [d] (str d " " logical)) (filter (fn [d] (contains? now d)) (:empty m)))))))))))

(defn whole
  "units ([{:logical :mark :text}], in load order: library files) where each stands in the store as one version, its records and
   its parts: {logical {:at its folder :meta its meta}}; nil when one of which the store has a version does not (take! may still
   have records of it). A file the store knows nothing of is left out. A version stands when its text is the file's and each
   record of another file it was built against is one of a version that stands: that is what partition-set asks of every record,
   its form in the source and its stamps those of the tree, answered from `meta`. A file is asked again after the others: one
   may be built against a file that comes after it (a require inside a function)"
  ([store units] (whole store units #{}))
  ([store units had]
   (loop [us units have had out {} later []]
     (if (empty? us)
       (cond (empty? later) out
             (= (count later) (count units)) nil
             :else (when-let [more (whole store later have)] (into out more)))
       (let [{:keys [logical mark text]} (first us)
             base (str store "/" logical "/" (subs mark 0 16))
             sha (ses/sha text)
             vs (sort (remove (fn [n] (str/starts-with? n ".")) (or (fs/list-names base) [])))
             found (some (fn [v] (let [at (str base "/" v)]
                                   (when (and (str/starts-with? v (str (subs sha 0 16) "-")) (fs/directory? (str at "/parts")))
                                     (let [m (read-meta (str at "/meta"))]
                                       (when (and (= sha (:text m)) (every? have (:stamp m))) {:at at :meta m})))))
                         vs)]
         (cond found (recur (rest us) (into have (:name (:meta found))) (assoc out logical found) later)
               (seq vs) (recur (rest us) have out (conj later (first us)))
               :else (recur (rest us) have out later)))))))

(defn entries!
  "the install entries (plan.vs entry-text) a program made of the records of the versions whole found, kept beside them in the
   store for the next one. An entry is what its record says and nothing else, so it is kept where the program's record is the store's.
   MEASURED before (2026-12-31, usermanager's libraries): every new program made 2,160 of them again, 11.9 s"
  [stands rec]
  (doseq [[_ {:keys [at meta]}] stands [_ rel] (:def meta)]
    (let [from (str rec "/" rel) to (str at "/" rel)]
      (when (and (fs/file? (str from "/entry")) (not (fs/file? (str to "/entry"))) (= (fs/read-text (str from "/record")) (fs/read-text (str to "/record"))))
        (let [tmp (str to "/entry." (fs/unique))]
          (when (fs/copy-file (str from "/entry") tmp) (fs/rename tmp (str to "/entry"))))))))

(defn lay!
  "the versions whole found put into a program's tree: their records into rec, their parts into the folder units ->
   [\"<digest> <logical>\"], the forms of theirs that make no code"
  [stands rec units]
  (fs/mkdirs units)
  (vec (mapcat (fn [[logical {:keys [at] m :meta}]]
                 (doseq [[_ rel] (:def m)]
                   (let [to (str rec "/" rel)]
                     (when-not (and (str/starts-with? rel "_/clo-") (fs/file? (str to "/record"))) (copy-dir! (str at "/" rel) to))))
                 (doseq [e part-ends]
                   (when-not (fs/copy-file (str at "/parts/" e) (str units "/" logical e))
                     (throw (ex-info (str "library store: cannot copy " at "/parts/" e) {}))))
                 (map (fn [d] (str d " " logical)) (:empty m)))
               stands)))

(defn- closures
  "the lifted closures the records rs name, and those these name -> {path form-digest}, the form the one of rs comes from.
   A closure's record is named by its content and says one file; two files with one closure have one record of it, which
   says the file written first, so each file is given a copy that says itself"
  [by-path rs]
  (loop [work (vec (mapcat (fn [r] (map (fn [c] [c (form-digest r)]) (records/leaf-clos r))) rs)) out {}]
    (if (empty? work)
      out
      (let [[c d] (peek work) work (pop work) rel (records/def-rel c) r (get by-path rel)]
        (if (or (nil? r) (contains? out rel))
          (recur work out)
          (recur (into work (map (fn [x] [x d]) (records/leaf-clos r))) (assoc out rel d)))))))

(defn- said-of
  "a closure's record text, its file and the form it comes from those of the file that is given"
  [raw logical digest]
  (let [ls (str/split raw #"\n" -1)
        ls (map (fn [l] (cond (str/starts-with? l "source ") (str "source " logical)
                              (str/starts-with? l "of ") (str "of sha256:" digest)
                              :else l)) ls)]
    (str/join "\n" ls)))

(defn give!
  "the records of units ([{:logical :mark :text :forms}]: library files every form of which rec holds, or empty says makes
   no code) put into the store -> [logical] of those it did not have. A version that stands is left as it is. parts: the folder
   of the files' parts (plan.vs keep-unit!), made of these records; a file that has none there is kept without them"
  [store rec empty parts units]
  (let [defs (mapv (fn [[rel dir raw]] [rel dir (records/read-record raw)]) (if (seq units) (records/all-defs rec) []))
        by-path (into {} (map (fn [[rel _ r]] [rel r]) defs))
        by-src (group-by (fn [[_ _ r]] (:source r)) defs)]
    (vec (keep
          (fn [{:keys [logical mark text forms]}]
            (let [own (get by-src logical [])
                  names (set (map (fn [[_ _ r]] (ses/esc (:name r))) own))
                  stamps (sort (set (remove (fn [s] (contains? names (subs s 0 (.lastIndexOf s "@"))))
                                            (mapcat (fn [[_ dir _]] (or (fs/list-names (str dir "/built")) [])) own))))
                  ;; the closures its records name that say another file
                  mine (set (map first own))
                  clos (remove (fn [[rel _]] (contains? mine rel)) (closures by-path (map (fn [x] (nth x 2)) own)))
                  base (str store "/" logical "/" (subs mark 0 16))
                  v (str (subs (ses/sha text) 0 16) "-" (subs (ses/sha (str/join "\n" stamps)) 0 16))]
              (when-not (fs/file? (str base "/" v "/meta"))
                (let [tmp (str base "/.tmp-" (fs/unique))
                      digs (distinct (map ses/sha forms))]
                  (fs/mkdirs tmp)
                  (doseq [[rel dir _] own] (copy-dir! dir (str tmp "/" rel)))
                  (doseq [[rel d] clos]
                    (copy-dir! (str rec "/" rel) (str tmp "/" rel))
                    (fs/write-file (str tmp "/" rel "/record") (said-of (:raw (get by-path rel)) logical d)))
                  (when (every? (fn [e] (fs/file? (str parts "/" logical e))) part-ends)
                    (fs/mkdirs (str tmp "/parts"))
                    (doseq [e part-ends]
                      (when-not (fs/copy-file (str parts "/" logical e) (str tmp "/parts/" e))
                        (throw (ex-info (str "library store: cannot copy " parts "/" logical e) {})))))
                  (fs/write-file (str tmp "/meta")
                                 (str (str/join "\n" (concat [(str "text " (ses/sha text))]
                                                             (map (fn [d] (str "form " d)) digs)
                                                             (map (fn [d] (str "empty " d)) (filter (fn [d] (contains? empty d)) digs))
                                                             (map (fn [s] (str "stamp " s)) stamps)
                                                             (map (fn [[_ _ r]] (str "name " (ses/esc (:name r)) "@" (subs (records/record-digest (:raw r)) 0 12))) own)
                                                             (map (fn [[rel _ r]] (str "def " (form-digest r) " " rel)) own)
                                                             (map (fn [[rel d]] (str "def " d " " rel)) clos)))
                                      "\n"))
                  ;; another launch may have put it there meanwhile, of the same bytes: its own stands
                  (if (fs/rename tmp (str base "/" v)) logical (do (fs/rm-rf tmp) nil))))))
          units))))
