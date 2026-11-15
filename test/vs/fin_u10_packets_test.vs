(ns fin-u10-packets-test
  (:require [clojure.test :refer [deftest is testing]]))

;; UP1 finish, unit 10 — packet remainders (analyzer.vs vs-if, vs-let*, vs-fn*, vs-body, vs-do; core.vs partition/3-4,
;; prog-h-str1, vec). Every expectation is JVM Clojure 1.12.0's, read on the work's box. Before (MEASURED on the UP1
;; final collation's builder, 570ba338): (if true) nil, (let* [[a b] [1 2]] a) 1, ((fn [])) 0, (partition 2 2 xs) a
;; RUN-TRIP, (str (class "")) "java.lang.String", (vec (first {:a 1})) still the entry.

;; The compile-time refusals — (if true), (if true 1 2 3), (let* [[a b] [1 2]] a), ((fn* [[a b]] a) [1 2]) — are
;; no forms a JVM file can hold (it would not load); the corpus rows c0811–c0813 c0975–c0977 read them through eval.
(deftest fu10-primitive-binding-forms
  (is (= 3 ((fn* [a b] (+ a b)) 1 2)))
  (is (= 3 ((fn* ([a] a) ([a b] (+ a b))) 1 2)))
  (is (= 1 (let* [a 1] a))))

(deftest fu10-empty-bodies-are-nil
  (is (nil? ((fn []))))
  (is (nil? ((fn* foo-bar []))))
  (is (nil? (do)))
  (is (nil? (let [a 1]))))

(deftest fu10-partition-arities
  (is (= [[0 1 2 3] [4 5 6 7] [8 9 :a]] (partition 4 4 [:a] (range 10))))
  (is (= [[1 2] [3 4]] (partition 2 2 [1 2 3 4 5])))
  (is (= [[1 2 3] [2 3 4]] (partition 3 1 [1 2 3 4])))
  (is (= [[0 1 2 3] [4 5]] (partition 4 4 nil (range 6))))
  (is (= [[0 1] [3 4] [6 7]] (partition 2 3 [:p] (range 8)))))

(deftest fu10-class-strings
  (is (= "class java.lang.String" (str (class ""))))
  (is (= "java.lang.String" (pr-str (class "")))))

(deftest fu10-vec-of-an-entry
  (let [v (vec (first {:a 1}))]
    (is (= "class clojure.lang.PersistentVector" (str (class v))))
    (is (not (map-entry? v)))
    (is (= [:a 1] v))))

(defmacro fu10-mw [a] (list 'inc a))
(defmacro fu10-mq2 [a b] a)
(defmacro fu10-dm5 "doc" {:k 1} ([a] a) {:k 2 :j 3})
(defmacro fu10-dm6 "doc" {:doc "attr"} [a] a)

(deftest fu10-defmacro-var-meta
  (is (= [42 true] [(fu10-mw 41) (:macro (meta (var fu10-mw)))]))
  (is (= "([a b])" (pr-str (:arglists (meta (var fu10-mq2))))))
  (is (= [2 3 "doc" "([a])" 41] [(:k (meta (var fu10-dm5))) (:j (meta (var fu10-dm5))) (:doc (meta (var fu10-dm5)))
                                  (pr-str (:arglists (meta (var fu10-dm5)))) (fu10-dm5 41)]))
  (is (= "attr" (:doc (meta (var fu10-dm6))))))

(defn fu10-qlc-meta [] (quote ^:kw fu10-qx))

(deftest fu10-quoted-symbol-meta
  (is (true? (:foo (meta (quote ^:foo fu10-qbar)))))
  (is (= {:kw true} (meta (fu10-qlc-meta)))))

;; a named fn whose arities need dispatch, not a def's init (analyzer.vs named-dispatch-form). Before (MEASURED on the
;; b8 builder): the first threw "Wrong number of args (4) passed to a fn", the next four and the self-calling ones
;; tripped RUN-TRIP clo-….
(defn fu10-named-in-fn [k] ((fn g [x & r] (if (pos? x) (g (dec x)) [k r])) 3 4))

(deftest fu10-named-variadic-fns
  (is (= 3 ((fn cnt [acc & xs] (if (seq xs) (recur (inc acc) (rest xs)) acc)) 0 :a :b :c)))
  (is (= 4 ((fn f [& xs] (if (< (count xs) 4) (recur (cons :x xs)) (count xs))) :a)))
  (is (= [:done] ((fn f [& xs] (if xs (recur (next xs)) (list :done))) 1 2)))
  (is (= 6 ((fn ma ([a] a) ([a & xs] (if (seq xs) (recur (+ a (first xs)) (rest xs)) a))) 1 2 3)))
  (is (= :empty ((fn f [acc & xs] (if (seq xs) (recur acc (rest xs)) :empty)) 0 1)))
  (is (= [3 0] ((fn g ([x] (g x 0)) ([x y] [x y])) 3)))
  (is (= 3 ((fn vv [& xs] (if (next xs) (apply vv (rest xs)) (first xs))) 1 2 3)))
  (is (= [7 nil] (fu10-named-in-fn 7)))
  (is (= [:one :more] (let [h (fn hh ([a & r] :more) ([a] :one))] [(h 1) (h 1 2)]))))

;; locking's and with-out-str's bodies sit in a try (analyzer.vs java-sync-form, macros.vs with-out-str-core); a recur
;; across either is a compile error on the JVM, so its refusal is the board's rows c0869 c0870, not an assertion here
;; (a file holding one does not load on the JVM; eval of one needs the REPL in a compiled program). What the try keeps:
(deftest fu10-recur-across-a-hidden-try
  (is (= 3 (let [o (Object.)] (locking o (+ 1 2)))))
  (is (= :nested (let [o (Object.)] (locking o (locking o :nested)))))
  (is (= 3 (let [o (Object.)] (locking o (loop [i 0] (if (< i 3) (recur (inc i)) i))))))
  (is (= "ab" (with-out-str (print "a") (print "b"))))
  (is (= "3" (with-out-str (print (loop [i 0] (if (< i 3) (recur (inc i)) i)))))))

;; a def whose init reads a local sets the var's root (analyzer.vs def-local-form). Before (MEASURED on the b9 builder):
;; each of these stopped vs.jit-wasm/emit-gap at compile.
(def fu10-a :default)
(def fu10-set-a (fn* [v] (def fu10-a v)))
(defn fu10-mk [v] (def fu10-b v))
(let [x 41] (def fu10-y (inc x)))

(deftest fu10-def-of-a-local
  (let [before fu10-a r (fu10-set-a :meow)]
    (is (= [:default :meow] [before fu10-a]))
    (is (var? r))
    (is (= (var fu10-a) r)))
  (fu10-mk 5)
  (is (= 5 fu10-b))
  (is (= 42 fu10-y)))

;; a malformed catch is refused where the try runs (analyzer.vs try-refusal) — a compile error on the JVM, so the board's
;; rows c0827 c0828 carry the refusal; the well-formed tries around it are unchanged:
(deftest fu10-malformed-catch
  (is (= 1 (try 1 (catch Exception e 5))))
  (is (= :x (try (throw (ex-info "m" {})) (catch clojure.lang.ExceptionInfo e :x)))))

;; the dot special form (analyzer.vs java-dot-form). Before (MEASURED on the b11 builder): "Unable to resolve symbol:
;; length" / "substring" / "toUpperCase" at compile.
(deftest fu10-dot-form
  (is (= 5 (. "hello" (length))))
  (is (= "el" (. "hello" (substring 1 3))))
  (is (= "el" (. "hello" substring 1 3)))
  (is (= "ABC" (. "abc" toUpperCase)))
  (is (= 3 (. Math abs -3))))

;; Clojure 1.12's qualified instance methods (analyzer.vs qualified-method-head?). Before (MEASURED on the b9 builder):
;; RUN-TRIP java.lang.String/.length.
(deftest fu10-qualified-methods
  (is (= 5 (String/.length "hello")))
  (is (= "ABC" (String/.toUpperCase "abc")))
  (is (= "el" (String/.substring "hello" 1 3)))
  (is (= 3 (java.util.List/.size (java.util.ArrayList. [1 2 3])))))

;; java.lang.Throwable's readers on a throwable whose class file is not loaded (interop.vs object-method). Before
;; (MEASURED on the b10 builder): "No matching field found: getMessage for class java.util.IllegalFormatConversionException".
(deftest fu10-throwable-readers
  (is (= "F != java.lang.String" (try (format "%tF" "x") (catch Exception e (.getMessage e)))))
  (is (= "F != java.lang.String" (try (format "%tF" "x") (catch Exception e (.getLocalizedMessage e)))))
  (is (nil? (try (format "%tF" "x") (catch Exception e (.getCause e))))))
