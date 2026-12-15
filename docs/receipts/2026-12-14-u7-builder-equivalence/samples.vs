(ns eqv.run)
(def eqv-cirs [
[0 :defn "t/f" ["a" "b"]
   [1 :let "x" [2 :op "+" ["raw" "raw"] [3 :var "a"] [4 :var "b"]]
    [5 :if [6 :op "<" ["raw" "raw"] [7 :var "x"] [8 :const 0]]
     [9 :op "vector" []]
     [10 :op "conj" ["any" "raw"] [11 :op "vector" []] [12 :var "x"]]]]]
[0 :defn "t/two" ["x"]
                     [1 :let "v" [2 :op "conj" ["any" "any"] [3 :op "vector" []] [4 :var "x"]]
                      [5 :op "conj" ["any" "any"] [6 :var "v"] [7 :var "x"]]]]
[0 :defn "t/n-of" ["x"]
                     [1 :let "v" [2 :op "conj" ["any" "any"] [3 :op "vector" []] [4 :var "x"]]
                      [5 :op "count" ["any"] [6 :var "v"]]]]
[0 :defn "t/onto" ["v" "x"] [1 :op "conj" ["any" "any"] [2 :var "v"] [3 :var "x"]]]
[0 :defn "t/half" ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :op "quot" ["raw" "raw"] [8 :var "n"] [9 :const 2]]]
     [10 :recur [11 :op "inc" ["raw"] [12 :var "i"]]
                [13 :op "conj" ["any" "raw"] [14 :var "v"] [15 :var "i"]]]
     [16 :var "v"]]]]
[0 :defn "t/down" ["n"]
   [1 :loop [["i" [2 :var "n"]]]
    [3 :if [4 :op ">" ["raw" "raw"] [5 :var "i"] [6 :const 0]]
     [7 :recur [8 :op "dec" ["raw"] [9 :var "i"]]]
     [10 :op "<=" ["raw" "raw"] [11 :var "i"] [12 :const 0]]]]]
[0 :defn "t/down3" ["n"]
   [1 :loop [["i" [2 :var "n"]]]
    [3 :if [4 :op ">" ["raw" "raw"] [5 :var "i"] [6 :const 0]]
     [7 :recur [8 :op "dec" ["raw"] [9 :var "i"]]]
     [10 :var "i"]]]]
[0 :defn "t/down2" ["n"]
   [1 :loop [["i" [2 :var "n"]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op ">" ["raw" "raw"] [6 :var "i"] [7 :const 0]]
     [8 :recur [9 :op "dec" ["raw"] [10 :var "i"]] [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     [14 :var "v"]]]]
[0 :defn "t/up" ["n"]
            [1 :loop [["i" [2 :const 0]]]
             [3 :if [4 :op "<" ["raw" "raw"] [5 :var "i"] [6 :var "n"]]
              [7 :recur [8 :op "inc" ["raw"] [9 :var "i"]]]
              [10 :var "i"]]]]
[0 :defn "t/either" ["n" "v"]
                [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 5]]
                 [5 :op "+" ["raw" "raw"] [6 :var "n"] [7 :const 70000]]
                 [8 :var "v"]]]
[0 :defn "t/alias" ["x"]
                               [1 :let "y" [2 :var "x"]
                                [3 :if [4 :op "<" ["raw" "raw"] [5 :var "y"] [6 :const 0]] [7 :const 0] [8 :var "y"]]]]
[0 :defn "t/walk" ["xs"]
   [1 :loop [["s" [2 :op "seq" ["any"] [3 :var "xs"]]] ["k" [4 :const 0]]]
    [5 :if [6 :var "s"]
     [7 :recur [8 :op "next" ["any"] [9 :var "s"]] [10 :op "inc" ["raw"] [11 :var "k"]]]
     [12 :var "k"]]]]
[0 :defn "t/adder" ["k"] [1 :fn ["k"]]]
[0 :defn "t/dyn" ["f"] [1 :any "a call through resolve"]]
[0 :defn "t/g" ["n"]
   [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 1]]
    [5 :const 0]
    [6 :call "t/g" [7 :op "dec" ["raw"] [8 :var "n"]]]]]
[0 :defn "t/h" ["n"]
   [1 :if [2 :op "<" ["raw" "raw"] [3 :var "n"] [4 :const 1]]
    [5 :op "vector" []]
    [6 :let "r" [7 :call "t/h" [8 :op "dec" ["raw"] [9 :var "n"]]] [10 :op "conj" ["any" "raw"] [11 :var "r"] [12 :var "n"]]]]]
[0 :defn "t/caller" ["xs" "k"] [1 :call "t/callee" [2 :var "xs"] [3 :var "k"]]]
[0 :defn "t/caller2" ["xs"] [1 :call "t/callee" [2 :op "vector" []] [3 :var "xs"]]]
[0 :defn "t/s" ["a"]
                                 [1 :let "x" [2 :op "+" ["raw" "raw"] [3 :var "a"] [4 :const 1]]
                                  [5 :op "conj" ["any" "raw"] [6 :op "vector" []] [7 :var "x"]]]]
[0 :defn "t/b" ["v" "x"] [1 :op "conj" ["any" "box"] [2 :var "v"] [3 :var "x"]]]
[0 :defn "t/dyn" ["f"] [1 :any "dynamic"]]
[0 :defn "u7-pin-test/conj-loop" ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     [14 :op "count" ["any"] [15 :var "v"]]]]]
[0 :defn "u7-pin-test/below" ["n"]
   [1 :loop [["i" [2 :const 0]] ["a" [3 :const 0]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "+" ["raw" "raw"] [12 :var "a"] [13 :var "i"]]]
     [14 :op "<" ["raw" "raw"] [15 :var "a"] [16 :const 0]]]]]
[0 :defn "u7-pin-test/long-add" ["n"]
   [1 :loop [["i" [2 :const 0]] ["acc" [3 :const 0]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "+" ["raw" "raw"] [12 :var "acc"] [13 :var "i"]]]
     [14 :var "acc"]]]]
[0 :defn "u7-tampered-cert-test/conj-loop" ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     [14 :op "count" ["any"] [15 :var "v"]]]]]
])
(def eqv-cores
  [[:defn "t/a" [] [:lit "int" 0]]
   [:defn "t/f" [[0 "a" ":long"] [1 "b" ":long"]]
    [:let [[2 "x" ":long" [:call "vs.core/num-add" [[:local 0 "a" ":long"] [:local 1 "b" ":long"]]]]]
     [:if [:call "vs.core/num-lt" [[:local 2 "x" ":long"] [:lit "int" 0]]]
      [:vector []]
      [:call "conj" [[:vector []] [:local 2 "x" ":long"]]]]]]
   [:defn "t/half" [[0 "n" ":long"]]
    [:loop [[1 "i" ":long" [:lit "int" 0]] [2 "v" "[:vec :long]" [:vector []]]]
     [:if [:call "vs.core/num-lt" [[:local 1 "i" nil] [:call "vs.core/num-quot" [[:local 0 "n" nil] [:lit "int" 2]]]]]
      [:recur [[:call "vs.core/num-inc" [[:local 1 "i" nil]]] [:call "conj" [[:local 2 "v" nil] [:local 1 "i" nil]]]]]
      [:local 2 "v" nil]]]]
   [:defn "t/g" [[0 "x" nil] [1 "s" "t"]]
    [:let [[2 "x" ":long" [:lit "int" 5]] [3 "y" nil [:call "my.ns/h" [[:local 0 "x" nil] [:lit "string" "q"]]]]]
     [:if [:other "case"]
      [:self [[:local 2 "x" ":long"] [:local 1 "s" "t"]]]
      [:let [[4 "x" nil [:fn ["x" "y"]]]] [:call "vs.core/char-count" [[:local 3 "y" nil]]]]]]]
   [:defn "t/s" [[0 "v" "[:vec :long]"]]
    [:call "vs.core/rt-supersede" [[:local 0 "v" nil] [:call "conj" [[:local 0 "v" nil] [:lit "int" 1]]]]]]
   [:defn "t/n" [[0 "s" "t"]] [:call "vs.core/num-add" [[:local 0 "s" "t"] [:lit "null" nil]]]]
   [:defn "t/e" [] [:let [] [:lit "float" 1.5]]]
   [:defn "t/r" [[0 "a" nil]]
    [:let [[1 "a" nil [:lit "int" 1]] [2 "a" nil [:local 1 "a" nil]]]
     [:loop [[3 "a" nil [:local 2 "a" nil]]]
      [:if [:local 3 "a" nil] [:recur [[:lit "int" 0]]] [:vector [[:lit "int" 1]]]]]]]
   [:defn "t/c" [[0 "v" "[:tuple :long]"] [1 "w" ":long"]]
    [:let [[2 "k" ":long" [:call "vs.core/char-count" [[:local 0 "v" nil]]]]]
     [:call "conj" [[:local 0 "v" nil] [:call "vs.core/num-mul" [[:local 2 "k" nil] [:local 1 "w" nil]]]]]]]
   [:defn "t/u" [[0 "x" nil]] [:call "vs.core/vs-first" [[:local 0 "x" nil]]]]])
(def eqv-claims
  [[:no-alloc] [:alloc {:const [5 1] :coef {"n" [1 1]}}] [:sink-only] [:unboxed] [:balanced] [:sigma {:const [100 1] :coef {}}]
   [:alloc {:const [0 1] :coef {}}] [:sigma {:const [1000000 1] :coef {"n" [3 1] "xs" [1 2]}}]])
(defn eqv-tr [f] (try (f) (catch :default e [:throw (ex-data e)])))
(def eqv-n (atom 0))
(defn eqv-same [label a b] (swap! eqv-n inc) (let [x (eqv-tr a) y (eqv-tr b)] (if (= x y) nil [label x y])))
(def eqv-old-sigs
  (into {} (keep (fn [c] (let [s (vs.cost.infer/sig-of (vs.cost.infer/certificate c {}))] (when s [(nth c 2) s]))) eqv-cirs)))
(def eqv-lfs ["0" "3" "1/2 n:3" "7 b:1/3 a:2 c:5" "0 $1:1 $0:2" "12/7 xs:1/2 n:4 m:1" "2147483647"])
(def eqv-vals
  [nil true false 0 -7 12345678901 :a :ns.x/b "plain-text" [1 [2 3] :k] #{:a :b :c "z" 3}
   {:z 1 :a 2 "m" [3] :ns/k {:q #{1 2}}} {:a 1 :b 2 :c 3 :d 4 :e 5 :f 6 :g 7 :h 8 :i 9 :j 10}
   {["vector" []] {:blocks 1} ["conj" ["any" "raw"]] {:blocks 10}}])
(def eqv-metas
  [[nil nil nil] [":no-alloc" nil nil] ["{:alloc (quote (<= (* 2 n)))}" nil nil]
   [nil "(clojure.core/merge {:doc \"x\"} {:no-alloc true} {:sigma (quote (<= 500))})" nil]
   [nil nil "{:vs.cost/claims [:no-alloc :balanced] :vs.cost/certs true}"]
   [nil nil "{:vs.cost/certs true}"] ["{:alloc (quote (<= 1))}" nil "{:vs.cost/certs true}"]
   ["{:alloc 7}" nil nil]])
(def eqv-out
  (vec (remove nil?
    (concat
      (for [c eqv-cirs]
        (eqv-same [:cert (nth c 2)] (fn [] (vs.cost.infer/certificate c {})) (fn [] (eqv.infer/certificate c {}))))
      (for [c eqv-cirs]
        (eqv-same [:cert-claims (nth c 2)] (fn [] (vs.cost.infer/certificate c {:claims eqv-claims}))
                  (fn [] (eqv.infer/certificate c {:claims eqv-claims}))))
      (for [c eqv-cirs]
        (eqv-same [:cert-callees (nth c 2)] (fn [] (vs.cost.infer/certificate c {:callees eqv-old-sigs}))
                  (fn [] (eqv.infer/certificate c {:callees eqv-old-sigs}))))
      (for [c eqv-cirs]
        (eqv-same [:cert-axioms (nth c 2)] (fn [] (vs.cost.infer/certificate c {:axioms vs.cost.axioms/rows}))
                  (fn [] (eqv.infer/certificate c {:axioms vs.cost.axioms/rows}))))
      (for [c eqv-cirs]
        (eqv-same [:lp (nth c 2)] (fn [] (vs.cost.infer/constraints c nil {})) (fn [] (eqv.infer/constraints c nil {}))))
      (for [c eqv-cirs]
        (eqv-same [:solve (nth c 2)] (fn [] (vs.cost.infer/solve (vs.cost.infer/constraints c nil eqv-old-sigs)))
                  (fn [] (eqv.infer/solve (eqv.infer/constraints c nil eqv-old-sigs)))))
      (for [c eqv-cirs opts [{} {:claims eqv-claims} {:callees eqv-old-sigs}]]
        (let [t (vs.cost.infer/certificate c opts)]
          (eqv-same [:parse (nth c 2)] (fn [] (vs.cost.infer/parse-certificate t)) (fn [] (eqv.infer/parse-certificate t)))))
      (for [c eqv-cirs]
        (let [t (vs.cost.infer/certificate c {})]
          (eqv-same [:sig (nth c 2)] (fn [] (vs.cost.infer/sig-of t)) (fn [] (eqv.infer/sig-of t)))))
      (for [c eqv-cirs cl eqv-claims]
        (eqv-same [:def (nth c 2) cl] (fn [] (vs.cost.infer/def-certificate! "q/x" c [cl] eqv-old-sigs))
                  (fn [] (eqv.infer/def-certificate! "q/x" c [cl] eqv-old-sigs))))
      (for [c eqv-cirs]
        (let [t (vs.cost.infer/certificate c {})]
          (eqv-same [:rows-sigma (nth c 2)]
                    (fn [] [(vs.cost.infer/cert-rows "q/x" t) (vs.cost.infer/sigma-bound? t)
                            (vs.cost.infer/cert-rows "q/x" (str t "\n\n")) (vs.cost.infer/parse-certificate (str t "\r\n\n  \n"))])
                    (fn [] [(eqv.infer/cert-rows "q/x" t) (eqv.infer/sigma-bound? t)
                            (eqv.infer/cert-rows "q/x" (str t "\n\n")) (eqv.infer/parse-certificate (str t "\r\n\n  \n"))]))))
      (for [k eqv-cores]
        (eqv-same [:cir-of (second k)] (fn [] (vs.cost.infer/cir-of k)) (fn [] (eqv.infer/cir-of k))))
      (for [k eqv-cores]
        (eqv-same [:cir-cert (second k)] (fn [] (vs.cost.infer/certificate (vs.cost.infer/cir-of k) {}))
                  (fn [] (eqv.infer/certificate (eqv.infer/cir-of k) {}))))
      (for [k eqv-cores [a b d] eqv-metas]
        (eqv-same [:analyzer (second k) a b d]
                  (fn [] (vs.cost.infer/analyzer-certificate (second k) k a b d))
                  (fn [] (eqv.infer/analyzer-certificate (second k) k a b d))))
      (for [k (conj eqv-cores nil)]
        (eqv-same [:record (second k)] (fn [] (vs.cost.infer/record-certificate "q/rec" k)) (fn [] (eqv.infer/record-certificate "q/rec" k))))
      (for [s eqv-lfs]
        (eqv-same [:lf s] (fn [] [(vs.cost.infer/lf-of s) (vs.cost.infer/lf-text (vs.cost.infer/lf-of s))])
                  (fn [] [(eqv.infer/lf-of s) (eqv.infer/lf-text (eqv.infer/lf-of s))])))
      (for [m [{:no-alloc true} {:alloc '(<= (* 2 n))} {:alloc '(<= (+ 3 n (* m 5)))}
               {:balanced true :sigma '(<= 7) :unboxed true :no-alloc true :doc "x"} {:doc "no claim"}
               {:alloc 5} {:no-alloc 3} {:sigma '(<= (/ n 2))} {:alloc '(<= (+ 1/2 (* 3/4 n)))}]]
        (eqv-same [:claims m] (fn [] (vs.cost.infer/claims nil m)) (fn [] (eqv.infer/claims nil m))))
      [(eqv-same [:claims-kw] (fn [] (vs.cost.infer/claims :no-alloc nil)) (fn [] (eqv.infer/claims :no-alloc nil)))
       (eqv-same [:claims-q] (fn [] (vs.cost.infer/claims '{:alloc (quote (<= (* 2 n)))} nil))
                 (fn [] (eqv.infer/claims '{:alloc (quote (<= (* 2 n)))} nil)))]
      (for [cl eqv-claims b [nil {:const [0 1] :coef {}} {:const [3 1] :coef {"n" [10 1]}}]]
        (eqv-same [:holds cl b] (fn [] (vs.cost.infer/holds? cl b)) (fn [] (eqv.infer/holds? cl b))))
      [(eqv-same [:axioms-id] (fn [] (vs.cost.axioms/axioms-id)) (fn [] (eqv.axioms/axioms-id)))
       (eqv-same [:id-of] (fn [] (vs.cost.axioms/id-of {["<" ["raw" "raw"]] {:why "a < b {x} \"q\" ~"}})) 
                 (fn [] (eqv.axioms/id-of {["<" ["raw" "raw"]] {:why "a < b {x} \"q\" ~"}})))
       (eqv-same [:id-of-bad] (fn [] (vs.cost.axioms/id-of {"é" 1})) (fn [] (eqv.axioms/id-of {"é" 1})))]
      (for [v eqv-vals]
        (eqv-same [:canonical v] (fn [] (vs.meter.schedule/canonical v)) (fn [] (eqv.schedule/canonical v))))
      (for [v eqv-vals]
        (eqv-same [:sched-id v] (fn [] (vs.meter.schedule/schedule-id-under v "v")) (fn [] (eqv.schedule/schedule-id-under v "v"))))
      [(eqv-same [:frame] (fn [] (vs.meter.schedule/frame-bytes [:i32 :i64 :f64] 16)) (fn [] (eqv.schedule/frame-bytes [:i32 :i64 :f64] 16)))]
      (for [s ["" "abc" "the quick brown fox jumps over the lazy dog, 0123456789 times; and again"]]
        (eqv-same [:hex s] (fn [] (vs.toolchain.sha256/hex s)) (fn [] (eqv.sha256/hex s))))))))
(def eqv-canary (eqv-same [:canary] (fn [] 1) (fn [] 2)))
(pr-str [:compared @eqv-n :differ (count eqv-out) :canary eqv-canary :out eqv-out])
