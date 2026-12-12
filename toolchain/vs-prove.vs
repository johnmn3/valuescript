(ns vs-prove
  "vs-prove — `vs prove`'s program (docs/type-system/U6-vsm-model.md §2.5, §3): VsM's theorems, checked by the .vs
   kernel (vs.vsm.kernel) in this process. No foreign program runs here; the Lean re-check is `vs recheck`.
     vs prove            builds the checked environment (vs.vsm.theorems/env: every declaration goes through the
                         kernel's add-decl), then reads each theorem of PLAN §6's five groups: stated or not, and the
                         axioms it rests on. One line a theorem, then
                           VSM-PROVE: declarations <n> groups 5 proved <g> theorems <t> stated <s> proved <p> other-axioms <names | none>
                         Exit 0 iff every group is proved: each theorem stated, accepted, resting on no axiom.
                         Before it, what the typing judgment the theorems quantify over has a rule for:
                           VSM-COVERAGE: hastype-rules <n> e-forms <k>/<E's constructors> ops <m>/<VsM.Op's>
                         A theorem over HasType is exactly as strong as HasType's rules.
     vs prove --diff <rows.edn>
                         the differential check (§2.6) over the rows in the file (a vector of row maps, read as data:
                         :form rows and :def rows). Their fns must be compiled, and a program holds only what it links
                         (no eval), so this writes a program that links vs.vsm.check and every namespace a :def row
                         names, with each :form row's fn compiled beside its quoted form (vs.vsm.check/driver-source),
                         under <cache home>/vs/prove/<its sha256>/, and runs it with `<tree>/bin/vs run`. It prints a
                         line per model bug and cost bug, then
                           VSM-DIFF: rows <n> agree <a> throws <t> no-claim <c> model-bug <m> cost-bug <k> resource <r>
                         and exits 0 iff the check passes. An eve.* :def row is refused: the front links eve.* only
                         into a program under src/, test/ or eve's own tree (compose.vs eve-internal-requirer?), so
                         such a row belongs in a test.
     vs prove --census [<ns> …]
                         what the translator does with the recorded definitions of the namespaces named (every
                         namespace under records/ when none is): one line,
                           VSM-CENSUS: ops <VsM.Op's> ruled <with a rule> defs <n> translated <t> refused <r> <reason> <k> …
                         Run from the tree: the translator reads records/ and the sources they name relative to it.
   Run by the front (`vs prove …`) on the native launcher, the bridge on: its first word the tree, then the words above.
   Exit 0 proved (--diff: the check passes; --census: the census ran) · 1 not every group is proved, the environment
   was refused (named), the check failed, or the census could not read records/ · 2 usage."
  (:require [clojure.string :as str]
            [vs.base.crypto :as crypto]
            [vs.host :as h]
            [vs.main.fs :as fs]
            [vs.vsm.check :as chk]
            [vs.vsm.theorems :as thms]
            [vs.vsm.typing :as typing]))

(defn- usage! []
  (binding [*out* *err*] (println "usage: vs prove [--diff <rows.edn> | --census [<ns> …]]"))
  2)

(defn- prove []
  (let [t0 (System/currentTimeMillis)
        env (thms/env)
        r (thms/report env)]
    (doseq [g (:groups r) t (:theorems g)]
      (println (str "group " (:group g) " (" (:title g) ") " (:name t) ": "
                    (cond (not (:stated? t)) "not stated"
                          (:proved? t) "proved"
                          :else (str "rests on " (str/join " " (:axioms t)))))))
    (println (typing/coverage-line (typing/coverage env)))
    (println (str "VSM-PROVE: declarations " (:declarations r) " groups " (count (:groups r)) " proved " (:groups-proved r)
                  " theorems " (count (thms/theorem-names)) " stated " (:stated r) " proved " (:proved r)
                  " other-axioms " (if (empty? (:other (:axioms r))) "none" (str/join "," (:other (:axioms r))))))
    (binding [*out* *err*] (println (str "prove: " (- (System/currentTimeMillis) t0) " ms")))
    (if (= (:groups-proved r) (count (:groups r))) 0 1)))

(defn- errln [& parts] (binding [*out* *err*] (println (apply str "prove: " parts))))

(defn- cache-home [] (or (System/getenv "XDG_CACHE_HOME") (str (or (System/getenv "HOME") "") "/.cache")))

(defn- absolute
  "path as written, or under the caller's directory (PWD) when relative"
  [path]
  (if (str/starts-with? path "/") path (str (or (System/getenv "PWD") ".") "/" path)))

(defn- diff
  "`--diff <rows.edn>`: the rows' program written and run; its exit code"
  [root path]
  (let [path (absolute path)
        text (fs/read-text path)
        _ (when (nil? text) (throw (ex-info (str "no rows file " path) {})))
        rows (read-string text)
        _ (when-not (and (vector? rows) (every? map? rows))
            (throw (ex-info (str path " is not a vector of row maps") {})))
        eve (filterv (fn [n] (or (= n "eve") (str/starts-with? n "eve."))) (chk/row-namespaces rows))
        _ (when (seq eve)
            (throw (ex-info (str "the rows name eve.* definitions (" (str/join " " eve) "): the front links eve.* only into "
                                 "a program under src/, test/ or eve's tree, so these rows belong in a test") {})))
        src (chk/driver-source rows)
        dir (str (cache-home) "/vs/prove/" (subs (crypto/sha256-hex src) 0 16))
        driver (str dir "/vsm_diff_driver.vs")]
    (when-not (and (fs/mkdirs dir) (fs/write-file driver src))
      (throw (ex-info (str "cannot write " driver) {})))
    (errln "diff: " (count rows) " rows, the program " driver)
    (:exit (h/proc-run [(str root "/bin/vs") "run" driver] {:in :inherit :out :inherit :err :inherit}))))

(defn- dir-name
  "a name as a directory of records/ (vs.vsm.translate's record-dir-name): every character outside [a-z0-9._-] is %xx"
  [nm]
  (apply str (map (fn [ch]
                    (let [c (int ch)]
                      (if (or (<= 97 c 122) (<= 48 c 57) (= c 46) (= c 95) (= c 45))
                        (str ch)
                        (str "%" (nth "0123456789abcdef" (quot c 16)) (nth "0123456789abcdef" (rem c 16))))))
                  nm)))

(defn- record-names
  "the names (\"ns/name\") of the records of the namespace directories nss under records/"
  [nss]
  (vec (for [nd nss
             dd (sort (or (fs/list-names (str "records/" nd)) []))
             :let [t (fs/read-text (str "records/" nd "/" dd "/record"))
                   l (when (some? t) (some (fn [l] (when (str/starts-with? l "name ") l)) (str/split-lines t)))]
             :when (some? l)]
         (subs l 5))))

(defn- census [nss]
  (when-not (fs/directory? (absolute "records"))
    (throw (ex-info "no records/ here: run `vs prove --census` from the tree" {})))
  (let [t0 (System/currentTimeMillis)
        dirs (if (empty? nss) (vec (sort (fs/list-names "records"))) (mapv dir-name nss))
        names (record-names dirs)
        c (chk/census names)]
    (println (chk/census-line c))
    (errln "census: " (count dirs) " namespaces, " (- (System/currentTimeMillis) t0) " ms")
    0))

(defn- run [args]
  (let [[root & words] args
        go (fn [f] (try (f) (catch :default e (errln (ex-message e)) 1)))]
    (cond
      (empty? words) (go prove)
      (and (= "--diff" (first words)) (= 2 (count words))) (go (fn [] (diff root (second words))))
      (= "--census" (first words)) (go (fn [] (census (vec (rest words)))))
      :else (usage!))))

(System/exit (run (vec *command-line-args*)))
