(ns net-load-test
  "L14 C1 (G7) — `vs.net.coordinator` and `vs.net.blob-io` load and run their pure entry points on the shipped CLI.
   They used to trip at load (RUN-TRIP form 26 / form 44 `host.construct-0`: top-level (js/Object.) (js/WeakMap.)
   (js/Map.) constructs). VSv1 contract: test/vs/net/coordinator_test.vs and blob_io_test.vs @ 1b37d45e — the skeleton
   codec round-trips and a blob header (the 64-byte ExtCID core, a slot) survives encode/decode."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.net.wire :as c]
            [vs.net.blobs :as b]))

(deftest coordinator-loads
  (testing "the namespace loads and exports its entry points as functions"
    (is (fn? c/build-skeleton))
    (is (fn? c/parse-skeleton))
    (is (fn? c/create-atom))
    (is (fn? c/deref-atom))
    (is (fn? c/cas-root))
    (is (fn? c/release-reader))
    (is (fn? c/presign))
    (is (fn? c/renew-lease))
    (is (fn? c/base64-encode))
    (is (fn? c/base64-decode))))

(deftest skeleton-roundtrip
  (testing "an empty skeleton is version 1 with no shas (the PT-11 acceptance criterion)"
    (let [s (c/parse-skeleton (c/build-skeleton [] []))]
      (is (= 1 (:version s)))
      (is (= [] (:prior-shas s)))
      (is (= [] (:branch-shas s)))))
  (testing "shas survive the round trip, in order, priors apart from branches"
    (let [h1 (apply str (repeat 32 "ab"))
          h2 (apply str (repeat 32 "01"))
          h3 (apply str (repeat 8 "fedcba98"))
          s (c/parse-skeleton (c/build-skeleton [h1 h2] [h3]))]
      (is (= [h1 h2] (:prior-shas s)))
      (is (= [h3] (:branch-shas s)))))
  (testing "the blob is u32be SKEL, version, counts, then 32 bytes a sha"
    (let [blob (c/build-skeleton ["00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"] [])]
      (is (= (+ 16 32) (count blob)))   ; a binary: its count is its byte count
      (is (= [83 75 69 76 1 0 0 0 1 0 0 0 0 0 0 0 0 17] (mapv (fn [i] (binary-ubyte blob i)) (range 18))))))
  (testing "a blob that is not a skeleton parses to nil"
    (is (nil? (c/parse-skeleton "short")))
    (is (nil? (c/parse-skeleton (apply str (repeat 16 "x")))))))

(deftest blob-header-roundtrip
  (testing "the 64-byte ExtCID slot encodes and decodes its page CID, inner offset, flags and sha"
    (let [cid (vec (range 16))
          sha "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
          slot (b/encode-extcid {:page-cid cid :inner-offset 74899456 :sha sha})
          d (b/decode-extcid slot)]
      (is (= 64 (count slot)))
      (is (= cid (:page-cid d)))
      (is (= 74899456 (:inner-offset d)))
      (is (= 3 (:version d)))
      (is (= 1 (:flags d)))
      (is (= sha (:sha d)))))
  (testing "the layout is the kernel's (ExtCID v3, FORMAT.md §2.1): inner offset @16, version @22, flags @24, sha @32"
    (let [slot (b/encode-extcid {:inner-offset 258 :sha (apply str (repeat 32 "ff"))})]
      (is (= [2 1 0 0] (subvec slot 16 20)))
      (is (= 3 (nth slot 22)))
      (is (= 1 (nth slot 24)))
      (is (= (vec (repeat 32 255)) (subvec slot 32 64)))
      (is (= (vec (repeat 16 0)) (subvec slot 0 16))))))

(deftest blob-io-loads
  (testing "blob-io's pure entry points answer: the sha of \"abc\" (FIPS 180-2) and a blob's url"
    (is (= "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" (b/sha256-hex "abc")))
    (is (= "https://s3.test/bkt/deadbeef" (b/blob-url {:endpoint "https://s3.test" :bucket "bkt"} "deadbeef")))))
