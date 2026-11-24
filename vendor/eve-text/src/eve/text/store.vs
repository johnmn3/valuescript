(ns eve.text.store
  "Where eve.text's nodes live on ValueScript: TextLeaf and TextNode as
   ValueScript types over builders (make-array: written when a node is made,
   only read after), values in ValueScript's own slab like every other — the same names and shapes as eve/text/store.cljc, which the EVE
   hosts read (ValueScript finds this .vs file first).

   A leaf's slots: its n line strings, then their n lengths. A node's slots:
   its n children, their lengths, their line counts. A line handed to
   make-leaf is a string, or [slots i len] — line i of a leaf's slots — which
   is the same string, shared."
  (:require [clojure.string :as str]))

(defprotocol IText
  "A node of a document, the way eve.text reads it on every host."
  (-leaf? [t])
  (-chars [t] "its length, line breaks included")
  (-nlines [t])
  (-slots [t]))

(deftype TextLeaf [chars slots]
  IText
  (-leaf? [_] true)
  (-chars [_] chars)
  (-nlines [_] (quot (count slots) 2))
  (-slots [_] slots))

(deftype TextNode [chars nlines slots]
  IText
  (-leaf? [_] false)
  (-chars [_] chars)
  (-nlines [_] nlines)
  (-slots [_] slots))

(defn text?
  "True for a document node."
  [x]
  (satisfies? IText x))

(defn sget "Slot i." [a i] (nth a i))
(defn slen "The number of slots." [a] (count a))

;; s split at its \n (a vector; a trailing \n ends in an empty line): one regex pass — str/index-of from an
;; offset counts code points from the start here, so a loop of them is quadratic
(defn split-lf [s] (str/split s #"\n" -1))

;; pieces of a string being built: a builder, joined once (persistent! would copy it into a vector first)
(defn sb [] (make-array 0))
(defn sb-add! [acc piece] (conj! acc piece))
(defn sb-str [acc] (apply str acc))

(defn- line-str [l] (if (string? l) l (nth (nth l 0) (nth l 1))))
(defn- line-len [l] (if (string? l) (count l) (nth l 2)))

(defn make-leaf
  "A TextLeaf of these lines (at most 32), length len. Its slots are a builder
   (make-array), written here and only read after: a persistent vector would
   path-copy per element."
  [lines len]
  (let [n (count lines)
        a (make-array (* 2 n))]
    (loop [i 0]
      (if (< i n)
        (let [l (nth lines i)]
          (aset a i (line-str l))
          (aset a (+ n i) (line-len l))
          (recur (inc i)))
        (->TextLeaf len a)))))

(defn make-node
  "A TextNode over children (nodes), length len."
  [children len]
  (let [n (count children)
        a (make-array (* 3 n))]
    (loop [i 0 nlines 0]
      (if (< i n)
        (let [c (nth children i)
              cl (-nlines c)]
          (aset a i c)
          (aset a (+ n i) (-chars c))
          (aset a (+ n n i) cl)
          (recur (inc i) (+ nlines cl)))
        (->TextNode len nlines a)))))

(defn node-with-child
  "Node t with child i replaced by c, length len: one new node, its other
   slots copied."
  [t i c len]
  (let [old (-slots t)
        m (count old)
        n (quot m 3)
        a (make-array m)]
    (loop [j 0] (if (< j m) (do (aset a j (nth old j)) (recur (inc j))) nil))
    (aset a i c)
    (aset a (+ n i) (-chars c))
    (aset a (+ n n i) (-nlines c))
    (->TextNode len (+ (- (-nlines t) (nth old (+ n n i))) (-nlines c)) a)))

(defn foreign?
  "ValueScript has one slab: a node is never another domain's."
  [_]
  false)
