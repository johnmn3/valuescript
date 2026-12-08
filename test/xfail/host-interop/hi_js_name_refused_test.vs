;; gaps: L15-C1 L15-C3 L15-C13 · constraints: L15/C1 L15/C3 L15/C13
;; vs-test-timeout: 600
;; work: L15 host-interop · constraints: C1, C3, C13
;; VSv1/Clojure citation: Clojure refuses a symbol nothing binds at compile time, `Unable to resolve symbol: x in this
;; context` (clojure.lang.Compiler), and a constructor for a class that does not exist (`(Uint8Array. 4)`); the
;; ValueScript leg's own contract is `js/Date.` = epoch millis, 0 or 1 argument (vs/src/vs/analyzer.vs leg-class).
;; REPL mode: eval runs the analyzer's refusal as a catchable exception, the same message the compiler gives a file
;; (the compiled-path half is vs/test/host-exception/run §7). RED until the analyzer carries the JS-ARMS roster: the
;; REPL path answers the eval.vs message today (`the REPL does not evaluate a(n) js-var form`).
(ns ^{:vs/repl true} hi-js-name-refused-test
  "L15 C1/C3/C13: a js/ name no runtime arm serves, a js/ constructor outside the leg, and (js/Date. y m d) are
   refused at analysis, named."
  (:require [clojure.test :refer [deftest is testing]]))

(defn- caught [g] (try (g) (catch :default e [:threw (ex-message e)])))

(defn- ev [s] (caught (fn [] (eval (read-string s)))))

(defn- refusal [form] (let [r (caught (fn [] (ev form)))] (if (and (vector? r) (= :threw (first r))) (second r) r)))

(defn- names? [msg nm] (and (string? msg) (clojure.string/includes? msg (str "Unable to resolve symbol: " nm " in this context"))))

(deftest hi-c1-js-name-refused-at-analysis
  (testing "a bare js/<name> no arm serves is refused, named as Clojure names an unbound symbol"
    (doseq [nm ["console" "JSON" "Buffer" "Foo" "globalThis" "Math.sqrt" "isFinite" "Date.now" "Promise.resolve" "require"]]
      (let [msg (refusal (str "js/" nm))]
        (is (names? msg (str "js/" nm)) (str "js/" nm " -> " (pr-str msg))))))
  (testing "a call head is refused the same way"
    (is (names? (refusal "(js/console.log \"x\")") "js/console.log"))
    (is (names? (refusal "(js/Math.sqrt 4)") "js/Math.sqrt"))))

(deftest hi-c3-js-constructor-refused-at-analysis
  (testing "a js/ constructor outside the leg's classes is refused at every arity, naming js/<C>."
    (doseq [[form cls] [["(js/Uint8Array. 4)" "Uint8Array"] ["(js/Array.)" "Array"] ["(js/Array. 1 2)" "Array"]
                        ["(js/Array. 1 2 3 4 5)" "Array"] ["(js/Map.)" "Map"] ["(js/RegExp. \"a\")" "RegExp"]]]
      (let [msg (refusal form)]
        (is (names? msg (str "js/" cls ".")) (str form " -> " (pr-str msg)))))))

(deftest hi-c3-leg-constructors-still-lower
  (testing "the control: the leg's own constructors and a deftype's still construct"
    (is (= "boom" (ex-message (ev "(js/Error. \"boom\")"))))
    (is (= 5 (ev "(js/Date. 5)")))
    (is (= 1 (ev "(do (deftype T [a]) (.-a (T. 1)))")))))

(deftest hi-c13-js-date-ctor-arity-refused
  (testing "(js/Date. y m d) is refused: a Date here is its epoch millis, 0 or 1 argument"
    (let [msg (refusal "(js/Date. 2026 9 11)")]
      (is (and (string? msg) (re-find #"js/Date\. takes 0 or 1 argument" msg)) (pr-str msg))))
  (testing "the control: one argument still answers"
    (is (= 5 (ev "(js/Date. 5)")))
    (is (= 1791676800000 (ev "(js/Date. \"2026-10-11\")")))))
