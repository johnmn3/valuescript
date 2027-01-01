(ns listed-sources-have-records-test
  "A LISTED SOURCE HAS ITS RECORDS (vs.toolchain.records/check): a source on toolchain/eve-closure.txt that no record of
   the tree names is a stale line under its own name. Before (2026-12-25): the check judged only the records that exist,
   so a list that ran ahead of its mint read stale 0, and the first to say so was a user's program over the served
   stream, which stopped (`evestream: no records for N closure sources`)."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.main.fs :as fs]
            [vs.toolchain.records :as records]))

(def ^:private root "/.work/listed-sources-test")   ;; vs test preopens the tree at `/`; .work is ignored
(fs/rm-rf root)

(defn- put! [p text] (let [p (str root "/" p)] (fs/mkdirs (.slice p 0 (.lastIndexOf p "/"))) (fs/write-file p text)))

(defn- lines-of [src] (filterv (fn [l] (str/includes? l src)) (str/split-lines (with-out-str (records/check root (str root "/records") nil)))))

(deftest a-listed-source-without-a-record-is-named
  (put! "toolchain/eve-closure.txt" "src/a.vs\nsrc/b.vs\n")
  (put! "records/fix.a/f/record" "vs-record 1\nname fix.a/f\nsource src/a.vs\n")
  (testing "one line for the source without a record, none for the one that has it"
    (is (= ["RECORDS-STALE src/b.vs: is on toolchain/eve-closure.txt and no record is of it"]
           (mapv (fn [l] (first (str/split l #": every program"))) (lines-of "src/b.vs"))))
    (is (= [] (filterv (fn [l] (str/includes? l "eve-closure.txt")) (lines-of "src/a.vs")))))
  (testing "its first record clears the line"
    (put! "records/fix.b/g/record" "vs-record 1\nname fix.b/g\nsource src/b.vs\n")
    (is (= [] (lines-of "src/b.vs: is on"))))
  (testing "a records tree that is not the source tree's own is not read against the list"
    (put! "other/fix.a/f/record" "vs-record 1\nname fix.a/f\nsource src/a.vs\n")
    (is (not (str/includes? (with-out-str (records/check root (str root "/other") nil)) "eve-closure.txt")))))

(deftest the-order-is-the-lists
  (is (= ["c" "a"] (records/sources-without-records ["c" "b" "a"] #{"b" "x"})))
  (is (= [] (records/sources-without-records ["b"] #{"b"}))))
