(ns toolchain-sourcemap-test
  "vs.toolchain.sourcemap, the embedded source map's reader and writer (vs/docs/sourcemap.md): base64, the base64
   VLQ of the mappings (the source-map v3 spec's own examples), the JSON text, the `sourceMappingURL` section a
   module carries the map in, a compile's `vs.pos` marks, and the map read back — segments and functions by module
   offset."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.toolchain.wasm :as wasm]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sourcemap :as sm]))

(defn- b64 "s's base64 text" [s]
  (b/init-bytes!)
  (let [buf (b/leaf (sm/b64-len (count s)))] (sm/put-b64 buf 0 s 0 (count s)) buf))

(defn- vlq "v's VLQ digits" [v]
  (b/init-bytes!)
  (let [buf (b/leaf (sm/vlq-len v))] (sm/put-vlq buf 0 v) buf))

(defn- unvlq "the VLQ at the start of s" [s] (sm/read-vlq s 0 (int-array 1)))

(defn- ints [xs] (let [a (int-array (count xs))] (loop [i 0] (when (< i (count xs)) (aset a i (nth xs i)) (recur (inc i)))) a))

(defn- module-with
  "the 8-byte module header followed by the bytes s"
  [s]
  (b/init-bytes!)
  (b/join-bytes [(b/bytes-of-ints [0 97 115 109 1 0 0 0]) s]))

(deftest base64
  (testing "RFC 4648's padding"
    (is (= "TWFu" (b64 "Man")))
    (is (= "TWE=" (b64 "Ma")))
    (is (= "TQ==" (b64 "M")))
    (is (= "" (b64 ""))))
  (testing "every byte value there and back"
    (b/init-bytes!)
    (let [s (b/join-bytes (map b/byte-str (range 256))) t (b64 s)]
      (is (= 344 (count t)))
      (is (= "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwd" (subs t 0 40)))
      (is (= s (sm/b64-decode t 0 (count t)))))))

(deftest vlq-digits
  (testing "the spec's digits: 5 bits a digit, least significant first, the sign the low bit"
    (is (= ["A" "C" "D" "e" "gB" "hB" "w+B" "x+B" "gkxH" "hkxH" "+////f"]
           (mapv vlq [0 1 -1 15 16 -16 1000 -1000 123456 -123456 536870911]))))
  (testing "read back"
    (is (= [0 1 -1 15 16 -16 1000 -1000 123456 -123456 536870911]
           (mapv (fn [v] (unvlq (vlq v))) [0 1 -1 15 16 -16 1000 -1000 123456 -123456 536870911])))))

(deftest mappings
  (testing "segments: a four-field, a five-field (a macro's name), a one-field (no source from there on)"
    (b/init-bytes!)
    (is (= "AAAA,KACIA,I"
           (sm/mappings-text 3 (ints [0 5 9]) (ints [0 0 -1]) (ints [0 1 0]) (ints [0 4 0]) (ints [-1 0 -1])))))
  (testing "the fields after a one-field segment are relative to the last segment that had them"
    (b/init-bytes!)
    (is (= "UAAI,C,EAAC" (sm/mappings-text 3 (ints [10 11 13]) (ints [0 -1 0]) (ints [0 0 0]) (ints [4 0 5])
                                           (ints [-1 -1 -1]))))))

(deftest json-text
  (b/init-bytes!)
  (is (= "\"plain\"" (sm/json-quote "plain")))
  (is (= "\"a\\\"b\\\\c\\nd\\te\\u0001\"" (sm/json-quote (str "a\"b\\c\nd\te" (b/byte-str 1))))))

(deftest the-section-and-the-map
  (let [j (str "{\"version\":3,\"file\":\"p.wasm\",\"sources\":[\"p.vs\",\"lib/q.vs\"],"
               "\"sourcesContent\":[\"(println 1)\\n\",null],\"names\":[\"when\"],"
               "\"mappings\":\"AAAA,KACIA,I,ECAA\",\"x_vs_funcs\":[[3,0,\"form0\"],[4,9,\"f\"]]}")
        sec (do (b/init-bytes!) (sm/url-section j))
        s (module-with sec)
        m (wasm/parse s)]
    (testing "the section: a custom section `sourceMappingURL` holding a base64 JSON data URL"
      (is (= 0 (.charCodeAt sec 0)))
      (is (contains? (:customs m) "sourceMappingURL"))
      (is (= j (sm/map-json s m))))
    (testing "the map read back"
      (let [mp (sm/read-map j)]
        (is (= ["p.vs" "lib/q.vs"] (vec (:sources mp))))
        (is (= ["(println 1)\n" nil] (vec (:contents mp))))
        (is (= ["when"] (vec (:names mp))))
        (is (= "p.wasm" (:file mp)))
        (is (= 4 (:n mp)))
        (is (= [0 5 9 11] (vec (:gen mp))))
        (is (= [0 0 -1 1] (vec (:src mp))))
        (is (= [0 1 0 1] (vec (:line mp))))   ;; a one-field segment has no line or column: 0
        (is (= [0 4 0 4] (vec (:col mp))))
        (is (= [-1 0 -1 -1] (vec (:name mp))))
        (is (= [3 4] (vec (:fidx mp))))
        (is (= ["form0" "f"] (vec (:fname mp))))
        (testing "the segment and the function that hold an offset"
          (is (= [-1 0 0 1 1 2 3 3] (mapv (fn [o] (sm/segment-at mp o)) [-1 0 4 5 8 9 11 400])))
          (is (= [-1 0 0 1 1] (mapv (fn [o] (sm/func-at mp o)) [-1 0 8 9 30]))))))
    (testing "a module with no map"
      (is (nil? (sm/map-json (module-with "") (wasm/parse (module-with "")))))))
  (testing "a URL that is not a base64 JSON data URL reads as no map"
    (b/init-bytes!)
    (let [url "http://example.com/p.wasm.map"
          body (b/join-bytes [(b/uleb (count "sourceMappingURL")) "sourceMappingURL" (b/uleb (count url)) url])
          s (module-with (b/join-bytes [(b/bytes-of-ints [0]) (b/uleb (count body)) body]))]
      (is (nil? (sm/map-json s (wasm/parse s)))))))

(deftest position-marks
  (testing "a compile's `vs.pos` section: two files, then each mark's offset, file + 1, line, col, end line, end col,
            macro"
    (b/init-bytes!)
    (let [payload (b/join-bytes [(b/bytes-of-ints [1 2]) (b/uleb 6) "pre.vs" (b/uleb 4) "p.vs" (b/uleb 3)
                                 (b/bytes-of-ints [40 2 3 1 3 12 0])
                                 (b/bytes-of-ints [52 2 3 5 3 11]) (b/uleb 4) "when"
                                 (b/bytes-of-ints [60 0 0 0 0 0 0])])
          body (b/join-bytes [(b/uleb 6) "vs.pos" payload])
          s (module-with (b/join-bytes [(b/bytes-of-ints [0]) (b/uleb (count body)) body]))
          mk (sm/pos-marks s (wasm/parse s))]
      (is (= "pre.vs" (:prelude mk)))
      (is (= "p.vs" (:source mk)))
      (is (= 3 (:n mk)))
      (is (= [40 52 60] (vec (:off mk))))
      (is (= [2 2 0] (vec (:file mk))))
      (is (= [3 3 0] (vec (:line mk))))
      (is (= [1 5 0] (vec (:col mk))))
      (is (= [3 3 0] (vec (:eline mk))))
      (is (= [12 11 0] (vec (:ecol mk))))
      (is (= [nil "when" nil] (vec (:macro mk))))))
  (testing "a non-ASCII file name: the section's size is its byte count (U1b item 8: `count` reads UTF-16 units here)"
    (b/init-bytes!)
    (let [payload (b/join-bytes [(b/bytes-of-ints [1 2]) (b/uleb 7) "pré.vs" (b/uleb 5) "ñ.vs" (b/uleb 1)
                                 (b/bytes-of-ints [40 2 3 1 3 12 0])])
          body (b/join-bytes [(b/uleb 6) "vs.pos" payload])
          after (b/join-bytes [(b/uleb 5) "after" (b/bytes-of-ints [7 7])])
          s (module-with (b/join-bytes [(b/bytes-of-ints [0]) (b/uleb (count body)) body
                                        (b/bytes-of-ints [0]) (b/uleb (count after)) after]))
          m (wasm/parse s)
          mk (sm/pos-marks s m)]
      (is (= "pré.vs" (:prelude mk)))
      (is (= "ñ.vs" (:source mk)))
      (is (= [40] (vec (:off mk))))
      (is (= 2 (count (:customs m))) "the section after it is read where it starts")
      (is (some? (get (:customs m) "after")))))
  (testing "a module with none"
    (is (nil? (sm/pos-marks (module-with "") (wasm/parse (module-with "")))))))
