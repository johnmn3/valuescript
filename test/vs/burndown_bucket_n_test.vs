(ns burndown-bucket-n-test
  (:require [clojure.test :refer [deftest is testing]]))

;; Register #44–#48 (burn-down bucket N, Oct 23 2026), measured on main @ ca92c3ec1cf's shipped builder:
;; #44 (no Float type) is dispositioned, not fixed — its rows live in the numerics probe, not here.
;; #45's comparison + Number face is fixed by vs/src/java/math/BigDecimal.vs (+ the vs-wasm-leg
;; java_builtin pass-through); its arithmetic methods wait on the java-prelude arithmetic defect and
;; its scale rows on a kernel prog: export — neither is asserted here. #46/#47 are core.vs fixes:
;; their rows pass once the tree's pair is re-cut (the gen0 proof leg), and fail on the shipped pair
;; until then. The rows below failed before this work's fixes:
;;   #46 (bytes (byte-array [1 2])) threw ClassCastException "(1 2)"
;;   #47 (into-array String [1 2]) silently stored a Long in a String array
;;   #48 (Class/forName nil) threw ClassNotFoundException "" instead of NullPointerException
;; Every probe goes through `attempt`: a raw throw inside `is` escapes this runner and walls the file.

(defn- attempt
  "thunk's value, or the Throwable it threw"
  [thunk]
  (try (thunk) (catch Throwable e e)))

(defn- thrown-class
  "the class name of what thunk throws, or :returned"
  [thunk]
  (let [r (attempt thunk)] (if (instance? Throwable r) (.getName (class r)) :returned)))

(deftest bytes-of-byte-array
  (testing "register #46: (bytes arr) answers the byte array itself, as the JVM's cast does"
    (let [a (byte-array [1 2])
          r (attempt (fn [] (bytes a)))]
      (is (identical? a r))
      (is (= 1 (aget a 0)))
      (is (= 2 (aget a 1)))))
  (testing "the pieces constructor is unchanged for non-array pieces"
    (is (= "ab" (attempt (fn [] (bytes "a" "b")))))))

(deftest into-array-validates-element-types
  (testing "register #47: a Long into a String array is refused with the JVM's message"
    (is (= "java.lang.IllegalArgumentException" (thrown-class (fn [] (into-array String [1 2])))))
    (is (= "array element type mismatch"
           (let [r (attempt (fn [] (into-array String [1 2])))]
             (if (instance? Throwable r) (ex-message r) :returned)))))
  (testing "correct-type and nil elements store as before"
    (is (= "a" (aget (into-array String ["a" "b"]) 0)))
    (is (nil? (aget (into-array String [nil]) 0))))
  (testing "a subclass element is accepted (Long into a Number array)"
    (is (= 1 (aget (into-array Number [1 2]) 0))))
  (testing "untyped into-array and primitive kinds are unchanged"
    (is (= 1 (aget (into-array [1 2]) 0)))
    (is (= 1 (aget (int-array [1 2]) 0)))))

(deftest for-name-nil-is-npe
  (testing "register #48: (Class/forName nil) throws NullPointerException, as the JVM does"
    (is (= "java.lang.NullPointerException" (thrown-class (fn [] (Class/forName nil))))))
  (testing "a known class still resolves and an unknown one still throws ClassNotFoundException"
    (is (= "java.lang.String" (.getName (Class/forName "java.lang.String"))))
    (is (= "java.lang.ClassNotFoundException" (thrown-class (fn [] (Class/forName "no.such.Class")))))))

(deftest bigdec-method-surface
         (testing
           "register #45: the comparison + Number face of BigDecimal answers as the JDK does (the arithmetic methods and the scale family stay open — see the class file`s docstring for their named blockers)"
           (is (= 0 (attempt (fn [] (.compareTo (bigdec "1.0") (bigdec "1"))))))
           (is (= 1 (attempt (fn [] (.compareTo (bigdec "2") (bigdec "1"))))))
           (is (= -1 (attempt (fn [] (.signum (bigdec "-5"))))))
           (is (= (bigdec "1")
                  (attempt (fn [] (.min (bigdec "2") (bigdec "1"))))))
           (is (= (bigdec "2")
                  (attempt (fn [] (.max (bigdec "2") (bigdec "1"))))))
           (is (= 1.5 (attempt (fn [] (.doubleValue (bigdec "1.5"))))))))
