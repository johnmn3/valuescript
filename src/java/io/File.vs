(ns java.io.File
  "java.io.File — an abstract pathname and the file system calls behind it (UP1 A6b; clinj's src/clinj/java/io.cljc
   and host/fs.cljc; the JDK's UnixFileSystem). An instance is {:vs-type \"java.io.File\" :path <normalized>}: two
   Files of one path are `=`. A path resolves in the program's preopened directory, which is `/`, so user.dir is
   \"/\" and java.io.tmpdir \"/tmp\" (the harness preopens a scratch directory holding tmp/).

   THE HOST LAYER (the -h* fns below) is the only code here that reaches the host, through the program-runtime
   arms `wasi/path-filestat`, `wasi/path-read`, `wasi/path-write`, `wasi/path-create-directory`,
   `wasi/path-unlink-file`, `wasi/path-remove-directory`, `wasi/path-rename`, `wasi/path-readdir` (one WASI call
   each; a success is the call's result, a failure its errno as a number). A builder without those arms is
   detected once (the missing arm trips; vs.core/rt-try-any catches it) and the layer falls back to slurp / spit:
   reads, writes and existence of a regular file work, a directory is known only as the preopen root, and
   mkdir / delete / list / rename answer false or nil.

   THE METHODS THAT BUILD ANOTHER CLASS live with the class they build, as a second registration of java.io.File
   (register-class! merges): toURI in java/net/URI.vs, toURL in java/net/URL.vs, toPath in java/nio/file/Path.vs.
   So a program that names File loads none of them, and one that calls .toURI / .toURL / .toPath loads that file
   by the method's name. -fnf builds a java.io.FileNotFoundException for the stream classes, which require it." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as s]
            [java.io.IOException]
            [System :as sys]))

(def separator "/")
(def separatorChar "/")
(def pathSeparator ":")
(def pathSeparatorChar ":")

;; ── the host layer ───────────────────────────────────────────────────────────────────────────────────────
(def -arms (atom nil))

(defn -arms?
  "does this program's runtime carry the file-system arms (probed once)"
  []
  (let [a @-arms]
    (if (nil? a)
      (let [ok (not (vs.core/rt-trip? (vs.core/rt-try-any (fn [] (wasi/path-filestat "/")))))]
        (reset! -arms ok)
        ok)
      a)))

;; WASI errno -> the strerror text the JDK puts in an exception message
(def -reasons
  {2 "Permission denied" 20 "File exists" 28 "Invalid argument" 29 "Input/output error" 31 "Is a directory"
   32 "Too many levels of symbolic links" 37 "File name too long" 44 "No such file or directory"
   51 "No space left on device" 52 "Function not implemented" 54 "Not a directory" 55 "Directory not empty"
   63 "Operation not permitted" 69 "Read-only file system" 76 "Permission denied"})

(defn -reason [errno] (get -reasons errno (str "error " errno)))

(defn- root-path? [p] (contains? #{"" "/" "." "./"} p))

(defn- u64 [st k]
  (loop [j 7 v 0] (if (< j 0) v (recur (dec j) (unchecked-add (unchecked-multiply v 256) (.charCodeAt st (+ k j)))))))

(defn -hstat
  "the file at `p`: {:type 3 directory / 4 regular file / … :size bytes :mtime ms}, or its errno"
  [p]
  (if (-arms?)
    (let [r (wasi/path-filestat p)]
      (if (number? r) r {:type (.charCodeAt r 16) :size (u64 r 32) :mtime (quot (u64 r 48) 1000000)}))
    (if (root-path? p)
      {:type 3 :size 0 :mtime 0}
      (try {:type 4 :size (.-length (slurp p)) :mtime 0} (catch :default e 44)))))

(defn- -hread-until-eof
  "open `p` and fd-read until EOF — used when path-read's filestat size is 0 (procfs)"
  [p]
  (let [fd (wasi/open p)]
    (if-not fd
      ""
      (let [out (loop [acc []]
                  (if-let [b (wasi/fd-read fd 65536)]
                    (recur (conj acc b))
                    (s/join acc)))]
        (wasi/close fd)
        out))))

(defn -hread
  "the bytes of the file at `p`, or its errno. wasi/path-read sizes its buffer from
   fd_filestat_get; a procfs file reports size 0, so that arm answers an empty string
   even when the file has a body (MEASURED: /proc/self/stat under vs-aot --dir /::/).
   An empty path-read is retried by reading until EOF, so a genuine empty file is
   unchanged and /proc is readable."
  [p]
  (if (-arms?)
    (let [r (wasi/path-read p)]
      (if (and (string? r) (= r ""))
        (-hread-until-eof p)
        r))
    (if (root-path? p) 31 (try (slurp p) (catch :default e 44)))))

(defn -hwrite
  "writes the byte string `b` to the file at `p` — `mode` 0 create or truncate, 1 append (creating), 2 create
   exclusively — 0 or the errno"
  [p b mode]
  (if (-arms?)
    (wasi/path-write p b mode)
    (cond
      (root-path? p) 31
      (= mode 1) (try (spit p (str (try (slurp p) (catch :default e "")) b)) 0 (catch :default e 44))
      (and (= mode 2) (not (number? (-hread p)))) 20
      :else (try (spit p b) 0 (catch :default e 44)))))

(defn -hmkdir [p] (if (-arms?) (wasi/path-create-directory p) 52))
(defn -hunlink [p] (if (-arms?) (wasi/path-unlink-file p) 52))
(defn -hrmdir [p] (if (-arms?) (wasi/path-remove-directory p) 52))
(defn -hrename [a b] (if (-arms?) (wasi/path-rename a b) 52))

(defn- dirents
  "the names in one fd_readdir buffer `buf` (24-byte dirent header: d_next u64 · d_ino u64 · d_namlen u32 · d_type
   u8, then the name): [names last-complete-cookie]"
  [buf]
  (let [n (.-length buf)]
    (loop [k 0 out [] cookie nil]
      (if (> (+ k 24) n)
        [out cookie]
        (let [nl (+ (.charCodeAt buf (+ k 16)) (* 256 (.charCodeAt buf (+ k 17))))]
          (if (> (+ k 24 nl) n)
            [out cookie]
            (recur (+ k 24 nl) (conj out (.slice buf (+ k 24) (+ k 24 nl))) (u64 buf k))))))))

(defn -hlist
  "the names in the directory `p` (without . and ..), or its errno"
  [p]
  (if (-arms?)
    (loop [cookie 0 acc []]
      (let [r (wasi/path-readdir p cookie)]
        (if (number? r)
          r
          (let [[names c] (dirents r)
                acc (into acc (remove (fn [x] (or (= x ".") (= x ".."))) names))]
            (if (or (< (.-length r) 16384) (nil? c)) acc (recur c acc))))))
    52))

;; ── paths (UnixFileSystem: normalize, resolve, prefix) ───────────────────────────────────────────────────
(defn -normalize
  "UnixFileSystem.normalize: runs of / collapsed, a trailing / dropped (/ itself kept)"
  [p]
  (if (and (nil? (s/index-of p "//")) (not (s/ends-with? p "/")))
    p
    (let [parts (remove (fn [x] (= x "")) (s/split p #"/"))
          j (s/join "/" parts)]
      (cond (s/starts-with? p "/") (str "/" j)
            :else j))))

(defn -resolve
  "UnixFileSystem.resolve(parent, child) over normalized paths"
  [parent child]
  (cond (= child "") parent
        (s/starts-with? child "/") (if (= parent "/") child (str parent child))
        (= parent "/") (str parent child)
        :else (str parent "/" child)))

(defn -make [path] {:vs-type "java.io.File" :path path})

(defn -file?
  "is `x` a java.io.File"
  [x]
  (and (map? x) (= "java.io.File" (get x :vs-type))))

(defn -path-of
  "the pathname of `x`, a File or a string"
  [x]
  (if (-file? x) (get x :path) x))

(defn -stream-path
  "the pathname a file stream's constructor takes (FileInputStream, FileOutputStream): a File's or a String; nil
   is java.lang.NullPointerException"
  [x]
  (cond (nil? x) (i/throw! "java.lang.NullPointerException" nil)
        (string? x) x
        :else (-path-of x)))

(defn -lexical
  "the absolute form of the path `p` (user.dir is /) with . and .. removed lexically — getCanonicalPath"
  [p]
  (let [abs (if (s/starts-with? p "/") p (-resolve "/" p))
        segs (reduce (fn [acc x] (cond (or (= x "") (= x ".")) acc
                                       (= x "..") (if (empty? acc) acc (pop acc))
                                       :else (conj acc x)))
                     [] (s/split abs #"/"))]
    (str "/" (s/join "/" segs))))

(defn- name-of [p]
  (let [k (s/last-index-of p "/")]
    (cond (nil? k) p
          (and (= k 0) (= p "/")) ""
          :else (subs p (inc k)))))

(defn- parent-of [p]
  (let [k (s/last-index-of p "/")
        prefix (if (s/starts-with? p "/") 1 0)]
    (if (or (nil? k) (< k prefix))
      (if (and (> prefix 0) (> (count p) prefix)) (subs p 0 prefix) nil)
      (subs p 0 k))))

(defn- absolute-path [p] (if (s/starts-with? p "/") p (-resolve "/" p)))

;; ── the file system, as File answers it ──────────────────────────────────────────────────────────────────
(defn- stat-type [p] (let [st (-hstat p)] (if (number? st) nil (get st :type))))

(defn -directory? [p] (= 3 (stat-type p)))

(defn -fnf
  "java.io.FileNotFoundException for `p` and the errno: \"<p> (<reason>)\""
  [p errno]
  (i/throw! "java.io.FileNotFoundException" (str p " (" (-reason errno) ")")))

(def -temp-seq (atom 0))

(defn- temp-name [prefix suffix]
  (let [k (swap! -temp-seq inc)
        r (mod (unchecked-add (unchecked-multiply (long (sys/nanoTime)) 31) (* k 7919)) 1000000007)]
    (str prefix r (mod (* (+ r k) 48271) 2147483647) suffix)))

(defn createTempFile
  "File/createTempFile: an empty file prefix<digits>suffix created anew in `dir` (java.io.tmpdir, /tmp, when nil)"
  ([prefix suffix] (createTempFile prefix suffix nil))
  ([prefix suffix dir]
   (if (< (count prefix) 3)
     (i/throw! "java.lang.IllegalArgumentException"
               (str "Prefix string \"" prefix "\" too short: length must be at least 3")))
   (let [d (if (nil? dir) "/tmp" (-path-of dir))
         suffix (if (nil? suffix) ".tmp" suffix)]
     (loop [tries 0]
       (let [p (-resolve d (temp-name prefix suffix))
             r (-hwrite p "" 2)]
         (cond (= r 0) (-make p)
               (and (= r 20) (< tries 100)) (recur (inc tries))
               :else (i/throw! "java.io.IOException" (-reason r))))))))

(defn listRoots [] [(-make "/")])

(defn- list-names [this]
  (let [r (-hlist (get this :path))] (if (number? r) nil (vec r))))

(defn- accept? [f x]
  (cond (nil? f) true
        (fn? f) (f x)
        :else (i/invoke f "accept" x)))

(defn- mkdirs! [p]
  (cond (-directory? p) false
        (= 0 (-hmkdir p)) true
        :else (let [parent (parent-of (-lexical p))]
                (and (not (nil? parent)) (or (mkdirs! parent) (-directory? parent)) (= 0 (-hmkdir p))))))

(defn- compare-paths [a b]
  (let [x (mapv int (seq a)) y (mapv int (seq b)) n (min (count x) (count y))]
    (loop [k 0]
      (cond (= k n) (- (count x) (count y))
            (not= (nth x k) (nth y k)) (- (nth x k) (nth y k))
            :else (recur (inc k))))))

(defn- string-hash
  "java.lang.String.hashCode over UTF-16 units, as a signed 32-bit int"
  [st]
  (reduce (fn [h c]
            (let [h2 (+ (* 31 h) c)
                  m (mod h2 4294967296)]
              (if (>= m 2147483648) (- m 4294967296) m)))
          0
          (mapcat (fn [c] (if (< c 65536) [c] (let [v (- c 65536)] [(+ 55296 (quot v 1024)) (+ 56320 (mod v 1024))])))
                  (mapv int (seq st)))))

(defn- from-uri [u]
  (let [g (fn [m] (i/invoke u m))]
    (cond (not (g "isAbsolute")) (i/throw! "java.lang.IllegalArgumentException" "URI is not absolute")
          (g "isOpaque") (i/throw! "java.lang.IllegalArgumentException" "URI is not hierarchical")
          (not= "file" (s/lower-case (g "getScheme"))) (i/throw! "java.lang.IllegalArgumentException" "URI scheme is not \"file\"")
          (not (nil? (g "getRawAuthority"))) (i/throw! "java.lang.IllegalArgumentException" "URI has an authority component")
          (not (nil? (g "getRawFragment"))) (i/throw! "java.lang.IllegalArgumentException" "URI has a fragment component")
          (not (nil? (g "getRawQuery"))) (i/throw! "java.lang.IllegalArgumentException" "URI has a query component")
          (= "" (g "getPath")) (i/throw! "java.lang.IllegalArgumentException" "URI path component is empty")
          :else (-make (-normalize (g "getPath"))))))

(defn -new
  "the File constructors: (pathname) · (uri) · (parent child) with parent a String, a File or nil"
  ([x] (cond (string? x) (-make (-normalize x))
             (nil? x) (i/throw! "java.lang.NullPointerException" "Cannot invoke \"String.length()\" because \"pathname\" is null")
             (i/instance-of? "java.net.URI" x) (from-uri x)
             :else (i/throw! "java.lang.ClassCastException" (str (i/class-name-of x) " cannot be cast to class java.lang.String"))))
  ([parent child]
   (if (nil? child) (i/throw! "java.lang.NullPointerException" "child is null"))
   (let [pp (if (nil? parent) nil (-path-of parent))]
     (cond (nil? pp) (-make (-normalize child))
           (= pp "") (-make (-resolve "/" (-normalize child)))
           :else (-make (-resolve (-normalize pp) (-normalize child)))))))

(i/register-class! "java.io.File"
  {:super "java.lang.Object" :interfaces ["java.io.Serializable" "java.lang.Comparable"]
   :ctor -new
   :methods
   {"getPath"          (fn [this] (get this :path))
    "toString"         (fn [this] (get this :path))
    "getName"          (fn [this] (name-of (get this :path)))
    "getParent"        (fn [this] (parent-of (get this :path)))
    "getParentFile"    (fn [this] (let [p (parent-of (get this :path))] (if (nil? p) nil (-make p))))
    "isAbsolute"       (fn [this] (s/starts-with? (get this :path) "/"))
    "getAbsolutePath"  (fn [this] (absolute-path (get this :path)))
    "getAbsoluteFile"  (fn [this] (-make (absolute-path (get this :path))))
    "getCanonicalPath" (fn [this] (-lexical (get this :path)))
    "getCanonicalFile" (fn [this] (-make (-lexical (get this :path))))
    "equals"           (fn [this o] (and (-file? o) (= (get this :path) (get o :path))))
    "hashCode"         (fn [this] (bit-xor (string-hash (get this :path)) 1234321))
    "compareTo"        (fn [this o] (compare-paths (get this :path) (get o :path)))
    "exists"           (fn [this] (not (nil? (stat-type (get this :path)))))
    "isFile"           (fn [this] (= 4 (stat-type (get this :path))))
    "isDirectory"      (fn [this] (-directory? (get this :path)))
    "isHidden"         (fn [this] (s/starts-with? (name-of (get this :path)) "."))
    "canRead"          (fn [this] (not (nil? (stat-type (get this :path)))))
    "canWrite"         (fn [this] (not (nil? (stat-type (get this :path)))))
    "canExecute"       (fn [this] (-directory? (get this :path)))
    "length"           (fn [this] (let [st (-hstat (get this :path))] (if (number? st) 0 (get st :size))))
    "lastModified"     (fn [this] (let [st (-hstat (get this :path))] (if (number? st) 0 (get st :mtime))))
    "createNewFile"    (fn [this] (let [r (-hwrite (get this :path) "" 2)]
                                    (cond (= r 0) true
                                          (= r 20) false
                                          :else (i/throw! "java.io.IOException" (-reason r)))))
    "delete"           (fn [this] (let [p (get this :path)]
                                    (if (-directory? p) (= 0 (-hrmdir p)) (= 0 (-hunlink p)))))
    "deleteOnExit"     (fn [this] nil)
    "mkdir"            (fn [this] (= 0 (-hmkdir (get this :path))))
    "mkdirs"           (fn [this] (mkdirs! (get this :path)))
    "renameTo"         (fn [this dest] (= 0 (-hrename (get this :path) (get dest :path))))
    "list"             (fn ([this] (list-names this))
                           ([this flt] (let [ns (list-names this)]
                                         (if (nil? ns) nil (vec (filter (fn [nm] (accept? flt nm)) ns))))))
    "listFiles"        (fn ([this] (let [ns (list-names this)]
                                     (if (nil? ns) nil (mapv (fn [nm] (-new this nm)) ns))))
                           ([this flt] (let [ns (list-names this)]
                                         (if (nil? ns) nil
                                           (vec (filter (fn [f] (accept? flt f)) (map (fn [nm] (-new this nm)) ns)))))))
    "setLastModified"  (fn [this t] false)
    "setReadOnly"      (fn [this] false)
    "setWritable"      (fn ([this b] false) ([this b o] false))
    "setReadable"      (fn ([this b] false) ([this b o] false))
    "setExecutable"    (fn ([this b] false) ([this b o] false))
    "getTotalSpace"    (fn [this] 0)
    "getFreeSpace"     (fn [this] 0)
    "getUsableSpace"   (fn [this] 0)}})
