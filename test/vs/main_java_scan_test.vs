(ns main-java-scan-test
  "vs.main.java/java-scan finds the Java spellings of a source; every library a program requires is read by it at every
   compile. MEASURED (2026-12-26): over eve's sources that was 26 s of processor time at each compile of a small program,
   a state map copied for every byte run. The findings here are the scan's before that was repaired, finding for finding
   (the two were compared over every .vs, .clj, .cljc and .cljs file of the tree as well); the last test holds the work."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.main.java :as j]))

(deftest each-kind-of-spelling
  (testing "an ns form and its imports; an import form, quoted or plain"
    (is (= ["N" "I java.util.Date" "I java.util.UUID" "I java.io.File"]
           (j/java-scan "(ns a.b (:import [java.util Date UUID] java.io.File) (:require [c.d :as e]))")))
    (is (= ["I java.util.List" "I java.util.concurrent.Future" "I java.nio.file.Path" "I java.util.Map"]
           (j/java-scan "(import 'java.util.List '(java.util.concurrent Future) [java.nio.file Path]) (import java.util.Map)"))))
  (testing "a class token, a static member, a constructor, a simple name, a namespace"
    (is (= ["F java.util.ArrayList" "S Math PI" "S Long ." "F a.b.C" "S Foo -" "R clojure.string"]
           (j/java-scan "{:a java.util.ArrayList :b Math/PI :c Long. :d a.b.C. :e Foo :f clojure.string/join :g str/join}"))))
  (testing "member calls of every form"
    (is (= ["M toString" "K .." "M getName" "K .." "M getLen" "K .." "M foo" "M bar" "M baz" "M trim"]
           (j/java-scan "(.toString x) (. x getName) (. x (getLen 1)) (.. x foo (bar 2) baz) (memfn trim)"))))
  (testing "a deftype, its fields and its methods; a record; a reify; the protocols extended"
    (is (= ["D T" "G a" "G b" "S P -" "B m1" "M inner" "S Object -" "B toString"]
           (j/java-scan "(deftype T [a ^long b] P (m1 [this x] (.inner x)) Object (toString [_] \"T\"))")))
    (is (= ["D R" "G c" "S Q -" "B m3" "P T" "S T -"] (j/java-scan "(defrecord R [c] Q (m3 [_] (instance? T c)))")))
    (is (= ["S P -"] (j/java-scan "(extend-type String P (m1 [s] s))")))
    (is (= ["M version"] (j/java-scan "(extend-protocol P Long (m1 [x] x) java.util.UUID (m1 [x] (.version x)) nil (m1 [_] nil))")))
    (is (= ["F java.lang.Runnable" "B run" "K class"] (j/java-scan "(reify java.lang.Runnable (run [_] (class x)))"))))
  (testing "the words that ask about a class, and the ones that read or write"
    (is (= ["P java.util.Date" "F java.util.Date" "P (" "K class" "K cast" "S Number -" "K with-open" "K line-seq"]
           (j/java-scan "(instance? java.util.Date d) (instance? (class x) y) (cast Number n) (with-open [r a] (line-seq r))")))
    (is (= ["O slurp" "O lit" "O slurp" "O :encoding" "O spit" "O :append"]
           (j/java-scan "(slurp nil) (slurp f :encoding \"UTF-8\") (spit f x :append true)"))))
  (testing "a caught class names nothing; what the body calls does"
    (is (= ["M getMessage"] (j/java-scan "(try (f) (catch java.io.IOException e (.getMessage e)) (catch Exception e nil))")))))

(deftest a-name-that-is-not-code
  (testing "a comment holds no name"
    (is (= ["S Long -"] (j/java-scan "; java.util.Comment String (.commented x) \"a\n Long ;; and java.util.Late"))))
  (testing "a string holds class tokens only, across its lines and past its escapes"
    (is (= ["Q java.util.InString" "Q java.net.URI" "Q java.lang.Second"]
           (j/java-scan "\"x.y String java.util.InString and \\\"java.net.URI\\\" \\\\\njava.lang.Second (.not-called x)\""))))
  (testing "a quoted form holds class tokens only"
    (is (= ["Q java.util.Quoted" "Q java.util.Other" "S Long -"]
           (j/java-scan "'(java.util.Quoted Simple (.quoted x)) (quote (java.util.Other Simple)) Long"))))
  (testing "a character, a type hint, metadata: none; a reader form's text is read"
    (is (= [] (j/java-scan "\\a \\newline \\( \\\" \\; [\\a] ^String x ^java.util.List y ##Inf")))
    (is (= ["F java.util.Date" "F java.util.Clj" "M go" "S String -"]
           (j/java-scan "#inst \"2020-01-01\" #?(:clj java.util.Clj) #(.go % String)"))))
  (testing "a string nobody closed"
    (is (= ["S Long -"] (j/java-scan "Long \"java.util.Never")))))

;; both read a string's text through string-run-end, which the scan above no longer needs: it went with the scan's repair
;; once, and nothing but the front, compiled whole, would have said so
(deftest what-a-class-file-registers-and-makes
  (let [src (str "(register-class! \"a.Kept\" {\"go\" (fn [x] \"no; (name\") \"size\" 3 :ctor f})\n"
                 "(register-class! \"a.NoCtor\" {\"stay\" (fn [x] x)}) (new-object \"a.Made\")\n")
        ctx {:memo (atom {[:text "x.vs"] src})}]
    (is (= [["go" "x.vs"] ["stay" "x.vs"]] (j/java-regs ctx ["go" "stay" "size" "gone"] ["x.vs"])))
    (is (= ["a.Made" "a.Kept"] (vec (j/java-classes ctx ["x.vs"]))))))

(defn- allocations [f]
  (vs.core/start-alloc-tracking)
  (f)
  (reduce + (map :allocs (vs.core/stop-alloc-tracking))))

(deftest a-plain-source-is-read-without-a-state-copied-per-token
  (let [form "(defn add-all \"Adds what it is given, in order: see add.\" [init xs] (loop [acc init xs (seq xs)] (if xs (recur (+ acc (first xs)) (next xs)) acc)))\n"
        src (apply str (repeat 20 form))
        n (allocations (fn [] (j/java-scan src)))]
    (is (= [] (j/java-scan src)))
    ;; MEASURED: 37,360 blocks before the repair, 1,227 now; a source without a finding needs no block for each of its bytes
    (is (< n (.-length src)) (str n " blocks for " (.-length src) " bytes"))))
