;; vs.wasm.cabi — the Canonical ABI's host side (W6 marshaling under W7's bindings; docs/vs-wasm-interop/), over a
;; SIMULATED module: its memory an int array of bytes, its cabi_realloc a bump allocator, its exports VS fns written
;; against that memory the way a wit-bindgen guest is written against its own. The layouts and flattenings are the
;; Canonical ABI's (CanonicalABI.md `elem_size` / `alignment` / `flatten_type` / `join`); the end-to-end calls into
;; real modules compiled from Rust, C and Go are wasm_polyglot_test.vs's.
(ns wasm-cabi-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.cabi :as c]))

;; ---------------------------------------------------------------------------
;; a simulated module: little-endian memory over an int array, a bump allocator
;; ---------------------------------------------------------------------------

(defn- sim []
  (let [mem (int-array 65536)
        top (atom 64)
        allocs (atom [])
        ld8 (fn [p] (aget mem p))
        st8 (fn [p v] (aset mem p (bit-and v 0xff)))
        ld32 (fn [p] (c/s32 (+ (ld8 p) (* 256 (ld8 (+ p 1))) (* 65536 (ld8 (+ p 2))) (* 16777216 (ld8 (+ p 3))))))
        st32 (fn [p v] (let [u (c/u32 v)]
                         (st8 p u) (st8 (+ p 1) (bit-shift-right u 8))
                         (st8 (+ p 2) (bit-shift-right u 16)) (st8 (+ p 3) (bit-shift-right u 24))))]
    {:mem mem
     :allocs allocs
     :ops (c/make-ops
            {:load-u8 ld8
             :load-s8 (fn [p] (c/s8 (ld8 p)))
             :load-u16 (fn [p] (+ (ld8 p) (* 256 (ld8 (+ p 1)))))
             :load-s16 (fn [p] (c/s16 (+ (ld8 p) (* 256 (ld8 (+ p 1))))))
             :load-i32 ld32
             :load-f32 (fn [p] (c/bits32->float (ld32 p)))
             :load-f64 (fn [p] (c/bits64->double (c/s64-of-halves (ld32 p) (ld32 (+ p 4)))))
             :store-u8 st8
             :store-u16 (fn [p v] (st8 p v) (st8 (+ p 1) (bit-shift-right (c/u16 v) 8)))
             :store-i32 st32
             :store-f32 (fn [p v] (st32 p (c/float->bits32 v)))
             :store-f64 (fn [p v] (let [[lo hi] (c/halves (c/double->bits64 v))] (st32 p lo) (st32 (+ p 4) hi)))
             :realloc (fn [old osz align size]
                        (let [p (c/align-to @top align)]
                          (reset! top (+ p size))
                          (swap! allocs conj [align size])
                          p))})}))

(defn- bytes-at [s p n] (mapv (fn [i] (aget (:mem s) (+ p i))) (range n)))

(defn- round-trip [t v]                  ;; v stored at 1024 of a fresh simulated memory, then loaded back
  (let [s (sim) ops (:ops s)]
    (c/store! ops t v 1024)
    (c/load-val ops t 1024)))

(defn- flat-trip [t v]                   ;; v lowered to flat values, then lifted back
  (let [s (sim) ops (:ops s)]
    (c/lift-flat ops t (c/lower-flat ops t v))))

;; ---------------------------------------------------------------------------
;; layout: CanonicalABI.md elem_size / alignment
;; ---------------------------------------------------------------------------

(deftest layout-of-every-shape
  (testing "the primitives"
    (is (= [1 1] (c/size-align :bool)))
    (is (= [1 1] (c/size-align :s8)))
    (is (= [2 2] (c/size-align :u16)))
    (is (= [4 4] (c/size-align :char)))
    (is (= [4 4] (c/size-align :f32)))
    (is (= [8 8] (c/size-align :u64)))
    (is (= [8 8] (c/size-align :f64)))
    (is (= [8 4] (c/size-align :string)))
    (is (= [8 4] (c/size-align [:list :u64]))))
  (testing "a record: each field at the next multiple of its alignment, the size rounded to the largest"
    (let [r [:record [[:a :u8] [:b :u32] [:c :u16]]]]
      (is (= [[0 4 8] 12 4] (c/record-layout (map second (second r)))))
      (is (= [12 4] (c/size-align r))))
    (is (= [16 8] (c/size-align [:record [[:x :u8] [:y :f64]]])))
    (is (= [24 8] (c/size-align [:tuple [:string :u64 :bool]]))))
  (testing "variants: discriminant, payload at its alignment, size rounded"
    (is (= [2 1] (c/size-align [:option :u8])))
    (is (= [8 4] (c/size-align [:option :u32])))
    (is (= [12 4] (c/size-align [:option :string])))
    (is (= [16 8] (c/size-align [:result :u64 :string])))
    (is (= [1 1] (c/size-align [:result nil nil])))
    (is (= [1 1 1 1] (c/variant-layout [:enum [:a :b :c]])))
    (is (= [2 2] (c/size-align [:enum (mapv (fn [i] (keyword (str "e" i))) (range 300))])))
    (is (= [1 4 12 4] (c/variant-layout [:variant [[:none nil] [:pt [:tuple [:f32 :f32]]] [:n :u8]]]))))
  (testing "flags: one byte to 8, two to 16, a u32 per 32 past that"
    (is (= [1 1] (c/size-align [:flags [:a :b :c]])))
    (is (= [2 2] (c/size-align [:flags (mapv (fn [i] (keyword (str "f" i))) (range 9))])))
    (is (= [4 4] (c/size-align [:flags (mapv (fn [i] (keyword (str "f" i))) (range 20))])))
    (is (= [8 4] (c/size-align [:flags (mapv (fn [i] (keyword (str "f" i))) (range 40))])))))

(deftest flattening-and-join
  (is (= [:i32] (c/flatten-type :char)))
  (is (= [:i64] (c/flatten-type :s64)))
  (is (= [:i32 :i32] (c/flatten-type :string)))
  (is (= [:f64 :i32 :i32] (c/flatten-type [:record [[:x :f64] [:s :string]]])))
  (testing "a variant: the discriminant, then each position the join of the cases' flat types there"
    (is (= [:i32 :f32] (c/flatten-type [:option :f32])))
    (is (= [:i32 :i32] (c/flatten-type [:result :f32 :u32])))
    (is (= [:i32 :i64] (c/flatten-type [:variant [[:a :u64] [:b :f32]]])))
    (is (= [:i32 :i64 :i32] (c/flatten-type [:variant [[:a [:tuple [:f64 :u8]]] [:b [:tuple [:u32 :u32]]]]])))
    (is (= [:i32] (c/flatten-type [:enum [:x :y]]))))
  (is (= [:i32 :i32] (c/flatten-type [:flags (mapv (fn [i] (keyword (str "f" i))) (range 33))])))
  (testing "17 flat params spill to one pointer; a string result past one flat value is returned by pointer"
    (is (= 17 (count (c/flatten-types (repeat 17 :u32)))))
    (is (< 1 (count (c/flatten-type :string))))))

(deftest float-bits
  (is (= 0x3f800000 (c/float->bits32 1.0)))
  (is (= 0xc0200000 (c/float->bits32 -2.5)))
  (is (= 0x3dcccccd (c/float->bits32 0.1)))
  (is (= 1 (c/float->bits32 1.401298464324817E-45)))
  (is (= 0x7f800000 (c/float->bits32 (/ 1.0 0.0))))
  (is (= 1.5 (c/bits32->float (c/float->bits32 1.5))))
  (is (= -0.15625 (c/bits32->float 0xbe200000)))
  (is (= 4607182418800017408 (c/double->bits64 1.0)))
  (is (= -4611686018427387904 (c/double->bits64 -2.0)))
  (is (= 0.1 (c/bits64->double (c/double->bits64 0.1))))
  (is (= 4.9E-324 (c/bits64->double 1)))
  (is (= 1.7976931348623157E308 (c/bits64->double (c/double->bits64 1.7976931348623157E308)))))

(deftest integers-across-the-halves
  (is (= [1 0] (c/halves 1)))
  (is (= [-1 -1] (c/halves -1)))
  (is (= [0 1] (c/halves 4294967296)))
  (is (= -2 (c/s64-of-halves -2 -1)))
  (is (= 9223372036854775807 (c/s64-of-halves -1 2147483647)))
  (is (= 18446744073709551615N (c/u64-of-s64 -1)))
  (is (= -1 (c/s64-of-u64 18446744073709551615N)))
  (is (= [-1 -1] (c/halves 18446744073709551615N))))

;; ---------------------------------------------------------------------------
;; memory: store!/load-val, every shape, and the bytes a few of them write
;; ---------------------------------------------------------------------------

(deftest memory-round-trips
  (testing "scalars, at their widths and signs"
    (is (= true (round-trip :bool true)))
    (is (= 200 (round-trip :u8 200)))
    (is (= -100 (round-trip :s8 -100)))
    (is (= 65535 (round-trip :u16 65535)))
    (is (= -2 (round-trip :s16 -2)))
    (is (= 4294967295 (round-trip :u32 4294967295)))
    (is (= -2147483648 (round-trip :s32 -2147483648)))
    (is (= 18446744073709551615N (round-trip :u64 18446744073709551615N)))
    (is (= -9223372036854775808 (round-trip :s64 -9223372036854775808)))
    (is (= 2.5 (round-trip :f32 2.5)))
    (is (= 0.1 (round-trip :f64 0.1)))
    (is (= \é (round-trip :char \é)))
    (is (= "€" (str (round-trip :char \€)))))
  (testing "strings are UTF-8, any width of code point"
    (is (= "hello" (round-trip :string "hello")))
    (is (= "héllo € 😀" (round-trip :string "héllo € 😀")))
    (is (= "" (round-trip :string ""))))
  (testing "lists, of scalars and of records"
    (is (= [1 2 3 4294967295] (round-trip [:list :u32] [1 2 3 4294967295])))
    (is (= [] (round-trip [:list :string] [])))
    (is (= [{:name "a" :n 1} {:name "bé" :n -7}]
           (round-trip [:list [:record [[:name :string] [:n :s16]]]] [{:name "a" :n 1} {:name "bé" :n -7}])))
    (is (= [104 105] (round-trip [:list :u8] "hi"))))
  (testing "records, tuples, nested variants"
    (is (= {:a 1 :b 2 :c 3} (round-trip [:record [[:a :u8] [:b :u32] [:c :u16]]] {:a 1 :b 2 :c 3})))
    (is (= ["x" 7 false] (round-trip [:tuple [:string :u64 :bool]] ["x" 7 false])))
    (let [shape [:variant [[:circle :f32] [:rect [:tuple [:f32 :f32]]] [:empty nil]]]]
      (is (= [:circle 2.5] (round-trip shape [:circle 2.5])))
      (is (= [:rect [1.0 2.0]] (round-trip shape [:rect [1.0 2.0]])))
      (is (= [:empty] (round-trip shape [:empty])))
      (is (= [:empty] (round-trip shape :empty)))
      (is (= [[:circle 1.0] [:empty]] (round-trip [:list shape] [[:circle 1.0] :empty])))))
  (testing "option and result, nested; enum; flags"
    (is (nil? (round-trip [:option :string] nil)))
    (is (= "s" (round-trip [:option :string] "s")))
    (is (= [:ok 5] (round-trip [:result :u32 :string] [:ok 5])))
    (is (= [:err "bad"] (round-trip [:result :u32 :string] [:err "bad"])))
    (is (= [:ok nil] (round-trip [:result nil :string] [:ok nil])))
    (is (= :green (round-trip [:enum [:red :green :blue]] :green)))
    (is (= #{:read :exec} (round-trip [:flags [:read :write :exec]] #{:read :exec})))
    (let [many (mapv (fn [i] (keyword (str "f" i))) (range 40))]
      (is (= #{:f0 :f33 :f39} (round-trip [:flags many] #{:f0 :f33 :f39})))))
  (testing "the bytes written: a record's fields at their offsets, a string as (ptr, len) to its UTF-8"
    (let [s (sim) ops (:ops s)]
      (c/store! ops [:record [[:a :u8] [:b :u32] [:c :u16]]] {:a 1 :b 0x01020304 :c 0xbeef} 1024)
      (is (= [1 0 0 0 4 3 2 1 0xef 0xbe] (bytes-at s 1024 10)))
      (c/store! ops :string "é!" 2048)
      (let [p (c/load-val ops :u32 2048)]
        (is (= 3 (c/load-val ops :u32 2052)))
        (is (= [0xc3 0xa9] (bytes-at s p 2)))))
    (let [s (sim) ops (:ops s)]
      (c/store! ops [:option :u32] 9 1024)
      (is (= [1 0 0 0 9 0 0 0] (bytes-at s 1024 8))))))

;; ---------------------------------------------------------------------------
;; flat values: lower-flat / lift-flat, the joins included
;; ---------------------------------------------------------------------------

(deftest flat-round-trips
  (is (= [5] (let [s (sim)] (c/lower-flat (:ops s) :u32 5))))
  (is (= [-1] (let [s (sim)] (c/lower-flat (:ops s) :u32 4294967295))))
  (is (= 4294967295 (flat-trip :u32 4294967295)))
  (is (= "abc" (flat-trip :string "abc")))
  (is (= {:x 1.5 :s "q"} (flat-trip [:record [[:x :f64] [:s :string]]] {:x 1.5 :s "q"})))
  (testing "variants: unused slots zero, a payload carried in its joined slot's type"
    (is (= [0 0.0] (let [s (sim)] (c/lower-flat (:ops s) [:option :f32] nil))))
    (is (= [1 0x40200000] (let [s (sim)] (c/lower-flat (:ops s) [:result :u32 :f32] [:err 2.5]))))
    (is (= [:err 2.5] (flat-trip [:result :u32 :f32] [:err 2.5])))
    (is (= [:ok 7] (flat-trip [:result :u32 :f32] [:ok 7])))
    (is (= [:b 0.5] (flat-trip [:variant [[:a :u64] [:b :f32]]] [:b 0.5])))
    (is (= [:a 18446744073709551615N] (flat-trip [:variant [[:a :u64] [:b :f32]]] [:a 18446744073709551615N])))
    (is (= [:p [0.25 9]] (flat-trip [:variant [[:p [:tuple [:f64 :u8]]] [:q [:tuple [:u32 :u32]]]]] [:p [0.25 9]])))
    (is (= :y (flat-trip [:enum [:x :y]] :y))))
  (is (= #{:b} (flat-trip [:flags [:a :b]] #{:b}))))

;; ---------------------------------------------------------------------------
;; call-export over simulated exports written the way a wit-bindgen guest is
;; ---------------------------------------------------------------------------

(defn- upper-export                      ;; upper: func(s: string) -> string (ASCII letters) — (ptr, len) in, a return area pointer out
  [s]
  (let [ops (:ops s)]
    (fn [p n]
      (let [bs (mapv (fn [i] (let [b (aget (:mem s) (+ p i))] (if (<= 97 b 122) (- b 32) b))) (range n))
            out ((:realloc ops) 0 0 1 n)
            ret 8192]
        (dotimes [i n] ((:store-u8 ops) (+ out i) (nth bs i)))
        ((:store-i32 ops) ret out)
        ((:store-i32 ops) (+ ret 4) n)
        ret))))

(deftest call-export-the-canonical-way
  (testing "a string in, a string out through the return area; the post-return called with the pointer"
    (let [s (sim)
          posted (atom nil)]
      (is (= "HéLLO" (c/call-export (:ops s) {:name "upper" :params [:string] :result :string}
                                    (upper-export s) (fn [r] (reset! posted r)) ["héllo"])))
      (is (= 8192 @posted))
      (is (= [1 6] (first @(:allocs s))))))   ;; the six UTF-8 bytes of "héllo", align 1
  (testing "scalars pass flat and come back flat"
    (let [s (sim)]
      (is (= 7 (c/call-export (:ops s) {:name "add" :params [:s32 :s32] :result :s32} (fn [a b] (+ a b)) nil [3 4])))
      (is (nil? (c/call-export (:ops s) {:name "noop" :params [] :result nil} (fn [] 0) nil [])))))
  (testing "a function's own result: ok answers the payload, err throws it"
    (let [s (sim)
          ops (:ops s)
          safe-div (fn [a b]
                     (if (= b 0)
                       (do ((:store-u8 ops) 4096 1) ((:store-i32 ops) 4100 -1) 4096)
                       (do ((:store-u8 ops) 4096 0) ((:store-i32 ops) 4100 (quot a b)) 4096)))
          f {:name "safe-div" :params [:s32 :s32] :result [:result :s32 :s32]}]
      (is (= 3 (c/call-export ops f safe-div nil [7 2])))
      (is (= {:tag :err :payload -1}
             (try (c/call-export ops f safe-div nil [7 0]) (catch :default e (ex-data e)))))))
  (testing "past 16 flat params the arguments go through memory, one pointer"
    (let [s (sim)
          ops (:ops s)
          sum17 (fn [p] (reduce + (map (fn [i] (c/load-val ops :u32 (+ p (* 4 i)))) (range 17))))]
      (is (= 153 (c/call-export ops {:name "sum17" :params (vec (repeat 17 :u32)) :result :u32}
                                sum17 nil (vec (range 1 18)))))))
  (testing "arity and type errors name the function and the value"
    (let [s (sim)]
      (is (= "add: expected 2 argument(s), got 1"
             (try (c/call-export (:ops s) {:name "add" :params [:s32 :s32] :result :s32} (fn [a b] 0) nil [1])
                  (catch :default e (ex-message e)))))
      (is (= "vs.wasm.cabi: expected a string, got 5"
             (try (c/call-export (:ops s) {:name "f" :params [:string] :result nil} (fn [p n] 0) nil [5])
                  (catch :default e (ex-message e)))))
      (is (= "vs.wasm.cabi: 300 is out of range for :u8"
             (try (c/lower-flat (:ops s) :u8 300) (catch :default e (ex-message e))))))))
