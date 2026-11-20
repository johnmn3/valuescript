(ns d61-var-root-rest-test
  "D61: a rest-param defn's VAR derefs to the fn its name reads as - var-get, @#', apply / map of the var's value, a call
  through the var and with-redefs' saved root all pack the rest, as Clojure's Var.getRawRoot / Var.invoke do."
  (:require [clojure.test :refer [deftest is testing]]))

;; MEASURED 2026-11-10 (pair 756da5f952c5649d, tree 95d81147eca85, wasmtime 45.0.1, VS_COMPILE_CACHE=0): the var of a
;; rest-param defn held program_runtime.vs $fnval's clo0(name) - the by-name closure whose invoke chains take the packed
;; rest as ONE argument - while the name read as (make-variadic-fn (make-fn-value name) n). So ((var-get (var f)) 1)
;; answered [:f 1], ((var-get (var f)) 0 / 2 / 3 args) and (@#'f 1 2) threw ArityException, and after a with-redefs of f
;; (whose restore stored that root, and whose mark sends every later call of f through var-get) (f 1 2) threw.
;; Clojure's answers below.

(defn f [& a] [:f a])
(defn g [x & more] [:g x more])
(defn h2 ([] :h0) ([x] [:h1 x]) ([x & r] [:hr x r]))
(def fv (fn [& a] [:fv a]))
(declare df)
(defn df [& a] [:df a])

(deftest by-name-and-value-paths
  (testing "the paths that already packed"
    (is (= [:f '(1 2)] (f 1 2)))
    (is (= [:f '(1 2)] (let [h f] (h 1 2))))
    (is (= [:f '(1 2)] (#'f 1 2)))
    (is (= [:g 1 nil] (#'g 1)))
    (is (= [:f '(1 2)] (apply f [1 2])))
    (is (= [:f (list [:f (list [:f '(0 1)] 2)] 3)] (reduce f 0 [1 2 3])))
    (is (= [[:f '(1 3)] [:f '(2 4)]] (map f [1 2] [3 4])))))

(deftest var-get-of-a-rest-defn
  (testing "single-arity [& a]"
    (is (= [:f nil] ((var-get (var f)))))
    (is (= [:f '(1)] ((var-get (var f)) 1)))
    (is (= [:f '(1 2)] ((var-get (var f)) 1 2)))
    (is (= [:f '(1 2 3)] ((var-get (var f)) 1 2 3))))
  (testing "a fixed param before the rest"
    (is (= [:g 1 nil] ((var-get (var g)) 1)))
    (is (= [:g 1 '(2)] ((var-get (var g)) 1 2)))
    (is (= [:g 1 '(2 3)] ((var-get (var g)) 1 2 3))))
  (testing "a def of a rest fn literal, and a declared rest defn"
    (is (= [:fv '(1 2)] ((var-get (var fv)) 1 2)))
    (is (= [:df '(1 2)] ((var-get (var df)) 1 2)))))

(deftest deref-apply-and-hofs-of-the-var
  (is (= [:f '(1 2)] (@#'f 1 2)))
  (is (= [:f '(1 2)] (apply #'f [1 2])))
  (is (= [:f '(1 2)] (apply (var-get (var f)) [1 2])))
  (is (= [[:f '(1 3)] [:f '(2 4)]] (doall (map #'f [1 2] [3 4]))))
  (is (= [[:f '(1 3)] [:f '(2 4)]] (doall (map (var-get (var f)) [1 2] [3 4])))))

(deftest split-defn-var-rest-is-a-seq
  ;; (= [2 3] '(2 3)) is true, so the rest's TYPE is pinned through its printed form and seq?
  (is (= "[:hr 1 (2 3)]" (pr-str ((var-get (var h2)) 1 2 3))))
  (is (seq? (last ((var-get (var h2)) 1 2 3))))
  (is (= "[:hr 1 (2 3)]" (pr-str (#'h2 1 2 3))))
  (is (= :h0 ((var-get (var h2)))))
  (is (= [:h1 1] ((var-get (var h2)) 1))))

;; with-redefs marks rf: every call of rf analyzed after this form goes through ((var-get (var rf)) …) (analyzer.vs
;; mark-redef-vars!), and the restore puts back the root with-redefs-fn read (core.vs prog--with-redefs-fn--2)
(defn rf [& a] [:rf a])
(defn rg [x & more] [:rg x more])

(deftest with-redefs-of-a-rest-defn
  (is (= [:redef '(1 2)] (with-redefs [rf (fn [& xs] [:redef xs])] (rf 1 2))))
  (is (= [:rg-redef 1 '(2 3)] (with-redefs [rg (fn [x & m] [:rg-redef x m])] (rg 1 2 3)))))

(deftest calls-after-with-redefs
  (is (= [:rf '(1 2)] (rf 1 2)))
  (is (= [:rf nil] (rf)))
  (is (= [:rf '(1)] (rf 1)))
  (is (= [:rf '(1 2)] ((var-get (var rf)) 1 2)))
  (is (= [:rg 1 nil] (rg 1)))
  (is (= [:rg 1 '(2 3)] (rg 1 2 3))))

;; a call through the var while the var holds another complete fn takes its args as written (the B3 call-site pack
;; packed them a second time: [:redef ((1 2))], [:alt 1 ((2 3))])
(defn wf [& a] [:wf a])
(defn ag [x & more] [:ag x more])

(deftest var-call-through-a-replaced-root
  (is (= [:redef '(1 2)] (with-redefs [wf (fn [& xs] [:redef xs])] (#'wf 1 2))))
  (is (= [:alt 1 '(2 3)] (do (alter-var-root (var ag) (fn [_] (fn [x & m] [:alt x m]))) (#'ag 1 2 3)))))
