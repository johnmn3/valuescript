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

(defn- u64 [s k]
  (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (+ (* v 256) (.charCodeAt s (+ k j)))))))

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

(defn normalize
  "An absolute path with `.` and empty components removed and each `..` folding the component before it (the root's
   `..` is the root): bash's logical `cd`, and `realpath -m` where no symlink stands in the path."
  [p]
  (let [parts (reduce (fn [acc part]
                        (cond (or (= part "") (= part ".")) acc
                              (= part "..") (if (seq acc) (pop acc) acc)
                              :else (conj acc part)))
                      [] (str/split p #"/"))]
    (str "/" (str/join "/" parts))))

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
