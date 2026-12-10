(ns java.nio.file.Path
  "java.nio.file.Path — the Path interface, and its Unix implementation sun.nio.fs.UnixPath (UP1 A6b; the JDK's
   UnixPath), registered here: a Path is {:vs-type \"sun.nio.fs.UnixPath\" :path <normalized>} (runs of / collapsed,
   a trailing / dropped), so two Paths of one string are `=`. Names are the non-empty segments; the empty path
   has one name, itself. `iterator` answers the name Paths as a seq. user.dir is /.

   java.io.File's toPath is registered here, with the class it builds (a second registration of java.io.File;
   register-class! merges). A Path's toUri lives in java/net/URI.vs, the class it builds." {:vs/lang true}
  (:require [vs.interop :as i]
            [clojure.string :as s]
            [java.nio.file.InvalidPathException]
            [java.io.File]))

(defn -normalize
  "UnixPath.normalizeAndCheck"
  [p]
  (if (not (nil? (s/index-of p (str (char 0)))))
    (throw (i/construct "java.nio.file.InvalidPathException" p "Nul character not allowed"))
    (if (and (nil? (s/index-of p "//")) (not (and (> (count p) 1) (s/ends-with? p "/"))))
      p
      (let [j (s/join "/" (remove (fn [x] (= x "")) (s/split p #"/")))]
        (if (s/starts-with? p "/") (str "/" j) j)))))

(defn -make [p] {:vs-type "sun.nio.fs.UnixPath" :path p})

(defn -path?
  "is `x` a Path"
  [x]
  (and (map? x) (= "sun.nio.fs.UnixPath" (get x :vs-type))))

(defn -as-path
  "`x` as a Path: a Path, a String, a java.io.File"
  [x]
  (cond (-path? x) x
        (string? x) (-make (-normalize x))
        (and (map? x) (= "java.io.File" (get x :vs-type))) (-make (-normalize (get x :path)))
        (nil? x) (i/throw! "java.lang.NullPointerException" "path is null")
        :else (i/throw! "java.lang.ClassCastException" (str (i/class-name-of x) " cannot be cast to class java.nio.file.Path"))))

(defn- abs? [p] (s/starts-with? p "/"))

(defn -names
  "the name elements of the path string `p`: the empty path is one empty name; / has none"
  [p]
  (if (= p "") [""] (vec (remove (fn [x] (= x "")) (s/split p #"/")))))

(defn- of-names [abs names]
  (-make (str (if abs "/" "") (s/join "/" names))))

(defn- root-of [p] (if (abs? p) (-make "/") nil))

(defn -join
  "UnixFileSystem.getPath(first, more…): the non-empty segments joined by /"
  [first more]
  (let [segs (remove (fn [x] (= x "")) (if (string? more) [more] (seq more)))]
    (-normalize (reduce (fn [acc x] (if (= acc "") x (str acc "/" x))) first segs))))

(defn- resolve-str [p o]
  (cond (abs? o) o
        (= o "") p
        (= p "") o
        (= p "/") (str "/" o)
        :else (str p "/" o)))

(defn -normalized
  "UnixPath.normalize: . dropped, name/.. pairs dropped; .. at the root of an absolute path dropped"
  [p]
  (let [a (abs? p)
        out (reduce (fn [acc x]
                      (cond (= x ".") acc
                            (= x "..") (cond (and (> (count acc) 0) (not= ".." (peek acc))) (pop acc)
                                             a acc
                                             :else (conj acc x))
                            :else (conj acc x)))
                    [] (if (= p "") [] (-names p)))]
    (str (if a "/" "") (s/join "/" out))))

(defn- path-starts? [p o]
  (and (= (abs? p) (abs? o))
       (let [x (if (= p "") [""] (-names p)) y (if (= o "") [""] (-names o))]
         (and (<= (count y) (count x)) (= y (subvec x 0 (count y)))
              (or (not (= o "")) (= p ""))))))

(defn- path-ends? [p o]
  (cond (abs? o) (= p o)
        :else (let [x (-names p) y (-names o)]
                (and (<= (count y) (count x)) (= y (subvec x (- (count x) (count y))))
                     (or (not= o "") (= p ""))))))

(defn- rel-path [p o]
  (cond
    (= p o) (-make "")
    (not= (abs? p) (abs? o)) (i/throw! "java.lang.IllegalArgumentException" "'other' is different type of Path")
    (= p "") (-make o)
    :else
      (let [b (-names (-normalized p)) c (-names (-normalized o))
            n (min (count b) (count c))
            k (loop [k 0] (if (and (< k n) (= (nth b k) (nth c k))) (recur (inc k)) k))
            rest-c (subvec c k)
            rest-c (if (= rest-c [""]) [] rest-c)
            ups (repeat (- (count b) k) "..")]
        (-make (s/join "/" (concat ups rest-c))))))

(defn of
  "Path/of: (first) · (first more) with `more` a seqable of strings, or (uri)"
  ([x] (if (string? x) (-make (-normalize x)) (-make (-normalize (i/invoke x "getPath")))))
  ([first more] (-make (-join first more))))

(i/register-class! "java.nio.file.Path"
  {:super nil :interfaces ["java.lang.Comparable" "java.lang.Iterable" "java.nio.file.Watchable"]})

(i/register-class! "sun.nio.fs.UnixPath"
  {:super "java.lang.Object" :interfaces ["java.nio.file.Path"]
   :ctor (fn [p] (-make (-normalize p)))
   :methods
   {"toString"       (fn [this] (get this :path))
    "getFileName"    (fn [this] (let [p (get this :path) ns (-names p)]
                                  (cond (= p "") this
                                        (= 0 (count ns)) nil
                                        :else (-make (peek ns)))))
    "getParent"      (fn [this] (let [p (get this :path) ns (-names p)]
                                  (cond (= p "") nil
                                        (<= (count ns) 1) (root-of p)
                                        :else (of-names (abs? p) (pop ns)))))
    "getRoot"        (fn [this] (root-of (get this :path)))
    "getNameCount"   (fn [this] (count (-names (get this :path))))
    "getName"        (fn [this k] (let [ns (-names (get this :path))]
                                    (if (or (< k 0) (>= k (count ns)))
                                      (i/throw! "java.lang.IllegalArgumentException" nil)
                                      (-make (nth ns k)))))
    "subpath"        (fn [this a b] (let [ns (-names (get this :path))]
                                      (if (or (< a 0) (>= a (count ns)) (> b (count ns)) (<= b a))
                                        (i/throw! "java.lang.IllegalArgumentException" nil)
                                        (of-names false (subvec ns a b)))))
    "isAbsolute"     (fn [this] (abs? (get this :path)))
    "resolve"        (fn [this o] (-make (resolve-str (get this :path) (get (-as-path o) :path))))
    "resolveSibling" (fn [this o] (let [p (get this :path) ns (-names p)
                                        parent (cond (= p "") nil (<= (count ns) 1) (if (abs? p) "/" nil)
                                                     :else (get (of-names (abs? p) (pop ns)) :path))]
                                    (if (nil? parent) (-as-path o)
                                      (-make (resolve-str parent (get (-as-path o) :path))))))
    "relativize"     (fn [this o] (rel-path (get this :path) (get (-as-path o) :path)))
    "normalize"      (fn [this] (-make (-normalized (get this :path))))
    "startsWith"     (fn [this o] (path-starts? (get this :path) (get (-as-path o) :path)))
    "endsWith"       (fn [this o] (path-ends? (get this :path) (get (-as-path o) :path)))
    "toAbsolutePath" (fn [this] (let [p (get this :path)] (if (abs? p) this (-make (resolve-str "/" p)))))
    "toFile"         (fn [this] (i/construct "java.io.File" (get this :path)))
    "iterator"       (fn [this] (let [p (get this :path)]
                                  (if (= p "/") () (map -make (-names p)))))
    "equals"         (fn [this o] (and (-path? o) (= (get this :path) (get o :path))))
    "hashCode"       (fn [this] (.-length (get this :path)))
    "compareTo"      (fn [this o] (compare (get this :path) (get o :path)))}})

;; java.io.File.toPath builds a Path, so it is registered here (a second registration of java.io.File)
(i/register-class! "java.io.File"
  {:methods {"toPath" (fn [this] (-make (-normalize (get this :path))))}})
