(ns atom-transfer-test
  "Port of cljs-thread/atom_transfer_test.cljs.
   Tests atom creation, transfer via futures, multiple atoms,
   concurrent swap stress, and composite workflows.

   Skipped from original:
   - Typed array tests (Uint8ClampedArray, Int32Array, etc.) — ValueScript atoms
     store values in slab-backed hashmaps; typed arrays aren't slab-storable.
   - Nested atom tests (atom inside atom) — atoms are JS objects, not slab values.
   - add-watch cross-thread — watch dispatch not yet implemented for slab atoms.
   - .subarray / .set typed array operations — typed arrays not in slab."
  (:require [clojure.test :refer [deftest is testing]]))

;; ==========================================================================
;; Basic atom operations
;; ==========================================================================

(deftest atom-creation
  (testing "Atom can be created with various value types"
    (is (= 42 @(atom 42)) "number")
    (is (= "hello" @(atom "hello")) "string")
    (is (= :keyword @(atom :keyword)) "keyword")
    (is (= {:a 1 :b 2} @(atom {:a 1 :b 2})) "map")
    (is (= [1 2 3] @(atom [1 2 3])) "vector")))

(deftest atom-swap-basic
  (testing "swap! with various functions"
    (let [a (atom 0)]
      (swap! a inc)
      (is (= 1 @a) "inc")
      (swap! a + 10)
      (is (= 11 @a) "+ 10")
      (swap! a * 2)
      (is (= 22 @a) "* 2"))))

(deftest atom-reset-basic
  (testing "reset! replaces value"
    (let [a (atom {:old true})]
      (reset! a {:new true})
      (is (= {:new true} @a) "reset replaces entirely"))))

;; ==========================================================================
;; Single-thread map operations (equivalent to typed-array-in-atom tests)
;; ==========================================================================

(deftest map-in-atom-single-thread
  (testing "Map stored in atom preserves all keys"
    (let [a (atom {:r 220 :g 235 :b 255 :a 255})]
      (let [v @a]
        (is (= 220 (:r v)) "R preserved")
        (is (= 235 (:g v)) "G preserved")
        (is (= 255 (:b v)) "B preserved")
        (is (= 255 (:a v)) "A preserved"))))

  (testing "Multiple data maps in same atom"
    (let [a (atom {:tile0 {:r 1 :g 2 :b 3}
                   :tile1 {:r 4 :g 5 :b 6}})]
      (let [state @a]
        (is (= 1 (:r (:tile0 state))))
        (is (= 4 (:r (:tile1 state))))))))

;; ==========================================================================
;; Swap! with nested data
;; ==========================================================================

(deftest swap-with-assoc-in
  (testing "swap! assoc-in with nested keys"
    (let [a (atom {:tiles {}})]
      (swap! a assoc-in [:tiles 0] {:r 10 :g 20 :b 30})
      (swap! a assoc-in [:tiles 1] {:r 50 :g 60 :b 70})
      (let [tiles (:tiles @a)]
        (is (= 2 (count tiles)) "Two tiles")
        (is (= 10 (:r (get tiles 0))) "Tile 0 R")
        (is (= 50 (:r (get tiles 1))) "Tile 1 R")))))

(deftest multiple-swaps-accumulating
  (testing "Multiple swaps accumulating data"
    (let [a (atom {:tiles {}})]
      (dotimes [i 10]
        (swap! a assoc-in [:tiles i] {:value (* i 10)}))
      (let [tiles (:tiles @a)]
        (is (= 10 (count tiles)) "Should have 10 tiles")
        (doseq [i (range 10)]
          (is (= (* i 10) (:value (get tiles i)))
              (str "Tile " i " value should be " (* i 10))))))))

;; ==========================================================================
;; Cross-thread atom access
;; ==========================================================================

(deftest atom-read-via-future
  (testing "Atom can be read from another worker"
    (let [a (atom {:test-value 42})]
      (is (= 42 @@(future (:test-value @a)))
          "Future should read atom value"))))

(deftest atom-write-via-future
  (testing "Atom can be written from another worker"
    (let [a (atom {:n 0})]
      @@(future (swap! a assoc :n 99))
      (is (= 99 (:n @a)) "Worker write visible on main"))))

(deftest atom-read-returns-correct-data
  (testing "Cross-thread atom read returns complete data"
    (let [a (atom {:r 200 :g 201 :b 202 :a 203})]
      (let [result @@(future
                      (let [state @a]
                        {:has-r (some? (:r state))
                         :r-val (:r state)
                         :count (count state)}))]
        (is (= true (:has-r result)) "Should have :r key")
        (is (= 200 (:r-val result)) "R value should be 200")
        (is (= 4 (:count result)) "Should have 4 keys")))))

;; ==========================================================================
;; Worker-write tests (equivalent to typed-array-worker-write)
;; ==========================================================================

(deftest worker-writes-data-to-atom
  (testing "Worker can write data into shared atom"
    (let [a (atom {:tiles {}})]
      @@(future
         (swap! a assoc-in [:tiles 0] {:r 50 :g 100 :b 150}))
      (let [tile0 (get (:tiles @a) 0)]
        (is (= 50 (:r tile0)) "R from worker")
        (is (= 100 (:g tile0)) "G from worker")
        (is (= 150 (:b tile0)) "B from worker")))))

(deftest multiple-workers-write-tiles
  (testing "Multiple workers writing tiles to shared atom"
    (let [a (atom {:tiles {} :count 0})]
      (let [handles [(future
                       (swap! a assoc-in [:tiles 0] {:r 10 :g 11 :b 12})
                       (swap! a update :count inc)
                       0)
                     (future
                       (swap! a assoc-in [:tiles 1] {:r 20 :g 21 :b 22})
                       (swap! a update :count inc)
                       1)
                     (future
                       (swap! a assoc-in [:tiles 2] {:r 30 :g 31 :b 32})
                       (swap! a update :count inc)
                       2)]]
        (doseq [h handles] @@h)
        (let [state @a
              tiles (:tiles state)]
          (is (= 3 (count tiles)) "Should have 3 tiles")
          (is (= 3 (:count state)) "Count should be 3")
          (doseq [i (range 3)]
            (let [tile (get tiles i)]
              (is (= (* (inc i) 10) (:r tile))
                  (str "Tile " i " R should be " (* (inc i) 10))))))))))

;; ==========================================================================
;; Multiple atoms
;; ==========================================================================

(deftest multiple-atoms-via-future
  (testing "Multiple atoms accessible from single future"
    (let [atom-a (atom {:a 1})
          atom-b (atom {:b 2})]
      (is (= 3 @@(future (+ (:a @atom-a) (:b @atom-b))))
          "Future can read both atoms"))))

(deftest multiple-atoms-independent
  (testing "Multiple atoms maintain independent state"
    (let [a1 (atom 0)
          a2 (atom 100)]
      @@(future (swap! a1 + 10))
      @@(future (swap! a2 - 10))
      (is (= 10 @a1) "a1 incremented")
      (is (= 90 @a2) "a2 decremented"))))

;; ==========================================================================
;; Concurrent swap stress
;; ==========================================================================

(deftest concurrent-swap-stress
  (testing "Multiple futures doing swap! concurrently — CAS handles contention"
    (let [a (atom 0)
          n 10
          handles (mapv (fn [_] (future (swap! a inc))) (range n))]
      (doseq [h handles] @@h)
      (is (= n @a) (str "After " n " concurrent inc, should be " n)))))

(deftest concurrent-swap-different-keys
  (testing "Concurrent swaps on different keys (low contention)"
    (let [a (atom {})
          handles (mapv (fn [i]
                          (future
                            (swap! a assoc (keyword (str "key-" i)) (* i i))
                            i))
                        (range 10))]
      (doseq [h handles] @@h)
      (is (= 10 (count @a)) "All 10 keys present")
      (doseq [i (range 10)]
        (is (= (* i i) (get @a (keyword (str "key-" i))))
            (str "key-" i " should be " (* i i)))))))

;; ==========================================================================
;; Composite workflow (raytracer-like, using maps instead of typed arrays)
;; ==========================================================================

(deftest composite-workflow
  (testing "Raytracer-like workflow: workers write tiles, main composites"
    (let [a (atom {:tiles {}})]
      ;; 4 workers, each producing a tile
      (let [handles [(future
                       (swap! a assoc-in [:tiles 0]
                              {:color :red :r 255 :g 0 :b 0})
                       0)
                     (future
                       (swap! a assoc-in [:tiles 1]
                              {:color :green :r 0 :g 255 :b 0})
                       1)
                     (future
                       (swap! a assoc-in [:tiles 2]
                              {:color :blue :r 0 :g 0 :b 255})
                       2)
                     (future
                       (swap! a assoc-in [:tiles 3]
                              {:color :white :r 255 :g 255 :b 255})
                       3)]]
        (doseq [h handles] @@h)
        (let [tiles (:tiles @a)]
          ;; Verify all tiles present
          (is (= 4 (count tiles)) "Should have 4 tiles")
          ;; Verify colors
          (is (= :red (:color (get tiles 0))) "Tile 0 is red")
          (is (= :green (:color (get tiles 1))) "Tile 1 is green")
          (is (= :blue (:color (get tiles 2))) "Tile 2 is blue")
          (is (= :white (:color (get tiles 3))) "Tile 3 is white")
          ;; Verify RGB values
          (is (= 255 (:r (get tiles 0))) "Red tile R=255")
          (is (= 0 (:g (get tiles 0))) "Red tile G=0")
          (is (= 255 (:g (get tiles 1))) "Green tile G=255")
          (is (= 255 (:b (get tiles 2))) "Blue tile B=255")
          (is (= 255 (:r (get tiles 3))) "White tile R=255")
          (is (= 255 (:g (get tiles 3))) "White tile G=255")
          (is (= 255 (:b (get tiles 3))) "White tile B=255"))))))

;; ==========================================================================
;; ExtCID references — an atom named by its 64-byte ExtCID core (ExtCID v3, FORMAT.md §2.1)
;; ==========================================================================

(deftest atom-ext-cid-shape
  (testing "An atom's ExtCID is a 64-byte reference to its ATOM block"
    (let [x (vs.core/atom-ext-cid (atom {:a 1}))]
      (is (string? x))
      (is (= 64 (.-length x)) "64 bytes")             ;; a binary value's bytes (count reads chars, UP1 A1)
      (is (= 3 (.charCodeAt x 22)) "VERSION is 3")
      (is (= 1 (.charCodeAt x 24)) "FLAGS is ACTIVE")
      (is (= 0 (count (filter (fn [i] (not (= 0 (.charCodeAt x i))))
                              (remove #{16 17 18 19 22 24} (range 64)))))
          "every byte outside INNER_OFFSET, VERSION and FLAGS is zero"))))

(deftest atom-ext-cid-names-the-atom
  (testing "Distinct atoms have distinct ExtCIDs, even holding equal values"
    (let [a (atom {:n 1})
          b (atom {:n 1})]
      (is (not (= (vs.core/atom-ext-cid a) (vs.core/atom-ext-cid b))))))
  (testing "An atom's ExtCID does not change when its value does"
    (let [a (atom 0)
          x (vs.core/atom-ext-cid a)]
      (swap! a inc)
      (reset! a {:k :v})
      (is (= x (vs.core/atom-ext-cid a))))))

(deftest atom-from-ext-cid-round-trip
  (testing "Resolving an ExtCID gives back the same atom"
    (let [a (atom {:n 1 :s "x"})
          x (vs.core/atom-ext-cid a)
          r (vs.core/atom-from-ext-cid x)]
      (is (= @a @r) "same value")
      (is (= x (vs.core/atom-ext-cid r)) "same ExtCID, byte for byte")
      (swap! r update :n inc)
      (is (= 2 (:n @a)) "a swap! through the resolved atom is seen by the original")
      (is (compare-and-set! r @a {:n 10}) "compare-and-set! on the resolved atom")
      (is (= {:n 10} @a))
      (is (not (compare-and-set! r {:n 99} {:n 11})) "a stale compare-and-set! fails")
      (reset! a 42)
      (is (= 42 @r) "a reset! on the original is seen through the resolved atom"))))

(deftest atom-ext-cid-rejects
  (testing "atom-ext-cid of a non-atom throws"
    (is (thrown? Exception (vs.core/atom-ext-cid 7)))
    (is (thrown? Exception (vs.core/atom-ext-cid {:n 1}))))
  (testing "atom-from-ext-cid throws unless given the 64-byte ExtCID of an atom"
    (let [x (vs.core/atom-ext-cid (atom 1))]
      (is (thrown? Exception (vs.core/atom-from-ext-cid "abc")) "too short")
      (is (thrown? Exception (vs.core/atom-from-ext-cid (str x "z"))) "too long")
      (is (thrown? Exception (vs.core/atom-from-ext-cid 7)) "not a string")
      (is (thrown? Exception (vs.core/atom-from-ext-cid (apply str (repeat 64 "q"))))
          "no atom at that offset")
      (is (thrown? Exception (vs.core/atom-from-ext-cid (bytes (byte 7) (.substring x 1 64))))
          "a nonzero PAGE_CID")
      (is (thrown? Exception (vs.core/atom-from-ext-cid (bytes (.substring x 0 22) (byte 1) (.substring x 23 64))))
          "a wrong VERSION"))))

(let [r (deref *test-results*)]
  (println (str "\natom-transfer-test: "
               (aget r ":pass") " passed, "
               (aget r ":fail") " failed")))
