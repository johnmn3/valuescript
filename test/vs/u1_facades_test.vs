(ns u1-facades-test
  "INSPECT-SIMULATOR-PLAN U1 (John's layering, 2026-11-26): the public vs.* facades answer — each over eve's
   implementation, keeping the old VS names over vs.base.*. One known answer per facade; the bytes hold values >= 0x80.
   The expected SHA-256 is Python's hashlib over the same bytes. Runs once the eve family is minted (each facade
   requires its eve namespace)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.thread :as t]
            [vs.region :as region]
            [vs.atom :as va]
            [vs.crypto :as crypto]
            [vs.http :as http]
            [vs.http-server :as hs]
            [vs.net.bytes :as nb]
            [vs.net.wire :as wire]
            [vs.net.crypto :as nc]
            [vs.net.graft :as graft]
            [vs.net.pages :as pages]
            [vs.net.presign :as presign]
            [vs.net.route :as route]
            [vs.net.snapshot :as snapshot]
            [vs.net.store :as store]
            [vs.codec :as codec]
            [vs.bin :as bin]))

(deftest u1-thread
  (testing "the old names over vs.base.thread"
    (is (= 42 (t/thread-join (t/thread-future (fn [] 42)))))
    (is (pos? (t/available-processors))))
  (testing "eve.thread's API"
    (is (fn? t/fixed-pool))
    (is (fn? t/submit))))

(deftest u1-region-atom-http
  (is (fn? region/map-file!) "vs.mmap's names over vs.base.region")
  (is (fn? region/make-heap-region) "eve.region's")
  (is (fn? va/at) "vs.atom/at")
  (is (fn? va/named-atom) "vs.eve-disk's names over vs.base.atom")
  (is (fn? va/persistent-atom-domain) "eve.atom's")
  (is (fn? http/fetch) "vs.fetch's names over vs.base.http")
  (is (fn? http/request) "eve.http's")
  (is (fn? hs/serve) "vs.http.server's names over vs.base.http-server")
  (is (fn? hs/serve!) "eve.http-server's")
  (is (fn? wire/create) "eve.net.wire's"))

;; A program outside VS's trees and eve's cannot require eve.net.* (vs.main.compose eve-internal-requirer?), so each of
;; these is the only name such a program has for what it answers: a face no source here requires is not dead.
(deftest u1-net-faces
  (testing "each face of eve.net answers"
    (is (every? fn? [nc/encrypt-blob nc/decrypt-blob nc/aes256-ctr pages/write-pages pages/install! snapshot/frame
                     presign/hmac-presigner store/store])))
  (testing "vs.net.route: a stored blob's reference checks against its bytes"
    (let [blob (route/blob (nb/utf8 "an image") [])]
      (is (route/ref-ok? (route/ref-of blob) blob))))
  (testing "vs.net.graft: the codec and the Bloom"
    (let [sha (apply str (repeat 32 "ab"))]
      (is (= sha (:new-root (graft/decode (graft/encode {:new-root sha :branch [sha]})))))
      (is (graft/might-contain? (graft/bloom [sha]) sha))))
  (testing "vs.net.graft/tracking: the thunk's value and the read Bloom's 512 bytes"
    (let [[v bloom] (graft/tracking (fn [] (get {:a 1} :a)))]
      (is (= 1 v))
      (is (= 512 (count bloom))))))

(deftest u1-crypto-bytes
  ;; eve.net's bytes are eve.bin binaries (eve's U2, 2026-12-09): the literal made one where it is made (of-ints)
  (let [v (nb/of-ints [104 195 169 108 108 111 255 0])]   ; the UTF-8 of "héllo", then FF 00
    (is (nb/bin? v) "eve.net.bytes's of-ints answers eve's binary")
    (is (= 8 (nb/bcount v)))
    (is (= "68c3a96c6c6fff00" (nb/hex v)) "eve.net.bytes's hex (eve.encoding's slot: a table here)")
    (is (= "aMOpbGxv/wA=" (nb/to-b64 v)) "eve.net.bytes's base64 (the kernel's row)")
    (is (= "1d9b9f05ce1d56d9d2570af8cc2c8b198bab1bc79f155aed1758984344296724" (nb/hex (crypto/sha256 v)))
        "vs.crypto/sha256 of eve's binary → eve.crypto")
    (is (= "1d9b9f05ce1d56d9d2570af8cc2c8b198bab1bc79f155aed1758984344296724"
           (nb/hex (crypto/sha256 (bin/eve (bin/from-b64 "aMOpbGxv/wA=")))))
        "a B1 made eve's binary (vs.bin/eve) → eve.crypto, the same digest")
    (is (= :not-binary (try (nb/hex [104 195]) nil (catch Exception e (:type (ex-data e)))))
        "a vector of 0..255 is no eve byte value: refused by name")
    (is (= "1d9b9f05ce1d56d9d2570af8cc2c8b198bab1bc79f155aed1758984344296724"
           (bin/hex (bin/of-bytes (crypto/sha256 (bin/from-b64 "aMOpbGxv/wA=")))))
        "vs.crypto/sha256 of a binary → the kernel row (U1b), the same digest")))

(deftest u1-codec
  (let [x {:a [1 2 3] :s "héllo"}]
    (is (= x (codec/eve-bytes->value (codec/value->eve-bytes x))) "vs.codec round-trips a value through eve's bytes")))
