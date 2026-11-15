(ns pkt-a6d-runtime-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.interop :as i]))

;; UP1 packet A6d — the vs.interop runtime's call shapes and the compiler's targets (test/up1-conformance/A6-CONTRACT.md
;; §3, §5). `invoke` / `construct` take their Java arguments positionally with a fixed arity for 0-4 of them — a direct
;; call of a variadic fn with no rest argument in an `if` test throws an arity error on this builder, so the lowering's
;; `(if (.isEmpty x) …)` must reach a fixed arity — and `invoke*` / `construct*` take them as one collection.

(i/register-class! "pkt.a6d.Box"
  {:super "java.lang.Object"
   :interfaces ["java.lang.Comparable"]
   :ctor (fn ([] (i/new-object "pkt.a6d.Box" {:v []}))
             ([a] (i/new-object "pkt.a6d.Box" {:v [a]}))
             ([a b] (i/new-object "pkt.a6d.Box" {:v [a b]}))
             ([a b c d e f] (i/new-object "pkt.a6d.Box" {:v [a b c d e f]})))
   :methods {"isEmpty" (fn [this] (empty? (get this :v)))
             "args"    (fn [this & xs] (vec xs))}})

(deftest invoke-every-arity
  (let [b (i/construct "pkt.a6d.Box")]
    (is (= [] (i/invoke b "args")))
    (is (= [1] (i/invoke b "args" 1)))
    (is (= [1 2] (i/invoke b "args" 1 2)))
    (is (= [1 2 3] (i/invoke b "args" 1 2 3)))
    (is (= [1 2 3 4] (i/invoke b "args" 1 2 3 4)))
    (is (= [1 2 3 4 5] (i/invoke b "args" 1 2 3 4 5)))
    (is (= [1 2 3 4 5 6] (i/invoke b "args" 1 2 3 4 5 6)))
    (is (= [7 8] (i/invoke* b "args" [7 8])))
    (is (= [7 8] (i/invoke* b "args" (list 7 8))))))

(deftest invoke-in-test-position
  (testing "a fixed arity: the call in an if / when / cond test answers (no arity error)"
    (is (= :empty (if (i/invoke (i/construct "pkt.a6d.Box") "isEmpty") :empty :full)))
    (is (= :full (if (i/invoke (i/construct "pkt.a6d.Box" 1) "isEmpty") :empty :full)))
    (is (= :w (when (i/invoke (i/construct "pkt.a6d.Box") "isEmpty") :w)))
    (is (= :c (cond (i/invoke (i/construct "pkt.a6d.Box" 1 2) "isEmpty") :e :else :c)))
    (is (= :y (if (i/invoke (i/construct "pkt.a6d.Box") "args" 1 2 3 4) :y :n)))      ; 4 args: the widest fixed arity
    (is (= :y (if (i/invoke (i/construct "pkt.a6d.Box") "args" 1 2 3 4 5 6) :y :n)))))  ; the variadic arity, a rest arg

(i/register-class! "pkt.a6d.Lines"
  {:super "java.lang.Object"
   :methods {"readLine" (fn [this] (let [ls (get this :lines) l (first @ls)] (swap! ls rest) l))}})

(deftest line-seq-reads-readLine
  (is (= ["a" "b"] (vec (i/line-seq (i/new-object "pkt.a6d.Lines" {:lines (atom ["a" "b"])})))))
  (is (nil? (i/line-seq (i/new-object "pkt.a6d.Lines" {:lines (atom [])})))))

(deftest construct-every-arity
  (is (= [] (get (i/construct "pkt.a6d.Box") :v)))
  (is (= [1 2] (get (i/construct "pkt.a6d.Box" 1 2) :v)))
  (is (= [1 2 3 4 5 6] (get (i/construct "pkt.a6d.Box" 1 2 3 4 5 6) :v)))
  (is (= [1 2] (get (i/construct* "pkt.a6d.Box" [1 2]) :v)))
  (is (= "boom" (ex-message (i/construct "java.lang.IllegalStateException" "boom"))))
  (is (= :threw (try (i/construct "pkt.a6d.Box" 1 2 3) (catch :default e :threw))))   ; no such overload: the ctor's arity error
  (is (= "java.lang.IllegalArgumentException"
         (try (i/construct "pkt.a6d.NoSuchClass" 1) (catch :default e (i/class-name-of e))))))

(deftest the-compiler-targets
  (testing "type: the :type metadata, else the class"
    (is (= :custom (i/type-of (with-meta [1] {:type :custom}))))
    (is (= (i/class-for "clojure.lang.PersistentVector") (i/type-of [1])))
    (is (= "clojure.lang.BigInt" (i/class-name-of 12345678901234567890N))))
  (testing "Class/forName: a known class, else ClassNotFoundException"
    (is (= (i/class-for "java.lang.String") (i/for-name "java.lang.String")))
    (is (= (i/class-for "pkt.a6d.Box") (i/for-name "pkt.a6d.Box")))
    (is (= ["java.lang.ClassNotFoundException" "no.such.Klass"]
           (try (i/for-name "no.such.Klass") (catch :default e [(i/class-name-of e) (ex-message e)])))))
  (testing "bases / supers: Classes, nil for none or a non-Class"
    (is (= [(i/class-for "java.lang.Object") (i/class-for "java.lang.Comparable")]
           (vec (i/bases (i/class-for "pkt.a6d.Box")))))
    (is (nil? (i/bases (i/class-for "java.lang.Object"))))
    (is (nil? (i/supers (i/class-for "java.lang.Object"))))
    (is (nil? (i/supers 1)))
    (is (= true (contains? (i/supers (i/class-for "java.lang.NumberFormatException"))
                           (i/class-for "java.lang.RuntimeException")))))
  (testing "cast: the value when an instance (or nil), else ClassCastException"
    (is (= "s" (i/cast (i/class-for "java.lang.String") "s")))
    (is (nil? (i/cast (i/class-for "java.lang.String") nil)))
    (is (= "java.lang.ClassCastException"
           (try (i/cast (i/class-for "java.lang.String") 1) (catch :default e (i/class-name-of e)))))))
