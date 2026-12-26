;; vs-test-timeout: 600
;; WHAT THE EVALUATOR HAS NOT GOT IS NO PROGRAM'S TO CATCH (src/vs/repl/eval.vs lack!, 2026-12-25). `vs repl`, the nREPL server and
;; `vs -e` evaluate forms with vs.repl.eval, which carries less than a compiled program: no host class (src/java) unless the
;; program it stands in has one, and only the runtime names of src/vs/repl/vocab.vs. It threw what it lacked as an ordinary
;; exception, so a program's own catch took it. MEASURED on the released evaluator, exit 0 each:
;;   (try (Integer/parseInt "12") (catch Exception e 0))       0
;;   (try (.trim " a ") (catch Exception e :wrong))            :wrong
;;   (try (get {:a 1} :a) (catch Throwable e :threw))          :threw   (the name was missing from the vocabulary too)
;; Each line below reaches such a lack behind something that catches, keeps or swallows errors; the answer has to be the lack.
(ns repl-lack-test
  "No catch, finally, delay, agent or test runner of a program holds what the evaluator lacks."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.repl.session :as rs]))

(def session (atom nil))
(defn- fresh! [] (rs/install! []) (reset! session (rs/new-session)) nil)
(defn- run1 "the last form's result" [text]
  (let [[s rs] (rs/eval-input @session "lack" text (fn [_] nil))] (reset! session s) (last rs)))

;; the lack, in a string of a string: met when it runs, not where the form is read
(def P "(Integer/parseInt \"1\")")
(def held
  {"a catch of each class" ["(try P (catch Exception e :threw))" "(try P (catch Throwable e :threw))"
                            "(try P (catch clojure.lang.ExceptionInfo e :threw))" "(try P (catch :default e :threw))"]
   "a catch that reads it" ["(try P (catch Throwable e (ex-message e)))" "(try P (catch Throwable e (:cause (Throwable->map e))))"]
   "a finally that throws, a catch outside" ["(try P (finally (throw (ex-info \"other\" {}))))" "(try (try P (finally 1)) (catch Throwable e :threw))"]
   "thrown on as a cause" ["(try (try P (catch Throwable e (throw (ex-info \"w\" {} e)))) (catch Throwable e :threw))"]
   "eval and load-string" ["(try (eval 'P) (catch Throwable e :threw))" "(try (load-string (pr-str 'P)) (catch Throwable e :threw))"]
   "a delay, read twice" ["(def d (delay P)) (try @d (catch Throwable e :threw))" "(try @d (catch Throwable e :threw))"]
   "a lazy sequence" ["(try (doall (map (fn [x] P) [1 2])) (catch Throwable e :threw))"
                      "(def s (map (fn [x] P) [1])) (try (first s) (catch Throwable e :threw))" "(map (fn [x] P) [1])"]
   "an agent" ["(let [a (agent 0)] (send a (fn [_] P)) (await a) (agent-error a))"]
   "a watch, a validator" ["(let [a (atom 0)] (add-watch a :k (fn [_ _ _ _] P)) (try (swap! a inc) (catch Throwable e :threw)))"
                           "(try (atom 1 :validator (fn [x] P)) (catch Throwable e :threw))"]
   "a comparator, a reducing fn" ["(try (sort (fn [a b] P) [2 1]) (catch Throwable e :threw))"
                                  "(try (reduce (fn [a b] P) [2 1]) (catch Throwable e :threw))"]})

(deftest nothing-of-the-program-holds-a-missing-name
  (fresh!)
  (doseq [[what lines] held line lines]
    (testing (str what ": " line)
      (let [r (run1 (str/replace line "P" P))]
        (is (some? (:error r)) (pr-str r))
        (is (str/includes? (str (:error r)) "parseInt") (pr-str r))))))

(deftest nor-a-class-a-constructor-a-static-or-a-method
  (fresh!)
  (doseq [[line named] {"(try (java.util.Random. 1) (catch Throwable e :threw))" "java.util.Random"
                        "(try (.nextInt (java.util.Random. 1)) (catch Throwable e :threw))" "java.util.Random"
                        "(try (Integer. 5) (catch Throwable e :threw))" "Integer"
                        "(try (.trim \" a \") (catch Throwable e :threw))" "trim"
                        "(try (let [f (fn [x] (.trim x))] (f \" a \")) (catch Throwable e :threw))" "trim"
                        "(try (Math/cbrt 8) (catch Throwable e :threw))" "cbrt"
                        "(try (.start (Thread. (fn [] 1))) (catch Throwable e :threw))" "Thread"}]
    (let [r (run1 line)]
      (is (str/includes? (str (:error r)) named) (str line " " (pr-str r))))))

(deftest a-name-under-an-alias-nobody-made-is-refused-past-every-catch
  (fresh!)
  (doseq [line ["(try (nosuch/f 1) (catch Throwable e :threw))" "(try (do (nosuch/f 1)) (finally 1))"
                "(do (def d (delay (nosuch/f 1))) (try @d (catch Throwable e :threw)))"]]
    (let [r (run1 line)] (is (str/includes? (str (:error r)) "No such namespace: nosuch") (str line " " (pr-str r))))))

;; MEASURED while these rows were new in the vocabulary (2026-12-25): the text was printed and the string was empty, exit 0
(deftest what-is-printed-under-a-bound-stream-goes-there
  (fresh!)
  (let [said (atom [])
        go (fn [text] (reset! said []) (let [[s rs] (rs/eval-input @session "lack" text (fn [t] (swap! said conj t)))]
                                         (reset! session s) [(:value (last rs)) (apply str @said)]))]
    (is (= ["1\n" ""] (go "(with-out-str (println 1))")))
    (is (= [2 "y\n"] (go "(let [s (with-out-str (println \"x\"))] (println \"y\") (count s))")))
    (is (= ["a" "b"] (go "(with-in-str \"a\" (let [l (read-line)] (print \"b\") l))")))
    (is (= [1 "a\n"] (let [[v t] (go "(do (println \"a\") (time 1))")] [v (subs t 0 2)])) "the time in the session's own output, after what came before")
    (is (str/includes? (nth (go "(time 1)") 1) "Elapsed time: "))
    (is (= [nil "{:a 1}\n"] (go "(clojure.pprint/pprint {:a 1})")))))

(deftest an-error-of-the-program-is-still-its-own
  (fresh!)
  (run1 (str "(try " P " (catch Throwable e :threw))"))   ;; a lack before them leaves nothing behind
  (doseq [[line value] {"(try (throw (ex-info \"x\" {})) (catch Throwable e :caught))" :caught
                        "(try (/ 1 0) (catch ArithmeticException e :caught))" :caught
                        "(try ((fn [x] x)) (catch clojure.lang.ArityException e :caught))" :caught
                        "(try (1 2) (catch ClassCastException e :caught))" :caught
                        "(try (nil 2) (catch NullPointerException e :caught))" :caught
                        "(try (nth [1 2] 5) (catch IndexOutOfBoundsException e :caught))" :caught
                        "(let [n (atom 0)] (try (throw (ex-info \"x\" {})) (catch Exception e 1) (finally (swap! n inc))) @n)" 1}]
    (let [r (run1 line)] (is (= value (:value r)) (str line " " (pr-str r)))))
  (testing "a name nobody gives is refused before anything of the form runs, as a compiled program refuses it"
    (let [r (run1 "(def ran (atom 0)) (try (swap! ran inc) (no-such-name 1) (catch Throwable e :threw))")]
      (is (str/includes? (str (:error r)) "no-such-name") (pr-str r))
      (is (= 0 (:value (run1 "@ran")))))))
