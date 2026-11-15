(ns l07-c2-swap-every-attempt-loses-test
  "L07 C2 -- a `swap!` whose every attempt loses applies f exactly 1001 times (one attempt plus the 1000 retries of
   the cap), loses no inner write, and throws IllegalStateException \"swap!: CAS retry cap (1000) exhausted\"; it
   never answers a number.

   The reader's shapes 2 and 3: the swap fn performs a
   winning write of the same atom itself, so every attempt's CAS loses. VSv1: core.js:3929 SYNC_RETRY_BUDGET then
   swap_BANG_async (:3836-3929, bounded retries, then a throw); the pair leg's documented cap
   (core.vs `-swap-loop!`, \"up to 1000 retries\"). Clojure would hang forever on these shapes; a hang is not a
   contract this runtime offers: bounded and loud is VSv1's behaviour.
   Plan: the L07 plan C2 (gap ATOM-01)."
  (:require [clojure.test :refer [deftest testing is]]))

(deftest swap!-whose-every-attempt-loses-throws-after-1000-retries
  (testing "shape 2: an inner (swap! a inc) lands on every attempt; f answers its argument"
    (let [a (atom 0)
          n (atom 0)
          f (fn [v] (swap! n inc) (swap! a inc) v)]
      (is (= [:threw "java.lang.IllegalStateException" 1001 1001]
             (try (do (swap! a f) [:no-throw])
                  (catch :default e [:threw (:name (type e)) @n @a])))
          "1 + 1000 attempts, every inner inc landed (@a equals the attempt count), then the ISE"))))

(deftest nested-ten-swap-whose-every-attempt-loses-throws
  (testing "shape 3: an inner (swap! a + 10) lands on every attempt; f answers (inc v)"
    (let [a (atom 0)
          f (fn [v] (swap! a + 10) (inc v))]
      (is (= [:threw 10010]
             (try (do (dotimes [i 5] (swap! a f)) [:no-throw @a])
                  (catch :default e [:threw @a])))
          "the first swap! throws after 1001 attempts; 1001 inner +10s landed"))))
