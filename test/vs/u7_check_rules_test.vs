;; vs-test-timeout: 300
(ns u7-check-rules-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.1-2.7, §3 steps 3 and 4): the rules, one by one, over
   hand-written CIRs. For each, the inference's certificate is what the rule says and the checker accepts it; then the
   certificate is tampered with and the checker refuses it for the reason the spec names. Also: what has no bound gets
   a `cost none` certificate that checks; claims as read from a name's metadata; a declared claim the certificate does
   not prove is refused by name; numbers the checker will not compute with (negative, past its cap) are refused."
  (:require [vs.cost.axioms :as axioms]
            [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

(defn- lf [c m] {:const c :coef m})
(defn- lines [text] (str/split-lines text))
(defn- line [text prefix] (first (filter (fn [l] (str/starts-with? l prefix)) (lines text))))
(defn- edit [text f] (str/join "\n" (keep f (lines text))))
(defn- swap-line [text prefix new] (edit text (fn [l] (if (str/starts-with? l prefix) new l))))
(defn- whys [text] (set (map :why (:refused (check/check text)))))
(defn- bound-of [cir] (:bound (check/check (infer/certificate cir {}))))

;; (defn f [a b] (let [x (+ a b)] (if (< x 0) [] (conj [] x))))
(def branchy
  [0 :defn "t/f" ["a" "b"]
   [1 :let "x" [2 :op "+" ["raw" "raw"] [3 :var "a"] [4 :var "b"]]
    [5 :if [6 :op "<" ["raw" "raw"] [7 :var "x"] [8 :const 0]]
     [9 :op "vector" []]
     [10 :op "conj" ["any" "raw"] [11 :op "vector" []] [12 :var "x"]]]]])

(deftest r2-r3-r4-an-op-a-let-and-the-dearer-branch
  (let [cert (infer/certificate branchy {})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= (lf [23 2] {}) (:bound r))
        "the conj branch: the inner vector's root, the conj's ten, and its scope's keep of the result (S1), a half")
    (is (= "cost lp c.10 23/2" (line cert "cost lp c.10 ")))
    (is (= "cost lp c.5 23/2" (line cert "cost lp c.5 ")))
    (is (= (lf [10 1] {}) (:kept r)) "a conj's result holds its own nine and what its vector holds; the long x, none")
    (is (nil? (:c15 r)) "a conj row bounds no class-15 bytes")
    (is (= "cost v1 resources=blocks" (subs (line cert "cost v1 ") 0 24)))
    ;; the cheaper branch written as the if's cost: R4's row for the other branch fails
    (let [forged (-> cert (swap-line "cost lp c.5 " "cost lp c.5 1") (swap-line "cost lp c.1 " "cost lp c.1 1")
                     (swap-line "cost bound blocks " "cost bound blocks 1") (swap-line "cost kept blocks " "cost kept blocks 9"))
          bad (:refused (check/check forged))]
      (is (some (fn [x] (and (= :constraint (:why x)) (= :R4 (:rule x)) (= 5 (:node x)))) bad) (pr-str bad)))
    ;; an op's cost under its axiom: R2
    (let [bad (:refused (check/check (swap-line cert "cost lp c.10 " "cost lp c.10 10")))]
      (is (some (fn [x] (and (= :constraint (:why x)) (= :R2 (:rule x)) (= 10 (:node x)))) bad) (pr-str bad)))
    ;; a kept line under what the tail may hold
    (is (contains? (whys (swap-line cert "cost kept blocks " "cost kept blocks 9")) :bound))))

;; what a result holds: its own blocks and what its arguments hold, a let's local what its init holds
(deftest kept-follows-what-the-result-is-built-from
  (let [kept-of (fn [cir] (:kept (check/check (infer/certificate cir {}))))]
    ;; (defn two [x] (let [v (conj [] x)] (conj v x))): the outer conj holds its eight and the nine v holds (the
    ;; inner conj's eight and its vector's root), of the nineteen the call may allocate
    (is (= (lf [17 1] {})
           (kept-of [0 :defn "t/two" ["x"]
                     [1 :let "v" [2 :op "conj" ["any" "any"] [3 :op "vector" []] [4 :var "x"]]
                      [5 :op "conj" ["any" "any"] [6 :var "v"] [7 :var "x"]]]])))
    ;; (defn n-of [x] (let [v (conj [] x)] (count v))): a count holds nothing of the vector it read, and the number it
    ;; answers raw is boxed by the call shape, not the body (§7 Q10, ruling (ii)): the result holds nothing of the call
    (is (= (lf [0 1] {})
           (kept-of [0 :defn "t/n-of" ["x"]
                     [1 :let "v" [2 :op "conj" ["any" "any"] [3 :op "vector" []] [4 :var "x"]]
                      [5 :op "count" ["any"] [6 :var "v"]]]])))
    ;; (defn onto [v x] (conj v x)): a parameter's blocks are the caller's, not this call's
    (is (= (lf [8 1] {}) (kept-of [0 :defn "t/onto" ["v" "x"] [1 :op "conj" ["any" "any"] [2 :var "v"] [3 :var "x"]]])))))

;; (defn half [n] (loop [i 0 v []] (if (< i (quot n 2)) (recur (inc i) (conj v i)) v)))
(def half
  [0 :defn "t/half" ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :op "quot" ["raw" "raw"] [8 :var "n"] [9 :const 2]]]
     [10 :recur [11 :op "inc" ["raw"] [12 :var "i"]]
                [13 :op "conj" ["any" "raw"] [14 :var "v"] [15 :var "i"]]]
     [16 :var "v"]]]])

(deftest r7-a-counted-loop-and-its-potential
  (let [cert (infer/certificate half {})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= (lf [13 2] {"n" [23 4]}) (:bound r))
        (str "a trip: the conj's ten, its keep (a half) and its supersession (1), n/2 trips; and once, the empty "
             "vector's root, the carry scope (1), the builder (4) and the loop's keep of its vector (a half)"))
    (is (= "cost lp p.1 23/2" (line cert "cost lp p.1 ")))
    (is (= (:bound r) (:kept r)) "the loop's vector is the result: it may hold all the call allocated")
    (is (= (infer/solve (infer/constraints half nil {} nil)) (:lp (infer/parse-certificate cert))))
    (is (contains? (whys (swap-line cert "cost lp p.1 " "cost lp p.1 9")) :constraint))
    (is (contains? (whys (swap-line cert "cost lp p.1 " "cost lp p.1 10 n:1")) :constraint)
        "a potential under a trip's cost, or one whose product with the count the bound does not cover")))

;; a loop that counts DOWN: no rule counts its trips, but nothing in it costs anything (R9). It answers a boolean
(def down
  [0 :defn "t/down" ["n"]
   [1 :loop [["i" [2 :var "n"]]]
    [3 :if [4 :op ">" ["raw" "raw"] [5 :var "i"] [6 :const 0]]
     [7 :recur [8 :op "dec" ["raw"] [9 :var "i"]]]
     [10 :op "<=" ["raw" "raw"] [11 :var "i"] [12 :const 0]]]]])

;; the same loop answering its long: a loop local bound to a parameter may answer the parameter's own box (MEASURED,
;; U7 §5 probes 14-15: past 2^31 the stay carries it in a class-5 keep block), so the definition is not raw-result and
;; S6 charges the long's box in the body at its row's 3 blocks (a wide long is boxed over its two words)
(def down-long
  [0 :defn "t/down3" ["n"]
   [1 :loop [["i" [2 :var "n"]]]
    [3 :if [4 :op ">" ["raw" "raw"] [5 :var "i"] [6 :const 0]]
     [7 :recur [8 :op "dec" ["raw"] [9 :var "i"]]]
     [10 :var "i"]]]])

;; the same loop, allocating each trip: no bound
(def down-allocating
  [0 :defn "t/down2" ["n"]
   [1 :loop [["i" [2 :var "n"]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op ">" ["raw" "raw"] [6 :var "i"] [7 :const 0]]
     [8 :recur [9 :op "dec" ["raw"] [10 :var "i"]] [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     [14 :var "v"]]]])

(deftest r9-a-loop-that-costs-nothing-needs-no-count
  (let [cert (infer/certificate down {:claims [[:no-alloc]]})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)))
    (is (check/lf-zero? (:c15 r)) "every row it uses bounds class 15 at zero")
    (is (= [[:no-alloc]] (:claims r)))
    (is (nil? (line cert "cost lp p.")) "no potential: the rule is R9"))
  (let [cert (infer/certificate down-long {})
        r (check/check cert)]
    (is (not (check/raw-result? down-long)) "its local's source is a parameter")
    (is (:ok r) (pr-str (:refused r)))
    (is (= (lf [3 1] {}) (:bound r)) "S6: the long's box in the body, a wide long's two words included")
    (is (= (lf [1 1] {}) (:kept r)) "the box is the result's; the two word boxes are freed")
    (is (= "cost lp c.10 3" (line cert "cost lp c.10 ")))
    (is (contains? (whys (swap-line cert "cost lp c.10 " "cost lp c.10 0")) :constraint) "the box written away")
    (is (= :exceeds (:why (:vs.cost/refused (ex-data (try (infer/def-certificate! "t/down3" down-long [[:no-alloc]] {})
                                                           nil (catch :default e e))))))
        "so a ^:no-alloc claim on it is refused"))
  ;; a loop whose local starts at a constant answers raw: its box is the call shape's, the harness's row, and no rule
  ;; charges it (§7 Q10, ruling (ii)), so ^:no-alloc is proved of it
  (let [up [0 :defn "t/up" ["n"]
            [1 :loop [["i" [2 :const 0]]]
             [3 :if [4 :op "<" ["raw" "raw"] [5 :var "i"] [6 :var "n"]]
              [7 :recur [8 :op "inc" ["raw"] [9 :var "i"]]]
              [10 :var "i"]]]]
        cert (infer/certificate up {:claims [[:no-alloc]]})
        r (check/check cert)]
    (is (check/raw-result? up))
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)) "the long it answers is the call shape's box, not the body's")
    (is (check/lf-zero? (:kept r)))
    (is (= "cost lp c.10 0" (line cert "cost lp c.10 ")))
    (is (= [[:no-alloc]] (:claims r))))
  ;; a raw number on one branch and a parameter's vector on the other: the long is boxed in the body where the branches
  ;; meet, by name as through a fn value (MEASURED, U7 §5 probe 14: 1 block of class 3), so S6 charges it
  (let [either [0 :defn "t/either" ["n" "v"]
                [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 5]]
                 [5 :op "+" ["raw" "raw"] [6 :var "n"] [7 :const 70000]]
                 [8 :var "v"]]]
        cert (infer/certificate either {})
        r (check/check cert)]
    (is (not (check/raw-result? either)))
    (is (:ok r) (pr-str (:refused r)))
    (is (= (lf [3 1] {}) (:bound r)) "S6: the long's box, made in the body")
    (is (= (lf [1 1] {}) (:kept r)) "the box is the result's, and the result holds no more than the call made")
    (is (= "cost lp c.5 3" (line cert "cost lp c.5 ")))
    (is (contains? (whys (swap-line cert "cost lp c.5 " "cost lp c.5 0")) :constraint) "the box written away")
    (is (= :exceeds (:why (:vs.cost/refused (ex-data (try (infer/def-certificate! "t/either" either [[:no-alloc]] {})
                                                           nil (catch :default e e))))))
        "so a ^:no-alloc claim on it is refused"))
  ;; a let of a parameter answers the parameter's own box (MEASURED, probe 14: 0 blocks at 100,000), so it is not raw
  (is (not (check/raw-result? [0 :defn "t/alias" ["x"]
                               [1 :let "y" [2 :var "x"]
                                [3 :if [4 :op "<" ["raw" "raw"] [5 :var "y"] [6 :const 0]] [7 :const 0] [8 :var "y"]]]])))
  (let [cert (infer/certificate down-allocating {})
        r (check/check cert)]
    (is (= "cost none :loop 1" (line cert "cost none ")))
    (is (= [:loop 1] (:none r)))
    (is (:ok r) "a certificate that states no bound checks")))

;; (defn walk [xs] (loop [s (seq xs) k 0] (if s (recur (next s) (inc k)) k))): R8's shape, but seq and next have no row
(def seq-walk
  [0 :defn "t/walk" ["xs"]
   [1 :loop [["s" [2 :op "seq" ["any"] [3 :var "xs"]]] ["k" [4 :const 0]]]
    [5 :if [6 :var "s"]
     [7 :recur [8 :op "next" ["any"] [9 :var "s"]] [10 :op "inc" ["raw"] [11 :var "k"]]]
     [12 :var "k"]]]])

(deftest an-op-with-no-row-has-no-bound
  (let [cert (infer/certificate seq-walk {})]
    (is (= "cost none :no-axiom 2" (line cert "cost none ")))
    (is (:ok (check/check cert)))
    (is (nil? (axioms/row "seq" ["any"])) "when seq and next get rows, this becomes R8's positive test")))

(deftest r10-a-closure-and-r11-anything-else
  (let [clo [0 :defn "t/adder" ["k"] [1 :fn ["k"]]]
        r (check/check (infer/certificate clo {}))]
    (is (:ok r) (pr-str (:refused r)))
    (is (= (lf [1 1] {}) (:bound r)))
    (is (= (lf [1 1] {}) (:kept r)) "a :fn in tail position: the result may hold all the call allocated"))
  (let [cert (infer/certificate [0 :defn "t/dyn" ["f"] [1 :any "a call through resolve"]] {})
        r (check/check cert)]
    (is (= "cost none :any 1" (line cert "cost none ")))
    (is (:ok r))
    (is (= [:any 1] (:none r)))
    ;; a bound written over an :any node is refused: R11 has no row that can hold
    (let [forged (str "cost v1 resources=blocks axioms=" (axioms/axioms-id) "\n"
                      "cost cir [0 :defn \"t/dyn\" [\"f\"] [1 :any \"a call through resolve\"]]\n"
                      "cost lp c.1 0\ncost bound blocks 0")
          bad (:refused (check/check forged))]
      (is (some (fn [x] (and (= :constraint (:why x)) (= :R11 (:rule x)))) bad) (pr-str bad)))))

;; (defn g [n] (if (< n 1) 0 (g (dec n)))) and the same with an allocation a call
(def self-zero
  [0 :defn "t/g" ["n"]
   [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 1]]
    [5 :const 0]
    [6 :call "t/g" [7 :op "dec" ["raw"] [8 :var "n"]]]]])

(def self-allocating
  [0 :defn "t/h" ["n"]
   [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 1]]
    [5 :op "vector" []]
    [6 :let "r" [7 :call "t/h" [8 :op "dec" ["raw"] [9 :var "n"]]] [10 :op "conj" ["any" "raw"] [11 :var "r"] [12 :var "n"]]]]])

(deftest r12-a-self-call
  (let [cert (infer/certificate self-zero {:claims [[:no-alloc]]})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (check/lf-zero? (:bound r)) "a cycle whose costs are all zero solves at zero"))
  (let [cert (infer/certificate self-allocating {})]
    (is (= "cost none :recursion 7" (line cert "cost none ")))
    (is (:ok (check/check cert)))))

;; (defn caller [xs k] (t/callee xs k)) with callee's bound 2 + 3·|$0|, its result holding at most 1 block
(def caller
  [0 :defn "t/caller" ["xs" "k"] [1 :call "t/callee" [2 :var "xs"] [3 :var "k"]]])
(def callee-sig {"t/callee" {"blocks" (lf [2 1] {"$0" [3 1]}) "c15" (lf [0 1] {}) "kept" (lf [1 1] {})}})

(deftest r5-a-call-costs-its-callees-bound
  (let [cert (infer/certificate caller {:callees callee-sig})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= (lf [5 2] {"xs" [3 1]}) (:bound r)) "the callee's bound and its scope's keep of the result (S1), a half")
    (is (= (lf [1 1] {}) (:kept r)))
    (is (= "cost callee t/callee blocks 2 $0:3" (line cert "cost callee t/callee blocks ")))
    (is (contains? (whys (swap-line cert "cost lp c.1 " "cost lp c.1 2 xs:2")) :constraint))
    ;; a callee's kept form past linear terms is read as all the call allocated, so a kept of 1 no longer follows. Before
    ;; (the products unit, U7 §2.8): the checker read the linear terms alone, and the kept of 1 checked
    (is (= #{:bound} (whys (swap-line cert "cost callee t/callee kept " "cost callee t/callee kept 1 $0,$1:1"))))
    ;; with no bound for the callee there is none for the caller
    (is (= "cost none :callee 1" (line (infer/certificate caller {}) "cost none ")))
    ;; a callee's size term on an argument that has no size
    (let [c2 [0 :defn "t/caller2" ["xs"] [1 :call "t/callee" [2 :op "vector" []] [3 :var "xs"]]]]
      (is (= "cost none :size 1" (line (infer/certificate c2 {:callees callee-sig}) "cost none "))))
    ;; sig-of: a certificate as its callers read it
    (is (= {"blocks" (lf [5 2] {"$0" [3 1]}) "c15" (lf [0 1] {}) "kept" (lf [1 1] {})} (infer/sig-of cert)))))

;; S7 (U7 §2.4b): a number in raw flight passed as a call's argument is boxed on its way into the callee's generic
;; entry, at the box's row (3 blocks); a parameter is its own box and a constant in -1024..65535 a permanent one. MEASURED
;; 2026-12-16 on the probe pair pmt4: (defn down3 [n] (if (< n 1) 0 (let [m (dec n)] (down3 m)))) was certified bound 0
;; and read 68,899 blocks at n = 100,000. (defn hand-on [n] (let [m (inc n)] (t/id <arg>))), t/id allocating nothing
(def id-sig {"t/id" {"blocks" (lf [0 1] {}) "c15" (lf [0 1] {}) "kept" (lf [0 1] {})}})
(defn- hand-on [arg] [0 :defn "t/hand-on" ["n"] [1 :let "m" [2 :op "inc" ["raw"] [3 :var "n"]] [4 :call "t/id" arg]]])
(def down3
  [0 :defn "t/down3" ["n"]
   [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 1]]
    [5 :const 0]
    [6 :let "m" [7 :op "dec" ["raw"] [8 :var "n"]] [9 :call "t/down3" [10 :var "m"]]]]])

(deftest s7-a-raw-argument-is-boxed-into-its-callee
  (let [cert (fn [arg] (infer/certificate (hand-on arg) {:callees id-sig}))
        b (fn [arg] (let [r (check/check (cert arg))] (is (:ok r) (pr-str (:refused r))) (:bound r)))
        [n1 d1] (:const (b [5 :var "m"]))
        [n0 d0] (:const (b [5 :const 1]))]
    (is (= (* n1 d0) (* (+ n0 (* 3 d0)) d1)) "the box of m, 3 blocks over the same call with a permanent constant")
    (is (= (b [5 :const 1]) (b [5 :var "n"])) "a parameter is its own box")
    (is (= (b [5 :var "m"]) (b [5 :const 100000])) "a constant past 65,535 is boxed as m is")
    (is (contains? (whys (swap-line (cert [5 :var "m"]) "cost lp c.4 " (line (cert [5 :const 1]) "cost lp c.4 ")))
                   :constraint)
        "a certificate that leaves the box out is refused"))
  (let [cert (infer/certificate down3 {})]
    (is (= "cost none :recursion 9" (line cert "cost none ")) "the box at the self call makes the recursion allocate")
    (is (:ok (check/check cert)))))

(deftest what-the-checker-will-not-compute-with
  (let [cert (infer/certificate branchy {})]
    (is (contains? (whys (swap-line cert "cost lp c.2 " "cost lp c.2 -1")) :negative))
    (is (contains? (whys (swap-line cert "cost lp c.2 " "cost lp c.2 99999999999")) :overflow))
    (is (contains? (whys (swap-line cert "cost lp c.2 " "cost lp c.2 1/0")) :syntax))
    (is (contains? (whys (str cert "\ncost lp c.2 0")) :syntax) "a variable stated twice")
    (is (contains? (whys (str cert "\nsomething else")) :syntax))
    (is (contains? (whys (str/replace cert "[2 :op \"+\"" "[3 :op \"+\"")) :cir-order))
    (is (contains? (whys (edit cert (fn [l] (when-not (str/starts-with? l "cost cir ") l)))) :cir-order))
    ;; a class-15 bound the certificate does not list, and one it lists but the conj row does not give
    (is (contains? (whys (str cert "\ncost bound c15 0")) :syntax))
    (let [both (-> (str/replace cert "resources=blocks,sigma " "resources=blocks,c15,sigma ")
                   (str "\n" (str/join "\n" (map (fn [n] (str "cost lp b." n " 0")) (range 1 13))) "\ncost bound c15 0"))
          bad (:refused (check/check both))]
      (is (some (fn [x] (and (= :constraint (:why x)) (= "c15" (:resource x)) (= :no-axiom (:detail x)))) bad)
          (pr-str bad)))))

(deftest claims-are-checked-not-believed
  (let [cert (infer/certificate branchy {})
        with (fn [l] (check/check (str cert "\n" l)))]
    (is (:ok (with "cost claim alloc 12")))
    (is (:ok (with "cost claim alloc 12 a:1")))
    (is (= [[:alloc (lf [12 1] {})]] (:claims (with "cost claim alloc 12"))))
    (is (not (:ok (with "cost claim alloc 11"))) "the bound is 23/2")
    (is (not (:ok (with "cost claim no-alloc"))))
    (is (:ok (with "cost claim unboxed")) "no op of this CIR takes a number in a handle")
    (is (:ok (with "cost claim balanced")) "a kept bound exists")
    ;; σ (§3 step 9): no loop and no callee, so a σ bound; a claim at it holds, one under it does not
    (let [s (:sigma (check/check cert))]
      (is (some? s) "every node costs σ: the bound is a sum of rows")
      (is (:ok (with (str "cost claim sigma " (infer/lf-text s)))))
      (is (= :exceeds (:detail (first (:refused (with "cost claim sigma 5"))))) "the bound is over 5: the entry's row alone is 128"))
    (is (not (:ok (with "cost claim sink-only 10"))) "the other branch's vector, node 9, is outside node 10"))
  ;; (defn s [a] (let [x (+ a 1)] (conj [] x))): everything outside the conj at node 5 costs nothing
  (let [cert (infer/certificate [0 :defn "t/s" ["a"]
                                 [1 :let "x" [2 :op "+" ["raw" "raw"] [3 :var "a"] [4 :const 1]]
                                  [5 :op "conj" ["any" "raw"] [6 :op "vector" []] [7 :var "x"]]]] {})]
    (is (:ok (check/check (str cert "\ncost claim sink-only 5"))))
    (is (not (:ok (check/check (str cert "\ncost claim sink-only 6")))) "the conj at node 5 is outside node 6")
    (is (not (:ok (check/check (str cert "\ncost claim sink-only 99")))) "no such node"))
  (let [boxed [0 :defn "t/b" ["v" "x"] [1 :op "conj" ["any" "box"] [2 :var "v"] [3 :var "x"]]]
        r (check/check (infer/certificate boxed {:claims [[:unboxed]]}))]
    (is (= [:claim] (mapv :why (:refused r))) (pr-str r))))

(deftest claims-as-written-on-a-name
  (is (= [[:no-alloc]] (infer/claims :no-alloc nil)))
  (is (= [[:no-alloc]] (infer/claims nil {:no-alloc true})))
  (is (= [[:alloc (lf [0 1] {"n" [2 1]})]] (infer/claims nil {:alloc '(<= (* 2 n))})))
  (is (= [[:alloc (lf [0 1] {"n" [2 1]})]] (infer/claims '{:alloc (quote (<= (* 2 n)))} nil)) "still inside its quote")
  (is (= [[:alloc (lf [3 1] {"n" [1 1] "m" [5 1]})]] (infer/claims nil {:alloc '(<= (+ 3 n (* m 5)))})))
  (is (= [[:no-alloc] [:unboxed] [:balanced] [:sigma (lf [7 1] {})]]
         (infer/claims nil {:balanced true :sigma '(<= 7) :unboxed true :no-alloc true :doc "x"})))
  (is (= [] (infer/claims nil {:doc "no claim"})))
  (doseq [m [{:alloc '(< n)} {:alloc '(<= (* n n))} {:alloc '(<= -1)} {:alloc 5} {:no-alloc 1} {:alloc '(<= (- n 1))}]]
    (is (some? (:vs.cost/claim-syntax (ex-data (try (infer/claims nil m) nil (catch :default e e))))) (pr-str m))))

(deftest holds
  (let [b (lf [1 1] {"n" [10 1]})]
    (is (infer/holds? [:alloc (lf [1 1] {"n" [10 1]})] b))
    (is (infer/holds? [:alloc (lf [2 1] {"n" [11 1] "m" [1 1]})] b))
    (is (not (infer/holds? [:alloc (lf [1 1] {"n" [9 1]})] b)))
    (is (not (infer/holds? [:alloc (lf [0 1] {"n" [10 1]})] b)))
    (is (not (infer/holds? [:no-alloc] b)))
    (is (infer/holds? [:no-alloc] (lf [0 1] {})))
    (is (not (infer/holds? [:no-alloc] nil)))
    (is (not (infer/holds? [:alloc b] nil)) "no bound proves no declared bound")
    (is (infer/holds? [:balanced] nil))
    (is (not (infer/holds? [:sigma b] b)))))

(deftest a-declared-claim-is-proved-or-refused-by-name
  (let [refusal (fn [cir claims] (:vs.cost/refused (ex-data (try (infer/def-certificate! (nth cir 2) cir claims {}) nil
                                                                 (catch :default e e)))))]
    ;; no claim: never refused, whatever the bound
    (is (string? (infer/def-certificate! "t/h" self-allocating [] {})))
    (is (string? (infer/def-certificate! "t/dyn" [0 :defn "t/dyn" ["f"] [1 :any "dynamic"]] [] {})))
    ;; a claim the certificate proves: the certificate carries it, and the checker agrees
    (let [cert (infer/def-certificate! "t/half" half [[:alloc (lf [7 1] {"n" [6 1]})]] {})]
      (is (= "cost claim alloc 7 n:6" (line cert "cost claim ")))
      (is (:ok (check/check cert))))
    (is (:ok (check/check (infer/def-certificate! "t/down" down [[:no-alloc] [:unboxed] [:balanced]] {}))))
    ;; claims it does not prove
    (is (= {:def "t/half" :claim :no-alloc :why :exceeds :node 1} (refusal half [[:no-alloc]])))
    (is (= :exceeds (:why (refusal half [[:alloc (lf [0 1] {"n" [5 1]})]]))))
    (is (= [:alloc (lf [0 1] {"n" [100 1]})] (:claim (refusal self-allocating [[:alloc (lf [0 1] {"n" [100 1]})]]))))
    (is (= :recursion (:why (refusal self-allocating [[:alloc (lf [0 1] {"n" [100 1]})]]))))
    (is (= 7 (:node (refusal self-allocating [[:no-alloc]]))) "the node where the bound was lost")
    (is (= :any (:why (refusal [0 :defn "t/dyn" ["f"] [1 :any "dynamic"]] [[:no-alloc]]))))
    (is (= :no-bound (:why (refusal seq-walk [[:no-alloc]]))))
    ;; σ: a loop the rules do not count (R9) has no σ bound, since a trip costs σ; a counted one has one
    (is (= :no-bound (:why (refusal down [[:sigma (lf [5 1] {})]]))))
    (is (= :exceeds (:why (refusal half [[:sigma (lf [5 1] {})]]))))
    (is (:ok (check/check (infer/def-certificate! "t/half" half [[:sigma (lf [10000 1] {"n" [1000 1]})]] {}))))))

(deftest a-record-with-no-cost-lines
  (is (= {:ok true :none :absent} (check/check-record "vs-record v3\nname prog--identity\nmodule sha256:00\n")))
  (let [cert (infer/certificate down {})]
    (is (:ok (check/check-record (str "vs-record v3\ninline x\n" cert "\nlayout 1\n"))))))

(deftest the-table-has-an-id
  (is (re-matches #"sha256:[0-9a-f]{64}" (axioms/axioms-id)))
  (is (= (axioms/axioms-id) (axioms/id-of axioms/rows)))
  (is (not= (axioms/axioms-id) (axioms/id-of (assoc-in axioms/rows [["vector" []] :blocks] 2)))
      "a changed number is another table")
  (is (not= (axioms/axioms-id) (axioms/id-of (assoc-in axioms/rows [["vector" []] :why] "another reading")))))

;; §2.8 (B): a domain line states a parameter's kind, and the checker re-derives every op whose row reads its receiver's
;; kind (:of) against it. (defn g [m] (:b m)), m a map: get-map's keyword row
(def kw-get [0 :defn "t/g" ["m"] [1 :op "get-map" ["any" "any"] [2 :var "m"] [3 :const :kw]]])
(deftest a-domain-line-is-re-derived
  (let [cert (infer/certificate kw-get {:dom [["m" "map"]]})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= "cost dom m map" (line cert "cost dom ")))
    (is (contains? (whys (swap-line cert "cost dom " "cost dom m vector")) :dom) "a domain the body contradicts")
    (is (contains? (whys (edit cert (fn [l] (when-not (str/starts-with? l "cost dom ") l)))) :dom)
        "a row for one kind takes no receiver of unknown kind")
    (is (contains? (whys (str cert "\ncost dom q map")) :dom) "a domain line for no parameter")))

;; a get's key is of its row's class: a keyword literal (:kw), or of a map an integer within 32 bits (:int: a literal, or
;; a rem by a nonzero literal of at most 2^31): (defn gi [m i] (get m (rem i 1000)))
(def int-get [0 :defn "t/gi" ["m" "i"] [1 :op "get-map" ["any" "box"] [2 :var "m"] [3 :op "rem" ["box" "box"] [4 :var "i"] [5 :const 1000]]]])
(deftest a-key-is-of-its-rows-class
  (let [cert (infer/certificate int-get {:dom [["m" "map"]]})]
    (is (:ok (check/check cert)) (pr-str (:refused (check/check cert))))
    (is (contains? (whys (str/replace cert "[5 :const 1000]" "[5 :const 0]")) :dom) "a rem by zero")
    (is (:ok (check/check (str/replace cert "[5 :const 1000]" "[5 :const 2147483647]"))) "a rem by i32's largest"))
  (let [var-key [0 :defn "t/gv" ["m" "i"] [1 :op "get-map" ["any" "box"] [2 :var "m"] [3 :var "i"]]]
        int-kw [0 :defn "t/gk" ["m"] [1 :op "get-map" ["any" "any"] [2 :var "m"] [3 :const 7]]]
        lit-int [0 :defn "t/gl" ["m"] [1 :op "get-map" ["any" "box"] [2 :var "m"] [3 :const -7]]]]
    (is (contains? (whys (infer/certificate var-key {:dom [["m" "map"]]})) :dom) "a local key: no class")
    (is (contains? (whys (infer/certificate int-kw {:dom [["m" "map"]]})) :dom) "an integer on the keyword row")
    (is (:ok (check/check (infer/certificate lit-int {:dom [["m" "map"]]}))) "an integer literal on the integer row")))

;; a map literal's keys are its row's :at operands: (defn m [x] {:a x :b x})
(def kv-map [0 :defn "t/m" ["x"] [1 :op "map" ["any" "any" "any" "any"] [2 :const :kw] [3 :var "x"] [4 :const :kw] [5 :var "x"]]])
(deftest a-map-literals-keys-are-its-rows
  (let [cert (infer/certificate kv-map {})]
    (is (:ok (check/check cert)) (pr-str (:refused (check/check cert))))
    (is (contains? (whys (str/replace cert "[4 :const :kw]" "[4 :const 7]")) :dom) "an integer key")
    (is (contains? (whys (str/replace cert "[4 :const :kw]" "[4 :const :other]")) :dom) "a keyword past the key memo")))

;; (defn s [a] (reset! a [])): a store takes a value of the atom's content kind, and what it stores outlives the call,
;; so a body that stores keeps all it allocates (S8)
(def store-vec [0 :defn "t/s" ["a"] [1 :op "reset-atom" ["any" "any"] [2 :var "a"] [3 :op "vector" []]]])
(deftest a-store-keeps-what-it-stores
  (let [cert (infer/certificate store-vec {:dom [["a" "atom/vector"]]})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (= (:bound r) (:kept r)) "S8: kept is the blocks bound")
    (is (contains? (whys (swap-line cert "cost kept blocks " "cost kept blocks 0")) :bound))
    (is (contains? (whys (swap-line cert "cost dom " "cost dom a atom/map")) :dom) "a vector stored in an atom of maps")))

;; a record of a type a domain names (the record unit): (defn rf [r] (:a r)), r a record/t/R of fields :a :b, and
;; (defn rs [a i] (reset! a (R. i 2))). The certificate carries the type's fields, and the checker re-derives each read's
;; key and each constructor's arity against them
(def rec-get [0 :defn "t/rf" ["r"] [1 :op "get-record" ["any" "any"] [2 :var "r"] [3 :const ":a"]]])
(def rec-store [0 :defn "t/rs" ["a" "i"] [1 :op "reset-atom" ["any" "any"] [2 :var "a"]
                                          [3 :op "record" ["any" "raw" "any"] [4 :const "t/R"] [5 :var "i"] [6 :const 2]]]])
(deftest a-records-fields-are-its-types
  (infer/note-record-type! "t/R" [":a" ":b"])
  (let [cert (infer/certificate rec-get {:dom [["r" "record/t/R"]]})]
    (is (:ok (check/check cert)) (pr-str (:refused (check/check cert))))
    (is (= "cost fields t/R :a :b" (line cert "cost fields ")))
    (is (contains? (whys (str/replace cert "[3 :const \":a\"]" "[3 :const \":c\"]")) :dom) "a key naming no field")
    (is (contains? (whys (swap-line cert "cost fields " "cost fields t/R :b")) :dom) "a type without the field")
    (is (contains? (whys (swap-line cert "cost dom " "cost dom r map")) :dom) "a map is no record"))
  (let [cert (infer/certificate rec-store {:dom [["a" "atom/record/t/R"]]})]
    (is (:ok (check/check cert)) (pr-str (:refused (check/check cert))))
    (is (contains? (whys (swap-line cert "cost fields " "cost fields t/R :a :b :c")) :dom) "a constructor of another arity")
    (is (contains? (whys (swap-line cert "cost dom " "cost dom a atom/map")) :dom) "a record stored in an atom of maps")))

;; THE SUM SITE (U7 2.8, the walks unit; vs.cost.infer sum-site): the spine's and C9's stage-less + sum are read back
;; as ONE op of the collection's stated kind, the collection first, its row's cost by the collection's size; a counted
;; loop around it costs that times its count, a product of sizes. A rerun with anything but the analyzer's own in it,
;; and C9's var read outside its guard, are no such site
(defn- sum-def [site]
  [:defn "t/w" [[0 "n" nil] [1 "l" nil]]
   [:loop [[2 "k" ":long" [:lit "int" 0]] [3 "acc" nil [:lit "int" 0]]]
    [:if [:call "vs.core/num-lt" [[:local 2 "k" ":long"] [:local 0 "n" nil]]]
     [:recur [[:call "vs.core/num-inc" [[:local 2 "k" ":long"]]] site]]
     [:local 3 "acc" nil]]]])
(defn- spine [rest]
  [:let [[4 "s__scv" nil [:local 1 "l" nil]]]
   [:let [[5 "s__scr" nil [:call "vs.core/prog-h-c9-vsum" [[:local 3 "acc" nil] [:local 4 "s__scv" nil]]]]]
    [:if [:call "clojure.core/identical?" [[:local 5 "s__scr" nil] [:lit "kw" 14 ":vs.fold/rerun"]]] rest [:local 5 "s__scr" nil]]]])
(defn- c9 [rest]
  [:let [[4 "i--vs-c9" nil [:local 3 "acc" nil]] [5 "b--vs-c9" nil [:local 1 "l" nil]]]
   [:let [[6 "rs--vs-c9" nil [:call "vs.core/prog-h-c9-vsum" [[:local 4 "i--vs-c9" nil] [:local 5 "b--vs-c9" nil]]]]]
    [:if [:call "clojure.core/identical?" [[:local 6 "rs--vs-c9" nil] [:lit "kw" 14 ":vs.fold/rerun"]]] rest [:local 6 "rs--vs-c9" nil]]]])
(def ^:private c9-guard
  [:call "clojure.core/identical?" [[:call "clojure.core/deref" [[:call "vs.core/rt-var-of" [[:lit "string" nil]]]]] [:other "var"]]])
(def ^:private spine-rest
  [:if [:call "clojure.core/vector?" [[:local 4 "s__scv" nil]]]
   [:call "clojure.core/nth" [[:local 4 "s__scv" nil] [:lit "int" 0] [:lit "null" nil]]]
   [:loop [[6 "s" nil [:call "clojure.core/seq" [[:local 4 "s__scv" nil]]]] [7 "a" nil [:local 3 "acc" nil]]]
    [:if [:local 6 "s" nil] [:recur [[:call "next" [[:local 6 "s" nil]]] [:call "vs.core/num-add" [[:local 7 "a" nil] [:call "first" [[:local 6 "s" nil]]]]]]]
     [:local 7 "a" nil]]]])
(def ^:private c9-rest [:call "reduce" [[:other "var"] [:local 4 "i--vs-c9" nil] [:local 5 "b--vs-c9" nil]]])
(defn- sum-ops [cir] (filter (fn [x] (and (vector? x) (= :op (second x)) (str/starts-with? (str (nth x 2)) "sum-"))) (tree-seq vector? seq cir)))
(defn- anys [cir] (set (map (fn [x] (nth x 2)) (filter (fn [x] (and (vector? x) (= :any (second x)))) (tree-seq vector? seq cir)))))
(deftest a-sum-site-is-one-op-of-its-kind
  (let [rd (fn [site kd] (infer/cir-of-in (sum-def site) (if kd [["l" kd]] []) {}))]
    (doseq [[nm site] [["the spine's" (spine spine-rest)] ["C9's, guarded" [:if c9-guard (c9 c9-rest) [:other "call"]]]]]
      (let [[op] (sum-ops (rd site "list"))]
        (is (= "sum-list" (nth op 2)) nm)
        (is (= [:var "l"] (subvec (nth op 4) 1)) (str nm ": the collection first"))
        (is (= [:var "acc"] (subvec (nth op 5) 1)) (str nm ": the accumulator"))
        (is (= 6 (count op)) nm))
      (is (= "sum-vector" (nth (first (sum-ops (rd site "vector"))) 2)) nm)
      (is (contains? (anys (rd site nil)) "sum of other than a vector or a list") (str nm ": no stated kind")))
    (is (empty? (sum-ops (rd (spine [:call "t/f" [[:local 4 "s__scv" nil]]]) "list"))) "a rerun that calls the program")
    (is (empty? (sum-ops (rd (c9 c9-rest) "list"))) "C9's var read outside its guard")
    (is (empty? (sum-ops (rd [:if c9-guard (c9 c9-rest) [:call "t/f" []]] "list"))) "a guard whose other arm is no fallback"))
  (let [cert (infer/certificate (infer/cir-of-in (sum-def (spine spine-rest)) [["l" "list"]] {}) {:dom [["l" "list"]] :claims [[:balanced]]})
        r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (str/includes? (line cert "cost bound blocks ") "l,n:2") "a trip's cost by |l|, times the count n: the product")
    (is (str/includes? (line cert "cost bound c15 ") "l,n:16"))
    (is (contains? (whys (swap-line cert "cost dom " "cost dom l vector")) :dom) "a vector's row over a list")
    (is (contains? (whys (swap-line cert "cost dom " "cost dom l map")) :dom) "a map is no list")))

;; the analyzer's core writes a keyword literal's printed length, and cir-of reads one past 62 B (the kernel's key memo,
;; program_runtime.vs kkl_slot) as no keyword class
(deftest cir-of-reads-a-long-keyword-as-other
  (let [lit (fn [len] (nth (infer/cir-of [:defn "t/k" [[0 "m" nil]] [:lit "kw" len]]) 4))
        g (fn [len] (nth (infer/cir-of-in [:defn "t/k" [[0 "m" nil]] [:call "get" [[:local 0 "m" nil] [:lit "kw" len]]]]
                                          [["m" "map"]] {}) 4))]
    (is (= [1 :const :kw] (lit 62)))
    (is (= [1 :const :other] (lit 63)))
    (is (= [1 :const ":a"] (nth (infer/cir-of [:defn "t/k" [[0 "m" nil]] [:lit "kw" 2 ":a"]]) 4)) "and its text, where the core gives it")
    (is (= [1 :op "get-map" ["any" "any"] [2 :var "m"] [3 :const :kw]] (g 62)))
    (is (= [1 :any "dom get"] (g 63)) "a keyword past the key memo takes no row")))

;; §2.7: the checker is the part a reader has to trust, so its size is a rule: 400 lines, held here until step 7's
;; gate holds it over the tree. It solves nothing: it requires the axiom table and no other part of unit 7
(deftest the-checker-is-small
  (let [src (slurp "src/vs/cost/check.vs")]
    (is (<= (count (str/split-lines src)) 400))
    (is (str/includes? src "[vs.cost.axioms :as axioms]"))
    (is (not (str/includes? src "[vs.cost.infer")))
    (is (not (str/includes? src "[vs.cost.pin")))))

;; cir-of renames binders apart where each binds, not by slot: the analyzer hands a closed scope's slot to a later binder
;; (MEASURED 2026-12-15 on the base 40a0bda9b5e's records: 1,177 certificates bound one name twice, vs.macros/-sig-arities
;; among them, and vs.cost.check refused them :cir-order). Here a loop's `k` and the let it initializes share slot 1.
(deftest cir-of-names-a-reused-slot-apart
  (let [core [:defn "t/slot-reuse" [[0 "n" nil]]
              [:let [[1 "k" nil [:loop [[1 "k" nil [:lit "int" 0]]] [:local 1 "k" nil]]]]
               [:local 1 "k" nil]]]
        cir (infer/cir-of core)
        r (check/check (infer/certificate cir {}))]
    (is (= [0 :defn "t/slot-reuse" ["n"] [1 :let "k" [2 :loop [["k'1" [3 :const 0]]] [4 :var "k'1"]] [5 :var "k"]]] cir))
    (is (not (contains? (set (map :why (:refused r))) :cir-order)) (pr-str (:refused r)))
    (is (:ok r) (pr-str (:refused r)))))

;; a definition that passes itself as a value is opaque, as a var passed as a value is: the analyzer's core names it a
;; local of slot -1, which no binder in scope holds (MEASURED 2026-12-15 on #16's corpus records: vs.jit-wasm/w5-ci? and
;; w5-soft-loop? hand themselves to w5-any-n?, cir-of wrote [n :var nil], and vs.cost.check refused both :cir-order)
(deftest cir-of-writes-the-definition-as-a-value-opaque
  (let [core [:defn "t/self-value" [[0 "n" nil]]
              [:call "t/any-n?" [[:fn []] [:local -1 "t/self-value" nil] [:local 0 "n" nil]]]]
        cir (infer/cir-of core)
        cert (infer/certificate cir {})
        r (check/check cert)]
    (is (= [0 :defn "t/self-value" ["n"] [1 :call "t/any-n?" [2 :fn []] [3 :any "self as a value"] [4 :var "n"]]] cir))
    (is (not (contains? (set (map :why (:refused r))) :cir-order)) (pr-str (:refused r)))
    (is (:ok r) (pr-str (:refused r)))
    (is (= "cost none :any 3" (line cert "cost none ")))))
