(ns vs.main.cut
  "THE CUT: which files of a program each of several compile sessions takes on a first launch.

   A session compiles a file after the files it requires, so the files a session may take are closed under requires. There are
   such sets, one a session, and a last part, the rest, that needs more than one of them: each session compiles its own set,
   then the first is given what the rest reaches of the others' (vs.main.plan, as an edited file is) and compiles the rest. A
   file two sets need is compiled by both.

   The choice asks only what is known before anything is compiled: the load order, what each file requires, whose macros it
   uses, how long its text is. MEASURED (2026-12-28, usermanager, 108 files, one session's own time a file): a text's length
   and the time go together with r = 0.73. A session without a file that one of its files requires compiles
   it all the same, and otherwise: MEASURED the same day, next.jdbc.sql without next.jdbc, seven of its functions' types said
   `:no-summary`. So the sets are closed under what the files require, not under what was seen to be used, and run.vs
   cut-harvest! takes no session's records that name a definition of a file it had not."
  (:require [clojure.string :as str]))

(defn- weight "how long the texts of files are together" [size fs] (reduce (fn [n f] (+ n (get size f 0))) 0 fs))

(defn closures
  "file -> itself and every file it requires, over files in load order (requires: file -> [file …]). A file may require one
   that is loaded after it: MEASURED (2026-12-28), next.jdbc.sql's types are those of next.jdbc's functions though it is
   loaded first, and are `:no-summary` in a session that next.jdbc never enters"
  [files requires]
  (loop [m (into {} (map (fn [f] [f #{f}]) files))]
    (let [n (reduce (fn [m f] (assoc m f (reduce (fn [s q] (into s (get m q #{}))) (get m f) (get requires f)))) m files)]
      (if (= n m) m (recur n)))))

(defn- tops "the files that those of rest require and no other such file requires" [files requires all rest]
  (let [asked (into #{} (remove rest) (mapcat (fn [f] (get requires f)) rest))]
    (filterv (fn [f] (and (contains? asked f) (not-any? (fn [q] (and (not= q f) (contains? (get all q) f))) asked))) files)))

(defn- longest-first [all size fs] (vec (sort-by (fn [f] [(- (weight size (get all f))) f]) fs)))

(defn- long-of "how long session i of the sets takes: every one but the first starts later and hands its records over" [size late sets i]
  (+ (if (= i 0) 0 late) (weight size (nth sets i))))

(defn- dealt
  "n sets for one choice of rest: what rest uses the macros of is the first session's (a macro runs where it was compiled;
   given to another session, everything it reaches is built again there), then the longest closure first, each to the set that
   is then the shortest; of two alike, the one it adds least to"
  [n files requires macros all size late rest]
  (let [start (into #{} (remove rest) (mapcat (fn [f] (mapcat all (macros f))) rest))
        sets (reduce (fn [sets t]
                       (let [c (get all t)
                             i (second (first (sort (map (fn [i] (let [s (update sets i into c)] [[(long-of size late s i) (weight size (remove (nth sets i) c))] i])) (range n)))))]
                         (update sets i into c)))
                     (into [start] (repeat (dec n) #{}))
                     (longest-first all size (remove start (tops files requires all rest))))
        taken (reduce into rest sets)]
    (update sets 0 into (remove taken files))))

(defn cut
  "files: in load order, the program last. requires: file -> the files it requires; macros: a function of a file, those of
   them whose macros its text uses. size: file -> its text's length. late: what a session besides the first costs beside its
   compile (its start, the writing of its records), as a length of text. -> for n sessions {:first [file …] :others [[file …] …]
   :rest [file …] :length the longest way through}, each in load order; nil where no cut is shorter than one session by late"
  [n files requires macros size late]
  (when (and (> n 1) (> (count files) n))
    (let [all (closures files requires)
          best (loop [rest #{(peek files)} best nil k 0]
                 (let [sets (dealt n files requires macros all size late rest)
                       longs (mapv (fn [i] (long-of size late sets i)) (range n))
                       most (reduce max longs)
                       len (+ most (weight size rest))
                       best (if (and (every? seq sets) (or (nil? best) (< len (:length best)))) {:sets sets :rest rest :length len} best)
                       longer (nth sets (first (filter (fn [i] (= most (nth longs i))) (range n))))
                       next (filterv (fn [f] (contains? longer f)) (tops files requires all rest))]
                   (if (or (empty? next) (= k 60))
                     best
                     (recur (conj rest (first (longest-first all size next))) best (inc k)))))
          in-order (fn [s] (filterv (fn [f] (contains? s f)) files))]
      (when (and best (< (+ late (:length best)) (weight size files)))
        {:first (in-order (first (:sets best))) :others (mapv in-order (rest (:sets best))) :rest (in-order (:rest best)) :length (:length best)}))))

(defn sessions
  "how many sessions a first launch may use: three, two or one. cores: the machine's; free-mb: the memory it has left, or nil
   where that is not known. One core is left for the objects and the front, and 2,500 MB for them and the program; a session
   takes 1,000 MB. MEASURED (2026-12-28, usermanager): of the free memory at the start two sessions took up to 1,642 MB, three 2,597"
  [cores free-mb]
  (max 1 (min 3 (dec cores) (if free-mb (quot (- free-mb 2500) 1000) 1))))

(defn- words [t] (remove (fn [w] (= w "")) (str/split (or t "") #"[\s.]+")))

(defn mac-free-mb
  "MB a Mac has left, from what vm_stat prints (host_statistics64's counts): the pages free, inactive and speculative, which
   macOS gives a program that asks; nil when the text is none of its. Not run on a Mac yet (2026-12-28)"
  [t]
  (let [ls (str/split-lines (or t ""))
        page (some (fn [l] (second (re-find #"page size of ([0-9]+) bytes" l))) ls)
        pages (keep (fn [k] (some (fn [l] (when (str/starts-with? l k) (parse-long (last (words l))))) ls)) ["Pages free:" "Pages inactive:" "Pages speculative:"])]
    (when (and page (= 3 (count pages))) (quot (* (parse-long page) (reduce + pages)) 1048576))))

(defn cores
  "how many cores the programs of this launch may use: the machine's (online: what getconf says, or nil), less where a control
   group above them is given less time (a container's limit). read: a file's text, or nil"
  [online read]
  (let [up (fn [p] (take-while some? (iterate (fn [p] (when-not (= p "") (.slice p 0 (max 0 (.lastIndexOf p "/"))))) (if (= p "/") "" p))))
        of (fn [quota period] (let [q (when quota (parse-long quota)) p (when period (parse-long period))] (when (and q p (pos? q) (pos? p)) (max 1 (quot (+ q (dec p)) p)))))
        limits (mapcat (fn [l]
                         (let [[_ kind p] (str/split l #":" 3)]
                           (cond (nil? p) nil
                                 (= kind "") (keep (fn [p] (let [[q n] (words (read (str "/sys/fs/cgroup" p "/cpu.max")))] (when (not= q "max") (of q n)))) (up p))
                                 (some (fn [k] (= k "cpu")) (str/split kind #","))
                                 (keep (fn [p] (let [d (str "/sys/fs/cgroup/cpu" p)] (of (first (words (read (str d "/cpu.cfs_quota_us")))) (first (words (read (str d "/cpu.cfs_period_us"))))))) (up p)))))
                       (str/split-lines (or (read "/proc/self/cgroup") "")))]
    (reduce min (or online 1) limits)))
