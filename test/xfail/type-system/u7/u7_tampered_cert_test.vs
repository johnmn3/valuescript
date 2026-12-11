;; vs-test-timeout: 120
;; gaps: TS-U7.3
(ns u7-tampered-cert-test
  "Unit 7 (docs/type-system/U7-cost-certificates.md §2.6–2.7): the checker re-derives the linear program from the
   certificate's CIR and the axiom table and checks the stored solution by SUBSTITUTION — arithmetic, not a search. A
   certificate made by the inference from a hand-written CIR (a counted conj loop, rule R7) checks; the same
   certificate with its loop potential lowered (and its bound rewritten to agree), its bound lowered alone, one LP
   line dropped, or another axiom table named, is refused, each with the reason the spec names. Needs no compiler
   change: red today only because vs.cost.infer and vs.cost.check do not exist (steps 3, 4)."
  (:require [vs.cost.check :as check]
            [vs.cost.infer :as infer]
            [clojure.string :as str]
            [clojure.test :refer [deftest is]]))

;; (defn conj-loop [n] (loop [i 0 v []] (if (< i n) (recur (inc i) (conj v i)) (count v)))) in A-normal form (§2.3)
(def cir
  [0 :defn "u7-tampered-cert-test/conj-loop" ["n"]
   [1 :loop [["i" [2 :const 0]] ["v" [3 :op "vector" []]]]
    [4 :if [5 :op "<" ["raw" "raw"] [6 :var "i"] [7 :var "n"]]
     [8 :recur [9 :op "inc" ["raw"] [10 :var "i"]]
               [11 :op "conj" ["any" "raw"] [12 :var "v"] [13 :var "i"]]]
     [14 :op "count" ["any"] [15 :var "v"]]]]])

(def cert (infer/certificate cir {}))

(defn- edit-lines [text f] (str/join "\n" (keep f (str/split-lines text))))
(defn- refused-why [text] (set (map :why (:refused (check/check text)))))
(def loop-line (first (filter #(str/starts-with? % "cost lp p.1 ") (str/split-lines cert))))

(deftest an-untouched-certificate-checks
  (let [r (check/check cert)]
    (is (:ok r) (pr-str (:refused r)))
    (is (some? loop-line) "the counted loop at node 1 carries a potential p.1")
    (is (pos? (first (get (:coef (:bound r)) "n"))))))

(deftest a-lowered-loop-potential-is-refused
  ;; p.1, the loop's c.1 and the bound all set to 0, so bound = C(1) still agrees: a forger who keeps the certificate
  ;; self-consistent cannot make R7's p.1 >= C(guard) + C(body) hold while the conj at node 11 costs what its axiom says
  (let [forged (edit-lines cert (fn [l] (cond (str/starts-with? l "cost lp p.1 ") "cost lp p.1 0"
                                              (str/starts-with? l "cost lp c.1 ") "cost lp c.1 0"
                                              (str/starts-with? l "cost bound blocks ") "cost bound blocks 0"
                                              :else l)))
        r (check/check forged)]
    (is (not (:ok r)))
    (is (some (fn [x] (and (= :constraint (:why x)) (= :R7 (:rule x)) (= 1 (:node x)))) (:refused r))
        (pr-str (:refused r)))))

(deftest a-bound-that-disagrees-with-the-lp-is-refused
  (let [forged (edit-lines cert (fn [l] (if (str/starts-with? l "cost bound blocks ") "cost bound blocks 0" l)))]
    (is (contains? (refused-why forged) :bound))))

(deftest a-missing-lp-line-is-refused
  (let [forged (edit-lines cert (fn [l] (when-not (str/starts-with? l "cost lp c.11 ") l)))]
    (is (contains? (refused-why forged) :missing-var))))

(deftest a-foreign-axiom-table-is-refused
  (let [forged (edit-lines cert (fn [l] (if (str/starts-with? l "cost v1 ")
                                          (str/replace l #"axioms=sha256:[0-9a-f]+" (str "axioms=sha256:" (apply str (repeat 64 "0"))))
                                          l)))]
    (is (contains? (refused-why forged) :axioms))))
