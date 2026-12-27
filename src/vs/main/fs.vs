;; fs.vs — the file system and paths of the `vs` command's composition (ns vs.main.fs), BUILD-CUTOVER §5a group 2.
;;
;; The program runtime's WASI arms read directly (vs/docs/abi.md §A program's files: `wasi/path-filestat`,
;; `wasi/path-read`, `wasi/path-readdir`), so a program that requires this namespace composes no Java prelude
;; (java.io.File's shim and vs.interop are not compiled in front of it). A path resolves in the program's first
;; preopened directory, a leading `/` stripped: the `vs` front is run with `/` preopened at `/`, so an absolute host
;; path is itself. Paths are bash's, computed lexically: `cd d && pwd` (the logical path: `.` and `..` folded, no
;; symlink resolved), `dirname`, `basename`, `${d%/}`.
;; A user namespace (Clojure's model); paths are read by byte through the host methods.

(ns vs.main.fs
  "Files and paths for the `vs` front's composition: the WASI arms and bash's path arithmetic, in ValueScript."
  (:require [clojure.string :as str]))

;; ── the WASI arms ────────────────────────────────────────────────────────────────────────────────────────────────────

(defn file-type
  "The WASI filetype of the file at `p`, symlinks followed — 3 a directory, 4 a regular file — or nil when it cannot
   be read (absent, outside the preopen). The arm answers the 64-byte filestat or the errno, a number; the filestat
   is a byte value, not a `string?` (MEASURED: (string? (wasi/path-filestat \"/\")) is false), read through
   .charCodeAt."
  [p]
  (let [r (wasi/path-filestat p)]
    (when-not (number? r) (.charCodeAt r 16))))

(defn file?
  "bash `[ -f p ]`: a regular file (symlinks followed)."
  [p]
  (= 4 (file-type p)))

(defn directory?
  "bash `[ -d p ]`: a directory (symlinks followed)."
  [p]
  (= 3 (file-type p)))

(defn read-text
  "The bytes of the file at `p` as a string, or nil when it cannot be read (the arm answers the errno, a number)."
  [p]
  (let [r (wasi/path-read p)]
    (when-not (number? r) r)))

;; A u64 field as the i64 of its bits, built by shift (no overflow check): below 2^63 the same number the sum read, at or
;; above it the negative twin. MEASURED before (2026-11-30, wasmtime 45.0.1, the leg's `vs run` and `vs test`):
;; wasmtime's WASI answers a hashed inode (bytes 8–15 of README.md's filestat: 103 229 187 202 105 35 254 153, the
;; top byte 153 >= 128), and (+ (* v 256) b) threw `integer overflow` in stat-sig, so b/file-sha threw on that leg.
(defn- u64 [s k]
  (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (bit-or (bit-shift-left v 8) (.charCodeAt s (+ k j)))))))

;; The same u64 field as its unsigned decimal, the digits `stat -c %i` and mesh.c's %llu print: a stat signature is a key
;; string, so the negative twin above must not reach it. MEASURED before (2026-11-30 4:55 PM ET, wasmtime 45.0.1, the leg's
;; `vs run` of fs/stat-sig): wasmtime's WASI answers dev 1 and a hashed 64-bit inode (README.md 1:-4182734679104603569:7877:…,
;; bin/vs 1:-8794490173042528422:…), so the kept line read `1:-4182…` and run_cache_key_test's line-format case failed on the
;; leg (33/1) while the native front, whose inodes are the host's and small, passed. Split at 2^32 so no step leaves the
;; i64: hi = bytes 4–7, lo = bytes 0–3, u = hi·2^32 + lo; u/10 = (hi quot 10)·2^32 + ((hi rem 10)·2^32 + lo) quot 10.
(defn- u32-at [s k]
  (loop [j 3 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

(defn- u64-dec [s k]
  (let [hi (u32-at s (+ k 4)) lo (u32-at s k)]
    (if (< hi 2147483648)
      (str (+ (* hi 4294967296) lo))
      (let [t (+ (* (rem hi 10) 4294967296) lo)]
        (str (+ (* (quot hi 10) 4294967296) (quot t 10)) (rem t 10))))))

(defn- dirents
  "[names last-cookie] of one fd_readdir buffer (24-byte header: d_next u64 · d_ino u64 · d_namlen u32 · d_type u8,
   then the name)."
  [buf]
  (let [n (.-length buf)]
    (loop [k 0 out [] cookie nil]
      (if (> (+ k 24) n)
        [out cookie]
        (let [nl (+ (.charCodeAt buf (+ k 16)) (* 256 (.charCodeAt buf (+ k 17))))]
          (if (> (+ k 24 nl) n)
            [out cookie]
            (recur (+ k 24 nl) (conj out (.slice buf (+ k 24) (+ k 24 nl))) (u64 buf k))))))))

(defn- dirents-typed
  "[[name type] …] and the last cookie of one fd_readdir buffer, as dirents: type the dirent's d_type byte (WASI's
   filetype: 3 a directory, 4 a regular file, 7 a symbolic link, 0 unknown)."
  [buf]
  (let [n (.-length buf)]
    (loop [k 0 out [] cookie nil]
      (if (> (+ k 24) n)
        [out cookie]
        (let [nl (+ (.charCodeAt buf (+ k 16)) (* 256 (.charCodeAt buf (+ k 17))))]
          (if (> (+ k 24 nl) n)
            [out cookie]
            (recur (+ k 24 nl) (conj out [(.slice buf (+ k 24) (+ k 24 nl)) (.charCodeAt buf (+ k 20))]) (u64 buf k))))))))

(defn list-entries
  "The entries of the directory `p` as [name type] (neither `.` nor `..`; type as dirents-typed), in the order the
   host lists them; nil when it cannot be listed. A walk that reads the type here stats no entry to tell a directory
   from a file (the host fills the type, by stat where its file system leaves it unknown: aot/vs-load.c w_fd_readdir)."
  [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (when (pos? cookie) acc)
        (let [[es c] (dirents-typed r)
              acc (into acc (remove (fn [[x _]] (or (= x ".") (= x ".."))) es))]
          (if (or (< (.-length r) 16384) (nil? c)) acc (recur c acc)))))))

(defn list-names
  "The names in the directory `p` (neither `.` nor `..`), in the order the host lists them; nil when it cannot be
   listed."
  [p]
  (loop [cookie 0 acc []]
    (let [r (wasi/path-readdir p cookie)]
      (if (number? r)
        (when (pos? cookie) acc)
        (let [[names c] (dirents r)
              acc (into acc (remove (fn [x] (or (= x ".") (= x ".."))) names))]
          (if (or (< (.-length r) 16384) (nil? c)) acc (recur c acc)))))))

;; ── bash's path arithmetic ───────────────────────────────────────────────────────────────────────────────────────────
;; Paths are cut by byte (.charCodeAt, .-length, .slice): `.substring` and `.lastIndexOf` index characters.

(defn last-slash
  "The byte index of the last `/` in `p`, or -1."
  [p]
  (loop [i (dec (.-length p))] (cond (neg? i) -1 (= 47 (.charCodeAt p i)) i :else (recur (dec i)))))

(defn- strip-trailing-slashes [p]
  (loop [p p]
    (if (and (> (.-length p) 1) (str/ends-with? p "/")) (recur (.slice p 0 (dec (.-length p)))) p)))

(defn dirname
  "POSIX dirname: the path without its last component (trailing slashes ignored); `.` when it has no slash, `/` for a
   component under the root."
  [p]
  (let [p (strip-trailing-slashes p)
        i (last-slash p)]
    (cond
      (= p "/") "/"
      (neg? i) "."
      :else (let [d (strip-trailing-slashes (.slice p 0 i))] (if (= d "") "/" d)))))

(defn basename
  "POSIX basename: the last component (trailing slashes ignored); `/` for the root."
  [p]
  (let [p (strip-trailing-slashes p)
        i (last-slash p)]
    (if (or (= p "/") (neg? i)) p (.slice p (inc i) (.-length p)))))

(defn strip-one-slash
  "bash `${d%/}`: one trailing slash removed."
  [d]
  (if (str/ends-with? d "/") (.slice d 0 (dec (.-length d))) d))

(defn- plain-path?
  "Is `p` an absolute path `normalize` answers as it is: no empty, `.` or `..` component, no slash at its end. Asked first,
   since nearly every path is one and the front asks for the same roots' paths at every file it looks for."
  [p]
  (let [n (.-length p)]
    (and (> n 1) (= 47 (.charCodeAt p 0))
         (let [e (.charCodeAt p (dec n))] (not (or (= e 47) (= e 46))))
         (neg? (.indexOf p "//")) (neg? (.indexOf p "/./")) (neg? (.indexOf p "/../")))))

(defn normalize
  "An absolute path with `.` and empty components removed and each `..` folding the component before it (the root's
   `..` is the root): bash's logical `cd`, and `realpath -m` where no symlink stands in the path."
  [p]
  (if (plain-path? p)
    p
  (let [parts (reduce (fn [acc part]
                        (cond (or (= part "") (= part ".")) acc
                              (= part "..") (if (seq acc) (pop acc) acc)
                              :else (conj acc part)))
                      [] (str/split p #"/"))]
    (str "/" (str/join "/" parts)))))

(defn absolute
  "`p` made absolute against the working directory `pwd`, normalized."
  [pwd p]
  (normalize (if (str/starts-with? p "/") p (str pwd "/" p))))

(defn cd-pwd
  "bash `$(cd d && pwd)` run in `pwd`: the directory's logical absolute path, or nil when `d` is no directory."
  [pwd d]
  (let [a (absolute pwd (if (= d "") "." d))]
    (when (directory? a) a)))

(defn abs-file
  "bash `\"$(cd \"$(dirname f)\" && pwd)/$(basename f)\"` run in `pwd` — the directory part empty when it is no
   directory, as the failed `cd` leaves it."
  [pwd f]
  (str (or (cd-pwd pwd (dirname f)) "") "/" (basename f)))

(defn under?
  "bash `case f in \"d\"/*)`: does the path `f` lie under the directory `d`."
  [f d]
  (str/starts-with? f (str d "/")))

(defn colon-fields
  "The non-empty fields of a colon-separated list (bash `IFS=:` word splitting, empty fields dropped)."
  [v]
  (if (or (nil? v) (= v "")) [] (vec (remove (fn [x] (= x "")) (str/split v #":")))))

(defn glob-dirs
  "bash `\"dir\"/*/sub/` in the POSIX locale: for each name in `dir` that does not start with `.`, in byte order,
   `dir/name/sub` when it is a directory (`sub` \"\" for `dir/*/`); each as the glob prints it, without its last
   slash."
  [pwd dir sub]
  (let [names (list-names (absolute pwd dir))]
    (vec (for [nm (sort (remove (fn [x] (str/starts-with? x ".")) names))
               :let [p (str dir "/" nm (if (= sub "") "" (str "/" sub)))]
               :when (directory? (absolute pwd p))]
           p))))

;; ── writing (groups 3 and 4: the compile's scratch directories, the prelude, the outputs) ────────────────────────────
;; Each arm answers 0 or the WASI errno; these answer true / false (rm-rf: nil).

(defn size
  "The byte size of the file at `p` (symlinks followed), or nil."
  [p]
  (let [r (wasi/path-filestat p)]
    (when-not (number? r) (u64 r 32))))

(defn stat-sig
  "The stat signature `<dev>:<ino>:<size>:<mtim-ns>` of the file at `p`, or nil when it cannot be read."
  [p]
  (let [r (wasi/path-filestat p)]
    (when-not (number? r)
      (str (u64-dec r 0) ":" (u64-dec r 8) ":" (u64-dec r 32) ":" (u64-dec r 48)))))

(defn mtime
  "The modification time of the file at `p` in nanoseconds, or nil."
  [p]
  (let [r (wasi/path-filestat p)]
    (when-not (number? r) (u64 r 48))))

(defn write-file
  "Writes the string `bytes` to `p`, creating or truncating it; true when it was written."
  [p bytes]
  (= 0 (wasi/path-write p bytes 0)))

(defn append-file
  "Appends the string `bytes` to `p` (creating it); true when it was written. Binary data is joined this way, never
   through `str`: MEASURED (2026-11-23, the shipped pair, wasmtime 45.0.1 and the native engine alike) `str` and
   str/join of a record stream read by wasi/path-read are not the identity — a 381-byte stream `01 00 00 00 00 2f …`
   came back 380 bytes, `2f 2f 2f 2f 2f 01 …` — and the link of such a stream stopped at boot.vs pairlink's `die 92`
   (a record tag that is not 1), exit 92. CORRECTED 2026-11-24 12:12 AM EST: the discriminator is the stream's FIRST
   byte, 0x01 (record tag 1), not its NUL bytes — a byte string led by 0x01 is read as a symbol (`string?` false) and
   `str` drops that byte: `(str \"x\" (str (char 1) \"ab\"))` is `\"xab\"`, while a NUL inside a string survives `str`."
  [p bytes]
  (= 0 (wasi/path-write p bytes 1)))

(defn mkdir
  "Creates the directory `p`; true when it was created (false when it exists or cannot be made)."
  [p]
  (= 0 (wasi/path-create-directory p)))

(defn mkdirs
  "`mkdir -p p`: true when `p` is a directory afterwards."
  [p]
  (or (directory? p)
      (do (when (not= (dirname p) p) (mkdirs (dirname p)))
          (mkdir p)
          (directory? p))))

(declare copy-file rm-rf)

(defn- copy-into
  "`cp -a from to` of a file, or of a directory and everything under it; true when all of it was copied."
  [from to]
  (if (directory? from)
    (and (or (directory? to) (= 0 (wasi/path-create-directory to)))
         (every? (fn [nm] (copy-into (str from "/" nm) (str to "/" nm))) (or (list-names from) [])))
    (copy-file from to)))

(defn rename
  "Moves `from` to `to`; true when it moved. Across file systems (WASI's xdev, 75) the move is a copy, then the
   source removed, as mv does it. REPORTED (Toby, 2026-11-27, box J): /tmp a tmpfs, ~/.cache and the tree on other
   devices — the compile's last step renamed its module out of a scratch directory under /tmp and failed, so the
   front could not build its tools there at all."
  [from to]
  (let [rc (wasi/path-rename from to)]
    (cond (= 0 rc) true
          (and (= 75 rc) (copy-into from to)) (do (rm-rf from) true)
          :else false)))

(defn unlink [p] (= 0 (wasi/path-unlink-file p)))

(defn rm-rf
  "`rm -rf p`: the file, or the directory and everything under it (a symlink is unlinked, never followed)."
  [p]
  (if (= 0 (wasi/path-unlink-file p))
    nil
    (do (doseq [nm (or (list-names p) [])] (rm-rf (str p "/" nm)))
        (wasi/path-remove-directory p)
        nil)))

(defn copy-file
  "`cp from to`: the bytes of `from` written to `to`; true when copied."
  [from to]
  (if-let [b (read-text from)] (write-file to b) false))

(defn move-file-with
  "move-file over `rename-fn` (the seam its test drives): `rename-fn` first, else the bytes copied and `from` unlinked."
  [rename-fn from to]
  (or (rename-fn from to)
      (and (file? from) (copy-file from to) (do (unlink from) true))))

(defn move-file
  "`mv from to` for one file: a rename, else — another file system, EXDEV — a copy and an unlink, as mv(1) does; true
   when it moved. MEASURED (2026-11-30, 11:05 AM ET): with TMPDIR on /workspace and the REPL engine's cache in
   ~/.cache/vs-term (another mount), the native front's `vs compile … -o ~/.cache/vs-term/repl-….wasm` ended
   `compile: cannot write …` — a bare rename across mounts is EXDEV — where the bash leg's mv copied."
  [from to]
  (move-file-with rename from to))

(defn last-byte
  "The byte index of the last byte `b` in `s`, or -1."
  [s b]
  (loop [i (dec (.-length s))] (cond (neg? i) -1 (= b (.charCodeAt s i)) i :else (recur (dec i)))))

(defn stem
  "A file name without its extension (bash `${base%.*}`)."
  [base]
  (let [i (last-byte base 46)] (if (neg? i) base (.slice base 0 i))))

(defn newlines
  "The number of newline bytes in `s` (wc -l)."
  [s]
  (let [n (.-length s)] (loop [i 0 k 0] (if (>= i n) k (recur (inc i) (if (= 10 (.charCodeAt s i)) (inc k) k))))))

(defn relative
  "`realpath -m --relative-to=<from> <p>` over absolute, normalized paths (no symlink resolved)."
  [from p]
  (let [a (vec (remove (fn [x] (= x "")) (str/split (normalize from) #"/")))
        b (vec (remove (fn [x] (= x "")) (str/split (normalize p) #"/")))
        k (loop [k 0] (if (and (< k (count a)) (< k (count b)) (= (nth a k) (nth b k))) (recur (inc k)) k))
        parts (concat (repeat (- (count a) k) "..") (drop k b))]
    (if (empty? parts) "." (str/join "/" parts))))

(def ^:private hex-digits "0123456789abcdef")

(defn hex
  "The bytes [from, to) of `s` as lowercase hex."
  [s from to]
  (str/join (map (fn [i] (let [b (.charCodeAt s i)] (str (nth hex-digits (quot b 16)) (nth hex-digits (rem b 16)))))
                 (range from (min to (.-length s))))))

(def ^:private temp-counter (atom 0))

(def ^:private temp-seed (atom "0"))

(defn seed!
  "Seeds the names temp-dir and unique make with `s` (the program's clock, read by the program: this namespace reads no
   host state)."
  [s]
  (reset! temp-seed (str s)))

(defn unique
  "A name part no other call of this process makes: the seed and a counter."
  []
  (str @temp-seed "-" (swap! temp-counter inc)))

;; THE MOVE ACROSS DEVICES (2026-11-30): a compile's scratch is under TMPDIR, its output wherever -o names, and rename(2)
;; does not cross file systems. MEASURED before (2026-11-30 9:11–9:16 AM ET, this box: /tmp on /dev/vdc, /workspace on
;; /dev/vdb): the native front's rebuild into VS_AOT_CACHE=/workspace/…/.work/aot died "compile: cannot write
;; …/front.wasm" twice, after a whole compile (2m19s, 3m58s).
(defn move-file
  "Moves the file `from` to `to`: one rename when both are on one file system, else the bytes copied to a temporary
   beside `to` and renamed into place (a reader of `to` never sees a part), then `from` unlinked. true when it moved."
  [from to]
  (or (rename from to)
      (let [tmp (str to ".move." (unique))]
        (if (and (file? from) (copy-file from tmp) (= (size from) (size tmp)) (rename tmp to))
          (do (unlink from) true)
          (do (unlink tmp) false)))))

(defn temp-dir
  "`mktemp -d <parent>/<prefix>.XXXXXX`: a new directory under `parent`, its name the prefix and a suffix no other
   holds (the clock and a counter, retried while the name exists); its path, or nil when none can be made."
  [parent prefix]
  (loop [k 0]
    (when (< k 1000)
      (let [n (swap! temp-counter inc)
            p (str parent "/" prefix "." @temp-seed "-" n "-" k)]
        (if (mkdir p) p (recur (inc k)))))))
