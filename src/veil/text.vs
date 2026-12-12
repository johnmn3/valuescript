(ns veil.text
  "Immutable B-tree of lines — the document data structure.

   Port of CodeMirror 6's Text (TextLeaf / TextNode) to ValueScript.
   Branching factor 32. Structural sharing via COW path-copying.
   Dual-indexed by character offset AND line number.

   Phase 0 of the Veil code editor.

   Implementation uses tagged maps {:type :leaf/:node ...} rather than
   deftype, because vs's deftype + extend-type protocol dispatch has
   edge cases with field access. We'll migrate to deftypes when the
   compiler matures — the public API stays identical."
  (:require [clojure.string :as str]))

;; ── Constants ──────────────────────────────────────────────────────

(def ^:const BRANCH 32)
(def ^:const OPEN_FROM 1)
(def ^:const OPEN_TO   2)

;; ── Internal helpers ───────────────────────────────────────────────

(defn- ceil-div
  "ceil(n / d) for positive integers."
  [n d]
  (quot (+ n (dec d)) d))

(defn- compute-length
  "Character length for a lines vector (sum of lengths + line breaks between)."
  [lines]
  (let [n (count lines)]
    (if (zero? n)
      0
      (loop [i 0 len -1]
        (if (>= i n)
          len
          (recur (inc i) (+ len (vs.core/byte-count (nth lines i)) 1)))))))

(defn- slice-lines
  "Slice a lines vector by character offset range. A line taken whole is the
   same string, so an edit shares every line it does not touch (a terminal
   frame redraws a line only when its string changed)."
  [lines from to]
  (loop [i 0 offset 0 result []]
    (if (or (>= i (count lines)) (> offset to))
      result
      (let [line (nth lines i)
            end  (+ offset (vs.core/byte-count line))]
        (if (and (<= offset to) (>= end from))
          (let [sf (max 0 (- from offset))
                st (min (vs.core/byte-count line) (- to offset))]
            (recur (inc i) (+ end 1)
                   (conj result (if (and (= sf 0) (= st (vs.core/byte-count line))) line (vs.core/byte-subs line sf st)))))
          (recur (inc i) (+ end 1) result))))))

;; ── Constructors ───────────────────────────────────────────────────

(defn make-leaf [lines length]
  {:type :leaf :lines lines :length length})

(defn make-node [children length line-cnt]
  {:type :node :children children :length length :line-cnt line-cnt})

(defn leaf? [t] (= :leaf (:type t)))
(defn node? [t] (= :node (:type t)))

;; ── Dispatch helpers ───────────────────────────────────────────────

(defn t-length [t] (:length t))
(defn t-lines  [t]
  (if (leaf? t)
    (count (:lines t))
    (:line-cnt t)))

;; ── Line lookup ────────────────────────────────────────────────────

(defn- line-inner [t target is-line line-start offset]
  (if (leaf? t)
    (let [lines (:lines t)]
      (loop [i 0 ls line-start off offset]
        (let [line (nth lines i)
              end  (+ off (vs.core/byte-count line))]
          (if (>= (if is-line ls end) target)
            {:from off :to end :text line}
            (recur (inc i) (inc ls) (inc end))))))
    ;; node
    (let [children (:children t)]
      (loop [i 0 ls line-start off offset]
        (let [child    (nth children i)
              end      (+ off (t-length child))
              end-line (+ ls (t-lines child) -1)]
          (if (>= (if is-line end-line end) target)
            (line-inner child target is-line ls off)
            (recur (inc i) (+ end-line 1) (+ end 1))))))))

;; ── Slice string ───────────────────────────────────────────────────

(defn- slice-string [t from to sep]
  (if (leaf? t)
    (let [lines (:lines t)]
      (loop [i 0 offset 0 result "" first? true]
        (if (or (>= i (count lines)) (> offset to))
          result
          (let [line (nth lines i)
                end  (+ offset (vs.core/byte-count line))]
            (if (and (<= from end) (>= to offset))
              (let [sf  (max 0 (- from offset))
                    st  (min (vs.core/byte-count line) (- to offset))
                    seg (vs.core/byte-subs line sf st)
                    r   (if first? seg (str result sep seg))]
                (recur (inc i) (+ end 1) r false))
              (recur (inc i) (+ end 1) result first?))))))
    ;; node
    (let [children (:children t)]
      (loop [i 0 offset 0 result "" first? true]
        (if (or (>= i (count children)) (> offset to))
          result
          (let [child (nth children i)
                end   (+ offset (t-length child))]
            (if (and (<= from end) (>= to offset))
              (let [s (slice-string child (- from offset) (- to offset) sep)
                    r (if first? s (str result sep s))]
                (recur (inc i) (+ end 1) r false))
              (recur (inc i) (+ end 1) result first?))))))))

;; ── Flatten ────────────────────────────────────────────────────────

(defn- flatten-text [t]
  (if (leaf? t)
    (:lines t)
    (reduce (fn [acc child] (into acc (flatten-text child)))
            []
            (:children t))))

;; ── Decompose ──────────────────────────────────────────────────────

(declare decompose)

(defn- decompose-leaf [t from to target open]
  (let [lines  (:lines t)
        length (:length t)]
    ;; Skip if range is empty and not the whole leaf
    (if (and (>= from to) (not (and (<= from 0) (>= to length))))
      target
      (let [sl (if (and (<= from 0) (>= to length))
                 lines
                 (slice-lines lines from to))
            slen (if (identical? sl lines) length (compute-length sl))
            chunk (if (identical? sl lines) t (make-leaf sl slen))]
        (if (and (pos? (bit-and open OPEN_FROM)) (pos? (count target)))
          ;; Merge with previous: join last line of prev with first line of chunk
          (let [prev       (peek target)
                prior      (pop target)
                prev-lines (:lines prev)
                chunk-lines (:lines chunk)
                ;; Merge boundary: last line of prev + first line of chunk
                merged-line (str (peek prev-lines) (first chunk-lines))
                remaining   (subvec chunk-lines 1)
                joined (into (conj (pop prev-lines) merged-line) remaining)
                jlen   (compute-length joined)]
            (if (<= (count joined) BRANCH)
              (conj prior (make-leaf joined jlen))
              (let [mid (bit-shift-right (count joined) 1)
                    l   (subvec joined 0 mid)
                    r   (subvec joined mid)]
                (conj prior
                  (make-leaf l (compute-length l))
                  (make-leaf r (compute-length r))))))
          (conj target chunk))))))

(defn- decompose-node [t from to target open]
  (let [children (:children t)]
    (loop [i 0 pos 0 tgt target]
      (if (or (> pos to) (>= i (count children)))
        tgt
        (let [child (nth children i)
              end   (+ pos (t-length child))
              tgt'  (if (and (<= from end) (>= to pos))
                      (let [child-open (bit-and open
                             (bit-or (if (<= pos from) OPEN_FROM 0)
                                     (if (>= end to)   OPEN_TO   0)))]
                        (if (and (>= pos from) (<= end to) (zero? child-open))
                          (conj tgt child)
                          (decompose child (- from pos) (- to pos) tgt child-open)))
                      tgt)]
          (recur (inc i) (+ end 1) tgt'))))))

(defn decompose [t from to target open]
  (if (leaf? t)
    (decompose-leaf t from to target open)
    (decompose-node t from to target open)))

;; ── TextNode construction (rebalancing) ────────────────────────────

(defn- count-lines [children]
  (reduce (fn [acc c] (+ acc (t-lines c))) 0 children))

(defn text-node-from
  "Build a balanced tree from a vector of text chunks."
  [children length]
  (let [lines (count-lines children)]
    (if (< lines BRANCH)
      ;; Collapse into single leaf
      (make-leaf (reduce (fn [acc c] (into acc (flatten-text c))) [] children) length)
      (if (<= (count children) BRANCH)
        (make-node children length lines)
        ;; Group into chunks of ~BRANCH
        (let [per (ceil-div (count children)
                            (ceil-div (count children) BRANCH))
              chunked
              (loop [i 0 result []]
                (if (>= i (count children))
                  result
                  (let [end   (min (+ i per) (count children))
                        chunk (subvec children i end)
                        clen  (loop [j 0 len 0]
                                (if (>= j (count chunk))
                                  len
                                  (recur (inc j)
                                         (+ len (t-length (nth chunk j))
                                            (if (pos? j) 1 0)))))]
                    (recur end
                           (conj result
                             (if (= 1 (count chunk))
                               (nth chunk 0)
                               (make-node chunk clen (count-lines chunk))))))))]
          (if (= 1 (count chunked))
            (nth chunked 0)
            (if (<= (count chunked) BRANCH)
              (make-node chunked length (count-lines chunked))
              (text-node-from chunked length))))))))

;; ── Leaf splitting ─────────────────────────────────────────────────

(defn- split-into-leaves [lines]
  (loop [i 0 result []]
    (if (>= i (count lines))
      result
      (let [end  (min (+ i BRANCH) (count lines))
            part (subvec lines i end)]
        (recur end (conj result (make-leaf part (compute-length part))))))))

;; ── Public API ─────────────────────────────────────────────────────

(defn text-of
  "Create text from a vector of line strings.
   Empty vector = empty document (1 empty line)."
  [lines]
  (let [lines  (if (empty? lines) [""] lines)
        length (compute-length lines)
        leaves (split-into-leaves lines)]
    (if (= 1 (count leaves))
      (nth leaves 0)
      (text-node-from leaves length))))

(defn text-from-string
  "Create text from a string (split on line breaks)."
  [s]
  ;; limit -1 keeps trailing empty lines ("a\n" is two lines), as the
  ;; JavaScript split this was written against did
  (text-of (vec (str/split s #"\r\n?|\n" -1))))

(defn text-replace
  "Replace [from, to) with insert text. Core edit operation."
  [text from to insert]
  (let [parts  (decompose text 0 from [] OPEN_TO)
        parts  (if (pos? (t-length insert))
                 (decompose insert 0 (t-length insert) parts
                            (bit-or (if (pos? (count parts)) OPEN_FROM 0) OPEN_TO))
                 parts)
        parts  (decompose text to (t-length text) parts
                           (if (pos? (count parts)) OPEN_FROM 0))
        new-len (- (+ (t-length text) (t-length insert)) (- to from))]
    (cond
      (empty? parts)    (make-leaf [""] 0)
      (= 1 (count parts)) (nth parts 0)
      :else             (text-node-from parts new-len))))

(defn- check-line
  "Throws when n is not a line of text (1-based)."
  [text n]
  (when (or (< n 1) (> n (t-lines text)))
    (throw (ex-info (str "Line " n " out of range 1.." (t-lines text))
                    {:type :range-error :line n :lines (t-lines text)}))))

(defn text-line
  "Get line by 1-based line number. Returns {:from :to :text}."
  [text n]
  (check-line text n)
  (line-inner text (dec n) true 0 0))

(defn text-line-at
  "Get line containing character offset. Returns {:from :to :text}."
  [text pos]
  (let [pos (max 0 (min pos (t-length text)))]
    (line-inner text pos false 1 0)))

;; A line map is the costly value of a lookup: a compiled program never frees
;; what it builds (vs/docs/architecture.md, Memory), and a map of three keys is
;; ~14 KiB of slab where a string or a number is a few bytes. Code that runs on
;; every key (cursor movement, a terminal frame) asks for the part it needs.

(defn- line-number-inner [t target line-start offset]
  (if (leaf? t)
    (let [lines (:lines t)]
      (loop [i 0 ls line-start off offset]
        (let [end (+ off (vs.core/byte-count (nth lines i)))]
          (if (>= end target)
            ls
            (recur (inc i) (inc ls) (inc end))))))
    (let [children (:children t)]
      (loop [i 0 ls line-start off offset]
        (let [child (nth children i)
              end   (+ off (t-length child))]
          (if (>= end target)
            (line-number-inner child target ls off)
            (recur (inc i) (+ ls (t-lines child)) (+ end 1))))))))

(defn line-number-at
  "The 1-based number of the line containing character offset pos — the line
   text-line-at answers, by one descent of the tree, without building it."
  [text pos]
  (line-number-inner text (max 0 (min pos (t-length text))) 1 0))

(defn- line-text-inner [t k]
  (if (leaf? t)
    (nth (:lines t) k)
    (let [children (:children t)]
      (loop [i 0 k k]
        (let [child (nth children i)
              m     (t-lines child)]
          (if (< k m)
            (line-text-inner child k)
            (recur (inc i) (- k m))))))))

(defn line-text
  "The text of line n (1-based) — text-line's :text, without building the line."
  [text n]
  (check-line text n)
  (line-text-inner text (dec n)))

(defn- line-start-inner [t k offset]
  (if (leaf? t)
    (let [lines (:lines t)]
      (loop [i 0 off offset]
        (if (< i k)
          (recur (inc i) (+ off (vs.core/byte-count (nth lines i)) 1))
          off)))
    (let [children (:children t)]
      (loop [i 0 k k off offset]
        (let [child (nth children i)
              m     (t-lines child)]
          (if (< k m)
            (line-start-inner child k off)
            (recur (inc i) (- k m) (+ off (t-length child) 1))))))))

(defn line-start
  "The offset line n (1-based) starts at — text-line's :from, without building the line."
  [text n]
  (check-line text n)
  (line-start-inner text (dec n) 0))

(defn text-slice
  "Extract substring from..to."
  ([text from to]     (slice-string text from to "\n"))
  ([text from to sep] (slice-string text from to sep)))

;; ── Character boundaries ───────────────────────────────────────────
;; Offsets count UTF-8 bytes here (`count` and `subs` do); the JavaScript
;; host Veil was written against counted UTF-16 units, where a step of 1
;; was a character. A step that must be one character wide goes through
;; these, so no position lands inside a character.

(defn- cont-byte?
  "Is byte i of s a UTF-8 continuation byte (10xxxxxx)?"
  [s i]
  (let [b (.charCodeAt s i)]
    (and (>= b 128) (< b 192))))

(defn prev-char-pos
  "The position one character before pos (0 at the start)."
  [text pos]
  (if (<= pos 0)
    0
    (let [line (text-line-at text pos)
          from (:from line)]
      (if (<= pos from)
        (dec pos)                       ; the line break before this line
        (let [s (:text line)]
          (loop [i (dec (- pos from))]
            (if (and (pos? i) (cont-byte? s i))
              (recur (dec i))
              (+ from i))))))))

(defn next-char-pos
  "The position one character after pos (the length at the end)."
  [text pos]
  (let [len (t-length text)]
    (if (>= pos len)
      len
      (let [line (text-line-at text pos)
            from (:from line)
            s    (:text line)
            n    (vs.core/byte-count s)]
        (if (>= (- pos from) n)
          (inc pos)                     ; the line break after this line
          (loop [i (inc (- pos from))]
            (if (and (< i n) (cont-byte? s i))
              (recur (inc i))
              (+ from i))))))))

(defn char-column
  "How many characters of line-text lie before byte offset col."
  [line-text col]
  (loop [i 0 n 0]
    (if (>= i col)
      n
      (recur (inc i) (if (cont-byte? line-text i) n (inc n))))))

(defn column-offset
  "The byte offset of character column n in line-text (its length when the
   line is shorter)."
  [line-text n]
  (let [len (vs.core/byte-count line-text)]
    (loop [i 0 k 0]
      (cond
        (>= i len)               len
        (cont-byte? line-text i) (recur (inc i) k)
        (= k n)                  i
        :else                    (recur (inc i) (inc k))))))

(defn text-length
  "Total character count (O(1))."
  [text]
  (t-length text))

(defn text-lines
  "Total number of lines (O(1))."
  [text]
  (t-lines text))

(defn text-seq
  "Vector of line strings."
  [text]
  (flatten-text text))

(defn text->string
  "Convert entire document to string."
  ([text]     (slice-string text 0 (t-length text) "\n"))
  ([text sep] (slice-string text 0 (t-length text) sep)))

(defn text-depth
  "Tree depth (for testing)."
  [text]
  (if (leaf? text)
    1
    (+ 1 (text-depth (nth (:children text) 0)))))

(defn text-shares-child?
  "Check if two node trees share a child reference."
  [a b]
  (and (node? a) (node? b)
       (some (fn [ac]
               (some (fn [bc] (identical? ac bc))
                     (:children b)))
             (:children a))))
