(ns vs.tool.check-cost-certs
  "check-cost-certs — gate 22 (docs/type-system/U7-cost-certificates.md §2.9, §3 step 7; scripts/gate-battery; the
   tier-2 row of docs/maintenance.md): the certificates the records carry, re-checked from their bytes. RED when
     · a definition's record under records/ carries no `cost v1` head (§3 step 6: a minting session writes one for every
       definition it compiles, so a record without one was minted by a builder without the hook, or its inference
       threw). Every record is a definition's but three kinds, each matched by its exact shape and counted on the
       CHECK-COST-CERTS line, so none is left out unseen (§2.9's scope; C, 1:51 PM ET 2026-12-15: "gate-22 scope to
       definitions per §2.9", and 2:04 PM ET for the statements):
         kernel     a `layout kernel` line: a kernel port's body, emitted from its port's DSL and never analyzed (its
                    allocations are what the axioms pin);
         closure    `name clo-<16 hex digits>` (records/_/): a closure is not a definition (R10 charges its creation to
                    the definition that makes it);
         statement  `name <ns>/__form<digits>`: a top-level form that defines nothing, named after the mint by
                    src/vs/toolchain/records.vs (:2209, :2236) — no definition of that name is ever compiled;
     · the root holds no definition record (MEASURED 2026-12-15: over a root `vs run` could not read, the gate listed
       0 records and read GREEN);
     · vs.cost.check refuses a record's certificate, a `cost claim` line it does not prove included (§2.7);
     · a `cost callee <q> <resource> <lf>` line names a bound the callee's own record does not carry (§2.6: the checker
       takes a callee's bound as given; this gate is where it is compared), a `cost callee <q> dom $j <kind>` line a
       domain it does not state, or a caller that takes a bound of q leaves out one of q's `cost dom` lines (§2.8 (B));
     · src/vs/cost/check.vs is over 400 lines, or requires anything but clojure.string and vs.cost.axioms (§2.7);
     · a row the board runs (`(row "x"` / `(srow "x"` in test/perf/scoreboard/prim_rows.clj), or a definition the copy
       u7_scoreboard_claims_test.vs and the board both hold, has a `(defn` line in the copy not byte-equal to the
       board's (§2.8).
   Run from the tree root: bin/vs run toolchain/check-cost-certs.vs [records-root]. One line per finding (at most 20 of
   a kind), then `CHECK-COST-CERTS: …` and `RESULT: GREEN` or `RESULT: RED`; exit 0 or 1."
  (:require [clojure.string :as str]
            [vs.cost.check :as check]
            [vs.toolchain.records :as rec]))

(def board "test/perf/scoreboard/prim_rows.clj")
(def copies ["test/vs/u7_scoreboard_claims_test.vs" "test/xfail/type-system/u7/u7_scoreboard_claims_test.vs"])
(def checker "src/vs/cost/check.vs")

(defn- records-of [root]   ;; [[qualified raw] …], namespaces then names in the directory's order
  (reduce (fn [out ns]
            (let [nd (str root "/" ns)]
              (if (or (str/starts-with? ns ".") (not (rec/dir? nd)))
                out
                (reduce (fn [out n]
                          (let [p (str nd "/" n "/record")]
                            (if (rec/exists? p) (conj out [(str ns "/" n) (slurp p)]) out)))
                        out (or (rec/list-dir nd) [])))))
          [] (or (rec/list-dir root) [])))

(defn- cost-lines [raw] (filterv (fn [l] (str/starts-with? l "cost ")) (str/split-lines raw)))

(defn- kind-of [raw]   ;; :kernel · :closure · :statement (the header's three, by exact shape) · else :definition
  (let [ls (str/split-lines raw)
        nm (or (some (fn [l] (when (str/starts-with? l "name ") (subs l 5))) ls) "")]
    (cond (some (fn [l] (= l "layout kernel")) ls) :kernel
          (re-matches #"clo-[0-9a-f]{16}" nm) :closure
          (re-matches #"[^/]+/__form[0-9]+" nm) :statement
          :else :definition)))

(defn- unarity [l]   ;; `cost bound@2 blocks …` -> `cost bound blocks …` (§2.6: a definition with several arities)
  (let [[a b & more] (str/split l #" ")]
    (str/join " " (concat [a (first (str/split b #"@"))] more))))

(defn- doms-by-pos [ls]   ;; a record's `cost dom p kind` lines as `$j kind`, j p's place among its `cost cir` parameters
  (let [ps (some (fn [l] (when (str/starts-with? l "cost cir ") (nth (read-string (subs l 9)) 3))) ls)]
    (set (keep (fn [l] (when (str/starts-with? l "cost dom ")
                         (let [[_ _ p kd] (str/split l #" ") j (first (keep-indexed (fn [j x] (when (= x p) j)) ps))]
                           (when j (str "$" j " " kd)))))
               ls))))

;; the `cost callee` lines whose bound or stated domain the callee's record does not carry, and each domain line of a
;; callee the caller takes a bound of but does not list (§2.8 (B), the coordinator's condition 1: a caller takes a
;; callee's bound only for arguments of the kinds it states)
(defn- callee-misses [by-name ls]
  (let [cs (keep (fn [l] (when (str/starts-with? l "cost callee ") (str/split l #" "))) ls)
        listed (set (keep (fn [[_ _ q r & m]] (when (= r "dom") (str q " " (str/join " " m)))) cs))]
    (concat
      (keep (fn [[_ _ q r & lf]]
              (if (= r "dom")
                (when-not (contains? (doms-by-pos (get by-name q)) (str/join " " lf)) [q (str "cost dom " (str/join " " lf))])
                (let [want (if (= r "kept") (str "cost kept blocks " (str/join " " lf)) (str "cost bound " r " " (str/join " " lf)))]
                  (when-not (contains? (set (map unarity (get by-name q))) want) [q want]))))
            cs)
      (for [q (distinct (map (fn [c] (nth c 2)) cs)) d (doms-by-pos (get by-name q)) :when (not (contains? listed (str q " " d)))]
        [q (str "unlisted cost callee dom " d)]))))

(defn- defn-lines [src]   ;; name -> its `(defn` line: the name is the last word before the param vector
  (into {} (keep (fn [l] (when (str/starts-with? l "(defn ")
                          (let [i (str/index-of l " [")]
                            (when i [(last (str/split (subs l 0 i) #" ")) l]))))
                (str/split-lines src))))

(defn- requires-of [src]   ;; the namespaces an ns form's :require vectors name, in order
  (let [ns-form (first (read-string (str "[" src "]")))
        req (some (fn [x] (when (and (seq? x) (= :require (first x))) (rest x))) ns-form)]
    (mapv (fn [v] (str (if (vector? v) (first v) v))) req)))

(defn run [args]
  (let [root (or (first args) "records")
        rs (records-of root)
        by-name (into {} (map (fn [[q raw]] [q (cost-lines raw)]) rs))
        kinds (into {} (map (fn [[q raw]] [q (kind-of raw)]) rs))
        defs (filterv (fn [[q _]] (= :definition (get kinds q))) rs)
        nkind (fn [k] (count (filter (fn [[_ v]] (= v k)) kinds)))
        absent (filterv (fn [[q _]] (not (some (fn [l] (str/starts-with? l "cost v1 ")) (get by-name q)))) defs)
        refused (vec (keep (fn [[q raw]]
                             (when (seq (get by-name q))
                               (let [r (check/check-record raw)] (when-not (:ok r) [q (:refused r)]))))
                           rs))
        misses (vec (mapcat (fn [[q _]] (map (fn [m] (into [q] m)) (callee-misses by-name (get by-name q)))) rs))
        src (slurp checker)
        nlines (count (str/split-lines src))
        reqs (requires-of src)
        copy (some (fn [p] (when (rec/exists? p) p)) copies)
        bsrc (slurp board)
        bd (defn-lines bsrc)
        cd (if copy (defn-lines (slurp copy)) {})
        runs (distinct (map second (re-seq #"\(s?row \"([^\"]+)\"" bsrc)))
        rows (distinct (concat runs (filter (fn [n] (contains? bd n)) (keys cd))))
        unequal (filterv (fn [n] (or (nil? (get bd n)) (not= (get bd n) (get cd n)))) rows)
        show (fn [tag xs] (doseq [x (take 20 xs)] (println tag (pr-str x))))
        red? (or (empty? defs) (seq absent) (seq refused) (seq misses) (> nlines 400)
                 (not= reqs ["clojure.string" "vs.cost.axioms"]) (nil? copy) (seq unequal))]
    (when (empty? defs) (println "NONE no definition record under" (pr-str root) "(a root it cannot read lists none)"))
    (show "ABSENT" (map first absent))
    (show "REFUSED" refused)
    (show "CALLEE" misses)
    (when (> nlines 400) (println "CHECKER" checker nlines "lines, over 400"))
    (when (not= reqs ["clojure.string" "vs.cost.axioms"]) (println "CHECKER requires" (pr-str reqs)))
    (when (nil? copy) (println "BOARD no copy at" (pr-str copies)))
    (show "BOARD" unequal)
    (println (str "CHECK-COST-CERTS: records " (count rs) " · definitions " (count defs) " · skipped kernel " (nkind :kernel) " closure " (nkind :closure) " statement " (nkind :statement) " · certified " (- (count defs) (count absent))
                  " · absent " (count absent) " · refused " (count refused) " · callee " (count misses)
                  " · board rows " (- (count rows) (count unequal)) "/" (count rows) " in " (or copy "-")
                  " · check.vs " nlines " lines"))
    (println (if red? "RESULT: RED" "RESULT: GREEN"))
    (if red? 1 0)))

(System/exit (try (run (vec *command-line-args*))
                  (catch :default e (println "CHECK-COST-CERTS: error" (str e)) (println "RESULT: RED") 1)))
