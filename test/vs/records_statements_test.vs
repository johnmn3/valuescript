(ns records-statements-test
  "A source form that a macro expands into several statements keeps a record for each, in the order they ran.

   Such a form is `(do (defn a …) (register-a! a) (defn b …) (register-b! b) …)`: the session unrolls it (boot.vs,
   ses-top-unroll) and numbers each piece as a form of its own, so every statement between two definitions is a unit
   with no name. vs.toolchain.records/write --forms named them all `<ns>/__form<j>`, each write replaced the last, and
   every piece read `order` 0. MEASURED before (2026-12-25): of eve.deftype-proto.macros/register-eve-type!'s calls for
   the map, the vector, the set and the list only register-coll-writer! had a record, so a program that read an eve
   atom holding a map stopped with `mmap-atom: unknown root value type-id 237`.

   The dump here is written by hand: one request, three definitions, four statements, one leaf each. Files live under
   /.vs-src-test/records-statements (gitignored)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.records :as rec]))

(b/init-bytes!)

(def root "/.vs-src-test/records-statements")

(def module   ;; one import, one function: i32.const 4096 (the leaf's address)
  (b/bytes-of-ints [0 97 115 109 1 0 0 0  1 5 1 96 0 1 127  2 7 1 1 101 1 116 0 0  3 2 1 0
                    7 5 1 1 102 0 1  10 7 1 5 0 65 128 32 11]))

(def pieces   ;; [the session's form number, kind (1 a function, 0 a statement), name, leaf]
  [[4 1 "n/t--from" "n/from-header"]
   [5 0 "" "n/register-reader!"]
   [6 1 "n/t--dispose" "n/dispose!"]
   [7 0 "" "n/register-disposer!"]
   [8 1 "n/t--build" "n/into"]
   [9 0 "" "n/register-builder!"]
   [10 0 "" "n/register-writer!"]])

(defn- entry [[form kind nm leaf]]
  (rec/cat* (b/byte-str 1) (b/uleb form) (b/uleb kind) (b/uleb (count nm)) nm
            (b/uleb 1) (b/uleb 4096) (b/uleb (count leaf)) leaf (b/uleb (count module))))

(defn- written
  "the records root after one `write --forms` of the pieces"
  []
  (when (rec/exists? root) (rec/rm-tree! root))
  (let [ses (str root "/ses") out (str root "/records")]
    (rec/mkdirs! ses)
    (rec/write-bytes! (str ses "/p.rec") (b/join-bytes (map entry pieces)))
    (doseq [i (range (count pieces))] (rec/write-bytes! (str ses "/m" i ".wasm") module))
    (rec/write-bytes! (str ses "/e001_f0004_t.vs") "(register-type! {:type T})")
    (rec/write-bytes! (str root "/rows")
                      (str (apply str (keep-indexed (fn [i [_ kind nm]] (when (= kind 1) (str "V 1 " i " 0 0 0 0 #'" nm "\n"))) pieces))
                           "D 1 1 0 0 0 " (count pieces) "\n"))
    (rec/write root ses (str root "/rows") out ["1=src/n/t.vs:e001_f0004_t.vs" "--forms"] nil)
    out))

(defn- record-of
  "[order, leaf] of the record at <out>/<rel>, or nil"
  [out rel]
  (when-let [raw (rec/read-bytes (str out "/" rel "/record"))]
    (let [ls (str/split-lines raw)
          field (fn [k] (some (fn [l] (when (str/starts-with? l k) (subs l (count k)))) ls))]
      [(parse-long (or (field "order ") "0")) (field "leaf meta 0 ")])))

(deftest a-form-keeps-every-statement
  (let [out (written)]
    (testing "one record a statement, none replaced by the next"
      (is (= ["\"n/register-reader!\"" "\"n/register-disposer!\"" "\"n/register-builder!\"" "\"n/register-writer!\""]
             (mapv (fn [n] (second (record-of out (str "t/" n)))) ["__form4" "__form4.1" "__form4.2" "__form4.3"]))))
    (testing "their places in the form: the load runs them in the order they were written"
      (is (= [0 1 2 3]
             (mapv (fn [n] (first (record-of out (str "t/" n)))) ["__form4" "__form4.1" "__form4.2" "__form4.3"]))))
    (rec/rm-tree! root)))
