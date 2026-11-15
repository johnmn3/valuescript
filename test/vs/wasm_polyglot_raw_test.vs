;; LANE INTEROP-2 — the second path for the modules that ship a WIT: vs/test/vs/wasm/polyglot/'s Rust, C and Go builds
;; of shapes.wit bound at W5's raw level — :require-wasm with no :bind, every export bound by its core type, no WIT read
;; — and marshaled here by hand, as a programmer holding only the module would: the Canonical ABI's (pointer, length)
;; written through the module's own cabi_realloc, the return area read back through its memory accessors, the
;; post-return called. What wasm_polyglot_test.vs does through :require-wit, at the level beneath it; three
;; :require-wasm modules in one ns form (W5 G12) and wit-bindgen's names (`vs:shapes/api@0.1.0#upper` bound as
;; `vs_shapes_api_0_1_0_upper`, analyzer A1; called through THE LINK's `//` leaf, L4).
(ns wasm-polyglot-raw-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.wasm.cabi :as cabi])
  (:require-wasm [polyglot.rust-raw :as rr :from "wasm/polyglot/rust/shapes-rust.wasm"]
                 [polyglot.c-raw :as cr :from "wasm/polyglot/c/shapes-c.wasm"]
                 [polyglot.go-raw :as gr :from "wasm/polyglot/go/shapes-go.wasm"]))

(def rust
  {:ops (cabi/make-ops {:load-u8 (fn [p] (rr/mem-read-u8 p)) :load-s8 (fn [p] (rr/mem-read-s8 p))
                        :load-u16 (fn [p] (rr/mem-read-u16 p)) :load-s16 (fn [p] (rr/mem-read-s16 p))
                        :load-i32 (fn [p] (rr/mem-read-i32 p)) :load-f32 (fn [p] (rr/mem-read-f32 p))
                        :load-f64 (fn [p] (rr/mem-read-f64 p)) :store-u8 (fn [p v] (rr/mem-write-u8! p v))
                        :store-u16 (fn [p v] (rr/mem-write-u16! p v)) :store-i32 (fn [p v] (rr/mem-write-i32! p v))
                        :store-f32 (fn [p v] (rr/mem-write-f32! p v)) :store-f64 (fn [p v] (rr/mem-write-f64! p v))
                        :realloc (fn [a b c d] (rr/cabi_realloc a b c d))})
   :count-bytes (fn [p n] (rr/vs_shapes_api_0_1_0_count-bytes p n))
   :upper (fn [p n] (rr/vs_shapes_api_0_1_0_upper p n))
   :post-upper (fn [r] (rr/cabi_post_vs_shapes_api_0_1_0_upper r))
   :fib (fn [n] (rr/vs_shapes_api_0_1_0_fib n))})

(def c
  {:ops (cabi/make-ops {:load-u8 (fn [p] (cr/mem-read-u8 p)) :load-s8 (fn [p] (cr/mem-read-s8 p))
                        :load-u16 (fn [p] (cr/mem-read-u16 p)) :load-s16 (fn [p] (cr/mem-read-s16 p))
                        :load-i32 (fn [p] (cr/mem-read-i32 p)) :load-f32 (fn [p] (cr/mem-read-f32 p))
                        :load-f64 (fn [p] (cr/mem-read-f64 p)) :store-u8 (fn [p v] (cr/mem-write-u8! p v))
                        :store-u16 (fn [p v] (cr/mem-write-u16! p v)) :store-i32 (fn [p v] (cr/mem-write-i32! p v))
                        :store-f32 (fn [p v] (cr/mem-write-f32! p v)) :store-f64 (fn [p v] (cr/mem-write-f64! p v))
                        :realloc (fn [a b c d] (cr/cabi_realloc a b c d))})
   :count-bytes (fn [p n] (cr/vs_shapes_api_0_1_0_count-bytes p n))
   :upper (fn [p n] (cr/vs_shapes_api_0_1_0_upper p n))
   :post-upper (fn [r] (cr/cabi_post_vs_shapes_api_0_1_0_upper r))
   :fib (fn [n] (cr/vs_shapes_api_0_1_0_fib n))})

(def go
  {:ops (cabi/make-ops {:load-u8 (fn [p] (gr/mem-read-u8 p)) :load-s8 (fn [p] (gr/mem-read-s8 p))
                        :load-u16 (fn [p] (gr/mem-read-u16 p)) :load-s16 (fn [p] (gr/mem-read-s16 p))
                        :load-i32 (fn [p] (gr/mem-read-i32 p)) :load-f32 (fn [p] (gr/mem-read-f32 p))
                        :load-f64 (fn [p] (gr/mem-read-f64 p)) :store-u8 (fn [p v] (gr/mem-write-u8! p v))
                        :store-u16 (fn [p v] (gr/mem-write-u16! p v)) :store-i32 (fn [p v] (gr/mem-write-i32! p v))
                        :store-f32 (fn [p v] (gr/mem-write-f32! p v)) :store-f64 (fn [p v] (gr/mem-write-f64! p v))
                        :realloc (fn [a b c d] (gr/cabi_realloc a b c d))})
   :count-bytes (fn [p n] (gr/vs_shapes_api_0_1_0_count-bytes p n))
   :upper (fn [p n] (gr/vs_shapes_api_0_1_0_upper p n))
   :post-upper (fn [r] (gr/cabi_post_vs_shapes_api_0_1_0_upper r))
   :fib (fn [n] (gr/vs_shapes_api_0_1_0_fib n))})

;; a string into the module by hand: cabi_realloc(0, 0, 1, n), the UTF-8 bytes stored one by one; [pointer length]
(defn- put-string [{:keys [ops]} s]
  (let [bs (cabi/string-bytes s)
        n (count bs)
        p ((:realloc ops) 0 0 1 n)]
    (dotimes [i n] ((:store-u8 ops) (+ p i) (nth bs i)))
    [p n]))

;; upper by hand: the export answers its return area — the result string's pointer @0 and length @4 — read back, then
;; the post-return frees what the module allocated
(defn- upper-raw [m s]
  (let [[p n] (put-string m s)
        ops (:ops m)
        r ((:upper m) p n)
        out (cabi/bytes->string (cabi/read-bytes ops ((:load-i32 ops) r) ((:load-i32 ops) (+ r 4))))]
    ((:post-upper m) r)
    out))

(deftest strings-by-hand
  (doseq [[lang m] [["rust" rust] ["c" c] ["go" go]]]
    (testing lang
      (is (= 6 (apply (:count-bytes m) (put-string m "héllo"))))
      (is (= "HELLO, WORLD" (upper-raw m "hello, world")))
      (is (= "" (upper-raw m ""))))))

(deftest a-u64-at-the-raw-level
  (doseq [[lang m] [["rust" rust] ["c" c] ["go" go]]]
    (testing lang
      (is (= 2880067194370816120 ((:fib m) 90)))
      (is (= 55 ((:fib m) 10))))))
