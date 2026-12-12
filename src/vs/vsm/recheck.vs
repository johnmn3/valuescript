(ns vs.vsm.recheck
  "vs.vsm.recheck — THE ONE FOREIGN STEP of VsM (docs/type-system/U6-vsm-model.md §2.7): the pins of the foreign
   checkers, their fetch into the cache home, and their runs. John, 2026-12-11: 'I'm okay with using lean and foreign
   bits for that check step. But otherwise all of our stuff is built in VS.' So git, curl, unzip, sha256sum, lake and
   lean, and with --ansatz find, javac and clojure, run here and on no other VS path, and this is the only VsM namespace that spawns a process
   (test/vs/vsm_vendor_test.vs only-the-recheck-spawns).

   THE PINS — toolchain/recheck.pin, written by `vs recheck pin`, never by hand:
     lean <tag> <the tag's commit>
     lean-archive <host> <sha256>          one a host: linux · linux_aarch64 · darwin · darwin_aarch64
     lean-replay <ansatz commit> <dir>     the Lake project that is built: replikativ/ansatz's tools/lean-replay
     lean4export <rev>                     the rev that project's lake-manifest.json pins
   The tag is read from <dir>/lean-toolchain and the rev from <dir>/lake-manifest.json at the pinned commit, so the
   pin states what that commit already fixes. The archive is Lean's release .zip: MEASURED 2026-12-11, the .tar.zst
   needs zstd, which this box does not have, and unzip is there.

   THE CACHE — <cache home>/vs/recheck/<ansatz commit>/: the archive, the unpacked toolchain lean-<version>-<host>/,
   and ansatz/ (a checkout of the pinned commit holding <dir>; with --ansatz also ansatz-paths and classes/, its Java
   kernel compiled). Nothing is written into the source tree.

   ANSATZ'S KERNEL (--ansatz) — the second, optional re-check: replikativ/ansatz's own Java TypeChecker over the same
   export, by ansatz.export.replay/replay-file under the host's Clojure CLI (ansatz-build!, ansatz-replay!)."
  (:require [clojure.string :as str]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def pin-file "toolchain/recheck.pin")
(def ansatz-url "https://github.com/replikativ/ansatz")
(def lean-url "https://github.com/leanprover/lean4")
(def replay-dir "tools/lean-replay")
(def hosts ["linux" "linux_aarch64" "darwin" "darwin_aarch64"])

(defn- fail! [& parts] (throw (ex-info (str "recheck: " (apply str parts)) {:vsm/recheck true})))

;; ── the pin file ─────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- words [l] (vec (remove str/blank? (str/split (str/trim l) #"\s+"))))

(defn parse-pin
  "the pins a recheck.pin's text holds: {:lean {:tag :commit} :archives {host sha256} :lean-replay {:commit :dir}
   :lean4export rev}"
  [text]
  (reduce (fn [m l]
            (let [ws (words l)]
              (case (first ws)
                "lean" (assoc m :lean {:tag (nth ws 1 nil) :commit (nth ws 2 nil)})
                "lean-archive" (assoc-in m [:archives (nth ws 1 nil)] (nth ws 2 nil))
                "lean-replay" (assoc m :lean-replay {:commit (nth ws 1 nil) :dir (nth ws 2 nil)})
                "lean4export" (assoc m :lean4export (nth ws 1 nil))
                m)))
          {:archives {}}
          (str/split-lines text)))

(defn pin-text
  "a recheck.pin's text for the pins m (parse-pin's shape)"
  [m]
  (str "# toolchain/recheck.pin — the foreign checkers `vs recheck` fetches and runs (src/vs/vsm/recheck.vs; written by\n"
       "# `vs recheck pin`, never by hand). docs/type-system/U6-vsm-model.md §2.7.\n"
       "lean " (:tag (:lean m)) " " (:commit (:lean m)) "\n"
       (apply str (map (fn [hn] (str "lean-archive " hn " " (get (:archives m) hn) "\n"))
                       (filter (fn [hn] (some? (get (:archives m) hn))) hosts)))
       "lean-replay " (:commit (:lean-replay m)) " " (:dir (:lean-replay m)) "\n"
       "lean4export " (:lean4export m) "\n"))

(defn- hex? [s n] (and (string? s) (= n (count s)) (some? (re-matches #"[0-9a-f]+" s))))

(defn check-pin!
  "m, when it names every pin in full; else a refusal naming the first that is missing"
  [m]
  (when-not (and (string? (:tag (:lean m))) (str/starts-with? (:tag (:lean m)) "v")) (fail! "the pin names no lean tag"))
  (when-not (hex? (:commit (:lean m)) 40) (fail! "the pin's lean commit is not 40 hex digits"))
  (when-not (hex? (:commit (:lean-replay m)) 40) (fail! "the pin's lean-replay commit is not 40 hex digits"))
  (when-not (string? (:dir (:lean-replay m))) (fail! "the pin names no lean-replay directory"))
  (when-not (hex? (:lean4export m) 40) (fail! "the pin's lean4export rev is not 40 hex digits"))
  (doseq [[hn sha] (:archives m)]
    (when-not (hex? sha 64) (fail! "the pin's lean-archive " hn " is not a sha256")))
  m)

(defn read-pin
  "the pins of <root>/toolchain/recheck.pin, checked"
  [root]
  (let [p (str root "/" pin-file)
        t (fs/read-text p)]
    (when (nil? t) (fail! "no pin file " p " (`vs recheck pin <ansatz commit>` writes it)"))
    (check-pin! (parse-pin t))))

;; ── processes ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- sh
  "argv run to its end, its output captured: {:exit :out :err}"
  ([argv] (sh argv {}))
  ([argv opts] (h/proc-run argv (merge {:in :null :out :capture :err :capture} opts))))

(defn- step!
  "argv run to its end; a non-zero exit is a refusal that names the step and carries what it printed"
  ([what argv] (step! what argv {}))
  ([what argv opts]
   (let [r (sh argv opts)]
     (when-not (= 0 (:exit r))
       (fail! what " failed (exit " (:exit r) "): " (str/join " " argv) "\n" (:out r) (:err r)))
     r)))

(defn- note! [& parts] (binding [*out* *err*] (println (apply str "recheck: " parts))))

(defn host-name
  "this machine as Lean's release names it: linux · linux_aarch64 · darwin · darwin_aarch64"
  []
  (let [s (str/trim (str (:out (step! "uname" ["uname" "-s"]))))
        m (str/trim (str (:out (step! "uname" ["uname" "-m"]))))
        os (case s "Linux" "linux" "Darwin" "darwin" (fail! "no Lean release is pinned for the system " s))]
    (if (contains? #{"aarch64" "arm64"} m) (str os "_aarch64") os)))

(defn cache-dir
  "<cache home>/vs/recheck/<ansatz commit>. The cache home is the caller's to read (XDG_CACHE_HOME, else ~/.cache):
   a namespace named vs.* is given no host interop by the analyzer (java-lowering?), so this one reads no environment."
  [cache-home commit]
  (str cache-home "/vs/recheck/" commit))

(defn- version-of [tag] (subs tag 1))

(defn archive-name [tag hn] (str "lean-" (version-of tag) "-" hn ".zip"))

(defn archive-url [tag hn] (str lean-url "/releases/download/" tag "/" (archive-name tag hn)))

(defn- sha256-of
  "the sha256 of the file at p, by the host's own tool: an archive is past what one wasm memory holds (MEASURED
   2026-12-11: 896,280,645 bytes for linux), so vs.toolchain.sha256, which hashes a value in memory, is not used"
  [p]
  (let [r (sh ["sha256sum" p])
        r (if (= 0 (:exit r)) r (sh ["shasum" "-a" "256" p]))]
    (when-not (= 0 (:exit r)) (fail! "neither sha256sum nor shasum hashed " p))
    (first (words (str (:out r))))))

(defn- download!
  "the archive of host hn at <dir>/<name>, fetched when it is not there; its path"
  [dir tag hn]
  (let [p (str dir "/" (archive-name tag hn))]
    (when-not (fs/file? p)
      (note! "fetching " (archive-url tag hn))
      (step! "the archive's download" ["curl" "-fsSL" "-o" (str p ".part") (archive-url tag hn)])
      (when-not (fs/rename (str p ".part") p) (fail! "cannot move the download to " p)))
    p))

;; ── ansatz's Lean tool, by commit ────────────────────────────────────────────────────────────────────────────────────

(defn- ansatz-checkout!
  "<dir>/ansatz holding `paths` of replikativ/ansatz at `commit` (a shallow fetch of that one commit); its path"
  [dir commit paths]
  (let [a (str dir "/ansatz")]
    (when-not (fs/directory? (str a "/.git"))
      (fs/mkdirs a)
      (step! "git init" ["git" "init" "-q" a])
      (step! "git remote add" ["git" "-C" a "remote" "add" "origin" ansatz-url]))
    (when-not (= commit (str/trim (str (:out (sh ["git" "-C" a "rev-parse" "-q" "--verify" "FETCH_HEAD"])))))
      (note! "fetching " ansatz-url " at " commit)
      (step! "the fetch of ansatz" ["git" "-C" a "fetch" "-q" "--depth" "1" "origin" commit]))
    (let [got (str/trim (str (:out (step! "git rev-parse" ["git" "-C" a "rev-parse" "FETCH_HEAD"]))))]
      (when-not (= got commit) (fail! "ansatz fetched at " got ", the pin names " commit)))
    (step! "the checkout of ansatz" (into ["git" "-C" a "checkout" "-q" "FETCH_HEAD" "--"] paths))
    a))

;; ── `vs recheck pin` ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn make-pin!
  "the pins for ansatz at `commit`, computed: the Lean tag its tools/lean-replay/lean-toolchain names and that tag's
   commit, the lean4export rev its lake-manifest.json pins, and the sha256 of the Lean release archive of each host
   of `for-hosts` (each downloaded into the cache). Written to <root>/toolchain/recheck.pin; answers the pins."
  [root cache-home commit for-hosts]
  (when-not (hex? commit 40) (fail! "pin: an ansatz commit is 40 hex digits, not " (pr-str commit)))
  (let [dir (cache-dir cache-home commit)
        _ (fs/mkdirs dir)
        a (ansatz-checkout! dir commit [replay-dir])
        tc (str/trim (str (fs/read-text (str a "/" replay-dir "/lean-toolchain"))))
        tag (let [i (str/index-of tc ":")] (when (some? i) (subs tc (inc i))))
        _ (when-not (and (string? tag) (str/starts-with? tag "v")) (fail! "pin: lean-toolchain reads " (pr-str tc)))
        manifest (str (fs/read-text (str a "/" replay-dir "/lake-manifest.json")))
        rev (second (re-find #"\"rev\":\s*\"([0-9a-f]{40})\"" manifest))
        _ (when (nil? rev) (fail! "pin: lake-manifest.json pins no rev"))
        _ (when-not (str/includes? manifest "\"name\": \"lean4export\"") (fail! "pin: lake-manifest.json pins no lean4export"))
        refs (str (:out (step! "git ls-remote" ["git" "ls-remote" lean-url (str "refs/tags/" tag) (str "refs/tags/" tag "^{}")])))
        ;; an annotated tag lists its commit on the peeled line; a plain tag has one line
        lines (remove str/blank? (str/split-lines refs))
        peeled (first (filter (fn [l] (str/ends-with? l "^{}")) lines))
        lean-commit (first (words (or peeled (first lines) "")))
        _ (when-not (hex? lean-commit 40) (fail! "pin: no tag " tag " at " lean-url))
        archives (into {} (map (fn [hn] [hn (sha256-of (download! dir tag hn))]) for-hosts))
        m (check-pin! {:lean {:tag tag :commit lean-commit}
                       :archives archives
                       :lean-replay {:commit commit :dir replay-dir}
                       :lean4export rev})]
    (when-not (fs/write-file (str root "/" pin-file) (pin-text m)) (fail! "cannot write " root "/" pin-file))
    m))

;; ── the fetch ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn fetch!
  "the pinned Lean toolchain for this host, its archive's sha256 checked, unpacked in the cache, and ansatz's
   tools/lean-replay built against it by lake (which fetches lean4export at its pinned rev). Answers {:dir the cache
   directory :lean <toolchain>/bin :replay the built lean-replay :host}. Each part is kept: a second call fetches
   and builds nothing."
  [pin cache-home]
  (let [commit (:commit (:lean-replay pin))
        tag (:tag (:lean pin))
        dir (cache-dir cache-home commit)
        _ (fs/mkdirs dir)
        hn (host-name)
        want (get (:archives pin) hn)
        _ (when (nil? want) (fail! "the pin holds no lean-archive line for this host, " hn))
        home (str dir "/lean-" (version-of tag) "-" hn)
        bin (str home "/bin")]
    (when-not (fs/file? (str bin "/lean"))
      (let [z (download! dir tag hn)
            got (sha256-of z)]
        (when-not (= got want)
          (fs/unlink z)
          (fail! "the archive " (archive-name tag hn) " hashes " got ", the pin names " want " (removed)"))
        (note! "unpacking " z)
        (step! "the unpack" ["unzip" "-q" "-o" z "-d" dir])
        (when-not (fs/file? (str bin "/lean")) (fail! "the archive unpacked without " bin "/lean"))))
    (let [a (ansatz-checkout! dir commit [(:dir (:lean-replay pin))])
          proj (str a "/" (:dir (:lean-replay pin)))
          manifest (str (fs/read-text (str proj "/lake-manifest.json")))
          exe (str proj "/.lake/build/bin/lean-replay")]
      (when-not (str/includes? manifest (:lean4export pin))
        (fail! "lake-manifest.json at the pinned commit does not pin lean4export " (:lean4export pin)))
      (when-not (fs/file? exe)
        (note! "building " proj " (lake build)")
        ;; lake finds the lean beside it; git, which it runs to fetch lean4export, is the host's
        (step! "lake build" [(str bin "/lake") "build"] {:cwd proj})
        (when-not (fs/file? exe) (fail! "lake build left no " exe)))
      {:dir dir :lean bin :replay exe :host hn})))

;; ── Lean's kernel ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn lean-replay!
  "Lean's kernel over the lean4export file at `export` (an absolute path): {:exit n :accepted n' | nil :out text}.
   lean-replay prints `Accepted <n> declarations.` and exits 0 when Lean's kernel took every declaration."
  [fetched export]
  (let [r (sh [(:replay fetched) export])
        out (str (:out r) (:err r))
        n (second (re-find #"Accepted (\d+) declarations\." out))]
    {:exit (:exit r) :accepted (when (some? n) (parse-long n)) :out out}))

;; ── ansatz's kernel (`vs recheck --ansatz`) ──────────────────────────────────────────────────────────────────────────

(def ansatz-paths
  "what of the pinned commit ansatz's own kernel runs from: its Clojure sources, its Java kernel, its resources and
   deps.edn"
  ["src" "src-java" "resources" "deps.edn"])

(defn ansatz-build!
  "replikativ/ansatz at the pinned commit with its Java kernel compiled into <checkout>/classes, which deps.edn's
   :paths name; the checkout's path. javac is the JDK's, run as build.clj's `javac` task runs it (-source 11 -target
   11), against `clojure -Spath`: deps.edn's dependencies, from Maven Central and Clojars. build.clj's :build alias is
   not used, since it also names a git dependency that would be fetched from a second repository. The resolution
   downloads one file at a time (-Sthreads 1): MEASURED 2026-12-11, Maven Central answered the parallel default 429
   Too Many Requests twice, and the serial resolution fetched all 71 files in 7.6 s. Kept: a second call compiles
   nothing. java and clojure are the host's, as git and curl are."
  [fetched commit]
  (let [a (ansatz-checkout! (:dir fetched) commit (into [replay-dir] ansatz-paths))
        stamp (str a "/classes/.vs-built")]
    (when-not (= commit (str/trim (str (fs/read-text stamp))))
      (let [cp (str/trim (str (:out (step! "clojure -Spath" ["clojure" "-Sthreads" "1" "-Spath"] {:cwd a}))))
            srcs (vec (remove str/blank? (str/split-lines (str (:out (step! "the Java sources"
                                                                            ["find" "src-java" "-name" "*.java"]
                                                                            {:cwd a}))))))
            args (str a "/javac.args")]
        (note! "compiling ansatz's Java kernel, " (count srcs) " files")
        (fs/mkdirs (str a "/classes"))
        (when-not (fs/write-file args (str (str/join "\n" srcs) "\n")) (fail! "cannot write " args))
        (step! "javac" ["javac" "-source" "11" "-target" "11" "-d" "classes" "-cp" cp (str "@" args)] {:cwd a})
        (when-not (fs/write-file stamp commit) (fail! "cannot write " stamp))))
    a))

(defn ansatz-replay!
  "ansatz's kernel (ansatz.export.replay/replay-file, its Java TypeChecker) over the lean4export file at `export`, run
   in the checkout `a` by the Clojure CLI: {:exit n :ok n :errors n :total n | nil :out text}. The replay prints its
   own `Done: {…}`; the counts are read from the line the form prints after it, and the exit is 0 iff no declaration
   was refused and at least one was taken"
  [a export]
  (let [form (str "(require 'ansatz.export.replay)"
                  "(let [s (:stats (ansatz.export.replay/replay-file " (pr-str export) "))]"
                  "(println \"ANSATZ-STATS\" (:ok s) (:errors s) (:total s))"
                  "(shutdown-agents)"
                  "(System/exit (if (and (zero? (:errors s)) (pos? (:ok s))) 0 1)))")
        r (sh ["clojure" "-Sthreads" "1" "-M" "-e" form] {:cwd a})
        out (str (:out r) (:err r))
        m (re-find #"ANSATZ-STATS (\d+) (\d+) (\d+)" out)]
    {:exit (:exit r)
     :ok (when (some? m) (parse-long (nth m 1)))
     :errors (when (some? m) (parse-long (nth m 2)))
     :total (when (some? m) (parse-long (nth m 3)))
     :out out}))
