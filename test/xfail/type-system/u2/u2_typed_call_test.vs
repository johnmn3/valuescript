;; gaps: TS-U2.15
(ns u2-typed-call-test
  "U2 step 4 1d, THE TYPED CALL's frame parts (src/vs/jit_wasm.vs THE TYPED CALLS, src/vs/jit/runtime_abi.vs
   typed-call-functypes / typed-call-fit; docs/type-system/U2-unboxing.md §2.2 (d)): the import's field name, the signature
   compact; the functype a typed call imports, the name leaf last and the answer (tag, payload); which signatures fit the
   wext frame's one-byte type section; and the frame table that says which frame may call one, and at which import. Step
   5a's uni frame parts (runtime_abi.vs typed-call-ft-size / typed-call-ft! / typed-call-imports! / wuni-type-section-t):
   the same functypes written in place after the instances', the narrow table's fit, the imports' bytes.
   Red until the pair carries 1d and 5a: the compiler's namespaces a test requires are the pair's, and this tree's
   runtime_abi.vs / jit_wasm.vs reach a pair only through a probe pair or the landing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit.runtime-abi :as ra]
            [vs.jit.wasm-builder :as wb]
            [vs.jit-wasm :as jw]))

(def ll [["long" "long"] "long"])
(def dd [["double" "double"] "double"])
(def da [["double" "any"] "any"])
(def l8 [["long" "long" "long" "long" "long" "long" "long" "long"] "long"])

(deftest the-import-field
  (testing "module u, field t:<compact sig>: a letter per param (l d a), >, the result's letter"
    (is (= [0x74 0x3a 0x6c 0x6c 0x3e 0x6c] (jw/w5-typed-call-field ll)))   ;; "t:ll>l"
    (is (= [0x74 0x3a 0x64 0x61 0x3e 0x61] (jw/w5-typed-call-field da)))   ;; "t:da>a"
    (is (= [0x74 0x3a 0x3e 0x64] (jw/w5-typed-call-field [[] "double"])))))  ;; "t:>d"

(deftest the-call-functype
  (testing "the params at their valtypes, the name leaf last (i32) -> (i32 the tag, the result's valtype)"
    (is (= [[[0x7e 0x7e 0x7f] [0x7f 0x7e]]] (ra/typed-call-functypes [] [ll])))
    (is (= [[[] [0x7f]] [[0x7c 0x7f 0x7f] [0x7f 0x7f]]] (ra/typed-call-functypes [[[] [0x7f]]] [da])))
    (is (= [[[] [0x7f]]] (ra/typed-call-functypes [[[] [0x7f]]] [])))))

(deftest the-type-section-fit
  (testing "the wext table's content bytes: 91"
    (is (= 91 (ra/functypes-size (ra/wext-functypes))))
    (is (= 105 (ra/functypes-size (ra/typed-functypes (ra/wext-functypes) [ll dd])))))
  (testing "a typed-call functype is n + 6 bytes; those past 127 are not imported, in order"
    (is (= [ll ll ll ll] (ra/typed-call-fit [ll ll ll ll ll] 91)))    ;; 91 + 4 x 8 = 123; a fifth is 131
    (is (= [l8 ll] (ra/typed-call-fit [l8 ll] 105)))                    ;; l8 is 14: 105 + 14 = 119, then ll: 127 fits
    (is (= [l8 ll] (ra/typed-call-fit [l8 l8 ll] 105)))                 ;; the second l8 (133) is skipped, ll still fits
    (is (= [] (ra/typed-call-fit [l8 l8] 120)))
    (is (= [] (ra/typed-call-fit [] 91)))))

(def mb0 (atom 0))
(def mb1 (atom 1))

(deftest the-frame-table
  (testing "the frame that set it finds each signature at fi0 + k; another frame finds none"
    (jw/w5-typed-calls-set! mb0 31 [ll dd] "vs.user/caller")
    (is (= 31 (jw/w5-typed-call-fi mb0 ll)))
    (is (= 32 (jw/w5-typed-call-fi mb0 dd)))
    (is (= -1 (jw/w5-typed-call-fi mb0 da)))
    (is (= -1 (jw/w5-typed-call-fi mb1 ll)))
    (is (= "vs.user/caller" (nth (jw/w5-typed-calls-of mb0) 3))))
  (testing "cleared, or set with no signature or no caller: none"
    (jw/w5-typed-calls-set! nil 0 [] nil)
    (is (= -1 (jw/w5-typed-call-fi mb0 ll)))
    (jw/w5-typed-calls-set! mb0 31 [] "vs.user/caller")
    (is (nil? (jw/w5-typed-calls-of mb0)))
    (jw/w5-typed-calls-set! mb0 31 [ll] nil)
    (is (nil? (jw/w5-typed-calls-of mb0)))))

;; ── THE TYPED CALLS in the uni frame (U2 step 5a, §2.2 (d)) ───────────────────────────────────────────────────────────
(defn- slab-bytes [mb]
  (let [n (wb/-wasm-buffer-slab-len mb)]
    (loop [i 0 acc []]
      (if (< i n) (recur (inc i) (conj acc (wb/-wasm-buffer-slab-byte-at mb i))) acc))))
(defn- tail [v n] (subvec v (- (count v) n)))

(deftest the-uni-call-functypes
  (testing "written in place: the params, the name leaf i32, 2, the tag i32, the result's valtype — n + 6 bytes each"
    (is (= 16 (ra/typed-call-ft-size [ll da])))
    (is (= 0 (ra/typed-call-ft-size [])))
    (is (= (- (ra/functypes-size (ra/typed-call-functypes [] [ll da])) 1) (ra/typed-call-ft-size [ll da])))
    (let [mb (wb/wasm-buf-new)]
      (ra/typed-call-ft! mb [ll da])
      (is (= [0x60 3 0x7e 0x7e 0x7f 2 0x7f 0x7e  0x60 3 0x7c 0x7f 0x7f 2 0x7f 0x7f] (slab-bytes mb))))))

(deftest the-uni-type-section
  (testing "the narrow table (66 B, 9 functypes), then the typed calls' functypes: size and count grow by theirs"
    (let [mb (wb/wasm-buf-new)]
      (ra/wuni-type-section-t mb false [] [ll])
      (let [b (slab-bytes mb)]
        (is (= 76 (count b)))
        (is (= [0x01 74 10] (subvec b 0 3)))
        (is (= [0x60 3 0x7e 0x7e 0x7f 2 0x7f 0x7e] (tail b 8))))))
  (testing "the instances' functypes first, the typed calls' after them"
    (let [mb (wb/wasm-buf-new)]
      (ra/wuni-type-section-t mb false [ll] [da])
      (let [b (slab-bytes mb)]
        (is (= [0x01 81 11] (subvec b 0 3)))
        (is (= [0x60 2 0x7e 0x7e 2 0x7f 0x7e  0x60 3 0x7c 0x7f 0x7f 2 0x7f 0x7f] (tail b 15))))))
  (testing "none: the table alone, as wuni-type-section writes it"
    (let [a (wb/wasm-buf-new) b (wb/wasm-buf-new)]
      (ra/wuni-type-section-t a true [] [])
      (ra/wuni-type-section b true)
      (is (= (slab-bytes b) (slab-bytes a)))
      (is (= [0x01 91 11] (subvec (slab-bytes a) 0 3))))))

(deftest the-uni-fit
  (testing "beside the narrow table's 66 B: seven two-long signatures (66 + 7 x 8 = 122); beside an instance's 7 B, six"
    (is (= 7 (count (ra/typed-call-fit [ll ll ll ll ll ll ll ll] 66))))
    (is (= 6 (count (ra/typed-call-fit [ll ll ll ll ll ll ll ll] (+ 66 (ra/typed-ft-size [ll]))))))))

(deftest the-uni-imports
  (testing "module u, field t:<sig>, kind func, the type index tbase + k"
    (let [mb (wb/wasm-buf-new)]
      (ra/typed-call-imports! mb [ll da] 9)
      (is (= [1 0x75 6 0x74 0x3a 0x6c 0x6c 0x3e 0x6c 0 9  1 0x75 6 0x74 0x3a 0x64 0x61 0x3e 0x61 0 10] (slab-bytes mb))))))
