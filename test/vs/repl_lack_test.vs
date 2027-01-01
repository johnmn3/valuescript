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
            [vs.repl.eval :as ev]
            [vs.repl.session :as rs]
            [vs.repl.vocab :as vocab]))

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
  ;; the class is named in two parts: `vs compile` gives a program every host class its text names, a string's too
  (doseq [[line named] {(str "(try (java.util." "Random. 1) (catch Throwable e :threw))") (str "java.util." "Random")
                        (str "(try (.nextInt (java.util." "Random. 1)) (catch Throwable e :threw))") (str "java.util." "Random")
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
                        "(try (let [f nil] (f 2)) (catch NullPointerException e :caught))" :caught
                        "(try (nth [1 2] 5) (catch IndexOutOfBoundsException e :caught))" :caught
                        "(let [n (atom 0)] (try (throw (ex-info \"x\" {})) (catch Exception e 1) (finally (swap! n inc))) @n)" 1}]
    (let [r (run1 line)] (is (= value (:value r)) (str line " " (pr-str r)))))
  (testing "nil written as the function is refused before the form runs, as Clojure and a compiled program refuse it"
    (let [r (run1 "(try (nil 2) (catch NullPointerException e :caught))")] (is (str/includes? (str (:error r)) "Can't call nil") (pr-str r))))
  (testing "a name nobody gives is refused before anything of the form runs, as a compiled program refuses it"
    (let [r (run1 "(def ran (atom 0)) (try (swap! ran inc) (no-such-name 1) (catch Throwable e :threw))")]
      (is (str/includes? (str (:error r)) "no-such-name") (pr-str r))
      (is (= 0 (:value (run1 "@ran")))))))

;; A NAME THIS EVALUATOR DOES NOT KNOW IS SAID BEFORE ANYTHING ELSE. `vs -e` hands a line on to the compiler when the evaluator meets
;; what it has not got, and it hears of that through ev/lacking (vs.repl.line). What reaches the program instead, as an ordinary
;; error of its own, is a wrong answer; a value called that the evaluator takes for no function is one (MEASURED before, 2026-12-26:
;; `((resolve 'inc) 1)`). So a function that is there is taken away, and the line has to say its name
(deftest what-is-missing-is-heard-before-the-program-sees-it
  (fresh!)
  (let [heard (atom []) f (get @ev/vocab "frequencies") n (get @ev/vocab-arity "frequencies")
        met (fn [line] (reset! heard []) (run1 line) @heard)]
    (try
      (reset! ev/lacking (fn [kind what & _] (swap! heard conj [kind (str what)]) nil))
      (swap! ev/vocab dissoc "frequencies") (swap! ev/vocab-arity dissoc "frequencies")
      (doseq [line ["(frequencies [1 1])" "(try (frequencies [1 1]) (catch Throwable e :threw))" "(map frequencies [[1 1]])"]]
        (is (some (fn [[_ what]] (str/includes? what "frequencies")) (met line)) (str line " " (pr-str @heard))))
      (is (= [] (met "(try (1 2) (catch :default e :threw))")) "a number is no function: the program's error")
      ;; this program holds no host class (the table above), so the value is one of the runtime's own
      (is (= [[":op" "a call of class clojure.lang.Reduced"]] (mapv (fn [[k w]] [(str k) w]) (met "((reduced 1) 1)"))) "a value of a kind it does not know")
      (finally
        (reset! ev/lacking nil) (swap! ev/vocab assoc "frequencies" f) (if n (swap! ev/vocab-arity assoc "frequencies" n) nil)))
    (is (= {1 2} (:value (run1 "(frequencies [1 1])"))) "given back")))

;; A NAME THE USER TAKES IS THE USER'S IN HIS CODE ONLY. The evaluator's own code reads a core function as a value by its bare name,
;; and the registry answers such a read, where the name has no row of its own, with the only def that ends in it: the user's.
;; MEASURED before (2026-12-26): `(def assoc 1) (def b 2) [assoc b]` in a line ended in a ClassCastException of the evaluator's own
(def kept "the names whose var had a function before: the compiled code of this program gave it its own copy, which stays" (atom #{}))
;; THE NAMES WHOSE VAR IS NOT WHAT THE NAME READS AS. The analyzer reads each as a function of its own (of characters, `type` of the
;; host's classes); the evaluator's var holds the runtime's, of bytes (docs/maintenance.md, Open defects). Each with a line and what that
;; line answers here. A compiled program answers the ten of clojure.string as by name since pair 547cdaf387a7e0b2, MEASURED 2026-12-27
;; (var_of_routed_name_test.vs); `(map #'type [1 :a])` is the runtime's there too, and `(#'instance? String "a")` ends it
(def of-bytes
  {"type"                          ["(map #'type [1 :a])"                                                                          ["number" "object"]]
   "clojure.string/blank?"         ["[(#'clojure.string/blank? \" \") (#'clojure.string/blank? \"\u2003\")]"                      [true false]]
   "clojure.string/starts-with?"   ["(#'clojure.string/starts-with? \"\u00e9a\" \"\u00e9\")"                                     true]
   "clojure.string/ends-with?"     ["(#'clojure.string/ends-with? \"a\u00e9\" \"\u00e9\")"                                       true]
   "clojure.string/includes?"      ["(#'clojure.string/includes? \"a\u00e9b\" \"\u00e9\")"                                       true]
   "clojure.string/index-of"       ["(#'clojure.string/index-of \"a\u00e9b\" \"b\")"                                             3]
   "clojure.string/last-index-of"  ["(#'clojure.string/last-index-of \"a\u00e9b\" \"b\")"                                        3]
   "clojure.string/replace"        ["[(#'clojure.string/replace \"a\u00e9b\" \"\u00e9\" \"x\") (#'clojure.string/replace \"aab\" #\"a\" \"$0$0\")]" ["axb" "aaaab"]]
   "clojure.string/lower-case"     ["(#'clojure.string/lower-case \"\u00c9A\")"                                                 "\u00c9a"]
   "clojure.string/upper-case"     ["(#'clojure.string/upper-case \"\u00e9a\")"                                                 "\u00e9A"]
   "clojure.string/trim"           ["(count (#'clojure.string/trim \"\u2003a \"))"                                              2]
   "instance?"                     ["(fn? (deref #'instance?))"                                                                 true]})
(deftest a-core-name-the-user-takes-is-not-the-evaluators
  (fresh!)
  (testing "a function of the vocabulary that reads its own name has an entry in own-fns, which its root goes round: but a number
            function, whose root is another, and one of the REPL's own"
    (let [text (slurp "src/vs/repl/vocab.vs")
          reads (filter (fn [nm] (not (str/starts-with? nm "vs.")))
                        (map (fn [e] (nth e 1)) (re-seq #"\(apply ([^ ()]+) \(cons a0 " text)))]
      (is (< 90 (count (distinct reads))))
      (is (= #{} (set (remove (fn [nm] (or (contains? ev/own-fns nm) (some? (vs.analyzer/num-name nm))
                                           (not (identical? (get @ev/vocab nm) (get vocab/fns nm)))))
                              reads))))))
  (try
    (reset! ev/lacking (fn [_ _ & _] nil))
    (reset! ev/mirror-defs? true)
    (reset! kept (set (filter (fn [k] (and (not (contains? #{"count" "subs"} k)) (fn? (vs.core/prog-h-var-get-forced (vs.core/rt-var-named k))))) (keys @ev/vocab))))
    (ev/root-core-vars!)
    (doseq [[line value] {"(def assoc 1) (def b 2) [assoc b]"                                  [1 2]
                          "(defn inc [x] :mine) [(inc 1) (map inc [1])]"                       [:mine [:mine]]
                          "(def swap! 1) (def conj 2) (def str 3) (def apply 4) [swap! conj str apply]" [1 2 3 4]
                          "(ns lack-other) (defn dissoc [x] :mine) (def y 2) [(dissoc 1) y]"   [:mine 2]
                          "(ns lack-third) [1 2 #'clojure.core/inc]"                           [1 2 #'clojure.core/inc]
                          "((resolve 'vector) 1 2 3 4 5 6 7 8 9)"                              [1 2 3 4 5 6 7 8 9]
                          "[((resolve 'str) 1 2) (apply (resolve '+) (range 10))]"             ["12" 45]
                          ;; MEASURED before (2026-12-26): out of memory; 6; a refusal of nine arguments
                          "[(apply (resolve '*) (range 1 10)) (apply #'* (range 1 10))]"       [362880 362880]
                          "[(reduce #'+ [1/2 1/3]) (map #'/ [1 2 3] [2 2 2]) (apply #'max [1/2 1/3 1/4])]" [5/6 [1/2 1 3/2] 1/2]
                          "[(apply #'+' (range 1 10)) (apply (resolve '/) (range 1 9))]"       [45 1/40320]
                          "[(map #'count [\"\u00e9a\" [1]]) (#'subs \"\u00e9a\" 1) (try ((resolve 'subs) \"hello\" 1 9) (catch Throwable e :threw))]" [[2 1] "a" :threw]
                          "(do (require 'clojure.set) [(clojure.set/union #{1} #{2} #{3} #{4} #{5} #{6}) (apply #'clojure.set/difference #{1 9} (map hash-set (range 7)))])"
                          [#{1 2 3 4 5 6} #{9}]}]
      (let [r (run1 line)] (is (= value (:value r)) (str line " " (pr-str r)))))
    (testing "#'byte is the user's number function, and the byte strings the evaluator's own library code makes through the same vars stay"
      ;; MEASURED before (2026-12-26): `(String. (.getBytes "abc" "UTF-8") "UTF-8")` ended in a ClassCastException, "97"
      (is (= [[97 -56] 97] (:value (run1 "[(map #'byte [97 200]) ((resolve 'byte) 97)]"))))
      (let [root (fn [nm] (vs.core/prog-h-var-get-forced (vs.core/rt-var-named nm)))]
        (is (= "abcdefg" (apply (root "bytes") (map (root "byte") [97 98 99 100 101 102 103]))))
        (is (= "ab" ((root "bytes") ((root "byte") 97) "b")))))
    (testing "a core name's var holds the function the bare name reads as"
      (run1 "(ns lack-names)")
      (let [rows (keep (fn [k]
                         (let [root (vs.core/prog-h-var-get-forced (vs.core/rt-var-named k)) v (:value (run1 k))]
                           (when (and (fn? root) (fn? v)) [k (or (identical? v root) (and (contains? ev/own-fns k) (identical? v (get @ev/vocab k))))])))
                       (filter (fn [k] (and (fn? (get @ev/vocab k)) (or (vs.core/prog-h-core-name? k) (str/starts-with? k "clojure."))))
                               (keys @ev/vocab)))]
        (is (< 500 (count rows)) (str (count rows)))
        (is (= #{} (set (remove (fn [k] (or (contains? @kept k) (contains? of-bytes k))) (map first (remove second rows))))))
        (is (= #{} (set (filter (fn [k] (or (vs.analyzer/num-name k) (contains? ev/own-fns k))) @kept))) "no number function and none with any number of arguments"))
      (doseq [[line here] (vals of-bytes)] (let [r (run1 line)] (is (= here (:value r)) (str line " " (pr-str r))))))
    (finally (reset! ev/lacking nil) (reset! ev/mirror-defs? false))))
