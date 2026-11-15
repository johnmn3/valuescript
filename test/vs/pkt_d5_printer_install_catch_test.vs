(ns pkt-d5-printer-install-catch-test
  "UP1 literals + printer work: the printer of a non-instant object is linked into a program only where the program can
   hold one (core.vs prog-h-pr-object0 / prog-h-pr-install!). This program holds one only through a catch — no Java
   spelling (so no vs.interop), no ex-info, no defrecord: the catch installs it (prog--try-runtime), and a caught raise of
   vs.core prints as Clojure prints a Throwable. MEASURED before (bake 3, 9487a157): every program that printed linked
   the record, Throwable and Java-object printers — (println \"hi\") 241,183 B against BASE's 189,940 B (gate 10)."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-caught-raise-prints-as-a-throwable
  (let [s (try (nth [1 2] 5) (catch :default e (pr-str e)))]
    (is (re-find #"^#error \{\n :cause " s))
    (is (re-find #":via\n \[\{:type java\.lang\.IndexOutOfBounds" s))
    (is (re-find #"\n :trace\n \[\]\}$" s)))
  (testing "str of it: the Throwable's toString, <class>: <message>"
    (is (re-find #"^java\.lang\.IndexOutOfBounds" (try (nth [] 0) (catch :default e (str e))))))
  (testing "nested, and an instant beside it, which needs no install"
    (let [s (try (nth [] 0) (catch :default e (pr-str [e #inst "2020"])))]
      (is (re-find #"^\[#error \{" s))
      (is (re-find #" #inst \"2020-01-01T00:00:00\.000-00:00\"\]$" s)))))
