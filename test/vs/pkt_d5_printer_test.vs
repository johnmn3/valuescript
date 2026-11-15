(ns pkt-d5-printer-test
  "UP1 literals + printer work, unit 3: the printer. *print-namespace-maps* lifts a map of one namespace's keys
   (Clojure 1.9); *print-level* collapses past its depth; print-method and print-dup are clojure.core's multimethods —
   defmethod adds to them, remove-method takes away, a direct call writes to the writer, and the printer asks a
   program's methods for every value it prints; a Java object prints #object[…], a Class its name, a Throwable #error
   {…}, a java.util.Date #inst. MEASURED before (BASE 68844936c): *print-namespace-maps* had no effect; print-method,
   print-dup and remove-method were unresolved; a Java object, a Class, a Throwable and a Date each printed its own
   {:vs-type …} map."
  (:require [clojure.test :refer [deftest is testing]])
  (:import [java.io StringWriter]))

(defrecord Pt [x y])
(defrecord PlR [a b c])
(defrecord PlR2 [a])
(defrecord PmR [x y])
(deftype Dt [a b])

(deftest print-namespace-maps-lifts
  (testing "bound true, a map whose keys share one namespace prints #:ns{…}"
    (is (= "#:a{:b 1}" (binding [*print-namespace-maps* true] (pr-str {:a/b 1}))))
    (is (= "#:a{b 1}" (binding [*print-namespace-maps* true] (pr-str {(quote a/b) 1}))))
    (is (= "#:a{:b 1, :c 2}" (binding [*print-namespace-maps* true] (pr-str (sorted-map :a/b 1 :a/c 2)))))
    (is (= "[#:x{:k #:y{:j 2}}]" (binding [*print-namespace-maps* true] (pr-str [{:x/k {:y/j 2}}])))))
  (testing "no lift: two namespaces, a bare key, an empty map, the var at its root"
    (is (= "{" (subs (binding [*print-namespace-maps* true] (pr-str {:a/b 1 :c/d 2})) 0 1)))
    (is (= "{" (subs (binding [*print-namespace-maps* true] (pr-str {:a/b 1 :d 2})) 0 1)))
    (is (= "{" (subs (binding [*print-namespace-maps* true] (pr-str {"a/b" 1})) 0 1)))
    (is (= "{}" (binding [*print-namespace-maps* true] (pr-str {}))))
    (is (= "{:a/b 1}" (pr-str {:a/b 1})))))

(deftest a-regex-prints-readably-at-any-depth
  (is (= "#\"a+b\"" (pr-str #"a+b")))
  (is (= "[#\"a+b\"]" (pr-str [#"a+b"])))
  (is (= "{:r #\"x\"}" (pr-str {:r #"x"})))
  (is (= "(#\"y\")" (pr-str (list #"y")))))

(deftest print-level-collapses
  (is (= "#" (binding [*print-level* 0] (pr-str [1 2]))))
  (is (= "[# 3]" (binding [*print-level* 1] (pr-str [[1 2] 3]))))
  (is (= "[:a [:b #]]" (binding [*print-level* 2] (pr-str [:a [:b [:c 1]]])))))

;; c1660 c1661 c3731 c3732 c1670 (Clojure 1.12's answers in the namespace `user`; here the namespace munges to
;; pkt_d5_printer_test). MEASURED before (bake of a885c9e): (pr-str (->Pt 1 2)) "{:vs-type \"user/Pt\", :x 1, :y 2}".
(deftest a-record-prints-as-clojure-prints-it
  (testing "#<ns>.<T>{…}: the declared fields in order, then a key assoc'd later; :vs-type never prints"
    (is (= "#pkt_d5_printer_test.Pt{:x 1, :y 2}" (pr-str (->Pt 1 2))))
    (is (= "[#pkt_d5_printer_test.Pt{:x 1, :y 2}]" (pr-str [(->Pt 1 2)])))
    (is (= "{:p #pkt_d5_printer_test.Pt{:x 1, :y \"s\"}}" (pr-str {:p (->Pt 1 "s")})))
    (is (= "#pkt_d5_printer_test.Pt{:x 3, :y 4}" (pr-str (map->Pt {:x 3 :y 4}))))
    (is (= "#pkt_d5_printer_test.Pt{:x 1, :y 2, :z 3}" (pr-str (assoc (->Pt 1 2) :z 3)))))
  (testing "under the print vars a record is a map: *print-length* truncates, *print-level* collapses after its name"
    (is (= "#pkt_d5_printer_test.PlR{:a 1, :b 2, ...}" (binding [*print-length* 2] (pr-str (->PlR 1 2 3)))))
    (is (= "#pkt_d5_printer_test.PlR2#" (binding [*print-level* 0] (pr-str (->PlR2 1)))))
    (is (= "[#pkt_d5_printer_test.PlR2# 3]" (binding [*print-level* 1] (pr-str [(->PlR2 1) 3]))))
    (is (= "#pkt_d5_printer_test.PlR2{:a #}" (binding [*print-level* 1] (pr-str (->PlR2 [1])))))
    (is (= "^{:m 1} #pkt_d5_printer_test.Pt{:x 1, :y 2}" (binding [*print-meta* true] (pr-str (with-meta (->Pt 1 2) {:m 1}))))))
  (testing "a program's print-method method for the record wins over the record printer"
    (defmethod print-method PmR [r w] (.write w (str "<" (:x r) ">")))
    (is (= "[<1>]" (pr-str [(->PmR 1 2)])))
    (remove-method print-method PmR)
    (is (= "[#pkt_d5_printer_test.PmR{:x 1, :y 2}]" (pr-str [(->PmR 1 2)]))))
  (testing "a deftype instance is no record: it prints as a map, as before"
    (is (= "{" (subs (pr-str (->Dt 1 2)) 0 1)))
    (is (= "{" (subs (binding [*print-length* 1] (pr-str (->Dt 1 2))) 0 1)))))

(deftest java-objects-print-as-clojure-prints-them
  (testing "an object of a shim's class: #object[<class> 0x<hash> \"<toString>\"]"
    (is (re-find #"^#object\[java\.net\.URI 0x[0-9a-f]+ \"http://e\.com\"\]$" (pr-str (java.net.URI. "http://e.com")))))
  (testing "a Class: its name"
    (is (= "java.net.URI" (pr-str java.net.URI)))
    (is (= "[java.lang.String]" (pr-str [(class "s")]))))
  (testing "a java.util.Date: #inst, = to the literal of its instant"
    (is (= "#inst \"1970-01-01T00:00:00.000-00:00\"" (pr-str (java.util.Date. 0))))
    (is (= #inst "1970-01-01T00:00:01Z" (java.util.Date. 1000)))
    (is (inst? (java.util.Date. 5)))
    (is (= 5 (inst-ms (java.util.Date. 5)))))
  (testing "a Throwable: #error {…}, as Clojure's print-throwable lays it out"
    (let [s (try (.concat "a" nil) (catch Throwable t (pr-str t)))]
      (is (re-find #"^#error \{" s))
      (is (re-find #":type java\.lang\.NullPointerException" s)))
    (is (= "#error {\n :cause \"boom\"\n :data {:a 1}\n :via\n [{:type clojure.lang.ExceptionInfo\n   :message \"boom\"\n   :data {:a 1}}]\n :trace\n []}"
           (pr-str (ex-info "boom" {:a 1}))))))

(deftest print-method-is-clojures-multimethod
  (let [u (java.net.URI. "http://e.com")]
    (testing "a method for a class replaces the built-in text, at the top and nested; str never asks"
      (defmethod print-method java.net.URI [x w] (.write w (str "#uri \"" (str x) "\"")))
      (is (= "#uri \"http://e.com\"" (pr-str u)))
      (is (= "{:u [#uri \"http://e.com\"]}" (pr-str {:u [u]})))
      (is (= "(#uri \"http://e.com\" 1)" (pr-str (list u 1))))
      (is (= "http://e.com" (str u))))
    (testing "remove-method restores the built-in printer"
      (remove-method print-method java.net.URI)
      (is (re-find #"^#object" (pr-str u))))
    (testing "a method for a record, nested"
      (defmethod print-method Pt [r w] (.write w (str "<" (:x r) ">")))
      (is (= "[<1>]" (pr-str [(->Pt 1 2)])))
      (remove-method print-method Pt)
      (is (= "[1]" (pr-str [1]))))
    (testing "a method for a :type in the metadata"
      (defmethod print-method :point [p w] (.write w "P"))
      (is (= "[P 2]" (pr-str [(with-meta {:x 1} {:type :point}) 2])))
      (remove-method print-method :point))
    (testing "a direct call writes x to the writer as pr prints it (the :default method)"
      (let [w (StringWriter.)] (print-method #"a+b" w) (is (= "#\"a+b\"" (.toString w))))
      (let [w (StringWriter.)] (print-method [1 "s" :k nil] w) (is (= "[1 \"s\" :k nil]" (.toString w))))
      (let [w (StringWriter.)] (print-method #inst "2020" w) (is (= "#inst \"2020-01-01T00:00:00.000-00:00\"" (.toString w))))
      (let [w (StringWriter.)] (print-dup 42 w) (is (= "42" (.toString w)))))
    (testing "a nil writer is Clojure's NullPointerException"
      (is (= :npe (try (print-method 1 nil) (catch NullPointerException e :npe))))
      (is (= :npe (try (print-dup 1 nil) (catch NullPointerException e :npe)))))))
