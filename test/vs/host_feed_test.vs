(ns host-feed-test
  "vs.host/feed! — pump!'s body: the text read from fd 0 cut into messages at each newline, by index, within the chunk
   read. A host answer of several MB (a page's /deref after posts, a client's post body) arrives over many 64 KB reads;
   its pieces are joined once, at its newline (extcid v3 B4, B0's 2:10 PM ET ruling: the whole buffer was re-joined and
   regex-split on every read)."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.host :as host]))

(defn- join-range [v lo hi]
  (let [n (- hi lo)]
    (cond (= n 0) ""
          (= n 1) (nth v lo)
          :else (let [mid (+ lo (quot n 2))] (str (join-range v lo mid) (join-range v mid hi))))))

(defn- reads
  "`s` cut into reads of `n` characters, as fd 0 delivers it"
  [s n]
  (let [c (count s)]
    (loop [i 0 acc []]
      (if (>= i c) acc (recur (+ i n) (conj acc (subs s i (min c (+ i n)))))))))

(deftest a-multi-mb-answer-over-64k-reads
  (let [piece (apply str (repeat 4000 "Q"))
        big (let [v (vec (repeat 1400 piece))] (join-range v 0 (count v)))
        parts [(str "{\"t\":\"ans\",\"r\":9001,\"v\":\"") big "\"}\n"
               "{\"t\":\"ans\",\"r\":9002,\"v\":\"é — ok\"}\n" "\n"
               "{\"t\":\"tick\",\"n\":3}\n" "{\"t\":\"ans\",\"r\":9003,\"v\":7}"]
        text (join-range parts 0 (count parts))]
    (testing "the 5.6 MB string is the answer's"
      (is (= 5600000 (count big))))
    (doseq [c (reads text 65536)] (host/feed! c))
    (testing "the multi-MB answer is filed whole, under its rid"
      (let [m (host/answer 9001)]
        (is (some? m))
        (is (= 5600000 (count (get m "v"))))
        (is (= piece (subs (get m "v") 0 4000)))
        (is (= piece (subs (get m "v") (- 5600000 4000))))))
    (testing "a line of multibyte text after it, in the same read"
      (is (= "é — ok" (get (host/answer 9002) "v"))))
    (testing "a blank line is skipped; an event is filed under its family"
      (is (= [{"t" "tick" "n" 3}] (host/take-events! :tick))))
    (testing "a line not yet ended waits for its newline"
      (is (nil? (host/answer 9003)))
      (host/feed! "\n")
      (is (= 7 (get (host/answer 9003) "v"))))))

(deftest lines-across-reads-of-one-character
  (doseq [c (reads "{\"t\":\"ans\",\"r\":9101,\"v\":\"ab\"}\n{\"t\":\"ans\",\"r\":9102,\"v\":\"cd\"}\n" 1)]
    (host/feed! c))
  (is (= "ab" (get (host/answer 9101) "v")))
  (is (= "cd" (get (host/answer 9102) "v"))))
