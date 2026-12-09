(ns host-bridge-test
  "L18 C1 — vs.host: one bridge protocol every host serves, and a loud failure where no host serves it
   (the L18 plan C1). VSv1 contract: the Node host answered a program's fetch
   (1b37d45e:src/vs/stdlib/fetch.js); a call with nothing behind it must not answer silently. Under `vs test`
   (the stock wasmtime CLI) no VS_HOST is set, so every family is unserved."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.host :as host]))

(deftest no-host
  (testing "a request to an unserved family throws, naming the family"
    (is (thrown-with-msg? Exception #"no host serves op family :fetch" (host/fetch "http://x/")))
    (is (thrown-with-msg? Exception #"no host serves op family :kv" (host/kv-get "k")))
    (is (thrown-with-msg? Exception #"no host serves op family :net" (host/net-listen 0)))
    (is (thrown-with-msg? Exception #"no host serves op family :timer" (host/timer-wait 1)))
    (is (thrown-with-msg? Exception #"no host serves op family :http" (host/next-request))))
  (testing "with no host nothing is announced"
    (is (nil? (host/host-name)))
    (is (= #{} (host/served)))
    (is (false? (host/serves? :fetch)))))

(deftest frame-shape
  (testing "op! writes the exact frame: ESC _ vshost SP [null,family,verb,arg…] ESC backslash"
    (is (= (str "\u001b_vshost " "[null,\"net\",\"close\",3]" "\u001b\\")
           (with-out-str (host/op! [:net :close 3])))))
  (testing "a request's frame carries its rid first"
    (is (= (str "\u001b_vshost " "[7,\"kv\",\"get\",\"k\"]" "\u001b\\") (host/frame 7 [:kv :get "k"])))))

(deftest frame-long-strings
         (testing
           "a long string argument is written as the codec writes it: in quotes when it needs no escape, escaped when it does"
           (let [b64 (apply str (repeat 100 "QUJDRA=="))
                 esc (str (apply str (repeat 40 "ab\"cd")) "\n" (char 1))]
             (is (= (str "\u001b_vshost [3,\"fetch\",\"get\",\"" b64 "\",\""
                         (apply str (repeat 40 "ab\\\"cd"))
                         "\\n\\u0001\",null,\"b64\"]" "\u001b\\")
                    (host/frame 3 [:fetch :get b64 esc nil "b64"]))))))

;; ── BYTES CROSS AS BYTES (U1): a binary argument goes as the frame's tail, an answer's tail comes back a binary ──
(def all-bytes (apply binary (range 256)))   ; every byte value, 0x0A and 0x1B among them

(deftest frame-with-a-tail
  (testing "an op with a binary argument: `#n` before the json, the argument null in it, its raw bytes after ESC \\"
    (is (= (str "\u001b_vshost #256 [null,\"fetch\",\"get\",\"http://x/\",\"PUT\",{},null,\"bytes\",null,\"bytes\"]"
                "\u001b\\" (vs.core/rt-bin-str all-bytes))
           (with-out-str (host/op! [:fetch :get "http://x/" "PUT" {} all-bytes "bytes" nil "bytes"])))))
  (testing "an op with no binary argument is the plain frame"
    (is (= (str "\u001b_vshost [null,\"net\",\"close\",3]\u001b\\") (with-out-str (host/op! [:net :close 3]))))))

(defn- line [s] (str s "\n"))

(deftest answer-with-a-tail
  (let [head (line "{\"t\":\"ans\",\"r\":9001,\"v\":{\"status\":200,\"headers\":{},\"body\":null},\"bytes\":256}")
        raw (vs.core/rt-bin-str all-bytes)
        next (line "{\"t\":\"ans\",\"r\":9002,\"v\":7}")]
    (testing "a tail in the same read as its line, a message after it: the tail is a binary of exactly its bytes"
      (host/feed! (str head raw next))
      (let [m (host/answer 9001)]
        (is (binary? (get m "bytes")))
        (is (= 256 (count (get m "bytes"))))
        (is (= all-bytes (get m "bytes")))
        (is (= 200 (get-in m ["v" "status"]))))
      (is (= 7 (get (host/answer 9002) "v"))))
    (testing "the same, cut across reads at every awkward place: inside the line, inside the tail (after its 0x0A)"
      (let [all (str (line "{\"t\":\"ans\",\"r\":9003,\"v\":null,\"bytes\":256}") raw
                     (line "{\"t\":\"ans\",\"r\":9004,\"v\":8}"))
            cuts [10 41 52 60 200 301 302]]
        (loop [from 0 cs cuts]
          (if (empty? cs)
            (host/feed! (subs all from))
            (do (host/feed! (subs all from (first cs))) (recur (first cs) (rest cs)))))
        (is (= all-bytes (get (host/answer 9003) "bytes")))
        (is (= 8 (get (host/answer 9004) "v")))))
    (testing "an empty tail is the empty binary"
      (host/feed! (line "{\"t\":\"ans\",\"r\":9005,\"v\":null,\"bytes\":0}"))
      (is (= (binary) (get (host/answer 9005) "bytes"))))))
