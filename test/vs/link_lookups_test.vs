(ns link-lookups-test
  "ONE ANSWER PER CALLEE (src/vs/kernel/wasm/boot.vs, lk_dres1 and lk_dself; 2026-12-26). The link's patch pass keeps the
   answer of each call site in a table, so a callee is looked up once and not once per site. A table is right only while two
   questions with different answers never share a row, so this file runs the shipped text of lk_dres1, lk_dself and
   lk_self_def, read out of boot.vs, over a memory of its own, against a lookup whose answer differs for every leaf, arity,
   program flag and shadowed member, and compares site by site:

     the-table-answers-what-the-lookup-answers   every answer and its keep word (L+852) are the lookup's own, and the
                                                 lookup is asked once per question
     a-site-of-its-own-goes-past-the-table       a body whose def may shadow the member it names; a site that prints a row
     a-full-table-and-the-last-row               past 100,000 rows; a probe that runs over the table's end
     each-part-of-the-key-is-needed              the same run with one part of the text taken out: every one must answer
                                                 wrong, so this file is red when the key loses a part
     only-a-program-link-has-a-table             lk_dpatch makes it when neither L+676 (a pair link) nor L+624 (THE DELTA)
                                                 is set

   The forms are run here (`code`), because no test can call a function of the linker; the compiled linker is held by
   every program the suite links."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]))

(defn- slurp-try [p] (try (slurp p) (catch Exception e (slurp (str "/" p)))))
(def boot (slurp-try "src/vs/kernel/wasm/boot.vs"))

(defn- form-text
  "the text of boot.vs from the defn of `nm` on, up to the next defn: read-string takes its first form"
  [nm]
  (let [at (or (str/index-of boot (str "(wasm/defn- " nm " ")) (throw (ex-info (str "boot.vs has no " nm) {})))
        end (or (str/index-of boot "(wasm/defn" (+ at 10)) (count boot))]
    (subs boot at end)))

;; ── the memory: words 0 … , L at 4096, the defs at 8192, the table at 65536 ──
(def L 4096)
(def DEFS 8192)
(def T 65536)
(def T-WORDS 524292)   ; 16 + 131,072 x 16 bytes
(def mem (atom nil))   ; an int array, a new one for each run (`fresh!`)
(defn- i32 [x] (unchecked-int x))
(defn- u32 [x] (bit-and x 0xffffffff))
(defn- ld [a] (aget @mem (quot a 4)))
(defn- st! [a v] (aset @mem (quot a 4) (i32 v)))

;; ── the forms run: each is turned once into a function of its locals `e`, an object array. The statements lk_dres1,
;; lk_dself and lk_self_def are written in, and no other. A jump is a vector, [:ret v] or [:br label], and ends the
;; statements around it ──
(def fns (atom {}))     ; name -> a function of the arguments
(declare code)

(defn- steps [slots xs]
  (let [fs (mapv (fn [x] (code slots x)) xs) n (count fs)]
    (fn [e] (loop [i 0 v 0] (if (or (= i n) (vector? v)) v (recur (inc i) ((nth fs i) e)))))))

(defn- slot! [slots s] (or (get @slots s) (let [i (count @slots)] (swap! slots assoc s i) i)))

(defn- address [slots a more]
  (let [f (code slots a) o (if (= :offset (first more)) (second more) 0)] (fn [e] (+ (u32 (f e)) o))))

(def two
  {'wasm/+ + 'wasm/- - 'wasm/* (fn [p q] (unchecked-multiply p q)) 'wasm/bit-or bit-or 'wasm/bit-and bit-and 'wasm/bit-xor bit-xor
   'wasm/shl (fn [p q] (bit-shift-left p q)) 'wasm/shr-u (fn [p q] (unsigned-bit-shift-right (u32 p) q))
   'wasm/= (fn [p q] (if (= p q) 1 0)) 'wasm/not= (fn [p q] (if (= p q) 0 1))
   'wasm/>=u (fn [p q] (if (>= (u32 p) (u32 q)) 1 0)) 'wasm/<u (fn [p q] (if (< (u32 p) (u32 q)) 1 0))})

(defn- code [slots x]
  (cond
    (number? x) (fn [_] x)
    (symbol? x) (let [i (slot! slots x)] (fn [e] (aget e i)))
    :else
    (let [h (first x) a (second x) b (nth x 2 nil) c (nth x 3 nil) op (get two h)]
      (cond
        op (let [f (code slots a) g (code slots b)] (fn [e] (i32 (op (f e) (g e)))))
        (= h 'wasm/i32-load) (let [f (address slots a (drop 2 x))] (fn [e] (ld (f e))))
        (= h 'wasm/i32-store) (let [f (address slots a (drop 3 x)) g (code slots b)] (fn [e] (st! (f e) (g e)) 0))
        (= h 'wasm/set!) (let [i (slot! slots a) f (code slots b)] (fn [e] (aset e i (f e)) 0))
        (= h 'wasm/when) (let [f (code slots a) g (steps slots (drop 2 x))] (fn [e] (if (= 0 (f e)) 0 (g e))))
        (= h 'wasm/if) (let [f (code slots a) g (code slots b) k (code slots c)] (fn [e] (if (= 0 (f e)) (k e) (g e))))
        (= h 'wasm/zero?) (let [f (code slots a)] (fn [e] (if (= 0 (f e)) 1 0)))
        (= h 'wasm/let) (steps slots (concat (map (fn [[k v]] (list 'wasm/set! k v)) (partition 2 a)) (drop 2 x)))
        (= h 'wasm/do) (steps slots (rest x))
        (= h 'wasm/return) (let [f (code slots a)] (fn [e] [:ret (f e)]))
        (= h 'wasm/br) (fn [_] [:br a])
        (= h 'wasm/br-if) (let [f (code slots b)] (fn [e] (if (= 0 (f e)) 0 [:br a])))
        (= h 'wasm/block) (let [g (steps slots (drop 2 x))] (fn [e] (let [v (g e)] (if (= v [:br a]) 0 v))))
        (= h 'wasm/loop) (let [g (steps slots (drop 2 x))] (fn [e] (loop [v [:br a]] (if (= v [:br a]) (recur (g e)) v))))
        (= "wasm" (namespace h)) (throw (ex-info (str "this file does not know " h) {}))
        :else (let [nm (str h) fs (mapv (fn [y] (code slots y)) (rest x))]
                (fn [e] (apply (or (get @fns nm) (throw (ex-info (str "no function " nm) {}))) (mapv (fn [f] (f e)) fs))))))))

(defn- function [ps body]
  (let [slots (atom {}) _ (doseq [p ps] (slot! slots p)) g (steps slots body) n (count @slots)]
    (fn [& args] (let [e (object-array n)] (loop [i 0 as (seq args)] (when as (aset e i (first as)) (recur (inc i) (next as)))) (let [v (g e)] (if (vector? v) (second v) v))))))

(defn- run-fn [nm args] (apply (get @fns nm) args))

(defn- load-form! [nm text]
  (let [[_ _ _ ps & body] (read-string text)] (swap! fns assoc nm (function ps body))))

;; ── the lookup the table stands in front of ──
;; Def i is body FIRST + i; the defs of `members` name a member of the template, whose leaf is (leaf i). As in the linker, a
;; site that calls such a member gets the def's own body, but inside that def the template's.
(def FIRST 700)
(def members #{3 5})
(def n-defs 12)
(defn- leaf [i] (+ 1000000 (* 24 i)))
(def rowed (leaf 7))    ; a site of this leaf prints a row each time it is looked up ($lk_optdirect)
(def asked (atom 0))
(def answers (atom {})) ; question -> its number: two questions never have one answer

(defn- lookup [l k n]
  (swap! asked inc)
  (when (= k rowed) (st! (+ l 1020) (inc (ld (+ l 1020)))))
  (let [body (dec (ld (+ l 956)))
        own (some (fn [i] (and (= k (leaf i)) (= body i))) members)
        q [k n (ld (+ l 292)) (boolean own)]
        a (or (get @answers q) (let [a (count @answers)] (swap! answers assoc q a) a))]
    (st! (+ l 852) (mod a 3))
    (+ 5000 a)))

(defn- fresh! []
  (reset! mem (int-array (+ (quot T 4) T-WORDS)))
  (reset! asked 0)
  (reset! answers {})
  (st! (+ L 36) FIRST)
  (st! (+ L 348) DEFS)
  (st! (+ L 352) n-defs)
  (dotimes [i n-defs]
    (st! (+ DEFS (* 12 i)) (leaf i))
    (st! (+ DEFS (* 12 i) 4) (+ FIRST i))))

(defn- site!
  "one call site as lk_dpatch asks for it: [body (from 0) · leaf · arity · program flag] -> [the callee · its keep word]"
  [f [body k n flag]]
  (st! (+ L 956) (inc body))
  (st! (+ L 292) flag)
  (st! (+ L 852) -1)
  (let [e (f k n)] [e (ld (+ L 852))]))

(def by-table (fn [k n] (run-fn "lk_dres1" [L T k n])))
(def by-lookup (fn [k n] (lookup L k n)))

(def texts {"lk_dres1" (form-text "lk_dres1") "lk_dself" (form-text "lk_dself") "lk_self_def" (form-text "lk_self_def")})

(defn- shipped! []
  (reset! fns {"lk_dres" lookup
               "lk_defmember" (fn [_ i d] (if (contains? members i) 1 0))})
  (doseq [[nm t] texts] (load-form! nm t)))

;; the rows: where a question starts to look ($lk_dres1's product), and a row written by hand
(defn- q-of [n flag] (bit-or n (bit-shift-left flag 16)))
(defn- row-of [k q] (unsigned-bit-shift-right (u32 (unchecked-multiply (bit-xor k (* q 40503)) -1640531535)) 15))
(defn- row-at [i] (+ T 16 (* 16 (bit-and i 131071))))
(defn- put-row! [i k q e w] (st! (row-at i) k) (st! (+ (row-at i) 4) q) (st! (+ (row-at i) 8) e) (st! (+ (row-at i) 12) w))

(defn- in-the-way
  "the site [body k n flag] asked when the row it starts at holds the answered question of leaf k0 at q0 -> is it right?"
  [k0 q0 [_ k n flag :as s]]
  (put-row! (row-of k (q-of n flag)) k0 q0 4321 7)
  (= (site! by-table s) (site! by-lookup s)))

;; ten leaves at two arities, both flags, from seven bodies, all of it twice: 560 sites
(def sites (let [round (for [body (range 7) k (range 1 11) n [1 2] flag [0 1]] [body (leaf k) n flag])] (vec (concat round round))))

(defn- wrong
  "how many of these sites, and of three whose row is another question's, the table answers otherwise than the lookup"
  [sites]
  (+ (count (remove (fn [s] (= (site! by-table s) (site! by-lookup s))) sites))
     (count (remove true? [(in-the-way (leaf 40) (q-of 1 0) [0 (leaf 41) 1 0])      ; another leaf
                           (in-the-way (leaf 42) (q-of 1 0) [0 (leaf 42) 2 0])      ; the leaf at another arity
                           (in-the-way (leaf 43) (q-of 1 0) [0 (leaf 43) 1 1])])))) ; the leaf from a program's record

(deftest the-table-answers-what-the-lookup-answers
  (shipped!)
  (fresh!)
  (is (= 0 (wrong sites)) "every site's callee and keep word")
  (testing "each question is put once"
    (fresh!)
    (let [plain (remove (fn [[body k _ _]] (or (contains? members body) (= k rowed))) sites)]
      (doseq [s plain] (site! by-table s))
      (is (= (count (set (map (fn [[_ k n flag]] [k n flag]) plain))) @asked))
      (is (< @asked (count plain))))))

(deftest a-site-of-its-own-goes-past-the-table
  (shipped!)
  (fresh!)
  (testing "THE SELF TEST: def 3 names the member it calls; elsewhere that leaf is def 3"
    (let [[outside] (site! by-table [0 (leaf 3) 1 0])
          [inside] (site! by-table [3 (leaf 3) 1 0])
          [after] (site! by-table [1 (leaf 3) 1 0])]
      (is (not= outside inside))
      (is (= outside after))))
  (testing "a leaf whose lookup prints a row prints one at each site"
    (let [n (ld (+ L 1020))]
      (dotimes [i 5] (site! by-table [0 rowed 1 0]))
      (is (= (+ n 5) (ld (+ L 1020))))))
  (testing "no leaf (§5.3's tail) and no table: the lookup itself"
    (let [n @asked]
      (site! by-table [0 0 1 0])
      (site! by-table [0 0 1 0])
      (site! (fn [k n] (run-fn "lk_dres1" [L 0 k n])) [0 (leaf 1) 1 0])
      (site! (fn [k n] (run-fn "lk_dres1" [L 0 k n])) [0 (leaf 1) 1 0])
      (is (= (+ n 4) @asked)))))

(deftest a-full-table-and-the-last-row
  (shipped!)
  (fresh!)
  (testing "99,999 rows: one more is kept, the next is answered and not kept"
    (st! T 99999)
    (let [a (site! by-table [0 (leaf 1) 1 0]) n @asked]
      (is (= a (site! by-table [0 (leaf 1) 1 0])))
      (is (= n @asked) "kept")
      (is (= 100000 (ld T)))
      (let [b (site! by-table [0 (leaf 2) 1 0])]
        (is (= b (site! by-table [0 (leaf 2) 1 0])))
        (is (= (+ n 2) @asked) "looked up twice")
        (is (= 100000 (ld T))))))
  (testing "a probe goes on from the last row to the first"
    (fresh!)
    ;; the leaves whose product is 2^32 - 1 and 2^32 - 2: 244002641 is the multiplier's inverse mod 2^32
    (let [ks (map (fn [y] (i32 (bit-xor (u32 (unchecked-multiply y 244002641)) 40503))) [0xffffffff 0xfffffffe])
          [a b] (map (fn [k] (site! by-table [0 k 1 0])) ks)]
      (is (= [131071 131071] (map (fn [k] (row-of k 1)) ks)))
      (is (not= a b))
      (is (= (second ks) (ld (+ T 16))) "the second question is in row 0")
      (is (= [a b] (map (fn [k] (site! by-table [0 k 1 0])) ks)))
      (is (= 2 @asked)))))

;; [what is taken out · the function · its text · what stands there instead]
(def cuts
  [["the arity" "lk_dres1" "(wasm/bit-or n (wasm/shl" "(wasm/bit-or 0 (wasm/shl"]
   ["the program flag" "lk_dres1" "(wasm/shl (wasm/i32-load L :offset 292) 16)" "0"]
   ["the leaf" "lk_dres1" "(wasm/= (wasm/i32-load s) k)" "1"]
   ["the arity and flag of the row" "lk_dres1" "(wasm/= (wasm/i32-load s :offset 4) q)" "1"]
   ["the shadowing body" "lk_dres1" "(wasm/when (wasm/i32-load T :offset 8) (wasm/return (lk_dres L k n)))" ""]
   ["the next body" "lk_dres1" "(wasm/not= (wasm/i32-load T :offset 4) (wasm/i32-load L :offset 956))" "(wasm/zero? (wasm/i32-load T :offset 4))"]
   ["the body's own def" "lk_dself" "(wasm/when (lk_self_def L a)" "(wasm/when 0"]
   ["the keep word" "lk_dres1" "(wasm/i32-store L (wasm/i32-load s :offset 12) :offset 852)" ""]])

(defn- standing? [t part from] (some? (str/index-of t part from)))

(def some-sites (vec (filter (fn [[body k _ _]] (and (contains? #{0 3} body) (contains? #{(leaf 3) (leaf 4)} k))) sites)))   ; 32 of them

(deftest each-part-of-the-key-is-needed
  (doseq [[what nm part instead] cuts]
    (shipped!)
    (fresh!)
    (let [t (get texts nm)]
      (is (= [true false] [(standing? t part 0) (standing? t part (inc (or (str/index-of t part) 0)))]) (str what ": its text stands once in " nm))
      (load-form! nm (str/replace t part instead))
      (is (pos? (wrong some-sites)) (str "without " what " no site is answered wrong"))))
  (testing "the printed rows"
    (shipped!)
    (fresh!)
    (load-form! "lk_dres1" (str/replace (get texts "lk_dres1") "(wasm/= (wasm/i32-load L :offset 1020) o)" "1"))
    (dotimes [i 5] (site! by-table [0 rowed 1 0]))
    (is (= 1 (ld (+ L 1020))) "kept, the leaf's row is printed once and not five times")))

(deftest only-a-program-link-has-a-table
  (shipped!)
  (let [t (form-text "lk_dpatch")
        made '[(wasm/set! T (lk_alloc L 2097168)) (wasm/memory-fill T 0 2097168)]
        [[_ cnd] & more] (filter (fn [x] (and (seq? x) (= 'wasm/when (first x)) (= made (vec (drop 2 x))))) (tree-seq seq? seq (read-string t)))]
    (is (and cnd (nil? more)) "one place makes the table, and writes it empty")
    (is (= (* 4 T-WORDS) 2097168))
    (doseq [[pair delta table] [[0 0 1] [1 0 0] [0 1 0] [1 1 0]]]
      (st! (+ L 676) pair)
      (st! (+ L 624) delta)
      (is (= table ((function '[L] [cnd]) L)) (str "L+676 " pair ", L+624 " delta)))
    (is (str/includes? t "(lk_dres1 L T (wasm/i32-load a :offset 12) (wasm/i32-load a :offset 16))"))))
