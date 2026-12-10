(ns eve-bin-equiv-test
  "eve.bin's `=` on ValueScript: a binary equals another binary of the same bytes, whatever chunk and offset each views
   (eve.bin's doc: `=` by content, never `=` to text or to a host byte array). VS's `=` reads a deftype's own Object
   equals (vs.interop -jequals); eve.types (adapters/types/vs) must carry Bin's equals into the VS type. Without it a
   slice never equalled the same bytes from unhex, so eve.net.codec's prefix? read every scalar band as a reference
   and net_block_root_test walled at `route: no route for seal d1d0d0d0…` (U8, 2026-12-10)."
  (:require [clojure.test :refer [deftest is testing]]
            [eve.net.bytes :as eb]
            [eve.bin :as bin]))

(deftest a-binary-equals-the-same-bytes
  (let [a (eb/unhex "d1d0d0d0")
        b (eb/unhex "d1d0d0d0")
        c (eb/slice (eb/unhex "00d1d0d0d0ff") 1 5)]
    (is (bin/bin? a))
    (is (= a a))
    (is (= a b) "two binaries of the same bytes")
    (is (= a c) "a slice of a longer run, at an offset")
    (is (= c a))
    (is (= (hash a) (hash c)) "equal binaries hash alike")))

(deftest a-binary-differs-from-other-bytes-and-other-values
  (let [a (eb/unhex "d1d0d0d0")]
    (is (not= a (eb/unhex "d1d0d0d1")))
    (is (not= a (eb/unhex "d1d0d0")) "a prefix is not the run")
    (is (not= a (eb/slice (eb/unhex "00d1d0d0d0ff") 0 4)))
    (is (not= a "d1d0d0d0") "never = to text")
    (is (not= a nil))))
