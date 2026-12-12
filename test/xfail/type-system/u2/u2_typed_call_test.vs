;; gaps: TS-U2.15
(ns u2-typed-call-test
  "U2 step 4 1d, THE TYPED CALL's frame parts (src/vs/jit_wasm.vs THE TYPED CALLS, src/vs/jit/runtime_abi.vs
   typed-call-functypes / typed-call-fit; docs/type-system/U2-unboxing.md §2.2 (d)): the import's field name, the signature
   compact; the functype a typed call imports, the name leaf last and the answer (tag, payload); which signatures fit the
   wext frame's one-byte type section; and the frame table that says which frame may call one, and at which import.
   Red until the pair carries 1d: the compiler's namespaces a test requires are the pair's, and this tree's
   runtime_abi.vs / jit_wasm.vs reach a pair only through a probe pair or the landing."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit.runtime-abi :as ra]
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
