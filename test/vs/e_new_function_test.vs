;; vs-test-timeout: 600
;; vs-test-host: native
(ns e-new-function-test
  "A NEW FUNCTION'S FIRST `vs -e` ON A NEW MACHINE (B-25). The first run of a line that defines a function waited for a
   compile of the whole program the definition was linked into — the core, the evaluator, 1,090 C files, and clang.wasm
   fetched and compiled before the first of them: 74-203 s (MEASURED 2026-12-24), 296 s on a fresh cache with the machine to
   itself (2026-12-25). Now the definition is compiled alone against the engine pack's builder (src/engine/aot/vs-unit.c),
   by a compiler the install made ready (aot/vs.c THE PREPARE; toolchain/cc-wasm/cc-wasm-boot.c THE KIT). Each line here is
   asked of a cache nobody has used but for that compiler, and has to answer what the compiled program answers, within
   BOUND-S seconds; a line that is not back by then is stopped, so this test ends either way."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.host :as h]
            [vs.main.fs :as fs]))

(def BOUND-S "a first run measured 0.6-1.9 s on 4 cores, loaded; the program compile it replaces is over a minute" 20)

(def packed? "an engine pack is installed in this tree (a developer's own engine build holds no evaluator to serve from)"
  (fs/directory? "src/engine/aot/prebuilt/eval-unit"))

(def boot "src/engine/aot/out/cc-wasm-boot")
(defn- sh "what a line of sh prints. The test sees the working directory alone, as /, and no environment; what it starts sees both" [line]
  (str/trim (:out (h/proc-run ["sh" "-c" line] {:in :null :out :capture}))))
(def cache-home (delay (sh "printf %s \"${XDG_CACHE_HOME:-$HOME/.cache}\"")))
(def here (delay (sh "pwd")))
(def cache
  "a cache home of this test's own, with this machine's compiler in it, made ready first as an install does"
  (delay (let [d (do (sh "mkdir -p .work") (or (fs/temp-dir ".work" "vs-new-function") (throw (ex-info "no scratch directory under .work" {}))))]
           (when (fs/file? boot) (h/proc-run [boot "--prepare"] {:in :null :out :null :err :null}))
           (h/proc-run ["mkdir" "-p" (str d "/vs")] {})
           (h/proc-run ["ln" "-s" (str @cache-home "/vs/cc-wasm") (str d "/vs/cc-wasm")] {})
           d)))

(defn- answer
  "`vs -e line` over `cache`: {:exit :out :err}, or {:exit :late} when it is not back in BOUND-S seconds"
  [line]
  (let [cache @cache out (str cache "/out") err (str cache "/err")
        id (h/proc-spawn ["bin/vs" "-e" line]
                         {:session true :in :null :out :file :out-file out :err :file :err-file err
                          :env {"XDG_CACHE_HOME" (str @here "/" cache) "VS_E_FORM" nil "VS_E_REST" nil}})
        clock (h/proc-spawn ["sleep" (str BOUND-S)] {:session true :in :null :out :null :err :null})
        done (h/proc-wait nil)
        late (= (:id done) clock)]
    (h/proc-kill (if late id clock) 9)
    (h/proc-wait (if late id clock))
    {:exit (if late :late (:exit done)) :out (str/trim (or (fs/read-text out) "")) :err (or (fs/read-text err) "")}))

(defn- says [line] (let [a (answer line)] (if (= 0 (:exit a)) (:out a) a)))

(deftest a-new-function-answers-at-once
  (if-not packed?
    (is true "no engine pack in this tree: nothing to run")
    (do
      (testing "a function this machine has never seen"
        (is (= "75025" (says "(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 25)"))))
      (testing "a second one, and a call of the first with another argument"
        (is (= "144" (says "(defn sq [x] (* x x)) (sq 12)")))
        (is (= "6765" (says "(defn fib [n] (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))) (fib 20)"))))
      ;; the link wrote a name that is on no list as an address of the packing process (vs-unit.c write_streams, 2026-12-25)
      (testing "a value nothing names again"
        (is (= "7" (says "(def nobody-names-it 41) (defn seven [] 7) (seven)")))
        (is (= "[41 2 7]" (says "(def nobody-names-it 41) (def b 2) (defn seven [] 7) [@(resolve 'nobody-names-it) b (seven)]"))))
      ;; the line's answer is printed by the printer of every `vs -e` (scripts/eval-render.vs); the program's own driver gave a b
      ;; its quotes and a class without its word (2026-12-26)
      (testing "an answer is printed as without a definition"
        (is (= "a b" (says "(defn text [] \"a b\") (text)")))
        (is (= "[class java.lang.String {:a b} nil]" (says "(defn text [] \"b\") [(class (text)) {:a (text)} nil]")))
        (is (= "" (says "(defn none [] nil) (none)")))
        (is (= "3" (says "(defn say [n] (println n)) (say 3)"))))
      (testing "values alone need no compile: the ready evaluator's line, as one without a definition"
        (is (= "1 2\n2" (says "(def y 1) (do (add-watch #'y :k (fn [_ _ a b] (println a b))) (alter-var-root #'y inc))")))
        (is (= "[1 (2 3)]" (says "(def y 1) (def z (map inc [y 2])) [y z]"))))
      (testing "one that calls another new function"
        (is (= "25" (says "(defn sq [x] (* x x)) (defn sum-sq [a b] (+ (sq a) (sq b))) (sum-sq 3 4)"))))
      (testing "the same name with a different body: never the old one's answer"
        (is (= "1728" (says "(defn sq [x] (* x x x)) (sq 12)")))
        (is (= "91" (says "(defn sq [x] (* x x x)) (defn sum-sq [a b] (+ (sq a) (sq b))) (sum-sq 3 4)")))
        (is (= "[200 200]" (says "(defn f [x] (+ x 1)) (defn g [x] (f x)) (defn f [x] (* x 100)) [(f 2) (g 2)]"))))
      (testing "a macro, and one between a definition and its use"
        (is (= "3\n3\n:done" (says "(defmacro twice [x] (list (quote do) x x)) (defn t [n] (twice (println n)) :done) (t 3)")))
        (is (= "6" (says "(defn a [x] (inc x)) (defmacro m [x] (list (quote a) x)) (m 5)"))))
      (testing "a function that throws: caught, and not"
        (is (= "[bad {:x 1}]"
               (says "(defn boom [x] (throw (ex-info \"bad\" {:x x}))) (try (boom 1) (catch Exception e [(ex-message e) (ex-data e)]))")))
        (let [a (answer "(defn boom [x] (throw (ex-info \"bad\" {:x x}))) (boom 1)")]
          (is (= [1 ""] [(:exit a) (:out a)]))
          (is (str/includes? (:err a) ":cause \"bad\"")))))))

(deftest a-definition-may-name-java-classes
  (if-not packed?
    (is true "no engine pack in this tree: nothing to run")
    (doseq [[line answer]
            [["(defn up [s] (.toUpperCase s)) (up \"abc\")" "ABC"]
             ["(defn root [x] (Math/sqrt x)) (root 9)" "3.0"]
             ["(defn parsed [s] (Integer/parseInt s)) (parsed \"42\")" "42"]
             ["(defn joined [xs] (let [b (StringBuilder.)] (doseq [x xs] (.append b x)) (.toString b))) (joined [1 2 \"x\"])" "12x"]
             ["(defn len [s] (.length s)) (len \"abcd\")" "4"]
             ["(defn most [] Long/MAX_VALUE) (most)" "9223372036854775807"]
             ["(defn at [] (pos? (.getTime (java.util.Date.)))) (at)" "true"]
             ["(defn made [] (count (str (java.util.UUID/randomUUID)))) (made)" "36"]]]
      (is (= answer (says line)) line))))

;; A name with dots in it is not a library because of its dots. Each of these was compiled as a whole program, which takes minutes
;; (2026-12-26): a symbol that is data, a class the evaluator carries, a library nobody has.
(deftest a-definition-may-hold-a-name-with-dots
  (if-not packed?
    (is true "no engine pack in this tree: nothing to run")
    (doseq [[line want]
            [["(defn f [] 'a.b) (f)" "a.b"]
             ["(defn f [x] (try (throw (ex-info \"m\" {:x x})) (catch clojure.lang.ExceptionInfo e (:x (ex-data e))))) (f 4)" "4"]
             ["(defn f [] (require '[no-such.lib :as n])) (try (f) (catch java.io.FileNotFoundException e (.getMessage e)))"
              "Could not locate no_such/lib__init.class, no_such/lib.clj or no_such/lib.cljc on classpath."]]]
      (let [a (answer line)]
        (is (= [0 want] [(:exit a) (:out a)]) line)
        (is (not (str/includes? (:err a) "compiling this line")) line)))))

;; What the compiler writes for these is not the definition's own code but calls into the ready program beside it (its rows for a
;; read by a number, a method kept by name, a count of bits), its memory, its globals and its atomics: the seam between a unit
;; and a program that another translation of the header (vsmod.h) made. One line each; the answers are Clojure's.
(deftest a-definition-reads-through-the-program-beside-it
  (if-not packed?
    (is true "no engine pack in this tree: nothing to run")
    (doseq [[line answer]
            [["(defn by-key [m] (loop [i 0 s 0] (if (< i 3) (recur (inc i) (+ s (get m i 100))) s))) [(by-key {0 1 1 2 2 3}) (by-key {0 1})]" "[6 201]"]
             ["(defn or-nil [m] (loop [i 0 r []] (if (< i 2) (recur (inc i) (conj r (get m i))) r))) (or-nil {1 :b})" "[nil :b]"]
             ["(defn by-index [v] (loop [i 0 s 0] (if (< i 3) (recur (inc i) (+ s (nth v i))) s))) [(by-index [1 2 3]) (by-index '(4 5 6))]" "[6 15]"]
             ["(defn past [v] (try (nth v 4294967296) (catch IndexOutOfBoundsException e :past))) (past [1 2])" ":past"]
             ["(defmulti area :shape) (defmethod area :sq [x] (* (:a x) (:a x))) (defmethod area :default [_] 0) (defn both [x y] [(area x) (area y)]) (both {:shape :sq :a 3} {:shape :no})" "[9 0]"]
             ["(def slow (memoize (fn [x] (* x 10)))) (defn twice [x] [(slow x) (slow x)]) (twice 4)" "[40 40]"]
             ["(def f inc) (defn call [x] (f x)) [(call 1) (do (def f dec) (call 1))]" "[2 0]"]
             ["(defn big [n] (let [m (into {} (map (fn [i] [i (* i i)]) (range n)))] [(count m) (get m 33)])) (big 40)" "[40 1089]"]
             ["(def n (atom 0)) (defn up [k] (dotimes [_ k] (swap! n inc)) @n) (up 1000)" "1000"]
             ["(defn grown [k] (reduce + (map count (vec (repeat k (vec (range 100))))))) (grown 20000)" "2000000"]
             ["(defn floats [x] (let [a (double-array 3)] (aset a 1 x) (+ (aget a 0) (aget a 1)))) (floats 2.5)" "2.5"]]]
      (is (= answer (says line)) line))))

(deftest a-definition-is-compiled-once
  (testing "a definition is kept by its own text and what it names (CLAUDE.md: keyed by definition, never by expression)"
    (if-not packed?
      (is true "no engine pack in this tree: nothing to run")
      (let [units (fn [] (count (filter (fn [p] (str/ends-with? p ".wasm"))
                                        (let [d (str @cache "/vs/unit")]
                                          (mapcat (fn [t] (or (fs/list-names (str d "/" t "/d")) [])) (or (fs/list-names d) []))))))]
        (says "(defn once [x] (+ x 1)) (once 1)")
        (let [n (units)]
          (is (pos? n))
          (is (= "101" (says "(defn once [x] (+ x 1)) (once 100)")) "another rest")
          (is (= "[2 3]" (says "(defn once [x] (+ x 1)) (mapv once [1 2])")) "and another")
          (is (= n (units)) "compiled nothing")
          (is (= "4" (says "(defn once [x] (+ x 1)) (defn both [x] (once (once x))) (both 2)")))
          (is (= (inc n) (units)) "one new definition, one more compiled"))))))

(deftest the-test-leaves-nothing
  (when packed? (fs/rm-rf @cache))
  (is (not (and packed? (fs/directory? @cache)))))
