;; dstack_test.vs — wave 8 P4 THE DATA STACK (kernel thread_word.vs; program_runtime.vs rt-ds-* rows; John ruled
;; 2026-12-06 7:13 PM ET: the arena is allowed). A temporary is bumped inside a mark / release, read in its own frame,
;; and dies at the release; one that ESCAPES is promoted first (rt-ds-escape) and outlives the release — NEGATIVE: its
;; value survives the next temporaries written over the same bytes. These rows are the frame lowering's; the tests call
;; them by hand, so every temporary here is read before its release and every kept one went through rt-ds-escape.
(ns dstack-test
  (:require [clojure.test :refer [deftest is testing]]))

(defn- stats [] (let [s (vs.core/rt-ds-stats)] [(bit-and s 1048575) (bit-shift-right s 20)]))

(deftest a-temporary-reads-its-value-and-dies-at-the-release
  (let [m (vs.core/rt-ds-mark)]
    (is (pos? m))
    (let [b (vs.core/rt-ds-box-i32 1000000)
          r (+ b 1)
          in (vs.core/rt-ds-in b)]     ;; read here: `is` closes over what its form names, and a capture is an escape
      (vs.core/rt-ds-release m)
      (is (= 1 in))
      (is (= 1000001 r)))
    (is (= m (vs.core/rt-ds-mark)) "the release put the pointer back")))

(deftest a-small-value-is-the-cached-box-never-a-temporary
  (let [m (vs.core/rt-ds-mark)
        b (vs.core/rt-ds-box-i32 100)]
    (is (= 0 (vs.core/rt-ds-in b)))
    (is (= 100 b))
    (vs.core/rt-ds-release m)))

;; NEGATIVE: a temporary that escapes into an atom is promoted, so the release and the next bumps over the same bytes
;; do not reach it
(deftest an-escaping-temporary-is-promoted-not-freed
  (let [a (atom nil)
        [u0 p0] (stats)
        m (vs.core/rt-ds-mark)
        b (vs.core/rt-ds-box-i32 7777777)
        k (vs.core/rt-ds-escape b)]
    (is (= 0 (vs.core/rt-ds-in k)))
    (reset! a k)
    (vs.core/rt-ds-release m)
    (let [m2 (vs.core/rt-ds-mark)
          over (vs.core/rt-ds-box-i32 1234567)   ;; the same 32 bytes b had
          same (= 1234567 over)]                 ;; compared here: `is` puts its operands in a list, and a temporary put
      (vs.core/rt-ds-release m2)                 ;; in a collection unpromoted traps (eve.vs _pscr_backstop)
      (is same))
    (is (= 7777777 @a))
    (is (= (+ p0 1) (second (stats))) "one promotion")))

;; a value that is no temporary passes rt-ds-escape as itself
(deftest escape-of-a-counted-value-is-itself
  (let [v [1 2 3]]
    (is (identical? v (vs.core/rt-ds-escape v)))))

;; ── THE DATA STACK'S RUNS (2026-12-22): a literal's items and a key's leaf ──
;; Each literal below is built at run time (its items are calls or locals), equals the same collection built by the
;; collection fns, keeps Clojure's order of evaluation, and leaves the stack as it found it.

(defn- used [] (first (stats)))
(defn- tick! [log x] (swap! log conj x) x)
(defn- ident [x] x)

(deftest a-wide-map-literal-of-temporaries
  (let [u (used) h (vs.core/rt-ds-hits)
        f (fn [i] {:a (+ i 1000000) :b (str "s" i) (ident :c) (ident i) "d" [i i] 5 (inc i) :e {:x (dec i)}})
        m (f 7)]
    (is (= m (assoc {} :a 1000007 :b "s7" :c 7 "d" [7 7] 5 8 :e {:x 6})))
    (is (= [:a :b :c "d" 5 :e] (keys m)) "an array map keeps the literal's order")
    (is (= 8 (get m 5)))
    (is (< h (vs.core/rt-ds-hits)))
    (is (= u (used)) "every run was given back")))

(deftest a-map-literal-past-eight-pairs
  (let [f (fn [i] {:k0 (ident i) :k1 (inc i) :k2 i :k3 i :k4 i :k5 i :k6 i :k7 i :k8 i :k9 (str i) 10 i "eleven" i})
        m (f 3)]
    (is (= 12 (count m)))
    (is (= m (into {} [[:k0 3] [:k1 4] [:k2 3] [:k3 3] [:k4 3] [:k5 3] [:k6 3] [:k7 3] [:k8 3] [:k9 "3"] [10 3] ["eleven" 3]])))
    (is (= (hash m) (hash (into {} (seq m)))))))

(deftest a-key-given-twice-at-run-time-keeps-the-last-value
  (let [f (fn [a b c d] {a 1 b 2 c 3 d (ident 4)})]
    (is (= {:x 4 :y 3} (f :x :x :y :x)))))

(deftest a-set-literal-of-temporaries
  (let [u (used)
        f (fn [i] #{(+ i 1000000) (str "a" i) (keyword (str "k" i)) [i] i})
        s (f 1)]
    (is (set? s))
    (is (= s (set [1000001 "a1" :k1 [1] 1])))
    (is (contains? s "a1"))
    (is (contains? s [1]))
    (is (= 1 (count ((fn [a b] #{a b (ident a)}) 5 5))))
    (is (= u (used)))))

(deftest vector-literals-of-temporaries
  (let [u (used)
        f2 (fn [i] [(+ i 1000000) (+ i 2000000)])
        f9 (fn [i] [(ident i) (inc i) (str i) nil :k (ident nil) [i] {:a (inc i)} false])
        f40 (fn [i] [(ident i) 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32 33 34
                     35 36 37 38 (inc i)])]
    (is (= [1000001 2000001] (f2 1)))
    (is (= (conj [] 1 2 "1" nil :k nil [1] {:a 2} false) (f9 1)))
    (is (= 40 (count (f40 0))))
    (is (= (concat (range 39) [1]) (f40 0)))
    (is (= (conj (f40 0) :z) (into [] (concat (range 39) [1 :z]))))
    (is (= u (used)))))

(deftest items-are-evaluated-in-order
  (let [log (atom [])]
    (is (= {1 2 3 4 5 6 7 8} {(tick! log 1) (tick! log 2) (tick! log 3) (tick! log 4) (tick! log 5) (tick! log 6)
                              (tick! log 7) (tick! log 8)}))
    (is (= [1 2 3 4 5 6 7 8] @log))
    (reset! log [])
    (is (= [1 2 3 4 5 6 7 8] [(tick! log 1) (tick! log 2) (tick! log 3) (tick! log 4) (tick! log 5) (tick! log 6)
                              (tick! log 7) (tick! log 8)]))
    (is (= [1 2 3 4 5 6 7 8] @log))))

;; an item that throws leaves no run behind: the run is taken only once every item is evaluated
(deftest an-item-that-throws-leaves-the-stack-as-it-was
  (let [u (used)
        f (fn [x] {:a (ident 1) :b 2 :c 3 :d (/ 1 x)})]
    (dotimes [_ 100] (is (= :caught (try (f 0) (catch ArithmeticException e :caught)))))
    (is (= {:a 1 :b 2 :c 3 :d 1} (f 1)))
    (is (= u (used)))))

;; what a literal builds outlives the frame that built it, and the next literals built over the same bytes
(deftest a-literal-s-items-escape-with-it
  (let [a (atom nil)]
    (dotimes [i 200]
      (reset! a {:i (+ i 1000000) :s (str "text " i) :v [(+ i 3000000) i] :n {:deep (+ i 5000000)}}))
    (dotimes [i 200] {:i (+ i 7000000) :s (str "other " i) :v [(+ i 8000000) i] :n {:deep (+ i 9000000)}})
    (is (= {:i 1000199 :s "text 199" :v [3000199 199] :n {:deep 5000199}} @a))))

;; THE KEY'S LEAF ON THE DATA STACK (persistent scratch): the writes and probes mint their keys there; the map keeps
;; its own copy of the bytes. Every key class $k7tokey answers, through assoc / dissoc / get / contains? / conj / disj.
(deftest keys-minted-on-the-stack-read-back
  (let [u (used)
        ks [0 1 -1 65535 65536 -70000 2147483647 -2147483648 4294967296 1.5 -0.0 "" "a" "é" ":a" (str "x" 1)
            (apply str (repeat 1948 "q")) (apply str (repeat 1949 "q")) (apply str (repeat 1950 "q")) (apply str (repeat 3000 "q"))
            :a :ns/b 'sym 'ns/sym \a nil true false [1 2] {:a 1} #{1} 1/2 10000000000000000000N]
        m (reduce (fn [m i] (assoc m (nth ks i) i)) {} (range (count ks)))
        s (reduce conj #{} ks)]
    (is (= (count ks) (count m)))
    (is (= (count ks) (count s)))
    (doseq [i (range (count ks))]
      (is (= i (get m (nth ks i) :none)) (str "key " i))
      (is (contains? m (nth ks i)))
      (is (contains? s (nth ks i))))
    (is (= (set (keys m)) s))
    (is (= {} (reduce dissoc m ks)))
    (is (= #{} (reduce disj s ks)))
    (is (= u (used)))))

(deftest sorted-maps-and-transients-over-stack-keys
  (let [u (used)
        sm (reduce (fn [m i] (assoc m (- 100 i) i)) (sorted-map) (range 100))
        tm (persistent! (reduce (fn [t i] (assoc! t (str "k" i) i)) (transient {}) (range 100)))
        td (persistent! (reduce (fn [t i] (dissoc! t (str "k" i))) (transient tm) (range 0 100 2)))]
    (is (= (range 1 101) (keys sm)))
    (is (= 100 (count tm)))
    (is (= 50 (count td)))
    (is (= 51 (get td "k51")))
    (is (nil? (get td "k50")))
    (is (= u (used)))))

