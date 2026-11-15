(ns neg-zero-parse-double-test
  (:require [clojure.test :refer [deftest is testing]]))

;; sim-fixes-3 F16 (FIXES-sf3-f16.md): -0.0 prints with its sign — "-0.0", Clojure's text: `-0` would read back as the
;; integer 0 — so it round-trips through pr-str / read-string, and `parse-double` (Clojure 1.11) is implemented.
;; MEASURED before (committed builder 945fae70): `(pr-str -0.0)` "0" and `(/ 1.0 (read-string (pr-str -0.0)))`
;; Infinity; `(parse-double "1.5")` tripped `RUN-TRIP form <k> ?`.
;; A Double prints as Clojure prints it, its ".0" kept (`(str 0.0)` is "0.0": UP1 A2 — it was "0").

;; x is -0.0: zero, and 1/x is -Infinity (an integer 0, or 0.0, answers Infinity)
(defn- neg-zero? [x] (and (zero? x) (= "-Infinity" (str (/ 1.0 x)))))

(defn- msg [f] (try (f) "no throw" (catch Exception e (ex-message e))))

;; the zero a float-boxed loop variable ends on (the loop's init a host value, its feed f64 arithmetic)
(defn- negated-in-loop [x0] (loop [x x0 i 0] (if (< i 1) (recur (- x) (inc i)) x)))

(deftest neg-zero-prints-with-its-sign
  (testing "a -0.0 literal: str, pr-str, println"
    (is (= "-0.0" (str -0.0)))
    (is (= "-0.0" (pr-str -0.0)))
    (is (= "-0.0\n" (println-str -0.0)))
    (is (= "x-0.0y" (str "x" -0.0 "y")))
    (is (neg-zero? -0.0)))
  (testing "read-string's -0.0 (FIXES.md D7 reads its sign)"
    (is (= "-0.0" (pr-str (read-string "-0.0"))))
    (is (= "-0.0" (str (read-string "-0.0"))))
    (is (neg-zero? (read-string "-0.0")))
    (is (= "-0.0" (pr-str (read-string "-0e5"))))
    (is (= "-0.0" (pr-str (read-string "-1e-400")))))
  (testing "a positive zero is unchanged"
    (is (= "0.0" (str 0.0)))
    (is (= "0" (pr-str 0)))
    (is (= "0.0" (pr-str (read-string "0.0"))))
    (is (= "0.0" (pr-str (read-string "1e-400"))))
    (is (= "Infinity" (str (/ 1.0 0.0)))))
  (testing "a -0.0 the runtime boxes as a float: js/Math.trunc's (JS: -0), and a float-boxed loop variable's"
    (is (= "-0.0" (pr-str (js/Math.trunc -0.5))))
    (is (neg-zero? (read-string (pr-str (js/Math.trunc -0.5))))))
  (testing "the f64 box cache never hands one zero out for the other (MEASURED before: the loop's -0.0 came back as
            the cached 0.0 box)"
    (let [a (negated-in-loop 0.0)
          b (negated-in-loop -0.0)]
      (is (neg-zero? a))
      (is (= "-0.0" (str a)))
      (is (= "0.0" (str (double b))))
      (is (not (neg-zero? b))))))

(deftest neg-zero-round-trips
  (testing "pr-str -> read-string keeps the sign"
    (is (neg-zero? (read-string (pr-str -0.0))))
    (is (neg-zero? (read-string (pr-str (read-string "-0.0"))))))
  (testing "inside collections"
    (let [v (read-string (pr-str [1.5 -0.0 0.0]))]
      (is (= "[1.5 -0.0 0.0]" (pr-str v)))
      (is (neg-zero? (nth v 1)))
      (is (not (neg-zero? (nth v 2)))))
    (let [m (read-string (pr-str {:a -0.0}))]
      (is (= "{:a -0.0}" (pr-str m)))
      (is (neg-zero? (:a m))))
    (is (= "#{-0.0}" (pr-str #{-0.0})))
    (is (= "(-0.0 1)" (pr-str (list -0.0 1))))
    (is (= "(-0.0 1)" (pr-str '(-0.0 1))))
    (is (neg-zero? (first '(-0.0))))
    (is (= "[-0.0]" (str [-0.0])))))

(deftest parse-double-valid
  (testing "decimal text, as Java's Double.valueOf reads it"
    (is (= 1.5 (parse-double "1.5")))
    (is (= -1.5 (parse-double "-1.5")))
    (is (= 1.5 (parse-double "+1.5")))
    (is (= 1.0 (parse-double "1")))
    (is (float? (parse-double "1")))
    (is (= 1.0 (parse-double "1.")))
    (is (= 0.5 (parse-double ".5")))
    (is (= -0.5 (parse-double "-.5")))
    (is (= 1000.0 (parse-double "1e3")))
    (is (= 0.001 (parse-double "1E-3")))
    (is (= 150.0 (parse-double "1.5e+2")))
    (is (= 100.0 (parse-double "1.e2")))
    (is (= 12.5 (parse-double "00012.5"))))
  (testing "surrounding whitespace (any byte <= 0x20) and a d / D / f / F suffix"
    (is (= 1.5 (parse-double " 1.5")))
    (is (= 1.5 (parse-double "1.5 ")))
    (is (= 1.5 (parse-double "\t\n 1.5 \r\n")))
    (is (= 1.5 (parse-double "1.5d")))
    (is (= 1.5 (parse-double "1.5D")))
    (is (= 1.5 (parse-double "1.5f")))
    (is (= 1.5 (parse-double "1.5F")))
    (is (= 1.0 (parse-double "1d")))
    (is (= 100.0 (parse-double "1e2f")))
    (is (= 0.1 (parse-double "0.1f"))))
  (testing "correctly rounded: the reader's own conversion (FIXES.md D7)"
    (is (= 0.1 (parse-double "0.1")))
    (is (= 0.1 (parse-double "0.1000000000000000055511151231257827021181583404541015625")))
    (is (= "1.0E300" (str (parse-double "1.0e300"))))
    (is (= "9.007199254740992E15" (str (parse-double "9007199254740993"))))
    (is (= "1.7976931348623157E308" (str (parse-double "1.7976931348623157e308"))))
    (is (= "4.9E-324" (str (parse-double "4.9e-324"))))
    (is (= "Infinity" (str (parse-double "1.7976931348623159e308"))))
    (is (= "Infinity" (str (parse-double "1e400"))))
    (is (= "-Infinity" (str (parse-double "-1e400"))))
    (is (= "0.0" (str (parse-double "1e-400")))))
  (testing "NaN and Infinity, signed, and the signed zeros"
    (is (NaN? (parse-double "NaN")))
    (is (NaN? (parse-double "-NaN")))
    (is (NaN? (parse-double "+NaN")))
    (is (NaN? (parse-double " NaN\n")))
    (is (= "Infinity" (str (parse-double "Infinity"))))
    (is (= "Infinity" (str (parse-double "+Infinity"))))
    (is (= "-Infinity" (str (parse-double "-Infinity"))))
    (is (= "-Infinity" (str (parse-double "\t-Infinity "))))
    (is (neg-zero? (parse-double "-0.0")))
    (is (neg-zero? (parse-double "-0")))
    (is (neg-zero? (parse-double "-0e10")))
    (is (= "-0.0" (pr-str (parse-double "-0.0"))))
    (is (= "0.0" (str (parse-double "0"))))
    (is (not (neg-zero? (parse-double "+0.0"))))))

(deftest parse-double-invalid
  (testing "text that does not parse is nil"
    (doseq [s ["" " " "\t\n" "abc" "." "+" "-" "+-1" "--1" "e5" ".e5" "1e" "1e+" "1e-" "1.5x" "1..5" "1.5.5"
               "1 5" "1,5" "1_000" "nan" "NAN" "infinity" "Inf" "-inf" "NaNx" "Infinityx" "NaNd" "Infinityf"
               "1.5ff" "1.5df" "1d5" "d" "f" "1.5e5.5" "0x10" "++1"]]
      (is (nil? (parse-double s)) (pr-str s)))))

(deftest parse-double-non-string
  (testing "a non-string throws (Clojure: IllegalArgumentException, `Expected string, got …`)"
    (is (thrown? Exception (parse-double 5)))
    (is (thrown? Exception (parse-double nil)))
    (is (= "Expected string, got nil" (msg (fn [] (parse-double nil)))))
    (is (= "Expected string, got number" (msg (fn [] (parse-double 1.5)))))
    (is (= "Expected string, got keyword" (msg (fn [] (parse-double :a)))))
    (is (= "Expected string, got symbol" (msg (fn [] (parse-double 'a)))))
    (is (= "Expected string, got object" (msg (fn [] (parse-double [1])))))
    (is (= "caught" (try (parse-double true) "no throw" (catch Exception e "caught"))))))

(deftest shortest-digits-tie-to-even
  ;; F16b (FIXES-sf3-f16.md): when two shortest texts both read back as the double and sit equally near it, the
  ;; printer takes the EVEN last digit (ECMA-262 Number::toString; V8 prints these three so). Each double is built
  ;; exactly by arithmetic. MEASURED before (committed builder): the tie rounded up — "…141.13", "…116.3", "…937.63".
  ;; A user namespace's double prints in Java's Double.toString layout (UP1 A2): the same shortest digits, the even
  ;; last one, past 10^7 in computerized scientific notation (MEASURED with babashka: these three strings)
  (is (= "1.1131849190014112E14" (str (+ 111318491900141 0.125))))
  (is (= "-7.443558783841162E14" (str (- 0 (+ 744355878384116 0.25)))))
  (is (= "1.1251941209693762E14" (pr-str (+ 112519412096937 0.625)))))

(deftest parse-long-and-parse-boolean
  ;; F16 (FIXES-sf3-f16.md): the two other Clojure 1.11 parsers the core-var roster names. MEASURED before
  ;; (committed builder): `(parse-long "1")` / `(parse-boolean "1")` RUN-TRIP form 0 ? — uncatchably, inside a try too.
  (testing "parse-long: Java's Long.valueOf — a sign and ASCII digits within the long range, else nil"
    (is (= 0 (parse-long "0")))
    (is (= 7 (parse-long "+7")))
    (is (= -7 (parse-long "-7")))
    (is (= 7 (parse-long "007")))
    (is (= -2147483648 (parse-long "-2147483648")))
    (is (integer? (parse-long "12")))
    (is (= "2147483648" (str (parse-long "2147483648"))))
    (is (= "9007199254740991" (str (parse-long "9007199254740991"))))
    ;; past 2^53 a Long of the exact value, as an integer literal past 2^53 reads (UP1 A2 — it was the nearest double)
    (is (= "-9223372036854775808" (str (parse-long "-9223372036854775808"))))
    (doseq [s ["" "+" "-" " 1" "1 " "1.0" "1e3" "0x10" "1_000" "9223372036854775808" "-9223372036854775809" "abc"]]
      (is (nil? (parse-long s)) (pr-str s))))
  (testing "parse-boolean: exactly \"true\" or \"false\", else nil"
    (is (true? (parse-boolean "true")))
    (is (false? (parse-boolean "false")))
    (doseq [s ["True" "FALSE" " true" "true " "" "t" "1" "yes"]]
      (is (nil? (parse-boolean s)) (pr-str s))))
  (testing "a non-string throws, as parse-double's does"
    (is (= "Expected string, got number" (msg (fn [] (parse-long 5)))))
    (is (= "Expected string, got nil" (msg (fn [] (parse-boolean nil)))))
    (is (thrown? Exception (parse-long :a)))))
