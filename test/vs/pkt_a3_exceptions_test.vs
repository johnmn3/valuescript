(ns pkt-a3-exceptions-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string :as str]))

;; UP1 packet A3, the exception model (test/up1-conformance/WORK-ITEMS.md; Decided 2026-10-04: catch by class,
;; and by predicate if feasible). Slice 1: a thrown value carries its class — every raise the runtime makes is a
;; THROWABLE {:vs-type "<fqcn>" :message m}, vs.interop's instance shape, with the JDK's class for the error. Slice 2:
;; `catch` selects its clause by class. Slice 3: a predicate where Clojure would refuse the clause. Slice 4: the traps a
;; program reaches with a bad argument raise the JVM's class (test/up1-conformance/A3-REPORT.md, the trap audit).
;; Operands go through `id` so no compile-time fold sees a constant.

(defn- thrown
  "the value f throws, or :no-throw"
  [f]
  (try (f) :no-throw (catch :default e e)))

(defn- cls [f] (:vs-type (thrown f)))

(defn- id [x] x)

(deftest the-runtime-raises-carry-the-jdk-class
  (testing "core.vs and program-runtime raises"
    (is (= "java.lang.IndexOutOfBoundsException" (cls #(nth [1 2] 5))))
    (is (= "java.lang.IndexOutOfBoundsException" (cls #(nth (list 1 2) 5))))
    (is (= "java.lang.ClassCastException" (cls #(compare 1 "a"))))
    (is (= "java.lang.IllegalArgumentException" (cls #(parse-long 5))))
    (is (= "java.io.FileNotFoundException" (cls #(slurp "no-such-file-a3.txt"))))
    (is (= "clojure.lang.ArityException" (cls #((fn [a b] a) 1))))
    (is (= "java.lang.IllegalArgumentException" (cls #(hash-map :a))))
    (is (= "java.lang.NullPointerException" (cls #(key nil))))
    ;; the pattern is compiled at its first use (re-pattern's eager check is packet C4's)
    (is (= "java.util.regex.PatternSyntaxException" (cls #(re-find (re-pattern "(") "a")))))
  (testing "the message is kept"
    (is (= "nth: index out of bounds: 5" (ex-message (thrown #(nth [1 2] 5)))))
    (is (= "no-such-file-a3.txt (No such file or directory)" (ex-message (thrown #(slurp "no-such-file-a3.txt")))))))

(deftest ex-info-is-an-exception-info
  (testing "ex-info: its class, nil data read as {}, a cause"
    (is (= "clojure.lang.ExceptionInfo" (:vs-type (ex-info "m" {}))))
    (is (= {} (ex-data (ex-info "m" nil))))
    (is (= (ex-data (ex-info "m" nil)) (ex-data (ex-info "m" {}))))
    (let [c (ex-info "root" {})]
      (is (= c (ex-cause (ex-info "outer" {} c))))
      (is (nil? (ex-cause (ex-info "outer" {})))))
    (is (= {:k 1} (try (throw (ex-info "e" {:k 1})) (catch :default e (ex-data e))))))
  (testing "ex-message / ex-data / ex-cause answer a Throwable's, and nil for anything else"
    (is (nil? (ex-message "hi")))
    (is (nil? (ex-data 42)))
    (is (nil? (ex-cause {:k 1})))
    (is (nil? (ex-message {:message "not a throwable"})))))

(deftest throwable->map
  (is (= {} (:data (Throwable->map (ex-info "m" nil)))))
  (is (= "boom" (:cause (Throwable->map (ex-info "boom" {:a 1})))))
  (is (= {:a 1} (:data (Throwable->map (ex-info "boom" {:a 1})))))
  (is (= 'clojure.lang.ExceptionInfo (-> (Throwable->map (ex-info "boom" {:a 1})) :via first :type))))

(deftest catch-selects-its-clause-by-class
  (testing "the first clause whose class takes the thrown value wins — the class or a superclass"
    (is (= :ioobe (try (nth [1] (id 5)) (catch ArithmeticException e :arith) (catch IndexOutOfBoundsException e :ioobe)
                       (catch :default e :default))))
    (is (= :rte (try (nth [1] (id 5)) (catch RuntimeException e :rte) (catch IndexOutOfBoundsException e :ioobe))))
    (is (= :ex (try (throw (ex-info "x" {})) (catch IllegalStateException e :ise) (catch Exception e :ex))))
    (is (= :info (try (throw (ex-info "x" {})) (catch clojure.lang.ExceptionInfo e :info) (catch Exception e :ex))))
    (is (= :iinfo (try (throw (ex-info "x" {})) (catch clojure.lang.IExceptionInfo e :iinfo))))
    (is (= :throwable (try (nth [1] (id 5)) (catch Throwable e :throwable))))
    (is (= :jserror (try (nth [1] (id 5)) (catch js/Error e :jserror)))))
  (testing "a value no clause takes leaves the try as it came, after the try's finally"
    (let [a (atom 0)]
      (is (= :outer (try (try (nth [1] (id 5)) (catch ArithmeticException e :inner) (finally (swap! a inc)))
                         (catch IndexOutOfBoundsException e :outer))))
      (is (= 1 @a))))
  (testing "a thrown value that is no Throwable: only :default and Object take it"
    (is (= :default (try (throw (id "s")) (catch Exception e :ex) (catch :default e :default))))
    (is (= :object (try (throw (id 42)) (catch Throwable e :t) (catch Object e :object)))))
  (testing "each clause binds its own name"
    (is (= "nth: index out of bounds: 5"
           (try (nth [1] (id 5)) (catch ArithmeticException a (str "a" a)) (catch IndexOutOfBoundsException b (ex-message b)))))))

(defn- not-found? [e] (= 404 (:status (ex-data e))))

(deftest catch-by-predicate
  (testing "a fn form, a def, a local and a core name test the thrown value, in the clause's turn"
    (is (= :pred (try (throw (ex-info "x" {:k 1})) (catch #(= 1 (:k (ex-data %))) e :pred) (catch :default e :default))))
    (is (= :default (try (throw (ex-info "x" {:k 2})) (catch #(= 1 (:k (ex-data %))) e :pred) (catch :default e :default))))
    (is (= :nf (try (throw (ex-info "gone" {:status 404})) (catch not-found? e :nf) (catch Exception e :other))))
    (is (= :other (try (throw (ex-info "bad" {:status 500})) (catch not-found? e :nf) (catch Exception e :other))))
    (let [k1? (fn [e] (= 1 (:k (ex-data e))))]
      (is (= :local (try (throw (ex-info "x" {:k 1})) (catch k1? e :local)))))
    (is (= :core (try (throw (id "s")) (catch string? e :core))))))

(defprotocol A3Shape (a3-area [s]))

(deftest macro-raises-carry-clojures-classes
  (is (= :assert (try (assert (= 1 (id 2))) (catch AssertionError e :assert))))
  (is (= :error (try (assert (id false) "nope") (catch Exception e :exception) (catch Error e :error))))
  (is (= "Assert failed: nope\nfalse" (try (assert false "nope") (catch AssertionError e (ex-message e)))))
  (is (= :iae (try (a3-area (id 5)) (catch IllegalArgumentException e :iae)))))

(deftest clojure-test-thrown-catches-its-class
  (is (thrown? IndexOutOfBoundsException (nth [1] (id 5))))
  (is (thrown? RuntimeException (nth [1] (id 5))))
  (is (thrown? clojure.lang.ExceptionInfo (throw (ex-info "x" {})))))

(deftest the-traps-a-program-reaches-raise
  (testing "a number op on a non-number through the rows (program-runtime $k7_f64of; the emitter's inline arithmetic —
            a two-operand `+`, `inc` — reads a non-number without raising: packet A2)"
    (is (= "java.lang.ClassCastException" (cls #(apply + [(id 1) (id "a")]))))
    (is (= "java.lang.ClassCastException" (cls #(reduce + [(id 1) (id "a")]))))
    (is (= "java.lang.NullPointerException" (cls #(< (id 1) (id nil)))))
    (is (= "java.lang.ClassCastException" (cls #(zero? (id "a"))))))
  (testing "a seq of a value no seq is made of"
    (is (= "java.lang.IllegalArgumentException" (cls #(seq (id 5)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(last (id 5)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(str/join "," (id 5))))))
  (testing "collections"
    (is (= "java.lang.ClassCastException" (cls #(assoc (id 5) :a 1))))
    (is (= "java.lang.IndexOutOfBoundsException" (cls #(assoc [1 2] (id 5) :x))))
    (is (= "java.lang.IndexOutOfBoundsException" (cls #(subvec [1 2 3] (id 1) (id 9)))))
    (is (= "java.lang.ArrayIndexOutOfBoundsException" (cls #(aset (int-array 3) (id 5) 1))))
    (is (= "java.lang.IllegalArgumentException" (cls #(apply hash-map (id [:a])))))
    (is (= "java.lang.UnsupportedOperationException" (cls #(count (id 1)))))
    (is (= "java.lang.IllegalStateException" (cls #(pop (id [])))))
    (is (= "java.lang.ClassCastException" (cls #(dissoc (id 5) :a))))
    (is (= "java.lang.ClassCastException" (cls #(key (id 1))))))
  (testing "names, numbers, strings"
    (is (= "java.lang.ClassCastException" (cls #(name (id 5)))))
    (is (= "java.lang.NullPointerException" (cls #(name (id nil)))))
    (is (= "java.lang.ArithmeticException" (cls #(quot (id 1) (id 0)))))
    (is (= "java.lang.ArithmeticException" (cls #(mod (id 1) (id 0)))))
    (is (= "Divide by zero" (ex-message (thrown #(rem (id 1) (id 0))))))
    (is (= "java.lang.ClassCastException" (cls #(NaN? (id "a")))))
    (is (= "java.lang.NullPointerException" (cls #(bit-not (id nil)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(str/replace "a" (id 7) "b"))))
    (is (= "Invalid match arg: 7" (ex-message (thrown #(str/replace "a" (id 7) "b")))))
    ;; lower-case reads its arg through .toString, so a number is its digits; trim reads .length off the ^CharSequence
    ;; param, so a number is a ClassCastException (Clojure 1.12's clojure.string, measured with babashka; UP1 c5399 and
    ;; c6289 are the JVM's answers: `(lower-case 'ASDF)` "asdf", `(blank? 1)` a ClassCastException)
    (is (= "5" (str/lower-case (id 5))))
    (is (= "java.lang.ClassCastException" (cls #(str/trim (id 5)))))))

;; measured on chain3's board (c1051, c1984–c1990, c2006, c2065, c4183, c6290, c6297): where Clojure answers, answer;
;; where it raises, its class — find / select-keys / merge / merge-with / conj / cons / namespace
(deftest clojure-1-12-classes-for-the-collection-refusals
  (testing "find and select-keys: IllegalArgumentException \"find not supported on type: …\" (a set included)"
    (is (= "java.lang.IllegalArgumentException" (cls #(find (id "ab") 0))))
    (is (= "java.lang.IllegalArgumentException" (cls #(find (id #{1}) 1))))
    (is (= "java.lang.IllegalArgumentException" (cls #(select-keys (id 5) [:a]))))
    (is (= {} (select-keys (id 5) []))))
  (testing "merge conjs: a [k v] vector is its entry; another vector, or a value with no seq, refused"
    (is (= {:a 1 :b 2} (merge {:a 1} (id [:b 2]))))
    (is (= "Vector arg to map conj must be a pair" (ex-message (thrown #(merge {} (id [:a]))))))
    (is (= "java.lang.IllegalArgumentException" (cls #(merge {} (id 5)))))
    (is (= "java.lang.IllegalArgumentException" (cls #(merge-with + {} (id 5)))))
    (is (= "Vector arg to map conj must be a pair" (ex-message (thrown #(into {} (id [[1]])))))))
  (testing "cons onto a string or a map is onto its seq; onto a value with no seq, refused"
    (is (= (list 1 \a \b) (cons 1 (id "ab"))))   ;; a string's elements are chars (UP1 A1)
    (is (= (list 1 [:a 1]) (cons 1 (id {:a 1}))))
    (is (= "java.lang.IllegalArgumentException" (cls #(cons 1 (id 5))))))
  (testing "namespace of nil"
    (is (= "java.lang.NullPointerException" (cls #(namespace (id nil)))))))

;; measured on chain4's board (c1984–c1990): find's refusal names the receiver's Clojure class, as Clojure 1.12's
;; spells it; find reads a transient map or vector (a transient set refuses); select-keys reads each key through find,
;; so a vector selects its indices
(deftest find-names-the-class-it-refuses
  (testing "the refusal names the class"
    (is (= "find not supported on type: clojure.lang.PersistentHashSet" (ex-message (thrown #(find (id #{1}) 1)))))
    (is (= "find not supported on type: clojure.lang.PersistentTreeSet" (ex-message (thrown #(find (id (sorted-set 1)) 1)))))
    (is (= ["java.lang.String" "clojure.lang.Keyword" "clojure.lang.PersistentList" "clojure.lang.LazySeq"]
           (mapv (fn [x] (str/replace (ex-message (thrown #(find x 0))) "find not supported on type: " ""))
                 [(id "ab") (id :kw) (id (list 1 2)) (id (lazy-seq [1]))])))
    (is (= "find not supported on type: clojure.lang.PersistentHashSet" (ex-message (thrown #(select-keys (id #{1}) [1]))))))
  (testing "a transient map or vector answers; a transient set refuses"
    (is (= [:a 1] (find (transient {:a 1}) :a)))
    (is (= [1 :y] (find (transient [:x :y]) 1)))
    (is (= "find not supported on type: clojure.lang.PersistentHashSet$TransientHashSet"
           (ex-message (thrown #(find (transient #{1}) 1))))))
  (testing "select-keys reads each key through find"
    (is (= {0 :a} (select-keys (id [:a :b]) [0])))
    (is (= {0 :a 1 :b} (select-keys (id [:a :b]) [0 5 :x 1])))
    (is (= {:a 1} (select-keys (transient {:a 1 :b 2}) [:a :z])))
    (is (= {1 :y} (select-keys (transient [:x :y]) [1])))
    (is (= {} (select-keys (id nil) [:a])))))

;; recur across a try is Clojure's compile-time refusal, "Cannot recur across try" (the analyzer's try scope; the
;; refused forms are the rows c0830–c0833, which cannot sit in a file that must compile). A loop or fn inside the try is
;; its own recur target, and a try inside a recur's arguments crosses nothing
(deftest recur-and-try
  (is (= 3 (try (loop [i 0] (if (< i 3) (recur (inc i)) i)))))
  (is (= 3 (loop [i 0] (if (< i 3) (recur (inc i)) (try i (finally nil))))))
  (is (= [6 3 :x] (loop [i 0 acc []]
                     (if (< i 3)
                       (recur (inc i) (conj acc (try (if (= i 2) (throw (ex-info "x" {})) (quot 6 (inc i)))
                                                     (catch clojure.lang.ExceptionInfo e :x))))
                       acc))))
  (is (= 0 ((loop [] (try (fn [x] (if (pos? x) (recur (dec x)) x)))) 3)))
  (is (= 0 ((fn [x] (if (pos? x) (recur (dec x)) (try x (catch Exception e :e)))) 3)))
  (is (= :caught (loop [i 0] (if (< i 2) (recur (inc i)) (try (throw (ex-info "y" {})) (catch Exception e :caught))))))
  (testing "a loop inside a catch or a finally is its own target"
    (is (= 3 (try (throw (ex-info "x" {})) (catch Exception e (loop [i 0] (if (< i 3) (recur (inc i)) i))))))
    (is (= 3 (let [a (atom 0)]
               (try 1 (finally (loop [i 0] (when (< i 3) (swap! a inc) (recur (inc i))))))
               @a)))))
