;; vs-test-timeout: 300
;; gaps: TS-U6.1
(ns vsm-model-test
  "U6 steps 3-4 (docs/type-system/U6-vsm-model.md §2.3, §2.6): VsM's universe, heap, cost vector and evaluator, declared
   in .vs (vs.vsm.model), checked by the .vs kernel (vs.vsm.kernel), and run by vs.vsm.run — a call-by-value evaluator
   of the kernel's own VsM.eval definition, not a second model. The one number semantics of PLAN §3a (wasm's instruction, then Clojure's): a small
   long allocates nothing, a long past the permanent box range is charged one box (an upper bound: program_runtime.vs
   cbox_i32 / mk_lng), a long add wraps (i64.add) and throws nothing, quot by zero throws, a long division that does not divide is a Ratio. THE TALLY
   (docs/memory-model.md §THE TALLY, L24): a let-bound literal is freed at its fn body's toss and a returned one survives
   it. A type error is `stuck`, never `done`. NEGATIVE: what the model does not cover answers no claim (`noclaim` /
   `timeout`), never a value. A map key's hash is the kernel's own, byte for byte. The last deftest pins the runner to
   the kernel: one closed evaluation, stated as an Eq of kernel terms and proved by rfl."
  (:require [clojure.string :as str]
            [clojure.test :refer [deftest is testing]]
            [vs.vsm.kernel :as k]
            [vs.vsm.model :as m]
            [vs.vsm.run :as vr]
            [vs.vsm.tactic :as tac]))

;; ── helpers: the short form (§2.6: one vector per constructor, its head the constructor's name; m/term makes the
;;    kernel term)
(defn- lng [i] [:lit [:vlong i]])
(defn- prim [op & args] [:prim op (vec args)])
(defn- run
  "one closed program: `entry` evaluated with the given code table, host oracle and fuel"
  ([entry] (run entry {}))
  ([entry {:keys [code host fuel] :or {code {} host {} fuel 10000}}]
   (vr/run {:prog {:code code :vars {} :entry entry}
            :grant {:caps ["wasi:cli/environment"] :constraints []}
            :host host
            :fuel fuel})))
(defn- allocs [r] (reduce + (get-in r [:cost :allocs])))
(defn- app* [f & as] (reduce (fn [acc a] [:app acc a]) f as))

;; ── the universe
(deftest the-universe-is-checked
  (let [env (m/env)]
    (doseq [c ["VsM.V" "VsM.B" "VsM.Heap" "VsM.Cost" "VsM.Ev" "VsM.Ans" "VsM.E" "VsM.Es" "VsM.Prog" "VsM.Grant"
               "VsM.eval" "VsM.observe" "VsM.evalClosed" "VsM.answerOf"]]
      (is (some? (k/infer env [:const c []])) c))
    (testing "8 slot kinds and 16 block kinds, in the spec's append-only order"
      (is (= 8 (count (k/ctors env "VsM.V"))))
      (is (= 16 (count (k/ctors env "VsM.B")))))
    (testing "E and Es are one mutual block: the kernel refuses nested inductives"
      (is (= #{"VsM.E" "VsM.Es"} (set (k/mutual-group env "VsM.E")))))
    (is (= 16 (count (get-in (run (lng 0)) [:cost :allocs]))) "one count per vs.memstat class")))

(deftest there-is-no-mode
  ;; one number semantics (PLAN §3a): a program carries no mode, and VsM declares no VsM.Mode
  (let [env (m/env)]
    (is (= ["code" "vars"] (k/fields env "VsM.Prog")))
    (is (thrown? Exception (k/infer env [:const "VsM.Mode" []])))))

;; ── numbers, Clojure's
(deftest a-small-long-add-allocates-nothing
  (let [r (run (prim :add (lng 1) (lng 2)))]
    (is (= :done (:ans r)))
    (is (= 3 (:value r)))
    (is (= 0 (allocs r)))))

(deftest a-long-past-the-box-range-is-charged-one-box
  ;; 65536 is past cbox_i32's permanent wide table [-1024, 65535]: the model charges the box the memo may make
  (let [r (run (prim :add (lng 65535) (lng 1)))]
    (is (= 65536 (:value r)))
    (is (= 1 (allocs r))))
  (is (= 0 (allocs (run (prim :add (lng -1025) (lng 1))))) "-1024 is in the table"))

(deftest a-consumed-op-answers-its-long-raw
  ;; E.primRaw, an op in a position the rung consumes (the coordinator's ruling, 2026-12-11 11:05 PM ET, point 3):
  ;; its long result is not boxed. Stored as a slot, the long is boxed there
  (let [r (run [:primRaw :add [(lng 65535) (lng 1)]])]
    (is (= 65536 (:value r)))
    (is (= 0 (allocs r))))
  (is (= 0 (allocs (run [:let1 [:primRaw :add [(lng 65535) (lng 1)]] [:loc 0]]))) "a raw local answered is not boxed")
  (let [r (run (prim :vector [:primRaw :add [(lng 65535) (lng 1)]]))]
    (is (= [65536] (:value r)))
    (is (= 2 (allocs r)) "the vector and its slot's box")))

;; PLAN §3a, op by op: wasm's instruction where there is one, Clojure's where wasm has none
(deftest overflow-wraps
  ;; + is i64.add: it wraps, as Clojure's unchecked-add does, and throws nothing
  (let [r (run (prim :add (lng 9223372036854775807) (lng 1)))]
    (is (= :done (:ans r)))
    (is (= -9223372036854775808 (:value r)))
    (is (nil? (:thrown r))))
  (is (= 9223372036854775807 (:value (run (prim :sub (lng -9223372036854775808) (lng 1))))))
  (is (= 0 (:value (run (prim :mul (lng 4294967296) (lng 4294967296))))) "2^32 · 2^32 wraps to 0"))

(deftest quot-by-zero-throws
  ;; quot is i64.div_s; its divide-by-zero trap surfaces as Clojure's exception
  (let [r (run (prim :quot (lng 7) (lng 0)))]
    (is (= :done (:ans r)))
    (is (str/includes? (str (:thrown r)) "ArithmeticException")))
  (is (= -3 (:value (run (prim :quot (lng -7) (lng 2))))) "truncates toward zero")
  (is (= -1 (:value (run (prim :rem (lng -7) (lng 2))))) "rem takes the dividend's sign"))

(deftest long-division-is-a-ratio
  ;; wasm has no rational division: Clojure's answer
  (let [r (run (prim :div (lng 1) (lng 2)))]
    (is (= (/ 1 2) (:value r)) "a Ratio, never 0.5")
    (is (pos? (allocs r)) "a Ratio is a block (bexact)"))
  (is (= 2 (:value (run (prim :div (lng 4) (lng 2))))) "an exact division is a long"))

(deftest long-division-charges-n-div
  ;; program_runtime.vs n_div and numtower.vs rat_make, block by block (VsM.divLongs): the measured class-4 counts of
  ;; `/` over two longs, the Ratio included (2026-12-12, vs.memstat/lap! through vs.vsm.observe)
  (doseq [[i j n] [[7 2 19] [1 -1025 19] [-1 -1024 18] [2 65535 22] [7 65536 26]
                   [-9223372036854775808 -7 21] [65536 -9223372036854775808 19]]]
    (let [r (run (prim :div (lng i) (lng j)))]
      (is (= (/ i j) (:value r)))
      (is (= n (nth (get-in r [:cost :allocs]) 4)) (str "(/ " i " " j ")")))))

(deftest the-rung-casts
  ;; vs.vsm.translate/frame's casts (VsM.evCast): 1 THE BIT DOOR, 2 the guard's INT32 test, 3 the rung's boxing
  (is (= 0 (allocs (run [:cast 1 (lng -7)]))) "an i32 operand passes the door free")
  (let [r (run [:cast 1 (lng 2147483648)])]
    (is (= 2147483648 (:value r)) "the door hands the operand on")
    (is (= 1 (allocs r)) "past i32, num-bnot's answer is boxed"))
  (is (true? (:value (run [:cast 2 (lng 2147483647)]))))
  (is (false? (:value (run [:cast 2 (lng 2147483648)]))))
  (is (true? (:value (run [:cast 2 (prim :add (lng 65535) (lng 1))]))) "a boxed long in i32 range passes")
  (is (= 0 (allocs (run [:cast 3 (lng 65535)]))))
  (is (= 1 (allocs (run [:cast 3 (lng 65536)]))) "box-i32")
  (is (= 2 (allocs (run [:cast 3 (lng 2147483648)]))) "rt-lng-bits: hi 0 is permanent, lo -2^31 is boxed, then the long")
  (is (= 2 (allocs (run [:cast 3 (lng 1420469498205)]))) "hi 330 is permanent, lo -1164676771 is boxed")
  (is (= 3 (allocs (run [:cast 3 (lng 1152921504606946975)]))) "2^60 + 99999: hi 2^28 and lo 99999 both boxed")
  (is (= 2 (allocs (run [:cast 3 (lng 9007199254740992)]))) "2^53: hi 2^21 boxed, lo 0 permanent"))

(deftest promoting-add-is-a-bigint
  ;; +' is Clojure's: it promotes past the long range instead of wrapping
  (let [r (run (prim :add-promoting (lng 9223372036854775807) (lng 1)))]
    (is (= :done (:ans r)))
    (is (= "9223372036854775808" (str (:value r))))
    (is (pos? (allocs r)) "a BigInt is a block (bexact)")))

(deftest shifts-take-the-count-mod-64
  (is (= 2 (:value (run (prim :bit-shift-left (lng 1) (lng 65))))) "i64.shl: 65 mod 64 is 1"))

(deftest double-to-long-saturates
  ;; i64.trunc_sat_f64_s, as Java's (long) cast
  (let [big (prim :mul (prim :double (lng 9223372036854775807)) (prim :double (lng 4)))]
    (is (= 9223372036854775807 (:value (run (prim :long big)))))))

(deftest equality-across-categories-is-false
  ;; = is Clojure's: false across categories; == is the numeric compare
  (is (false? (:value (run (prim :equals (lng 1) (prim :double (lng 1)))))))
  (is (true? (:value (run (prim :num-equals (lng 1) (prim :double (lng 1))))))))

;; ── the tally: scopes, holds, drops, the toss
(def let-count-code
  ;; code 0: (fn [] (let [v [1 2]] (count v)))
  {0 [:let1 (prim :vector (lng 1) (lng 2)) (prim :count [:loc 0])]})
(def return-vec-code
  ;; code 0: (fn [] [100000 200000])
  {0 (prim :vector (lng 100000) (lng 200000))})

(deftest a-dropped-literal-is-freed-at-its-scopes-toss
  ;; Rewritten at step 4 (2026-12-11). The skeleton asked that every block of the run be freed, (= allocs frees) and
  ;; (= 0 live). The fn value the entry applies is a block too (closures.vs clo_new: 24 B and 4 B a capture), built
  ;; with no scope open, so the run keeps it (RUN-KEPT) and no toss frees it. What the body allocated is the run's
  ;; count less that of the same call with a body that allocates nothing.
  (let [base (run [:app [:lam 0 0 []] []] {:code {0 (lng 2)}})
        r (run [:app [:lam 0 0 []] []] {:code let-count-code})
        c (:cost r)
        body-allocs (- (allocs r) (allocs base))]
    (is (= 2 (:value r)))
    (is (= 1 (allocs base)) "the fn value alone: one block, the run's")
    (is (= 0 (:scopes (:cost base))) "a body that logs nothing materializes no scope")
    (is (pos? body-allocs))
    (is (= body-allocs (:frees c)) "everything the body allocated and did not return is freed at the toss")
    (is (= (:live (:cost base)) (:live c)) "nothing of the body's is left live")
    (is (= (:holds c) (:drops c)) "the holds the body placed are all dropped")
    (is (<= 1 (:scopes c)) "the fn body's scope materialized: it logged a block")))

(deftest a-returned-literal-survives-the-toss
  (let [r (run [:app [:lam 0 0 []] []] {:code return-vec-code})
        c (:cost r)]
    (is (= [100000 200000] (:value r)))
    (is (= 0 (:frees c)) "the vector and its element boxes are the result's")
    (is (= (allocs r) (:live c)))
    (is (<= (:live c) (:peak c)))))

;; ── stuck, and the answers that are no claim
(deftest a-type-error-is-stuck-not-done
  (let [r (run (prim :add [:lit [:vkw "a"]] (lng 1)))]
    (is (= :stuck (:ans r)))
    (is (not (str/blank? (:class r))) "the class VS throws, which the differential check compares")))

(deftest nil-in-arithmetic-is-a-null-pointer
  ;; the first argument that is no number decides: nil is NullPointerException, as VS throws (MEASURED 2026-12-17:
  ;; vs.reader/vs-token-end? on nil, its (< b 0)); a keyword stays ClassCastException
  (is (= {:ans :stuck :class "NullPointerException"}
         (select-keys (run (prim :lt [:lit [:vnil]] (lng 0))) [:ans :class])))
  (is (= "NullPointerException" (:class (run (prim :add (lng 1) [:lit [:vnil]])))))
  (is (= "NullPointerException" (:class (run (prim :inc [:lit [:vnil]])))))
  (is (= "ClassCastException" (:class (run (prim :add [:lit [:vkw "a"]] [:lit [:vnil]])))))
  (is (= "NullPointerException" (:class (run (prim :add [:lit [:vnil]] [:lit [:vkw "a"]]))))))

(deftest unmodelled-is-noclaim-never-done
  (let [r (run (prim :spawn (lng 0)))]
    (is (= :noclaim (:ans r)))
    (is (not (str/blank? (:why r))))
    (is (nil? (:value r)))))

(deftest out-of-fuel-is-timeout
  (let [r (run [:loop1 [] [:recur1 []]] {:fuel 50})]
    (is (= :timeout (:ans r)))
    (is (nil? (:value r)))))

;; ── host calls are trace events (theorem 5's)
(deftest a-host-call-is-a-trace-event
  (let [call [:host "wasi:cli/environment" "get-environment" []]
        r (run call {:host {"wasi:cli/environment/get-environment" []}})]
    (is (= :done (:ans r)))
    (is (= [] (:value r)))
    (is (some #(and (= :host (:ev %)) (= "wasi:cli/environment" (:cap %)) (= "get-environment" (:op %)))
              (:trace r))))
  (testing "an oracle with no answer is no claim, and the event is still in the trace"
    (let [r (run [:host "wasi:cli/environment" "get-environment" []] {:host {}})]
      (is (= :noclaim (:ans r)))
      (is (some #(= :host (:ev %)) (:trace r))))))

;; ── maps: a key's hash is the kernel's (§2.3 Maps)
(defn- nat-list [xs]
  (reduce (fn [acc x] (app* [:const "List.cons" [[:zero]]] [:const "Nat" []] [:nat x] acc))
          (app* [:const "List.nil" [[:zero]]] [:const "Nat" []]) (reverse xs)))
(defn- list-items [l] (loop [l l acc []] (if (= 0 (nth l 0)) acc (recur (nth l 2) (conj acc (long (nth l 1)))))))
(defn- kernel-hash
  "the 16 bytes kmap.vs's xxh3_128 writes for the keyword key [1] \":\" text, read back from a string they overwrite"
  [text]
  (let [k (vs.core/rt-bytes (vs.core/rt-byte 1) (str ":" text))
        o (loop [s (vs.core/rt-byte 0) i 1] (if (< i 16) (recur (vs.core/rt-bytes s (vs.core/rt-byte 0)) (inc i)) s))]
    (vs.core/rt-xxh3-128! (vs.core/rt-blob-off k) (+ 2 (count text)) (vs.core/rt-blob-off o))
    (let [b (binary o)] (mapv (fn [i] (vs.core/rt-bin-ubyte b i)) (range 16)))))
(deftest a-keys-hash-is-the-kernels
  ;; VsM.xxh128 over a keyword's canonical bytes against the kernel's own xxh3_128 (program_runtime.vs rt-xxh3-128!):
  ;; the three paths a key of 1 to 16 bytes takes (len1to3, len4to8, len9to16)
  (doseq [text ["a" "k" "ab" "abcde" "abcdef" "ns/name" "abcdefghijklm" "abcdefghijklmn"]]
    (let [r (vr/value (app* [:const "VsM.xxh128" []] (nat-list (into [1 58] (map int text)))))]
      (is (= 1 (nth r 0)) text)
      (is (= (kernel-hash text) (list-items (nth r 1))) text))))

;; ── the runner and the kernel compute the same answer
(deftest the-kernel-agrees-with-the-runner
  (let [e (prim :add (lng 1) (lng 2))
        env (m/env)
        ;; Rewritten at step 4 (2026-12-11): the skeleton wrote Option.{1} VsM.D. Option.{u} takes a Type u and
        ;; VsM.D is a Type (Type 0), so it is Option.{0} VsM.D; that type is itself a Type, Sort 1, so the Eq is Eq.{1}.
        ;; The NEGATIVE assertion below pins that the kernel refuses the skeleton's type.
        zero [:zero]
        one [:succ [:zero]]
        lhs (app* [:const "VsM.answerOf" []] (app* [:const "VsM.evalClosed" []] [:nat 100] (m/term e)))
        rhs (app* [:const "Option.some" [zero]] [:const "VsM.D" []] (m/datum 3))
        stmt (app* [:const "Eq" [one]] (app* [:const "Option" [zero]] [:const "VsM.D" []]) lhs rhs)
        r (tac/prove env "u6.kernel_add_one_two" stmt '[(rfl)])]
    (is (= 3 (:value (run e))))
    (is (thrown? Exception (k/infer env (app* [:const "Option" [one]] [:const "VsM.D" []])))
        "NEGATIVE: Option.{1} VsM.D is no type, VsM.D is a Type and not a Type 1")
    (is (nil? (:error r)) (pr-str (:error r)))
    (is (empty? (k/axioms-of (:env r) "u6.kernel_add_one_two")) "proved by conversion, no axiom")))
