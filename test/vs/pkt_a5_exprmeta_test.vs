(ns pkt-a5-exprmeta-test
  "UP1 A5 — Clojure's Vars and metadata (2026-10-04: expression metadata, #^ hints). Slice 5: a
   collection literal read with metadata carries it, evaluated (`^{:a (+ 1 2)} [1]` is [1] carrying {:a 3}, `^:foo {}`
   {} carrying {:foo true}); a quoted one keeps it unevaluated; a value read-string reads carries the metadata it was
   read with; `#^` reads as `^`. Before slice 5 each of these metas was nil, and `#^{:a 1} x` read past the map's
   opening brace."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest literal-meta
  (is (= {:a 3} (meta ^{:a (+ 1 2)} [1])))
  (is (= {:foo true} (meta ^:foo [1 2])))
  (is (= {:foo true} (meta ^:foo {})))
  (is (= {:foo true} (meta ^:foo #{})))
  (is (= {:a 1} (meta ^{:a 1} {})))
  (is (= {:t 1} (meta ^{:t 1} [])))
  (is (= {:tag :int} (meta ^{:tag :int} [1 2])))
  (is (= [1 2] ^:foo [1 2]))
  (is (= [{:a 1} {:b 2} {:c 3}] [(#(meta ^{:a 1} [1 2])) (#(meta ^{:b 2} {:k 1})) (#(meta ^{:c 3} #{1}))])))

(deftest literal-meta-each-evaluation
  (let [f (fn [x] ^{:x x} [x])]
    (is (= {:x 1} (meta (f 1))))
    (is (= {:x 2} (meta (f 2))))
    (is (= [2] (f 2)))))

(deftest quoted-meta
  (is (= {:line 4 :column 5 :file "v.clj"} (meta '^{:line 4 :column 5 :file "v.clj"} [7])))
  (is (= {:end-line 3 :a 1} (meta '^{:end-line 3 :a 1} #{7})))
  (is (= {:line 1 :column 2} (meta '^{:line 1 :column 2} {:k 1})))
  (is (= '(+ 1 2) (:a (meta '^{:a (+ 1 2)} [1])))))

(deftest read-string-meta
  (is (= true (:foo (meta (read-string "^:foo x")))))
  (is (= {:ref true} (meta (read-string "^:ref [:greeting]"))))
  (is (= {:k 1} (meta (read-string "^{:k 1} {:a 2}"))))
  (is (= {:s true} (meta (read-string "^:s #{1 2}"))))
  (is (= {:x true} (meta (second (read-string "[1 ^:x {:a 2}]")))))
  (is (= {:ref true} (meta (read-string (binding [*print-meta* true] (pr-str (with-meta [:g] {:ref true}))))))))

(deftest old-style-hint
  (is (= {:a 1} (meta (read-string "#^{:a 1} [1]"))))
  (is (= {:a 1} (meta #^{:a 1} [1]))))
