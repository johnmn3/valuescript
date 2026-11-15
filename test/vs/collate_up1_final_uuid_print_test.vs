(ns collate-up1-final-uuid-print-test
  "UP1 final collation, C5 x D5. The literals work's printer asks prog-h-pr-object0 for a map with a :vs-type: an instant
   it prints itself, every other kind through a hook prog-h-pr-install! sets where a program can hold one (a catch, an
   ex-info, a defrecord, vs.interop's load). A core UUID (the bodies work's C5: no java.util.UUID shim) is reader syntax
   any program may hold, as an #inst is, so prog-h-pr-object0 prints it too. This program holds one with no catch, no
   ex-info, no defrecord and no Java spelling: without that arm its pr-str is the UUID's state map,
   {:vs-type \"java.util.UUID\", :uuid \"…\"}."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest a-uuid-prints-with-no-printer-installed
  (let [u (parse-uuid "b6883c0a-0342-4007-9966-bc2dfa6b109e")]
    (is (= "#uuid \"b6883c0a-0342-4007-9966-bc2dfa6b109e\"" (pr-str u)))
    (is (= "{:id #uuid \"b6883c0a-0342-4007-9966-bc2dfa6b109e\"}" (pr-str {:id u})))
    (is (= "b6883c0a-0342-4007-9966-bc2dfa6b109e" (str u)))
    (is (= 36 (count (str (random-uuid)))))
    (is (= "#uuid" (subs (pr-str (random-uuid)) 0 5)))))
