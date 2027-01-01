;; records_read_record_test.vs — vs.toolchain.records/read-record's answer, field by field (docs/binary-native.md §5.2, B2:
;; a record parsed as offsets into its bytes). The expected maps are written out here, not made by a second parser, so the
;; file passes on the parse by lines and on the parse by offsets alike: it is the guard the change is held to.
(ns records-read-record-test
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.records :as rec]))

(def head
  (str "vs-record 1\n"
       "name t/f g\n"                       ;; a name is the whole line, its spaces too
       "source src/t.vs trailing words\n"   ;; the second field only
       "span sha256:abcd 40\n"
       "order 17\n"))

(def mod1 "module fn fn.wasm sha256:0997 354 kind=1 arity=2 note=a=b\n")
(def mod2 "module inv inv.wasm sha256:11 9\n")
(def leaves "leaf fn 0 \"a b=c\"\nleaf fn 1 \"module x\"\nleaf inv 0 \"z\"\n")
(def tail "inline t/h\nlink core\nlink other\nlayout fam 1\nminter m\n")

(def text (str head mod1 mod2 leaves tail))

(deftest the-fields
  (let [r (rec/read-record text)]
    (is (= "t/f g" (:name r)))
    (is (= "src/t.vs" (:source r)))
    (is (= "sha256:abcd" (:span r)))
    (is (= 17 (:order r)))
    (is (= "core" (:link r)) "the first link line wins")
    (is (= "fam 1" (:layout r)) "a layout is the whole line")
    (is (= text (:raw r)))))

(deftest the-modules
  (testing "role and file, then the k=v fields past the sha and the size; the first = splits; the counts are numbers"
    (is (= [{"role" "fn" "file" "fn.wasm" "kind" 1 "arity" 2 "note" "a=b"}
            {"role" "inv" "file" "inv.wasm"}]
           (:mods (rec/read-record text))))))

(deftest the-leaves-are-found-by-range
  (let [r (rec/read-record text)
        a (count (str head mod1 mod2))]
    (is (= [a (+ a (dec (count leaves)))] (:lrange r)))
    (is (= ["a b=c" "module x"] (rec/leaves-of r "fn")) "a leaf that reads like a module line is a leaf")
    (is (= ["z"] (rec/leaves-of r "inv")))))

(deftest the-type-line
  (is (nil? (:type (rec/read-record text))))
  (is (not (contains? (rec/read-record text) :type)) "no key without the line")
  (is (= "[:fn [[] :long]]" (:type (rec/read-record (str text "type 1 [:fn [[] :long]]\n")))))
  (is (= "[:any]" (:type (rec/read-record (str head mod2 "type 1 [:any]")))) "no leaves, no last newline")
  (is (nil? (:type (rec/read-record (str text "type 2 [:any]\n"))))))

(deftest bare-and-missing-lines
  (let [r (rec/read-record "vs-record 1\nname\nlayout\n")]
    (is (= "" (:name r)))
    (is (= "" (:layout r)))
    (is (= [nil nil nil nil] [(:source r) (:span r) (:order r) (:link r)]))
    (is (= [] (:mods r)))
    (is (= [-1 -1] (:lrange r)))
    (is (= [] (rec/leaves-of r "fn"))))
  (testing "the last line without its newline"
    (is (= "t/f" (:name (rec/read-record "vs-record 1\nname t/f"))))
    (is (= [{"role" "fn" "file" "fn.wasm" "kind" 3}]
           (:mods (rec/read-record "name t/f\nmodule fn fn.wasm sha256:0 1 kind=3")))))
  (testing "a line that only begins like a key is stepped over"
    (is (nil? (:name (rec/read-record "names t/f\nsourced x\nlinked y\n"))))))

(deftest the-lines-a-vs-run-tree-has
  ;; what the session did with the form, and the form a body with no span of its own came from: ahead of the modules
  (let [r (rec/read-record (str head "load 2\nof sha256:99\n" mod1 leaves))]
    (is (= [2 "sha256:99"] [(:load r) (:of r)]))
    (is (= [["fn" "fn.wasm"]] (mapv (fn [m] [(get m "role") (get m "file")]) (:mods r)))))
  (is (not (some (fn [k] (contains? (rec/read-record text) k)) [:load :of])) "no key without the line"))

;; the objects of a definition are built from its record's text alone, before the rest is written: the same modules, by the same
;; content, as the run list names later
(deftest object-lines-name-what-run-lines-do
  (let [of (fn [ls] (mapv (fn [l] (vec (take 2 (str/split l #" ")))) ls))
        ls (rec/object-lines "a/b" text)]
    (is (= [["a/b/fn.wasm" "0997"] ["a/b/inv.wasm" "11"]] (of ls)))
    (is (every? (fn [l] (str/ends-with? l " -\n")) ls))
    (is (= (of ls) (of (map (fn [x] (nth x 3)) (rec/run-lines "a/b" (rec/read-record text))))))))
