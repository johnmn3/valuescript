;; gaps: TS-U1.10
(ns u1-record-line-test
  "Unit 1 of docs/type-system/PLAN.md (docs/type-system/U1-types-as-facts.md §2.6; step 6): a definition's summary is one
   record line, `type 1 <canonical text>`, written after the inline lines. It is INSIDE record-digest, unlike the
   provenance lines (`layout`, `minter`, `order`, records.vs:197). So the digest a dependent's built/ stamp names covers
   the callee's type, and a changed callee type re-stales its callers through the existing stamps. THE SESSION reports a
   summary as an F row: `F <id> 0 0 0 0 0 <name> <text>`.
   Red today: vs.toolchain.records has no type-line or type-row-entry, and read-record answers no :type.
   The fixture's module line, rewritten 2026-12-18: it read `module f.wasm`, which no record holds. record-text writes
   `module <role> <role>.wasm sha256:<sha> <bytes> kind=<k>` (records.vs), and read-record's parse-module reads the
   line's third field: on a two-field line that is `nth` at index 2 of two, the text of the wall the 2026-12-15
   receipt records for this file (docs/receipts/2026-12-15-u1-fast.md; read from the source, not run). The line now has
   record-text's shape. No claim changes."
  (:require [clojure.test :refer [deftest is]]
            [clojure.string :as str]
            [vs.toolchain.records :as rec]))

(def base
  (str "vs-record 1\n"
       "name t/f\n"
       "source t.vs\n"
       "span 0 20\n"
       "order 3\n"
       "module fn fn.wasm sha256:00 1 kind=1\n"))

(defn- with-type [t] (str base (rec/type-line t) "\n" "layout 7\n" "minter abc\n"))

(deftest the-line-is-exact
  (is (= "type 1 [:fn [[] :long]]" (rec/type-line "[:fn [[] :long]]"))))

(deftest read-record-answers-the-type
  (let [r (rec/read-record (with-type "[:fn [[] :long]]"))]
    (is (= "[:fn [[] :long]]" (:type r)))
    (is (= "t/f" (:name r))))
  ;; a record without the line reads nil, and nothing else about it changes
  (let [plain (str base "layout 7\n" "minter abc\n")
        typed (with-type "[:fn [[] :long]]")]
    (is (nil? (:type (rec/read-record plain))))
    ;; :raw is the text itself and :lt a fresh atom per read (atoms compare by identity): every other key is equal
    (is (= (dissoc (rec/read-record typed) :type :raw :lt) (dissoc (rec/read-record plain) :raw :lt)))
    ;; and the texts differ by exactly the one type line (C's ruling, 11:20 PM ET 2026-12-12)
    (let [rt (:raw (rec/read-record typed))
          rp (:raw (rec/read-record plain))
          tl (str (rec/type-line "[:fn [[] :long]]") "
")]
      (is (= 1 (count (re-seq #"(?m)^type " rt))))
      (is (= rp (str/replace-first rt tl "")))
      (is (= (+ (count rp) (count tl)) (count rt))))))

(deftest an-unknown-version-reads-as-no-type
  (is (nil? (:type (rec/read-record (str base "type 2 [:fn [[] :long]]\n" "layout 7\n"))))))

(deftest the-type-is-inside-the-digest
  (is (not= (rec/record-digest (with-type "[:fn [[] :long]]"))
            (rec/record-digest (with-type "[:fn [[] :double]]"))))
  ;; the provenance lines stay outside it
  (is (= (rec/record-digest (with-type "[:fn [[] :long]]"))
         (rec/record-digest (str/replace (with-type "[:fn [[] :long]]") "minter abc" "minter def"))))
  (is (= (rec/record-digest (with-type "[:fn [[] :long]]"))
         (rec/record-digest (str/replace (with-type "[:fn [[] :long]]") "layout 7" "layout 8")))))

(deftest an-f-row-splits-into-name-and-text
  (is (= ["t/f" "[:fn [[] :long]]"] (rec/type-row-entry "F 3 0 0 0 0 0 t/f [:fn [[] :long]]")))
  (is (= ["t/g" "[:all [t0] [[:Counted t0]] [:fn [[t0] :long]]]"]
         (rec/type-row-entry "F 9 0 0 0 0 0 t/g [:all [t0] [[:Counted t0]] [:fn [[t0] :long]]]")))
  (is (nil? (rec/type-row-entry "J 3 0 0 0 0 0 t/f")))
  (is (nil? (rec/type-row-entry "F 3 0 0 0 0 0"))))
