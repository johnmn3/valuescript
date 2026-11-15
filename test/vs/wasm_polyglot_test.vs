;; LANE INTEROP-2 — WIT interop completed, proven on real modules: vs/test/vs/wasm/polyglot/shapes.wit (one interface
;; touching every WIT shape the Canonical ABI lowers) implemented three times — in Rust (wit-bindgen's macro, cargo,
;; wasm32-unknown-unknown), in C (wit-bindgen's C bindings, emscripten STANDALONE_WASM) and in Go (wit-bindgen's Go
;; bindings, tinygo wasm-unknown) — and bound three times here through :require-wit. Each binding is vs.wasm.cabi's
;; call-export over the module THE LINK merged into this program: arguments lowered into the module's memory through
;; its cabi_realloc, the export called by its wit-bindgen name (`vs:shapes/api@0.1.0#<fn>`), the result lifted, the
;; export's cabi_post_ called. The three modules carry tables and element segments (Rust, C) and a reactor's
;; _initialize (C, Go) — what THE LINK merges since this work. polyglot/README.md has every build command.
(ns wasm-polyglot-test
  (:require [clojure.test :refer [deftest is testing]]
            [clojure.string])
  (:require-wit [polyglot.rust :as rs
                 :from "wasm/polyglot/rust/shapes-rust.wasm"
                 :wit "wasm/polyglot/shapes.wit"]
                [polyglot.c :as cc
                 :from "wasm/polyglot/c/shapes-c.wasm"
                 :wit "wasm/polyglot/shapes.wit"]
                [polyglot.go :as go
                 :from "wasm/polyglot/go/shapes-go.wasm"
                 :wit "wasm/polyglot/shapes.wit"]))

(defn- err-of [f] (try (f) :no-error (catch :default e (ex-data e))))

(deftest strings
  (doseq [[lang upper count-bytes] [["rust" rs/upper rs/count-bytes] ["c" cc/upper cc/count-bytes] ["go" go/upper go/count-bytes]]]
    (testing lang
      (is (= "HELLO, WORLD" (upper "hello, world")))
      (is (= "" (upper "")))
      (is (= 6 (count-bytes "héllo")))
      (is (= 4 (count-bytes "😀"))))))

(deftest lists
  (doseq [[lang sum rng rev] [["rust" rs/sum rs/range rs/rev-chars] ["c" cc/sum cc/range cc/rev-chars] ["go" go/sum go/range go/rev-chars]]]
    (testing lang
      (is (= -4 (sum [1 2 3 -10])))
      (is (= 0 (sum [])))
      (is (= 6442450941 (sum [2147483647 2147483647 2147483647])))
      (is (= [0 1 2 3 4] (rng 5)))
      (is (= [] (rng 0)))
      (is (= [\😀 \b \ñ \a] (rev "añb😀"))))))

(deftest records
  (doseq [[lang mid greet people] [["rust" rs/midpoint rs/greet rs/people] ["c" cc/midpoint cc/greet cc/people]
                                   ["go" go/midpoint go/greet go/people]]]
    (testing lang
      (is (= {:x 1.0 :y 2.0} (mid {:x 0.0 :y 0.0} {:x 2.0 :y 4.0})))
      (is (= "ana (30) [a,b]" (greet {:name "ana" :age 30 :tags ["a" "b"]})))
      (is (= "zé (7) []" (greet {:name "zé" :age 7 :tags []})))
      (is (= [{:name "p0" :age 20 :tags []} {:name "p1" :age 21 :tags ["t0"]} {:name "p2" :age 22 :tags ["t0" "t1"]}]
             (people 3))))))

(deftest variants
  (doseq [[lang area grow] [["rust" rs/area rs/grow] ["c" cc/area cc/grow] ["go" go/area go/grow]]]
    (testing lang
      (is (= 12.0 (area [:circle 2.0])))
      (is (= 6.0 (area [:rect {:x 2.0 :y 3.0}])))
      (is (= 0.0 (area [:empty])))
      (is (= [:circle 3.0] (grow [:circle 1.5] 2.0)))
      (is (= [:rect {:x 3.0 :y 6.0}] (grow [:rect {:x 1.0 :y 2.0}] 3.0)))
      (is (= [:empty] (grow :empty 9.0))))))

(deftest enums-and-flags
  (doseq [[lang next-color toggle] [["rust" rs/next-color rs/toggle] ["c" cc/next-color cc/toggle] ["go" go/next-color go/toggle]]]
    (testing lang
      (is (= :green (next-color :red)))
      (is (= :red (next-color :blue)))
      (is (= #{:read :exec} (toggle #{:read :write} #{:write :exec})))
      (is (= #{} (toggle #{:exec} #{:exec}))))))

(deftest options
  (doseq [[lang find nickname] [["rust" rs/find rs/nickname] ["c" cc/find cc/nickname] ["go" go/find go/nickname]]]
    (testing lang
      (is (= 1 (find ["a" "b" "c"] "b")))
      (is (nil? (find ["a" "b" "c"] "z")))
      (is (= "ale" (nickname "alexander")))
      (is (nil? (nickname "bo"))))))

(deftest results
  (doseq [[lang parse-u8 check] [["rust" rs/parse-u8 rs/check] ["c" cc/parse-u8 cc/check] ["go" go/parse-u8 go/check]]]
    (testing lang
      (is (= 42 (parse-u8 "42")))
      (is (= :err (:tag (err-of #(parse-u8 "300")))))
      (is (clojure.string/starts-with? (:payload (err-of #(parse-u8 "300"))) "300"))
      (is (nil? (check "x")))
      (is (= {:tag :err :payload "empty"} (err-of #(check "")))))))

(deftest tuples-and-64-bit-integers
  (doseq [[lang swap fib negate] [["rust" rs/swap rs/fib rs/negate] ["c" cc/swap cc/fib cc/negate] ["go" go/swap go/fib go/negate]]]
    (testing lang
      (is (= [7 "a"] (swap ["a" 7])))
      (is (= [18446744073709551615N "big"] (swap ["big" 18446744073709551615N])))
      (is (= 2880067194370816120 (fib 90)))
      (is (= 55 (fib 10)))
      (is (= 9223372036854775807 (negate -9223372036854775807)))
      (is (= -5 (negate 5))))))

(deftest option-result-and-lists-as-arguments
  (doseq [[lang maybe-len unwrap-or total-area count-true]
          [["rust" rs/maybe-len rs/unwrap-or rs/total-area rs/count-true] ["c" cc/maybe-len cc/unwrap-or cc/total-area cc/count-true]
           ["go" go/maybe-len go/unwrap-or go/total-area go/count-true]]]
    (testing lang
      (is (= 0 (maybe-len nil)))
      (is (= 6 (maybe-len "héllo")))
      (is (= 5 (unwrap-or [:ok 5] 9)))
      (is (= 9 (unwrap-or [:err "no"] 9)))
      (is (= 9.0 (total-area [[:circle 1.0] [:rect {:x 2.0 :y 3.0}] :empty])))
      (is (= 0.0 (total-area [])))
      (is (= 3 (count-true [true false true true])))
      (is (= 0 (count-true []))))))

(deftest past-sixteen-flat-params
  (doseq [[lang spill] [["rust" rs/spill] ["c" cc/spill] ["go" go/spill]]]
    (testing lang
      (is (= 153 (apply spill (range 1 18)))))))

(deftest type-errors-name-the-value
  (is (= "vs.wasm.cabi: expected a string, got 5" (try (rs/upper 5) (catch :default e (ex-message e)))))
  (is (= "vs.wasm.cabi: :purple is no case of [:enum [:red :green :blue]]"
         (try (cc/next-color :purple) (catch :default e (ex-message e)))))
  ;; a binding is a defn of the WIT function's arity: a wrong count is the runtime's ArityException, as in Clojure
  (is (= "Wrong number of args (2) passed to a fn" (try (go/count-bytes "a" "b") (catch :default e (ex-message e))))))
