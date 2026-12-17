(ns vs.vsm.model
  "vs.vsm.model — VsM, the formal model of VS (docs/type-system/U6-vsm-model.md §2.3): the universe of values, the
   heap with THE TALLY's counts and scopes (docs/memory-model.md §THE TALLY), the cost vector, the trace, the syntax
   VsM.E, and the evaluator VsM.eval — all of it surface declarations (vs.vsm.surface) checked by vs.vsm.kernel.

   One number semantics, PLAN §3a's: + - * on longs wrap (i64), quot and rem truncate, `/` of two longs that does not
   divide is a Ratio, the promoting ops answer a BigInt past the long range, doubles are IEEE 754 binary64 computed on
   their bit patterns. There is no mode and no marker in any rule.

   The evaluator is structural on its fuel. VsM.ev at fuel n+1 is VsM.step over the evaluator at fuel n, threading
   the state VsM.S (heap, cost, trace: the newest event first) and answering a VsM.Res; VsM.eval runs it from an empty
   cost and trace and answers the spec's VsM.Ans. An op of VsM.Op with no rule yet answers `noclaim` with its own
   name, never a value (`ruled-ops` lists the ones that have a rule).

   env    the checked environment (built once): the prelude, then `decls` in order
   term   the short form (§2.6: one vector per constructor, its head the constructor's name) as a kernel term
   datum  a VS value as a kernel term of type VsM.D"
  (:require [clojure.string :as str]
            [vs.vsm.kernel :as k]
            [vs.vsm.prelude :as pre]
            [vs.vsm.surface :as surf]))

;; ── the op list (§2.3 \"The op list\", frozen 2026-12-11): VsM.Op's constructors, in order, append-only ─────────────────

(def ops
  "[constructor keyword] of each op, in VsM.Op's order"
  [["add" :add] ["sub" :sub] ["mul" :mul] ["inc" :inc] ["dec" :dec] ["neg" :neg] ["quot" :quot] ["rem" :rem]
   ["mod" :mod] ["div" :div] ["addPromoting" :add-promoting] ["subPromoting" :sub-promoting]
   ["mulPromoting" :mul-promoting] ["incPromoting" :inc-promoting] ["decPromoting" :dec-promoting] ["lt" :lt]
   ["le" :le] ["gt" :gt] ["ge" :ge] ["numEquals" :num-equals] ["bitAnd" :bit-and] ["bitOr" :bit-or]
   ["bitXor" :bit-xor] ["bitNot" :bit-not] ["bitAndNot" :bit-and-not] ["bitShiftLeft" :bit-shift-left]
   ["bitShiftRight" :bit-shift-right] ["unsignedBitShiftRight" :unsigned-bit-shift-right] ["long" :long]
   ["double" :double]
   ["equals" :equals] ["identical" :identical?] ["compare" :compare] ["hash" :hash]
   ["nilP" :nil?] ["booleanP" :boolean?] ["numberP" :number?] ["integerP" :integer?] ["doubleP" :double?]
   ["ratioP" :ratio?] ["stringP" :string?] ["charP" :char?] ["keywordP" :keyword?] ["symbolP" :symbol?]
   ["vectorP" :vector?] ["mapP" :map?] ["setP" :set?] ["listP" :list?] ["seqP" :seq?] ["fnP" :fn?]
   ["vector" :vector] ["hashMap" :hash-map] ["hashSet" :hash-set] ["list" :list] ["cons" :cons] ["conj" :conj]
   ["assoc" :assoc] ["dissoc" :dissoc] ["disj" :disj] ["get" :get] ["nth" :nth] ["count" :count]
   ["contains" :contains?] ["find" :find] ["key" :key] ["val" :val] ["first" :first] ["rest" :rest] ["next" :next]
   ["seq" :seq] ["vec" :vec] ["peek" :peek] ["pop" :pop] ["subvec" :subvec] ["keys" :keys] ["vals" :vals]
   ["str" :str] ["subs" :subs] ["name" :name] ["namespace" :namespace] ["keyword" :keyword] ["symbol" :symbol]
   ["char" :char] ["prStr" :pr-str]
   ["atom" :atom] ["deref" :deref] ["reset" :reset] ["swap" :swap] ["compareAndSet" :compare-and-set]
   ["volatile" :volatile] ["vreset" :vreset] ["reduced" :reduced] ["reducedP" :reduced?]
   ["transient" :transient] ["persistent" :persistent] ["conjT" :conj!] ["assocT" :assoc!] ["disjT" :disj!]
   ["apply" :apply] ["lazySeq" :lazy-seq] ["delay" :delay] ["force" :force]
   ["exInfo" :ex-info] ["exData" :ex-data] ["exMessage" :ex-message] ["exCause" :ex-cause]
   ["byteArray" :byte-array] ["alength" :alength] ["aget" :aget] ["aset" :aset]
   ["meta" :meta] ["withMeta" :with-meta]
   ["spawn" :spawn]])

(def op-ctor
  "an op's keyword → its constructor's short name"
  (into {} (map (fn [[c kw]] [kw c]) ops)))

;; ── the base: Bool, Nat, Int and List functions the model is written with ────────────────────────────────────────────
;; Int is the prelude's (Lean's: ofNat n is n, negSucc n is -(n+1)); its arithmetic is defined here, under VsM's names.

(def base-decls
  '[(def VsM.and [a Bool, b Bool] Bool (if a b false))
    (def VsM.or [a Bool, b Bool] Bool (if a true b))
    (def VsM.not [a Bool] Bool (if a false true))
    (def VsM.bxor [a Bool, b Bool] Bool (if a (VsM.not b) b))
    (def VsM.beqB [a Bool, b Bool] Bool (if a b (VsM.not b)))

    (def VsM.lt [a Nat, b Nat] Bool (Nat.ble (Nat.succ a) b))
    (def VsM.max [a Nat, b Nat] Nat (if (Nat.ble a b) b a))
    (defrec VsM.pow2 [] (n Nat) [] Nat (zero 1) ((succ k) (Nat.mul 2 (rec k))))
    ;; the number of binary digits of m (0 for 0); the fuel m is past it
    (defrec VsM.bitLenN [] (fuel Nat) [m Nat] Nat
      (zero 0)
      ((succ k) (if (Nat.beq m 0) 0 (Nat.succ (rec k (Nat.div m 2))))))
    (def VsM.bitLen [m Nat] Nat (VsM.bitLenN m m))
    (defrec VsM.gcdN [] (fuel Nat) [a Nat, b Nat] Nat
      (zero a)
      ((succ k) (if (Nat.beq b 0) a (rec k b (Nat.mod a b)))))
    (def VsM.gcd [a Nat, b Nat] Nat (VsM.gcdN (Nat.succ b) a b))
    ;; the decimal digits of m (1 for 0); the fuel m is past them
    (defrec VsM.decLenN [] (fuel Nat) [m Nat] Nat
      (zero 1)
      ((succ k) (if (VsM.lt m 10) 1 (Nat.succ (rec k (Nat.div m 10))))))
    (def VsM.decLen [m Nat] Nat (VsM.decLenN m m))
    ;; a bit operation on the low n binary digits
    (defrec VsM.bitwise [f (=> Bool Bool Bool)] (n Nat) [a Nat, b Nat] Nat
      (zero 0)
      ((succ k) (Nat.add (if (f (Nat.beq (Nat.mod a 2) 1) (Nat.beq (Nat.mod b 2) 1)) 1 0)
                         (Nat.mul 2 (rec k (Nat.div a 2) (Nat.div b 2))))))

    (def VsM.Int.negOfNat [n Nat] Int (match n (zero (Int.ofNat 0)) ((succ m) (Int.negSucc m))))
    (def VsM.Int.subNatNat [m Nat, n Nat] Int
      (match (Nat.sub n m) (zero (Int.ofNat (Nat.sub m n))) ((succ k) (Int.negSucc k))))
    (def VsM.Int.neg [i Int] Int (match i ((ofNat n) (VsM.Int.negOfNat n)) ((negSucc n) (Int.ofNat (Nat.succ n)))))
    (def VsM.Int.add [a Int, b Int] Int
      (match a
        ((ofNat m) (match b
                     ((ofNat n) (Int.ofNat (Nat.add m n)))
                     ((negSucc n) (VsM.Int.subNatNat m (Nat.succ n)))))
        ((negSucc m) (match b
                       ((ofNat n) (VsM.Int.subNatNat n (Nat.succ m)))
                       ((negSucc n) (Int.negSucc (Nat.succ (Nat.add m n))))))))
    (def VsM.Int.sub [a Int, b Int] Int (VsM.Int.add a (VsM.Int.neg b)))
    (def VsM.Int.mul [a Int, b Int] Int
      (match a
        ((ofNat m) (match b
                     ((ofNat n) (Int.ofNat (Nat.mul m n)))
                     ((negSucc n) (VsM.Int.negOfNat (Nat.mul m (Nat.succ n))))))
        ((negSucc m) (match b
                       ((ofNat n) (VsM.Int.negOfNat (Nat.mul (Nat.succ m) n)))
                       ((negSucc n) (Int.ofNat (Nat.mul (Nat.succ m) (Nat.succ n))))))))
    (def VsM.Int.natAbs [i Int] Nat (match i ((ofNat n) n) ((negSucc n) (Nat.succ n))))
    (def VsM.Int.toNat [i Int] Nat (match i ((ofNat n) n) ((negSucc n) 0)))
    (def VsM.Int.isNeg [i Int] Bool (match i ((ofNat n) false) ((negSucc n) true)))
    (def VsM.Int.lt [a Int, b Int] Bool (VsM.Int.isNeg (VsM.Int.sub a b)))
    (def VsM.Int.eq [a Int, b Int] Bool
      (match a
        ((ofNat m) (match b ((ofNat n) (Nat.beq m n)) ((negSucc n) false)))
        ((negSucc m) (match b ((ofNat n) false) ((negSucc n) (Nat.beq m n))))))
    ;; division truncating toward zero, and its remainder (the dividend's sign): i64.div_s, i64.rem_s
    (def VsM.Int.tdiv [a Int, b Int] Int
      (match a
        ((ofNat m) (match b
                     ((ofNat n) (Int.ofNat (Nat.div m n)))
                     ((negSucc n) (VsM.Int.negOfNat (Nat.div m (Nat.succ n))))))
        ((negSucc m) (match b
                       ((ofNat n) (VsM.Int.negOfNat (Nat.div (Nat.succ m) n)))
                       ((negSucc n) (Int.ofNat (Nat.div (Nat.succ m) (Nat.succ n))))))))
    (def VsM.Int.tmod [a Int, b Int] Int
      (match a
        ((ofNat m) (Int.ofNat (Nat.mod m (VsM.Int.natAbs b))))
        ((negSucc m) (VsM.Int.negOfNat (Nat.mod (Nat.succ m) (VsM.Int.natAbs b))))))
    ;; Clojure's mod: the divisor's sign
    (def VsM.Int.fmod [a Int, b Int] Int
      (if (VsM.or (VsM.Int.eq (VsM.Int.tmod a b) 0) (VsM.beqB (VsM.Int.isNeg (VsM.Int.tmod a b)) (VsM.Int.isNeg b)))
        (VsM.Int.tmod a b)
        (VsM.Int.add (VsM.Int.tmod a b) b)))

    (defrec VsM.append {:levels [u]} [:implicit α (Type u)] (xs (List α)) [ys (List α)] (List α)
      (nil ys)
      ((cons h t) (List.cons h (rec t ys))))
    (defrec VsM.len {:levels [u]} [:implicit α (Type u)] (xs (List α)) [] Nat
      (nil 0)
      ((cons h t) (Nat.succ (rec t))))
    ;; the reverse of xs, then acc
    (defrec VsM.revAppend {:levels [u]} [:implicit α (Type u)] (xs (List α)) [acc (List α)] (List α)
      (nil acc)
      ((cons h t) (rec t (List.cons h acc))))
    (def VsM.rev {:levels [u]} [:implicit α (Type u), xs (List α)] (List α) (VsM.revAppend xs List.nil))
    (defrec VsM.nth {:levels [u]} [:implicit α (Type u)] (xs (List α)) [i Nat] (Option α)
      (nil Option.none)
      ((cons h t) (match i (zero (Option.some h)) ((succ j) (rec t j)))))
    (def VsM.isNil {:levels [u]} [:implicit α (Type u), xs (List α)] Bool (match xs (nil true) ((cons h t) false)))
    (defrec VsM.listEq [] (xs (List Nat)) [ys (List Nat)] Bool
      (nil (VsM.isNil ys))
      ((cons x t) (match ys (nil false) ((cons y u) (VsM.and (Nat.beq x y) (rec t u))))))
    (defrec VsM.zeros [] (n Nat) [] (List Nat) (zero List.nil) ((succ k) (List.cons 0 (rec k))))
    ;; xs with its entry i one more
    (defrec VsM.bump [] (xs (List Nat)) [i Nat] (List Nat)
      (nil List.nil)
      ((cons h t) (match i (zero (List.cons (Nat.succ h) t)) ((succ j) (List.cons h (rec t j))))))
    (defrec VsM.bumps [] (is (List Nat)) [xs (List Nat)] (List Nat)
      (nil xs)
      ((cons i t) (rec t (VsM.bump xs i))))])

;; ── the universe (§2.3). Constructor order is append-only for every inductive ───────────────────────────────────────

(def universe-decls
  (vec
   (concat
    '[;; a SLOT: inline, or a reference. Strings are lists of UTF-16 code units; a double is its 64-bit pattern
      (inductive VsM.V []
        (vnil) (vbool [b Bool]) (vlong [i Int]) (vdouble [bits Nat]) (vchar [c Nat])
        (vkw [s (List Nat)]) (vsym [s (List Nat)]) (vref [l Nat]))

      ;; a BLOCK's content, one constructor per kind. bexact: BigInt 0 · Ratio 1 · BigDecimal 2. bcell: atom 0 ·
      ;; volatile 1 · var 2
      (inductive VsM.B []
        (bstr [s (List Nat)]) (bbin [bytes (List Nat)]) (bbox [v VsM.V])
        (bexact [kind Nat] [n Int] [d Int])
        (bvec [items (List VsM.V)]) (bmap [array Bool] [entries (List (Prod VsM.V VsM.V))])
        (bset [items (List VsM.V)]) (blist [items (List VsM.V)]) (bcons [h VsM.V] [t VsM.V])
        (bentry [k VsM.V] [v VsM.V])
        (blazy [thunk (Option (Prod Nat (List VsM.V)))] [v VsM.V]) (bfn [code Nat] [caps (List VsM.V)])
        (bcell [kind Nat] [v VsM.V])
        (btrans [kind Nat] [live Bool] [items (List VsM.V)]) (bstruct [type (List Nat)] [fields (List VsM.V)])
        (breduced [v VsM.V]))

      (inductive VsM.St [] (live) (queued [epoch Nat]) (freed))
      (structure VsM.Cell [] (blk VsM.B) (cls Nat) (holders Nat) (st VsM.St) (kept Bool))
      ;; an open scope: the blocks it logged, and the blocks it keeps (each keep is one holder)
      (structure VsM.Scope [] (log (List Nat)) (keeps (List Nat)))
      (structure VsM.Heap [] (cells (List (Prod Nat VsM.Cell))) (next Nat) (epoch Nat) (scopes (List VsM.Scope)))
      (structure VsM.Cost [] (ops (List Nat)) (allocs (List Nat)) (holds Nat) (drops Nat) (frees Nat)
                 (live Nat) (peak Nat) (scopes Nat))

      ;; a location-free value: what VsM.observe reads, what a host call carries
      (mutual
       (inductive VsM.D []
         (dnil) (dbool [b Bool]) (dlong [i Int]) (ddouble [bits Nat]) (dchar [c Nat]) (dstr [s (List Nat)])
         (dkw [s (List Nat)]) (dsym [s (List Nat)]) (dlist [xs VsM.Ds]) (dvec [xs VsM.Ds]) (dmap [kvs VsM.Ds])
         (dset [xs VsM.Ds]) (dexact [kind Nat] [n Int] [d Int]))
       (inductive VsM.Ds [] (dsnil) (dscons [d VsM.D] [rest VsM.Ds])))

      (inductive VsM.Ev []
        (alloc [l Nat] [cls Nat]) (hold [l Nat]) (drop [l Nat]) (queue [l Nat] [epoch Nat]) (free [l Nat] [count Nat])
        (scopeOpen [d Nat]) (scopeClose [d Nat]) (casWon [l Nat] [epoch Nat])
        (host [cap (List Nat)] [op (List Nat)] [args VsM.Ds])
        (evalIn [ceiling (List (List Nat))]))
      (inductive VsM.R [] (ok [v VsM.V]) (thrown [v VsM.V]))
      (structure VsM.Out [] (r VsM.R) (heap VsM.Heap) (cost VsM.Cost) (trace (List VsM.Ev)))
      (inductive VsM.Ans []
        (timeout [tr (List VsM.Ev)]) (noclaim [why (List Nat)] [tr (List VsM.Ev)])
        (stuck [cls (List Nat)] [tr (List VsM.Ev)]) (done [o VsM.Out]))]
    [(cons 'inductive (cons 'VsM.Op (cons [] (map (fn [[c _]] (list (symbol c))) ops))))]
    '[;; the syntax: a deep embedding with de Bruijn locals. E and Es are one mutual block
      (mutual
       (inductive VsM.E []
         (lit [v VsM.V]) (loc [i Nat]) (glob [name (List Nat)])
         (let1 [e VsM.E] [body VsM.E]) (if1 [c VsM.E] [t VsM.E] [f VsM.E]) (seq2 [a VsM.E] [b VsM.E])
         (lam [code Nat] [arity Nat] [caps (List Nat)]) (app [f VsM.E] [args VsM.Es]) (prim [op VsM.Op] [args VsM.Es])
         (primRaw [op VsM.Op] [args VsM.Es])
         (loop1 [inits VsM.Es] [body VsM.E]) (recur1 [args VsM.Es])
         (throw1 [e VsM.E]) (try1 [body VsM.E] [handler VsM.E])
         (host [cap (List Nat)] [op (List Nat)] [args VsM.Es]) (evalf [form VsM.E]) (resolve [name VsM.E])
         (cast [t Nat] [e VsM.E]))
       (inductive VsM.Es [] (enil) (econs [e VsM.E] [rest VsM.Es])))

      (structure VsM.Prog [] (code (List (Prod Nat VsM.E))) (vars (List (Prod (List Nat) VsM.V))))
      (inductive VsM.Constraint []
        (pathPrefix [cap (List Nat)] [prefix (List Nat)]) (hostIn [cap (List Nat)] [hosts (List (List Nat))]))
      (structure VsM.Grant [] (caps (List (List Nat))) (constraints (List VsM.Constraint)))
      (structure VsM.Host [] (answer (=> (List Nat) (List Nat) VsM.Ds (Option VsM.D))))
      (structure VsM.Sched [] (weights (List Nat)))

      ;; the evaluator's state, its trace the newest event first, and what one evaluation answers
      (structure VsM.S [] (heap VsM.Heap) (cost VsM.Cost) (trace (List VsM.Ev)))
      (inductive VsM.Res []
        (ok [v VsM.V] [s VsM.S]) (thrown [v VsM.V] [s VsM.S]) (recur [vs (List VsM.V)] [s VsM.S])
        (timeout [s VsM.S]) (noclaim [why (List Nat)] [s VsM.S]) (stuck [cls (List Nat)] [s VsM.S]))
      (inductive VsM.ResL [] (ok [vs (List VsM.V)] [s VsM.S]) (stop [r VsM.Res]))
      (def VsM.EvalFn [] Type (=> (List VsM.V) VsM.E VsM.S VsM.Res))])))

;; ── the heap: cells, counts, scopes, the toss (docs/memory-model.md §THE TALLY) ──────────────────────────────────────

(def heap-decls
  '[(defrec VsM.cellAt [] (cs (List (Prod Nat VsM.Cell))) [l Nat] (Option VsM.Cell)
      (nil Option.none)
      ((cons c t) (match c ((mk k cell) (if (Nat.beq k l) (Option.some cell) (rec t l))))))
    (defrec VsM.setCell [] (cs (List (Prod Nat VsM.Cell))) [l Nat, new VsM.Cell] (List (Prod Nat VsM.Cell))
      (nil List.nil)
      ((cons c t) (match c ((mk k cell) (if (Nat.beq k l)
                                          (List.cons (Prod.mk k new) t)
                                          (List.cons c (rec t l new)))))))
    (def VsM.Heap.cell [H VsM.Heap, l Nat] (Option VsM.Cell) (VsM.cellAt (VsM.Heap.cells H) l))
    (def VsM.Heap.set [H VsM.Heap, l Nat, c VsM.Cell] VsM.Heap
      (match H ((mk cells next epoch scopes) (VsM.Heap.mk (VsM.setCell cells l c) next epoch scopes))))
    (def VsM.Heap.withScopes [H VsM.Heap, scopes (List VsM.Scope)] VsM.Heap
      (match H ((mk cells next epoch old) (VsM.Heap.mk cells next epoch scopes))))
    (def VsM.Heap.empty [] VsM.Heap (VsM.Heap.mk List.nil 0 0 List.nil))
    (def VsM.blkAt [H VsM.Heap, l Nat] (Option VsM.B)
      (match (VsM.Heap.cell H l) (none Option.none) ((some cell) (Option.some (VsM.Cell.blk cell)))))
    (def VsM.Cell.with [c VsM.Cell, n Nat, st VsM.St] VsM.Cell
      (match c ((mk blk cls holders st0 kept) (VsM.Cell.mk blk cls n st kept))))
    (def VsM.Cell.withBlk [c VsM.Cell, b VsM.B] VsM.Cell
      (match c ((mk blk cls holders st kept) (VsM.Cell.mk b cls holders st kept))))
    (def VsM.Cell.keep [c VsM.Cell] VsM.Cell
      (match c ((mk blk cls holders st kept) (VsM.Cell.mk blk cls holders VsM.St.live true))))
    (def VsM.St.isLive [st VsM.St] Bool (match st (live true) ((queued e) false) (freed false)))
    (def VsM.St.isQueued [st VsM.St] Bool (match st (live false) ((queued e) true) (freed false)))

    ;; the allocator's size classes (alloc.vs size_to_class): a block's bytes → its class, 15 past 10,240 B
    (def VsM.sizeClass [n Nat] Nat
      (cond (Nat.ble n 4) 0 (Nat.ble n 8) 1 (Nat.ble n 16) 2 (Nat.ble n 32) 3 (Nat.ble n 64) 4 (Nat.ble n 128) 5
            (Nat.ble n 288) 6 (Nat.ble n 576) 7 (Nat.ble n 832) 8 (Nat.ble n 1088) 9 (Nat.ble n 1600) 10
            (Nat.ble n 2112) 11 (Nat.ble n 3200) 12 (Nat.ble n 4224) 13 (Nat.ble n 10240) 14 :else 15))
    ;; an exact number's text (numtower.vs): a BIGINT its signed decimal, a RATIO `n NUL d`, a BIGDEC its unscaled
    ;; digits NUL its scale
    (def VsM.Int.decLen [i Int] Nat (Nat.add (if (VsM.Int.isNeg i) 1 0) (VsM.decLen (VsM.Int.natAbs i))))
    (def VsM.exactText [kind Nat, n Int, d Int] Nat
      (match kind (zero (VsM.Int.decLen n)) ((succ j) (Nat.add (VsM.Int.decLen n) (Nat.succ (VsM.Int.decLen d))))))
    ;; a block's bytes. A number box is 32 B (program_runtime.vs mk_lng, runtime_box_f64); a closure is 24 B and 4 B a
    ;; capture (closures.vs clo_new). The other kinds are a FIRST READING — a 16 B header and 4 B a slot — NOT
    ;; VERIFIED until the differential pins them (§3 step 6)
    (def VsM.sizeOf [b VsM.B] Nat
      (match b
        ((bstr s) (Nat.add 16 (VsM.len s)))
        ((bbin bytes) (Nat.add 16 (VsM.len bytes)))
        ((bbox v) 32)
        ((bexact kind n d) (Nat.add 24 (VsM.exactText kind n d)))
        ((bvec items) (Nat.add 16 (Nat.mul 4 (VsM.len items))))
        ((bmap array entries) (Nat.add 16 (Nat.mul 8 (VsM.len entries))))
        ((bset items) (Nat.add 16 (Nat.mul 4 (VsM.len items))))
        ((blist items) (Nat.add 16 (Nat.mul 4 (VsM.len items))))
        ((bcons h t) 32)
        ((bentry k v) 32)
        ((blazy thunk v) 32)
        ((bfn code caps) (Nat.add 24 (Nat.mul 4 (VsM.len caps))))
        ((bcell kind v) 32)
        ((btrans kind live items) (Nat.add 16 (Nat.mul 4 (VsM.len items))))
        ((bstruct type fields) (Nat.add 16 (Nat.mul 4 (VsM.len fields))))
        ((breduced v) 32)))
    ;; a block's class: an exact number's is numtower.vs nt_alloc's (64 B or less a class-4 block), every other one's
    ;; its size's
    (def VsM.classOf [b VsM.B] Nat
      (match b
        ((bexact kind n d) (if (Nat.ble (VsM.sizeOf b) 64) 4 (VsM.sizeClass (VsM.sizeOf b))))
        (_ (VsM.sizeClass (VsM.sizeOf b)))))
    ;; the classes a block's build allocates
    (def VsM.layout [b VsM.B] (List Nat) [(VsM.classOf b)])

    (def VsM.Cost.zero [] VsM.Cost (VsM.Cost.mk (VsM.zeros 113) (VsM.zeros 16) 0 0 0 0 0 0))
    (def VsM.Cost.alloc [c VsM.Cost, cls (List Nat)] VsM.Cost
      (match c
        ((mk ops allocs holds drops frees live peak scopes)
         (VsM.Cost.mk ops (VsM.bumps cls allocs) holds drops frees (Nat.add live (VsM.len cls))
                      (VsM.max peak (Nat.add live (VsM.len cls))) scopes))))
    (def VsM.Cost.hold [c VsM.Cost] VsM.Cost
      (match c ((mk ops allocs holds drops frees live peak scopes)
                (VsM.Cost.mk ops allocs (Nat.succ holds) drops frees live peak scopes))))
    (def VsM.Cost.drop [c VsM.Cost] VsM.Cost
      (match c ((mk ops allocs holds drops frees live peak scopes)
                (VsM.Cost.mk ops allocs holds (Nat.succ drops) frees live peak scopes))))
    (def VsM.Cost.free [c VsM.Cost, n Nat] VsM.Cost
      (match c ((mk ops allocs holds drops frees live peak scopes)
                (VsM.Cost.mk ops allocs holds drops (Nat.add frees n) (Nat.sub live n) peak scopes))))
    (def VsM.Cost.scope [c VsM.Cost] VsM.Cost
      (match c ((mk ops allocs holds drops frees live peak scopes)
                (VsM.Cost.mk ops allocs holds drops frees live peak (Nat.succ scopes)))))
    (def VsM.Cost.op [c VsM.Cost, i Nat] VsM.Cost
      (match c ((mk ops allocs holds drops frees live peak scopes)
                (VsM.Cost.mk (VsM.bump ops i) allocs holds drops frees live peak scopes))))

    (def VsM.S.emit [s VsM.S, e VsM.Ev] VsM.S (match s ((mk H c tr) (VsM.S.mk H c (List.cons e tr)))))
    (def VsM.S.withHeap [s VsM.S, H VsM.Heap] VsM.S (match s ((mk H0 c tr) (VsM.S.mk H c tr))))

    ;; an allocation is logged by the innermost scope; with no scope open the run keeps it (RUN-KEPT)
    (def VsM.logAlloc [scopes (List VsM.Scope), l Nat] (List VsM.Scope)
      (match scopes
        (nil List.nil)
        ((cons sc rest) (List.cons (VsM.Scope.mk (List.cons l (VsM.Scope.log sc)) (VsM.Scope.keeps sc)) rest))))
    (def VsM.alloc [s VsM.S, b VsM.B] (Prod Nat VsM.S)
      (match s
        ((mk H c tr)
         (match H
           ((mk cells next epoch scopes)
            (Prod.mk next
                     (VsM.S.mk (VsM.Heap.mk (List.cons (Prod.mk next (VsM.Cell.mk b (VsM.classOf b) 0 VsM.St.live
                                                                                  (VsM.isNil scopes)))
                                                       cells)
                                            (Nat.succ next) epoch (VsM.logAlloc scopes next))
                               (VsM.Cost.alloc c (VsM.layout b))
                               (List.cons (VsM.Ev.alloc next (VsM.classOf b)) tr))))))))

    ;; an allocation whose build makes more blocks than the one it answers (a map: its root and the nodes of its trie):
    ;; the cell is that block, of class cls, and every class of the build is charged
    (def VsM.allocL [s VsM.S, b VsM.B, cls Nat, layout (List Nat)] (Prod Nat VsM.S)
      (match s
        ((mk H c tr)
         (match H
           ((mk cells next epoch scopes)
            (Prod.mk next
                     (VsM.S.mk (VsM.Heap.mk (List.cons (Prod.mk next (VsM.Cell.mk b cls 0 VsM.St.live (VsM.isNil scopes)))
                                                       cells)
                                            (Nat.succ next) epoch (VsM.logAlloc scopes next))
                               (VsM.Cost.alloc c layout)
                               (List.cons (VsM.Ev.alloc next cls) tr))))))))

    ;; a holder more: the writer holds what it stores. A queued block taken back is live again
    (def VsM.hold [s VsM.S, l Nat] VsM.S
      (match s
        ((mk H c tr)
         (match (VsM.Heap.cell H l)
           (none s)
           ((some cell)
            (VsM.S.mk (VsM.Heap.set H l (VsM.Cell.with cell (Nat.succ (VsM.Cell.holders cell)) VsM.St.live))
                      (VsM.Cost.hold c)
                      (List.cons (VsM.Ev.hold l) tr)))))))
    ;; a holder less: the writer drops what it lets go. A count reaching zero only QUEUES the block, at the epoch
    (def VsM.drop [s VsM.S, l Nat] VsM.S
      (match s
        ((mk H c tr)
         (match (VsM.Heap.cell H l)
           (none s)
           ((some cell)
            (match (VsM.Cell.holders cell)
              (zero s)
              ((succ n)
               (if (VsM.and (Nat.beq n 0) (VsM.not (VsM.Cell.kept cell)))
                 (VsM.S.mk (VsM.Heap.set H l (VsM.Cell.with cell 0 (VsM.St.queued (VsM.Heap.epoch H))))
                           (VsM.Cost.drop c)
                           (List.cons (VsM.Ev.queue l (VsM.Heap.epoch H)) (List.cons (VsM.Ev.drop l) tr)))
                 (VsM.S.mk (VsM.Heap.set H l (VsM.Cell.with cell n (VsM.Cell.st cell)))
                           (VsM.Cost.drop c)
                           (List.cons (VsM.Ev.drop l) tr))))))))))
    (defrec VsM.foldS [f (=> VsM.S Nat VsM.S)] (ls (List Nat)) [s VsM.S] VsM.S
      (nil s)
      ((cons l t) (rec t (f s l))))
    (def VsM.holdAll [s VsM.S, ls (List Nat)] VsM.S (VsM.foldS VsM.hold ls s))
    (def VsM.dropAll [s VsM.S, ls (List Nat)] VsM.S (VsM.foldS VsM.drop ls s))

    ;; the references a block's slots hold
    (def VsM.refOf [v VsM.V] (List Nat) (match v ((vref l) [l]) (_ List.nil)))
    (defrec VsM.refsOf [] (vs (List VsM.V)) [] (List Nat)
      (nil List.nil)
      ((cons v t) (VsM.append (VsM.refOf v) (rec t))))
    (defrec VsM.refsOfPairs [] (ps (List (Prod VsM.V VsM.V))) [] (List Nat)
      (nil List.nil)
      ((cons p t) (match p ((mk a b) (VsM.append (VsM.refOf a) (VsM.append (VsM.refOf b) (rec t)))))))
    (def VsM.thunkRefs [t (Option (Prod Nat (List VsM.V)))] (List Nat)
      (match t (none List.nil) ((some p) (match p ((mk code caps) (VsM.refsOf caps))))))
    (def VsM.children [b VsM.B] (List Nat)
      (match b
        ((bstr s) List.nil)
        ((bbin bytes) List.nil)
        ((bbox v) (VsM.refOf v))
        ((bexact kind n d) List.nil)
        ((bvec items) (VsM.refsOf items))
        ((bmap array entries) (VsM.refsOfPairs entries))
        ((bset items) (VsM.refsOf items))
        ((blist items) (VsM.refsOf items))
        ((bcons h t) (VsM.append (VsM.refOf h) (VsM.refOf t)))
        ((bentry k v) (VsM.append (VsM.refOf k) (VsM.refOf v)))
        ((blazy thunk v) (VsM.append (VsM.thunkRefs thunk) (VsM.refOf v)))
        ((bfn code caps) (VsM.refsOf caps))
        ((bcell kind v) (VsM.refOf v))
        ((btrans kind live items) (VsM.refsOf items))
        ((bstruct type fields) (VsM.refsOf fields))
        ((breduced v) (VsM.refOf v))))

    ;; the flush: a queued block whose count is still zero is freed — its descriptor reclaimed — and only then are
    ;; its children released; each child that reaches zero is queued, for the next round. The free event carries the
    ;; count the block had when freed (VsM.NoFreeWhileHeld requires it to be 0)
    (def VsM.freeCell [s VsM.S, l Nat] VsM.S
      (match s
        ((mk H c tr)
         (match (VsM.Heap.cell H l)
           (none s)
           ((some cell)
            (VsM.dropAll
             (VsM.S.mk (VsM.Heap.set H l (VsM.Cell.with cell 0 VsM.St.freed))
                       (VsM.Cost.free c (VsM.len (VsM.layout (VsM.Cell.blk cell))))
                       (List.cons (VsM.Ev.free l (VsM.Cell.holders cell)) tr))
             (VsM.children (VsM.Cell.blk cell))))))))
    (defrec VsM.queuedZero [] (cs (List (Prod Nat VsM.Cell))) [] (List Nat)
      (nil List.nil)
      ((cons c t)
       (match c
         ((mk l cell)
          (if (VsM.and (VsM.St.isQueued (VsM.Cell.st cell))
                       (VsM.and (Nat.beq (VsM.Cell.holders cell) 0) (VsM.not (VsM.Cell.kept cell))))
            (List.cons l (rec t))
            (rec t))))))
    (defrec VsM.flush [] (n Nat) [s VsM.S] VsM.S
      (zero s)
      ((succ k) (match (VsM.queuedZero (VsM.Heap.cells (VsM.S.heap s)))
                  (nil s)
                  ((cons l t) (rec k (VsM.foldS VsM.freeCell (List.cons l t) s))))))

    ;; the toss: a logged block no holder took is queued
    (def VsM.queueLogged [s VsM.S, l Nat] VsM.S
      (match s
        ((mk H c tr)
         (match (VsM.Heap.cell H l)
           (none s)
           ((some cell)
            (if (VsM.and (VsM.St.isLive (VsM.Cell.st cell))
                         (VsM.and (Nat.beq (VsM.Cell.holders cell) 0) (VsM.not (VsM.Cell.kept cell))))
              (VsM.S.mk (VsM.Heap.set H l (VsM.Cell.with cell 0 (VsM.St.queued (VsM.Heap.epoch H)))) c
                        (List.cons (VsM.Ev.queue l (VsM.Heap.epoch H)) tr))
              s))))))
    (def VsM.markKept [s VsM.S, l Nat] VsM.S
      (match (VsM.Heap.cell (VsM.S.heap s) l)
        (none s)
        ((some cell) (VsM.S.withHeap s (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.keep cell))))))
    ;; a value kept by the innermost open scope: the scope holds it; with no scope open the run keeps it
    (def VsM.keep [s VsM.S, v VsM.V] VsM.S
      (match v
        ((vref l)
         (match (VsM.Heap.scopes (VsM.S.heap s))
           (nil (VsM.markKept s l))
           ((cons sc rest)
            (VsM.S.withHeap (VsM.hold s l)
                            (VsM.Heap.withScopes (VsM.S.heap (VsM.hold s l))
                                                 (List.cons (VsM.Scope.mk (VsM.Scope.log sc)
                                                                          (List.cons l (VsM.Scope.keeps sc)))
                                                            rest))))))
        (_ s)))
    (defrec VsM.keepAll [] (vs (List VsM.V)) [s VsM.S] VsM.S
      (nil s)
      ((cons v t) (rec t (VsM.keep s v))))
    (def VsM.pushScope [s VsM.S] VsM.S
      (match s
        ((mk H c tr)
         (match H
           ((mk cells next epoch scopes)
            (VsM.S.mk (VsM.Heap.mk cells next epoch (List.cons (VsM.Scope.mk List.nil List.nil) scopes)) c
                      (List.cons (VsM.Ev.scopeOpen (VsM.len scopes)) tr)))))))
    ;; a scope closes with its values: they are kept into the parent, the scope's keeps are dropped, its log is
    ;; released, and the flush frees what no holder took. A scope that logged a block materialized
    (def VsM.closeScopeL [s VsM.S, vs (List VsM.V)] VsM.S
      (match s
        ((mk H c tr)
         (match H
           ((mk cells next epoch scopes)
            (match scopes
              (nil s)
              ((cons sc rest)
               (VsM.flush (Nat.succ next)
                          (VsM.foldS VsM.queueLogged (VsM.Scope.log sc)
                                     (VsM.dropAll
                                      (VsM.keepAll vs
                                                   (VsM.S.mk (VsM.Heap.mk cells next epoch rest)
                                                             (if (VsM.isNil (VsM.Scope.log sc)) c (VsM.Cost.scope c))
                                                             (List.cons (VsM.Ev.scopeClose (VsM.len rest)) tr)))
                                      (VsM.Scope.keeps sc)))))))))))
    (def VsM.closeScope [s VsM.S, v VsM.V] VsM.S (VsM.closeScopeL s [v]))

    ;; a value as a slot of a block: a long past the permanent box range [-1024, 65535] is boxed (cbox_i32's wide
    ;; table, program_runtime.vs); a reference gains a holder
    (def VsM.inBox [i Int] Bool (match i ((ofNat n) (Nat.ble n 65535)) ((negSucc n) (Nat.ble n 1023))))
    (def VsM.slot [s VsM.S, v VsM.V] (Prod VsM.V VsM.S)
      (match v
        ((vlong i) (if (VsM.inBox i)
                     (Prod.mk v s)
                     (match (VsM.alloc s (VsM.B.bbox v)) ((mk l s1) (Prod.mk (VsM.V.vref l) (VsM.hold s1 l))))))
        ((vdouble bits) (match (VsM.alloc s (VsM.B.bbox v)) ((mk l s1) (Prod.mk (VsM.V.vref l) (VsM.hold s1 l)))))
        ((vref l) (Prod.mk v (VsM.hold s l)))
        (_ (Prod.mk v s))))
    (defrec VsM.slots [] (vs (List VsM.V)) [s VsM.S] (Prod (List VsM.V) VsM.S)
      (nil (Prod.mk List.nil s))
      ((cons v t) (match (VsM.slot s v)
                    ((mk v1 s1) (match (rec t s1) ((mk vs1 s2) (Prod.mk (List.cons v1 vs1) s2)))))))

    ;; the run's initial heap: compile data (memory-model.md, RUN-KEPT at creation). Block i is at location i, kept, and
    ;; a reference in a block's slot is one holder of its target. It costs the run nothing and leaves no event
    (defrec VsM.dataCells [] (bs (List VsM.B)) [l Nat] (List (Prod Nat VsM.Cell))
      (nil List.nil)
      ((cons b t) (List.cons (Prod.mk l (VsM.Cell.mk b (VsM.classOf b) 0 VsM.St.live true)) (rec t (Nat.succ l)))))
    (def VsM.heldOnce [H VsM.Heap, l Nat] VsM.Heap
      (match (VsM.Heap.cell H l)
        (none H)
        ((some c) (VsM.Heap.set H l (VsM.Cell.with c (Nat.succ (VsM.Cell.holders c)) (VsM.Cell.st c))))))
    (defrec VsM.heldAll [] (ls (List Nat)) [H VsM.Heap] VsM.Heap
      (nil H)
      ((cons l t) (rec t (VsM.heldOnce H l))))
    (defrec VsM.holdData [] (bs (List VsM.B)) [H VsM.Heap] VsM.Heap
      (nil H)
      ((cons b t) (rec t (VsM.heldAll (VsM.children b) H))))
    (def VsM.Heap.ofData [bs (List VsM.B)] VsM.Heap
      (VsM.holdData bs (VsM.Heap.mk (VsM.dataCells bs 0) (VsM.len bs) 0 List.nil)))

    ;; results
    (def VsM.Res.ofProd [p (Prod VsM.V VsM.S)] VsM.Res (match p ((mk v s) (VsM.Res.ok v s))))
    (def VsM.Res.bind [r VsM.Res, k (=> VsM.V VsM.S VsM.Res)] VsM.Res
      (match r
        ((ok v s) (k v s))
        ((thrown v s) (VsM.Res.thrown v s))
        ((recur vs s) (VsM.Res.recur vs s))
        ((timeout s) (VsM.Res.timeout s))
        ((noclaim why s) (VsM.Res.noclaim why s))
        ((stuck cls s) (VsM.Res.stuck cls s))))
    (def VsM.ResL.bind [r VsM.ResL, k (=> (List VsM.V) VsM.S VsM.Res)] VsM.Res
      (match r ((ok vs s) (k vs s)) ((stop r1) r1)))
    (def VsM.mkBlock [s VsM.S, b VsM.B] (Prod VsM.V VsM.S)
      (match (VsM.alloc s b) ((mk l s1) (Prod.mk (VsM.V.vref l) s1))))
    (def VsM.retBlock [s VsM.S, b VsM.B] VsM.Res (VsM.Res.ofProd (VsM.mkBlock s b)))
    ;; a long as a value: inside the permanent box range it costs nothing, past it one box (an upper bound: the memo
    ;; and the 2^53 cache can only answer without allocating)
    (def VsM.mkLong [s VsM.S, i Int] (Prod VsM.V VsM.S)
      (if (VsM.inBox i) (Prod.mk (VsM.V.vlong i) s) (VsM.mkBlock s (VsM.B.bbox (VsM.V.vlong i)))))
    ;; an op's long result is raw: where it is boxed is the op's position's (VsM.Res.sink, jit_wasm.vs:4001)
    (def VsM.retLong [s VsM.S, i Int] VsM.Res (VsM.Res.ok (VsM.V.vlong i) s))
    ;; an op in a position the rung does not consume (E.prim) is the generic num-* call, which boxes its long result
    ;; past the box range; an op the rung consumes (E.primRaw) answers it raw. The translator reads the positions off
    ;; the syntax (vs.vsm.translate/mark-raw)
    (def VsM.Res.sink [r VsM.Res] VsM.Res
      (match r ((ok v s) (match v ((vlong i) (VsM.Res.ofProd (VsM.mkLong s i))) (_ r))) (_ r)))
    (def VsM.mkDouble [s VsM.S, bits Nat] (Prod VsM.V VsM.S) (VsM.mkBlock s (VsM.B.bbox (VsM.V.vdouble bits))))
    (def VsM.retDouble [s VsM.S, bits Nat] VsM.Res (VsM.Res.ofProd (VsM.mkDouble s bits)))
    (def VsM.retBool [s VsM.S, b Bool] VsM.Res (VsM.Res.ok (VsM.V.vbool b) s))
    ;; an exception an op throws: a struct of its class
    (def VsM.throw [s VsM.S, cls (List Nat)] VsM.Res
      (match (VsM.alloc s (VsM.B.bstruct cls List.nil)) ((mk l s1) (VsM.Res.thrown (VsM.V.vref l) s1))))
    (def VsM.arity [s VsM.S] VsM.Res (VsM.Res.stuck "ArityException" s))
    (def VsM.args1 [vs (List VsM.V), k (=> VsM.V VsM.Res), bad VsM.Res] VsM.Res
      (match vs (nil bad) ((cons a t) (match t (nil (k a)) ((cons b u) bad)))))
    (def VsM.args2 [vs (List VsM.V), k (=> VsM.V VsM.V VsM.Res), bad VsM.Res] VsM.Res
      (match vs
        (nil bad)
        ((cons a t) (match t (nil bad) ((cons b u) (match u (nil (k a b)) ((cons c w) bad)))))))
    (def VsM.args3 [vs (List VsM.V), k (=> VsM.V VsM.V VsM.V VsM.Res), bad VsM.Res] VsM.Res
      (match vs
        (nil bad)
        ((cons a t)
         (match t
           (nil bad)
           ((cons b u) (match u (nil bad) ((cons c w) (match w (nil (k a b c)) ((cons d x) bad)))))))))])

;; ── numbers: PLAN §3a, op by op ──────────────────────────────────────────────────────────────────────────────────────

(def number-decls
  '[;; a long is an Int in [-2^63, 2^63); wrap64 maps an Int into that range mod 2^64
    (def VsM.u64 [i Int] Nat
      (match i
        ((ofNat n) (Nat.mod n 18446744073709551616N))
        ((negSucc n) (Nat.sub 18446744073709551615N (Nat.mod n 18446744073709551616N)))))
    (def VsM.s64 [m Nat] Int
      (if (VsM.lt m 9223372036854775808N) (Int.ofNat m) (Int.negSucc (Nat.sub 18446744073709551615N m))))
    (def VsM.wrap64 [i Int] Int (VsM.s64 (VsM.u64 i)))
    (def VsM.inLong [i Int] Bool
      (match i ((ofNat n) (VsM.lt n 9223372036854775808N)) ((negSucc n) (VsM.lt n 9223372036854775808N))))
    (def VsM.inI32 [i Int] Bool (match i ((ofNat n) (VsM.lt n 2147483648N)) ((negSucc n) (VsM.lt n 2147483648N))))
    (def VsM.and64 [a Int, b Int] Int (VsM.s64 (VsM.bitwise VsM.and 64 (VsM.u64 a) (VsM.u64 b))))
    (def VsM.or64 [a Int, b Int] Int (VsM.s64 (VsM.bitwise VsM.or 64 (VsM.u64 a) (VsM.u64 b))))
    (def VsM.xor64 [a Int, b Int] Int (VsM.s64 (VsM.bitwise VsM.bxor 64 (VsM.u64 a) (VsM.u64 b))))
    (def VsM.not64 [a Int] Int (VsM.s64 (Nat.sub 18446744073709551615N (VsM.u64 a))))
    (def VsM.andNot64 [a Int, b Int] Int (VsM.and64 a (VsM.not64 b)))
    ;; a shift takes its count mod 64
    (def VsM.shl64 [a Int, n Int] Int
      (VsM.s64 (Nat.mod (Nat.mul (VsM.u64 a) (VsM.pow2 (Nat.mod (VsM.u64 n) 64))) 18446744073709551616N)))
    (def VsM.shr64 [a Int, n Int] Int
      (match a
        ((ofNat m) (Int.ofNat (Nat.div m (VsM.pow2 (Nat.mod (VsM.u64 n) 64)))))
        ((negSucc m) (Int.negSucc (Nat.div m (VsM.pow2 (Nat.mod (VsM.u64 n) 64)))))))
    (def VsM.ushr64 [a Int, n Int] Int (VsM.s64 (Nat.div (VsM.u64 a) (VsM.pow2 (Nat.mod (VsM.u64 n) 64)))))

    ;; IEEE 754 binary64 on the bit pattern. A finite double is its sign and m·2^x
    (inductive VsM.F [] (nan) (inf [neg Bool]) (fin [neg Bool] [m Nat] [x Int]))
    (def VsM.F.nanBits [] Nat 9221120237041090560)
    (def VsM.F.signBit [neg Bool] Nat (if neg 9223372036854775808N 0))
    (def VsM.F.infBits [neg Bool] Nat (Nat.add (VsM.F.signBit neg) 9218868437227405312))
    (def VsM.F.isNeg [bits Nat] Bool (Nat.ble 9223372036854775808N bits))
    (def VsM.F.unpack [bits Nat] VsM.F
      (if (Nat.beq (Nat.mod (Nat.div bits 4503599627370496) 2048) 2047)
        (if (Nat.beq (Nat.mod bits 4503599627370496) 0) (VsM.F.inf (VsM.F.isNeg bits)) VsM.F.nan)
        (if (Nat.beq (Nat.mod (Nat.div bits 4503599627370496) 2048) 0)
          (VsM.F.fin (VsM.F.isNeg bits) (Nat.mod bits 4503599627370496) (Int.negSucc 1073))
          (VsM.F.fin (VsM.F.isNeg bits)
                     (Nat.add 4503599627370496 (Nat.mod bits 4503599627370496))
                     (VsM.Int.sub (Int.ofNat (Nat.mod (Nat.div bits 4503599627370496) 2048)) 1075)))))
    ;; m·2^d as a whole number, the nearest, ties to even
    (def VsM.F.scale [m Nat, d Int] Nat
      (match d
        ((ofNat n) (Nat.mul m (VsM.pow2 n)))
        ((negSucc n)
         (if (VsM.or (VsM.lt (VsM.pow2 n) (Nat.mod m (Nat.mul 2 (VsM.pow2 n))))
                     (VsM.and (Nat.beq (Nat.mod m (Nat.mul 2 (VsM.pow2 n))) (VsM.pow2 n))
                              (Nat.beq (Nat.mod (Nat.div m (Nat.mul 2 (VsM.pow2 n))) 2) 1)))
           (Nat.succ (Nat.div m (Nat.mul 2 (VsM.pow2 n))))
           (Nat.div m (Nat.mul 2 (VsM.pow2 n)))))))
    ;; the quantum of the double nearest m·2^x (m > 0): 52 below its leading digit, and no lower than -1074
    (def VsM.F.quantum [m Nat, x Int] Int
      (if (VsM.Int.lt (VsM.Int.add x (Int.ofNat (Nat.sub (VsM.bitLen m) 1))) (Int.negSucc 1021))
        (Int.negSucc 1073)
        (VsM.Int.sub (VsM.Int.add x (Int.ofNat (Nat.sub (VsM.bitLen m) 1))) 52)))
    ;; the magnitude bits of a rounded significand M at quantum q: (q + 1074)·2^52 + M, which carries into the
    ;; exponent by itself; past the largest finite double it is infinity
    (def VsM.F.mag [M Nat, q Int] Nat
      (if (Nat.ble 9218868437227405312
                   (Nat.add (Nat.mul (VsM.Int.toNat (VsM.Int.add q 1074)) 4503599627370496) M))
        9218868437227405312
        (Nat.add (Nat.mul (VsM.Int.toNat (VsM.Int.add q 1074)) 4503599627370496) M)))
    ;; the bits of the double nearest ±m·2^x, round-to-nearest-even
    (def VsM.F.round [neg Bool, m Nat, x Int] Nat
      (if (Nat.beq m 0)
        (VsM.F.signBit neg)
        (Nat.add (VsM.F.signBit neg)
                 (VsM.F.mag (VsM.F.scale m (VsM.Int.sub x (VsM.F.quantum m x))) (VsM.F.quantum m x)))))
    (def VsM.F.ofInt [i Int] Nat (VsM.F.round (VsM.Int.isNeg i) (VsM.Int.natAbs i) 0))
    (def VsM.F.neg [bits Nat] Nat
      (if (VsM.F.isNeg bits) (Nat.sub bits 9223372036854775808N) (Nat.add bits 9223372036854775808N)))
    (def VsM.F.mul [a Nat, b Nat] Nat
      (match (VsM.F.unpack a)
        (nan VsM.F.nanBits)
        ((inf na) (match (VsM.F.unpack b)
                    (nan VsM.F.nanBits)
                    ((inf nb) (VsM.F.infBits (VsM.bxor na nb)))
                    ((fin nb mb xb) (if (Nat.beq mb 0) VsM.F.nanBits (VsM.F.infBits (VsM.bxor na nb))))))
        ((fin na ma xa) (match (VsM.F.unpack b)
                          (nan VsM.F.nanBits)
                          ((inf nb) (if (Nat.beq ma 0) VsM.F.nanBits (VsM.F.infBits (VsM.bxor na nb))))
                          ((fin nb mb xb) (VsM.F.round (VsM.bxor na nb) (Nat.mul ma mb) (VsM.Int.add xa xb)))))))
    ;; two finite doubles added exactly at the lower exponent x, then rounded once
    (def VsM.F.addAt [na Bool, A Nat, nb Bool, B Nat, x Int] Nat
      (if (VsM.beqB na nb)
        (VsM.F.round na (Nat.add A B) x)
        (if (Nat.beq A B)
          0
          (if (VsM.lt B A) (VsM.F.round na (Nat.sub A B) x) (VsM.F.round nb (Nat.sub B A) x)))))
    (def VsM.F.addFin [na Bool, ma Nat, xa Int, nb Bool, mb Nat, xb Int] Nat
      (if (VsM.Int.lt xa xb)
        (VsM.F.addAt na ma nb (Nat.mul mb (VsM.pow2 (VsM.Int.toNat (VsM.Int.sub xb xa)))) xa)
        (VsM.F.addAt na (Nat.mul ma (VsM.pow2 (VsM.Int.toNat (VsM.Int.sub xa xb)))) nb mb xb)))
    (def VsM.F.add [a Nat, b Nat] Nat
      (match (VsM.F.unpack a)
        (nan VsM.F.nanBits)
        ((inf na) (match (VsM.F.unpack b)
                    (nan VsM.F.nanBits)
                    ((inf nb) (if (VsM.beqB na nb) (VsM.F.infBits na) VsM.F.nanBits))
                    ((fin nb mb xb) (VsM.F.infBits na))))
        ((fin na ma xa) (match (VsM.F.unpack b)
                          (nan VsM.F.nanBits)
                          ((inf nb) (VsM.F.infBits nb))
                          ((fin nb mb xb) (VsM.F.addFin na ma xa nb mb xb))))))
    (def VsM.F.sub [a Nat, b Nat] Nat (VsM.F.add a (VsM.F.neg b)))
    ;; the quotient to 128 digits past the point, its last digit sticky
    (def VsM.F.div [a Nat, b Nat] Nat
      (match (VsM.F.unpack a)
        (nan VsM.F.nanBits)
        ((inf na) (match (VsM.F.unpack b)
                    (nan VsM.F.nanBits)
                    ((inf nb) VsM.F.nanBits)
                    ((fin nb mb xb) (VsM.F.infBits (VsM.bxor na nb)))))
        ((fin na ma xa)
         (match (VsM.F.unpack b)
           (nan VsM.F.nanBits)
           ((inf nb) (VsM.F.signBit (VsM.bxor na nb)))
           ((fin nb mb xb)
            (if (Nat.beq mb 0)
              (if (Nat.beq ma 0) VsM.F.nanBits (VsM.F.infBits (VsM.bxor na nb)))
              (VsM.F.round (VsM.bxor na nb)
                           (Nat.add (Nat.mul 2 (Nat.div (Nat.mul ma 340282366920938463463374607431768211456N) mb))
                                    (if (Nat.beq (Nat.mod (Nat.mul ma 340282366920938463463374607431768211456N) mb) 0) 0 1))
                           (VsM.Int.sub (VsM.Int.sub xa xb) 129))))))))
    ;; i64.trunc_sat_f64_s: toward zero, saturating, NaN gives 0
    (def VsM.F.truncNat [m Nat, x Int] Nat
      (match x
        ((ofNat n) (if (Nat.ble 64 n) (Nat.mul m 18446744073709551616N) (Nat.mul m (VsM.pow2 n))))
        ((negSucc n) (Nat.div m (VsM.pow2 (Nat.succ n))))))
    (def VsM.F.satLong [neg Bool, t Nat] Int
      (if neg
        (if (Nat.ble 9223372036854775808N t) (Int.negSucc 9223372036854775807) (VsM.Int.negOfNat t))
        (if (Nat.ble 9223372036854775808N t) (Int.ofNat 9223372036854775807) (Int.ofNat t))))
    (def VsM.F.toLong [bits Nat] Int
      (match (VsM.F.unpack bits)
        (nan (Int.ofNat 0))
        ((inf neg) (VsM.F.satLong neg 9223372036854775808N))
        ((fin neg m x) (VsM.F.satLong neg (VsM.F.truncNat m x)))))
    ;; the order of two doubles that are not NaN is the order of their keys; -0.0 and 0.0 have one key
    (def VsM.F.isNan [bits Nat] Bool (VsM.lt 9218868437227405312 (Nat.mod bits 9223372036854775808N)))
    (def VsM.F.key [bits Nat] Int
      (if (VsM.F.isNeg bits) (VsM.Int.negOfNat (Nat.sub bits 9223372036854775808N)) (Int.ofNat bits)))

    ;; a value as a number: a long (inline or boxed), a double, a BigInt, a Ratio; anything else is not one
    (inductive VsM.Num [] (long [i Int]) (dbl [bits Nat]) (big [n Int]) (ratio [n Int] [d Int]) (nan))
    (def VsM.numOfB [b VsM.B] VsM.Num
      (match b
        ((bbox v) (match v ((vlong i) (VsM.Num.long i)) ((vdouble bits) (VsM.Num.dbl bits)) (_ VsM.Num.nan)))
        ((bexact kind n d)
         (match kind (zero (VsM.Num.big n)) ((succ j) (match j (zero (VsM.Num.ratio n d)) ((succ i) VsM.Num.nan)))))
        (_ VsM.Num.nan)))
    (def VsM.numOf [H VsM.Heap, v VsM.V] VsM.Num
      (match v
        ((vlong i) (VsM.Num.long i))
        ((vdouble bits) (VsM.Num.dbl bits))
        ((vref l) (match (VsM.blkAt H l) (none VsM.Num.nan) ((some b) (VsM.numOfB b))))
        (_ VsM.Num.nan)))
    (def VsM.Num.isNum [a VsM.Num] Bool (match a (nan false) (_ true)))

    (inductive VsM.Ord [] (lt) (eq) (gt) (un) (nc) (bad))
    (def VsM.Ord.ofInts [a Int, b Int] VsM.Ord
      (if (VsM.Int.lt a b) VsM.Ord.lt (if (VsM.Int.lt b a) VsM.Ord.gt VsM.Ord.eq)))
    (def VsM.Ord.ofDbls [a Nat, b Nat] VsM.Ord
      (if (VsM.or (VsM.F.isNan a) (VsM.F.isNan b)) VsM.Ord.un (VsM.Ord.ofInts (VsM.F.key a) (VsM.F.key b))))
    (def VsM.Ord.isLt [o VsM.Ord] Bool (match o (lt true) (_ false)))
    (def VsM.Ord.isLe [o VsM.Ord] Bool (match o (lt true) (eq true) (_ false)))
    (def VsM.Ord.isGt [o VsM.Ord] Bool (match o (gt true) (_ false)))
    (def VsM.Ord.isGe [o VsM.Ord] Bool (match o (gt true) (eq true) (_ false)))
    (def VsM.Ord.isEq [o VsM.Ord] Bool (match o (eq true) (_ false)))
    ;; the numeric compare: a long against a double is compared as doubles (f64.convert_i64_s)
    (def VsM.Num.ord [a VsM.Num, b VsM.Num] VsM.Ord
      (match a
        ((long i) (match b
                    ((long j) (VsM.Ord.ofInts i j))
                    ((dbl y) (VsM.Ord.ofDbls (VsM.F.ofInt i) y))
                    ((big n) (VsM.Ord.ofInts i n))
                    ((ratio n d) (VsM.Ord.ofInts (VsM.Int.mul i d) n))
                    (nan VsM.Ord.bad)))
        ((dbl x) (match b
                   ((long j) (VsM.Ord.ofDbls x (VsM.F.ofInt j)))
                   ((dbl y) (VsM.Ord.ofDbls x y))
                   ((big n) VsM.Ord.nc)
                   ((ratio n d) VsM.Ord.nc)
                   (nan VsM.Ord.bad)))
        ((big m) (match b
                   ((long j) (VsM.Ord.ofInts m j))
                   ((dbl y) VsM.Ord.nc)
                   ((big n) (VsM.Ord.ofInts m n))
                   ((ratio n d) (VsM.Ord.ofInts (VsM.Int.mul m d) n))
                   (nan VsM.Ord.bad)))
        ((ratio m e) (match b
                       ((long j) (VsM.Ord.ofInts m (VsM.Int.mul j e)))
                       ((dbl y) VsM.Ord.nc)
                       ((big n) (VsM.Ord.ofInts m (VsM.Int.mul n e)))
                       ((ratio n d) (VsM.Ord.ofInts (VsM.Int.mul m d) (VsM.Int.mul n e)))
                       (nan VsM.Ord.bad)))
        (nan VsM.Ord.bad)))
    ;; Clojure's =: false across categories (an integer, a double, a ratio)
    (def VsM.Num.equals [a VsM.Num, b VsM.Num] Bool
      (match a
        ((long i) (match b ((long j) (VsM.Int.eq i j)) ((big n) (VsM.Int.eq i n)) (_ false)))
        ((dbl x) (match b ((dbl y) (VsM.Ord.isEq (VsM.Ord.ofDbls x y))) (_ false)))
        ((big m) (match b ((long j) (VsM.Int.eq m j)) ((big n) (VsM.Int.eq m n)) (_ false)))
        ((ratio m e) (match b ((ratio n d) (VsM.and (VsM.Int.eq m n) (VsM.Int.eq e d))) (_ false)))
        (nan false)))

    ;; exact results
    (def VsM.retBig [s VsM.S, n Int] VsM.Res (VsM.retBlock s (VsM.B.bexact 0 n 1)))
    ;; a promoting op's result: a long while it fits, else a BigInt
    (def VsM.retInt [s VsM.S, n Int] VsM.Res (if (VsM.inLong n) (VsM.retLong s n) (VsM.retBig s n)))
    ;; n/d (d not 0) in lowest terms, the sign on the numerator
    (def VsM.ratNum [n Int, d Int] Int
      (if (VsM.bxor (VsM.Int.isNeg n) (VsM.Int.isNeg d))
        (VsM.Int.negOfNat (Nat.div (VsM.Int.natAbs n) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d))))
        (Int.ofNat (Nat.div (VsM.Int.natAbs n) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d))))))
    (def VsM.ratDen [n Int, d Int] Nat
      (Nat.div (VsM.Int.natAbs d) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d))))
    ;; an exact quotient: a whole one is a BigInt, or a long when `long?` and it fits; else a Ratio
    (def VsM.retRat [s VsM.S, n Int, d Int, long? Bool] VsM.Res
      (if (Nat.beq (VsM.ratDen n d) 1)
        (if (VsM.and long? (VsM.inLong (VsM.ratNum n d))) (VsM.retLong s (VsM.ratNum n d)) (VsM.retBig s (VsM.ratNum n d)))
        (VsM.retBlock s (VsM.B.bexact 1 (VsM.ratNum n d) (Int.ofNat (VsM.ratDen n d))))))

    ;; numtower.vs's staging, block by block, each class 4 (nt_alloc takes a class-4 block for 64 B or less, and a
    ;; long's digits are 20 or fewer). bi_qr on magnitudes a, b: its two staging blocks, dm_divmod's scratch unless
    ;; a < b, and its answer — all but the answer freed before it returns
    (def VsM.qrAllocs [a Nat, b Nat] Nat (if (VsM.lt a b) 3 4))
    (def VsM.qrFrees [a Nat, b Nat] Nat (if (VsM.lt a b) 2 3))
    ;; bi_gcd's loop on a, b: a bi_qr (the remainder) a step until b is 0. The fuel b + 1 is past the steps (b falls)
    (defrec VsM.gcdAllocsN [] (fuel Nat) [a Nat, b Nat] Nat
      (zero 0)
      ((succ k) (if (Nat.beq b 0) 0 (Nat.add (VsM.qrAllocs a b) (rec k b (Nat.mod a b))))))
    (defrec VsM.gcdFreesN [] (fuel Nat) [a Nat, b Nat] Nat
      (zero 0)
      ((succ k) (if (Nat.beq b 0) 0 (Nat.add (VsM.qrFrees a b) (rec k b (Nat.mod a b))))))
    ;; rat_make over n / d (d not 0) but its answer: bi_gcd's bi_abs of each negative and its loop, the bi_qr of each
    ;; by the gcd
    (def VsM.ratMakeAllocs [n Int, d Int] Nat
      (Nat.add (Nat.add (if (VsM.Int.isNeg n) 1 0) (if (VsM.Int.isNeg d) 1 0))
        (Nat.add (VsM.gcdAllocsN (Nat.succ (VsM.Int.natAbs d)) (VsM.Int.natAbs n) (VsM.Int.natAbs d))
          (Nat.add (VsM.qrAllocs (VsM.Int.natAbs n) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d)))
                   (VsM.qrAllocs (VsM.Int.natAbs d) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d)))))))
    (def VsM.ratMakeFrees [n Int, d Int] Nat
      (Nat.add (VsM.gcdFreesN (Nat.succ (VsM.Int.natAbs d)) (VsM.Int.natAbs n) (VsM.Int.natAbs d))
        (Nat.add (VsM.qrFrees (VsM.Int.natAbs n) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d)))
                 (VsM.qrFrees (VsM.Int.natAbs d) (VsM.gcd (VsM.Int.natAbs n) (VsM.Int.natAbs d))))))
    (defrec VsM.reps [] (n Nat) [x Nat] (List Nat) (zero List.nil) ((succ k) (List.cons x (rec k x))))
    ;; n blocks of class cls a kernel routine allocates, f of them freed before it returns: none of them a value
    (def VsM.S.stage [s VsM.S, cls Nat, n Nat, f Nat] VsM.S
      (match s ((mk H c tr) (VsM.S.mk H (VsM.Cost.free (VsM.Cost.alloc c (VsM.reps n cls)) f) tr))))
    (def VsM.isMinL [i Int] Bool (VsM.Int.eq i (Int.negSucc 9223372036854775807N)))
    ;; `/` of two longs as program_runtime.vs n_div runs it: reduced by their i64 gcd, the sign on the numerator — a
    ;; whole quotient a long; else the reduced terms as BIGINTs (bign_of_i64) and rat_make over them, whose answer is
    ;; the RATIO. A MIN operand skips the i64 reduction: rat_make over the operands themselves, a whole answer its
    ;; BigInt, a long when it fits (bi_small; the BigInt is staging then)
    (def VsM.divLongs [s VsM.S, i Int, j Int] VsM.Res
      (if (VsM.or (VsM.isMinL i) (VsM.isMinL j))
        (if (Nat.beq (VsM.ratDen i j) 1)
          (if (VsM.inLong (VsM.ratNum i j))
            (VsM.retLong (VsM.S.stage s 4 (Nat.add 3 (VsM.ratMakeAllocs i j)) (VsM.ratMakeFrees i j)) (VsM.ratNum i j))
            (VsM.retBig (VsM.S.stage s 4 (Nat.add 2 (VsM.ratMakeAllocs i j)) (VsM.ratMakeFrees i j)) (VsM.ratNum i j)))
          (VsM.retBlock (VsM.S.stage s 4 (Nat.add 2 (VsM.ratMakeAllocs i j)) (VsM.ratMakeFrees i j))
                        (VsM.B.bexact 1 (VsM.ratNum i j) (Int.ofNat (VsM.ratDen i j)))))
        (if (Nat.beq (VsM.ratDen i j) 1)
          (VsM.retLong s (VsM.ratNum i j))
          (VsM.retBlock (VsM.S.stage s 4 (Nat.add 2 (VsM.ratMakeAllocs (VsM.ratNum i j) (Int.ofNat (VsM.ratDen i j))))
                                     (VsM.ratMakeFrees (VsM.ratNum i j) (Int.ofNat (VsM.ratDen i j))))
                        (VsM.B.bexact 1 (VsM.ratNum i j) (Int.ofNat (VsM.ratDen i j)))))))

    (inductive VsM.Ar [] (add) (sub) (mul))
    (def VsM.Ar.int [o VsM.Ar, a Int, b Int] Int
      (match o (add (VsM.Int.add a b)) (sub (VsM.Int.sub a b)) (mul (VsM.Int.mul a b))))
    (def VsM.Ar.dbl [o VsM.Ar, a Nat, b Nat] Nat
      (match o (add (VsM.F.add a b)) (sub (VsM.F.sub a b)) (mul (VsM.F.mul a b))))
    ;; the numerator of (n1/d1) o (n2/d2) over d1·d2 — over d1·d2 for + and -, and for *
    (def VsM.Ar.ratN [o VsM.Ar, n1 Int, d1 Int, n2 Int, d2 Int] Int
      (match o
        (add (VsM.Int.add (VsM.Int.mul n1 d2) (VsM.Int.mul n2 d1)))
        (sub (VsM.Int.sub (VsM.Int.mul n1 d2) (VsM.Int.mul n2 d1)))
        (mul (VsM.Int.mul n1 n2))))
    (def VsM.notNum [s VsM.S] VsM.Res (VsM.Res.stuck "ClassCastException" s))
    ;; + - * : i64 on two longs (wrapping; the promoting ops answer the exact result), f64 when either is a double,
    ;; exact when either is a BigInt or a Ratio
    (def VsM.arith [o VsM.Ar, promote Bool, a VsM.Num, b VsM.Num, s VsM.S] VsM.Res
      (match a
        ((long i)
         (match b
           ((long j) (if promote (VsM.retInt s (VsM.Ar.int o i j)) (VsM.retLong s (VsM.wrap64 (VsM.Ar.int o i j)))))
           ((dbl y) (VsM.retDouble s (VsM.Ar.dbl o (VsM.F.ofInt i) y)))
           ((big n) (VsM.retBig s (VsM.Ar.int o i n)))
           ((ratio n d) (VsM.retRat s (VsM.Ar.ratN o i 1 n d) d false))
           (nan (VsM.notNum s))))
        ((dbl x)
         (match b
           ((long j) (VsM.retDouble s (VsM.Ar.dbl o x (VsM.F.ofInt j))))
           ((dbl y) (VsM.retDouble s (VsM.Ar.dbl o x y)))
           ((big n) (VsM.Res.noclaim "exact-to-double" s))
           ((ratio n d) (VsM.Res.noclaim "exact-to-double" s))
           (nan (VsM.notNum s))))
        ((big m)
         (match b
           ((long j) (VsM.retBig s (VsM.Ar.int o m j)))
           ((dbl y) (VsM.Res.noclaim "exact-to-double" s))
           ((big n) (VsM.retBig s (VsM.Ar.int o m n)))
           ((ratio n d) (VsM.retRat s (VsM.Ar.ratN o m 1 n d) d false))
           (nan (VsM.notNum s))))
        ((ratio m e)
         (match b
           ((long j) (VsM.retRat s (VsM.Ar.ratN o m e j 1) e false))
           ((dbl y) (VsM.Res.noclaim "exact-to-double" s))
           ((big n) (VsM.retRat s (VsM.Ar.ratN o m e n 1) e false))
           ((ratio n d) (VsM.retRat s (VsM.Ar.ratN o m e n d) (VsM.Int.mul e d) false))
           (nan (VsM.notNum s))))
        (nan (VsM.notNum s))))
    (def VsM.op.neg [a VsM.Num, s VsM.S] VsM.Res
      (match a
        ((long i) (VsM.retLong s (VsM.wrap64 (VsM.Int.neg i))))
        ((dbl x) (VsM.retDouble s (VsM.F.neg x)))
        ((big n) (VsM.retBig s (VsM.Int.neg n)))
        ((ratio n d) (VsM.retRat s (VsM.Int.neg n) d false))
        (nan (VsM.notNum s))))
    ;; quot rem mod on two longs: i64.div_s / i64.rem_s; a zero divisor throws; -2^63 by -1 wraps to -2^63
    (def VsM.longDiv [f (=> Int Int Int), why (List Nat), a VsM.Num, b VsM.Num, s VsM.S] VsM.Res
      (match a
        ((long i)
         (match b
           ((long j) (if (VsM.Int.eq j 0) (VsM.throw s "ArithmeticException") (VsM.retLong s (VsM.wrap64 (f i j)))))
           (nan (VsM.notNum s))
           (_ (VsM.Res.noclaim why s))))
        (nan (VsM.notNum s))
        (_ (match b (nan (VsM.notNum s)) (_ (VsM.Res.noclaim why s))))))
    ;; `/`: two longs that divide exactly answer a long, else a Ratio; a double when either is one
    (def VsM.op.div [a VsM.Num, b VsM.Num, s VsM.S] VsM.Res
      (match a
        ((long i)
         (match b
           ((long j) (if (VsM.Int.eq j 0) (VsM.throw s "ArithmeticException") (VsM.divLongs s i j)))
           ((dbl y) (VsM.retDouble s (VsM.F.div (VsM.F.ofInt i) y)))
           ((big n) (if (VsM.Int.eq n 0) (VsM.throw s "ArithmeticException") (VsM.retRat s i n false)))
           ((ratio n d) (VsM.retRat s (VsM.Int.mul i d) n false))
           (nan (VsM.notNum s))))
        ((dbl x)
         (match b
           ((long j) (VsM.retDouble s (VsM.F.div x (VsM.F.ofInt j))))
           ((dbl y) (VsM.retDouble s (VsM.F.div x y)))
           ((big n) (VsM.Res.noclaim "exact-to-double" s))
           ((ratio n d) (VsM.Res.noclaim "exact-to-double" s))
           (nan (VsM.notNum s))))
        ((big m)
         (match b
           ((long j) (if (VsM.Int.eq j 0) (VsM.throw s "ArithmeticException") (VsM.retRat s m j false)))
           ((dbl y) (VsM.Res.noclaim "exact-to-double" s))
           ((big n) (if (VsM.Int.eq n 0) (VsM.throw s "ArithmeticException") (VsM.retRat s m n false)))
           ((ratio n d) (VsM.retRat s (VsM.Int.mul m d) n false))
           (nan (VsM.notNum s))))
        ((ratio m e)
         (match b
           ((long j) (if (VsM.Int.eq j 0) (VsM.throw s "ArithmeticException") (VsM.retRat s m (VsM.Int.mul e j) false)))
           ((dbl y) (VsM.Res.noclaim "exact-to-double" s))
           ((big n) (if (VsM.Int.eq n 0) (VsM.throw s "ArithmeticException") (VsM.retRat s m (VsM.Int.mul e n) false)))
           ((ratio n d) (VsM.retRat s (VsM.Int.mul m d) (VsM.Int.mul e n) false))
           (nan (VsM.notNum s))))
        (nan (VsM.notNum s))))
    (def VsM.op.cmp [want (=> VsM.Ord Bool), why (List Nat), a VsM.Num, b VsM.Num, s VsM.S] VsM.Res
      (match (VsM.Num.ord a b)
        (nc (VsM.Res.noclaim why s))
        (bad (VsM.notNum s))
        (_ (VsM.retBool s (want (VsM.Num.ord a b))))))
    ;; long: i64.trunc_sat_f64_s of a double; a long itself
    (def VsM.op.long [a VsM.Num, s VsM.S] VsM.Res
      (match a
        ((long i) (VsM.retLong s i))
        ((dbl x) (VsM.retLong s (VsM.F.toLong x)))
        ((big n) (if (VsM.inLong n) (VsM.retLong s n) (VsM.throw s "IllegalArgumentException")))
        ((ratio n d) (if (VsM.inLong (VsM.Int.tdiv n d))
                       (VsM.retLong s (VsM.Int.tdiv n d))
                       (VsM.throw s "IllegalArgumentException")))
        (nan (VsM.notNum s))))
    ;; double: f64.convert_i64_s of a long; a double itself
    (def VsM.op.double [a VsM.Num, s VsM.S] VsM.Res
      (match a
        ((long i) (VsM.retDouble s (VsM.F.ofInt i)))
        ((dbl x) (VsM.retDouble s x))
        ((big n) (VsM.Res.noclaim "exact-to-double" s))
        ((ratio n d) (VsM.Res.noclaim "exact-to-double" s))
        (nan (VsM.notNum s))))
    ;; a number op's arguments: the first that is no number decides the class, as Clojure's Numbers does — nil is a
    ;; NullPointerException, anything else a ClassCastException (k answers that one, through VsM.notNum). MEASURED
    ;; 2026-12-17 on main f7957e9f391's pair: vs.reader/vs-token-end? on nil, (< b 0), throws NullPointerException
    (def VsM.npe [s VsM.S] VsM.Res (VsM.Res.stuck "NullPointerException" s))
    (def VsM.isVnil [v VsM.V] Bool (match v (vnil true) (_ false)))
    (def VsM.num1 [vs (List VsM.V), s VsM.S, k (=> VsM.Num VsM.S VsM.Res)] VsM.Res
      (VsM.args1 vs
                 (fun [a VsM.V]
                   (if (VsM.Num.isNum (VsM.numOf (VsM.S.heap s) a))
                     (k (VsM.numOf (VsM.S.heap s) a) s)
                     (if (VsM.isVnil a) (VsM.npe s) (k (VsM.numOf (VsM.S.heap s) a) s))))
                 (VsM.arity s)))
    (def VsM.num2 [vs (List VsM.V), s VsM.S, k (=> VsM.Num VsM.Num VsM.S VsM.Res)] VsM.Res
      (VsM.args2 vs
                 (fun [a VsM.V, b VsM.V]
                   (if (VsM.Num.isNum (VsM.numOf (VsM.S.heap s) a))
                     (if (VsM.Num.isNum (VsM.numOf (VsM.S.heap s) b))
                       (k (VsM.numOf (VsM.S.heap s) a) (VsM.numOf (VsM.S.heap s) b) s)
                       (if (VsM.isVnil b) (VsM.npe s) (k (VsM.numOf (VsM.S.heap s) a) (VsM.numOf (VsM.S.heap s) b) s)))
                     (if (VsM.isVnil a) (VsM.npe s) (k (VsM.numOf (VsM.S.heap s) a) (VsM.numOf (VsM.S.heap s) b) s))))
                 (VsM.arity s)))
    ;; the bit operations are i64's, on two longs
    (def VsM.long2 [vs (List VsM.V), s VsM.S, f (=> Int Int Int)] VsM.Res
      (VsM.num2 vs s
                (fun [a VsM.Num, b VsM.Num, s1 VsM.S]
                     (match a
                       ((long i) (match b
                                   ((long j) (VsM.retLong s1 (f i j)))
                                   (_ (VsM.Res.stuck "IllegalArgumentException" s1))))
                       (_ (VsM.Res.stuck "IllegalArgumentException" s1))))))
    (def VsM.long1 [vs (List VsM.V), s VsM.S, f (=> Int Int)] VsM.Res
      (VsM.num1 vs s
                (fun [a VsM.Num, s1 VsM.S]
                     (match a ((long i) (VsM.retLong s1 (f i))) (_ (VsM.Res.stuck "IllegalArgumentException" s1))))))

    ;; ── a map key's hash (§2.3): xxhash.vs xxh3_128 over the key's canonical bytes, its 1-16-byte paths, step for step
    ;; over Nat (u64 words). The constants are the kernel's: its primes (xxhash.vs:65-74) and the xors of the kSecret
    ;; words each path reads (init_secret_body; seed 0): s32 0⊕4 and 8⊕12, s64 16⊕24, 32⊕40 and 48⊕56
    (def VsM.x64 [a Nat, b Nat] Nat (VsM.bitwise VsM.bxor 64 a b))
    (def VsM.mul64 [a Nat, b Nat] Nat (Nat.mod (Nat.mul a b) 18446744073709551616N))
    ;; the high word of the 128-bit product (mul64to128's hi)
    (def VsM.mulHi [a Nat, b Nat] Nat (Nat.div (Nat.mul a b) 18446744073709551616N))
    (def VsM.add64 [a Nat, b Nat] Nat (Nat.mod (Nat.add a b) 18446744073709551616N))
    (def VsM.shrN [a Nat, n Nat] Nat (Nat.div a (VsM.pow2 n)))
    (def VsM.xsh [h Nat, n Nat] Nat (VsM.x64 h (VsM.shrN h n)))
    (def VsM.xxh.av64 [h Nat] Nat
      (VsM.xsh (VsM.mul64 (VsM.xsh (VsM.mul64 (VsM.xsh h 33) 14029467366897019727N) 29) 1609587929392839161) 32))
    (def VsM.xxh.av3 [h Nat] Nat (VsM.xsh (VsM.mul64 (VsM.xsh h 37) 1609587791953885689) 32))
    ;; x's low n bytes in the other order (swap32, swap64)
    (defrec VsM.swapN [] (n Nat) [x Nat, acc Nat] Nat
      (zero acc)
      ((succ k) (rec k (Nat.div x 256) (Nat.add (Nat.mul acc 256) (Nat.mod x 256)))))
    (def VsM.byteOf [xs (List Nat), i Nat] Nat (match (VsM.nth xs i) (none 0) ((some b) b)))
    ;; the little-endian word of the n bytes of xs from i
    (defrec VsM.leN [] (n Nat) [xs (List Nat), i Nat] Nat
      (zero 0)
      ((succ k) (Nat.add (VsM.byteOf xs i) (Nat.mul 256 (rec k xs (Nat.succ i))))))
    ;; x's low n bytes, the most significant first, then acc
    (defrec VsM.beN [] (n Nat) [x Nat, acc (List Nat)] (List Nat)
      (zero acc)
      ((succ k) (rec k (Nat.div x 256) (List.cons (Nat.mod x 256) acc))))
    ;; the hash's 16 bytes as write_be stores them: hi, then lo, each most significant first
    (def VsM.xxh.out [hi Nat, lo Nat] (List Nat) (VsM.append (VsM.beN 8 hi List.nil) (VsM.beN 8 lo List.nil)))
    (def VsM.xxh.len1to3 [xs (List Nat), n Nat] (List Nat)
      (let [cl (Nat.add (Nat.add (Nat.mul (VsM.byteOf xs 0) 65536) (Nat.mul (VsM.byteOf xs (Nat.div n 2)) 16777216))
                        (Nat.add (VsM.byteOf xs (Nat.sub n 1)) (Nat.mul n 256)))
            sw (VsM.swapN 4 cl 0)
            ch (Nat.add (Nat.mod (Nat.mul sw 8192) 4294967296) (Nat.div sw 524288))]
        (VsM.xxh.out (VsM.xxh.av64 (VsM.x64 ch 808198283)) (VsM.xxh.av64 (VsM.x64 cl 2267503259)))))
    (def VsM.xxh.len4to8 [xs (List Nat), n Nat] (List Nat)
      (let [k (VsM.x64 (Nat.add (VsM.leN 4 xs 0) (Nat.mul (VsM.leN 4 xs (Nat.sub n 4)) 4294967296))
                       14190881133394760876N)
            pm (Nat.add 11400714785074694791N (Nat.mul n 4))
            lo0 (VsM.mul64 k pm)
            hi1 (VsM.add64 (VsM.mulHi k pm) (VsM.mul64 lo0 2))
            lo1 (VsM.xsh (VsM.x64 lo0 (VsM.shrN hi1 3)) 35)
            lo2 (VsM.xsh (VsM.mul64 lo1 11507291218515648293N) 28)]
        (VsM.xxh.out (VsM.xxh.av3 hi1) lo2)))
    (def VsM.xxh.len9to16 [xs (List Nat), n Nat] (List Nat)
      (let [il (VsM.leN 8 xs 0)
            ih (VsM.leN 8 xs (Nat.sub n 8))
            a (VsM.x64 (VsM.x64 il ih) 6455697860950631241)
            ml (VsM.add64 (VsM.mul64 a 11400714785074694791N) (Nat.mul (Nat.sub n 1) 18014398509481984))
            ih1 (VsM.x64 ih 13979869743488056664N)
            mh (VsM.add64 (VsM.mulHi a 11400714785074694791N)
                          (VsM.add64 ih1 (Nat.mul (Nat.mod ih1 4294967296) 2246822518)))
            ml1 (VsM.x64 ml (VsM.swapN 8 mh 0))
            hh (VsM.add64 (VsM.mulHi ml1 14029467366897019727N) (VsM.mul64 mh 14029467366897019727N))]
        (VsM.xxh.out (VsM.xxh.av3 hh) (VsM.xxh.av3 (VsM.mul64 ml1 14029467366897019727N)))))
    ;; the hash of 1 to 16 bytes; none past them (the 17-240-byte and long paths have no rule yet)
    (def VsM.xxh128 [xs (List Nat)] (Option (List Nat))
      (cond (Nat.beq (VsM.len xs) 0) Option.none
            (Nat.ble (VsM.len xs) 3) (Option.some (VsM.xxh.len1to3 xs (VsM.len xs)))
            (Nat.ble (VsM.len xs) 8) (Option.some (VsM.xxh.len4to8 xs (VsM.len xs)))
            (Nat.ble (VsM.len xs) 16) (Option.some (VsM.xxh.len9to16 xs (VsM.len xs)))
            :else Option.none))
    ;; a map key's canonical bytes (program_runtime.vs k7tokey): a keyword's [1][":" text] (kw_key → kmap.vs tks), its
    ;; text's UTF-8 its units while every unit is ASCII. Other keys have no rule yet
    (defrec VsM.isAscii [] (xs (List Nat)) [] Bool
      (nil true)
      ((cons x t) (VsM.and (VsM.lt x 128) (rec t))))
    (def VsM.mapKey [k VsM.V] (Option (List Nat))
      (match k
        ((vkw x) (if (VsM.isAscii x) (Option.some (List.cons 1 (List.cons 58 x))) Option.none))
        (_ Option.none)))
    ;; a key's hash and its canonical length
    (def VsM.hamt.keyInfo [k VsM.V] (Option (Prod (List Nat) Nat))
      (match (VsM.mapKey k)
        (none Option.none)
        ((some kb) (match (VsM.xxh128 kb) (none Option.none) ((some h) (Option.some (Prod.mk h (VsM.len kb))))))))
    (defrec VsM.hamt.allKeyed [] (ps (List (Prod VsM.V VsM.V))) [] Bool
      (nil true)
      ((cons p t) (match p ((mk k v) (match (VsM.hamt.keyInfo k) (none false) ((some i) (rec t)))))))
    (defrec VsM.hamt.infos [] (ps (List (Prod VsM.V VsM.V))) [] (List (Prod (List Nat) Nat))
      (nil List.nil)
      ((cons p t) (match p ((mk k v) (match (VsM.hamt.keyInfo k) (none (rec t)) ((some i) (List.cons i (rec t))))))))
    ;; the trie (hamt.vs). A hash's 5-bit slice at shift (mask_hash): from its byte shift/8 and the next, the last byte
    ;; alone from byte 15
    (def VsM.hamt.slice [h (List Nat), shift Nat] Nat
      (Nat.mod (VsM.shrN (if (Nat.ble 15 (Nat.div shift 8))
                             (VsM.byteOf h 15)
                             (Nat.add (VsM.byteOf h (Nat.div shift 8)) (Nat.mul 256 (VsM.byteOf h (Nat.succ (Nat.div shift 8))))))
                         (Nat.mod shift 8))
               32))
    ;; the entries whose slice at shift is j
    (defrec VsM.hamt.inSlot [] (es (List (Prod (List Nat) Nat))) [shift Nat, j Nat] (List (Prod (List Nat) Nat))
      (nil List.nil)
      ((cons e t) (match e ((mk h kl) (if (Nat.beq (VsM.hamt.slice h shift) j) (List.cons e (rec t shift j)) (rec t shift j))))))
    ;; a slot's bytes in its node (node_total_size): one entry inline, its hash (HASH_SIZE 16) and its kv
    ;; [klen:4][key][vlen:4][the value's slot, EXTCID_CORE 64]; two or more a child, its slot (EXTCID_CORE 64)
    (def VsM.hamt.slotBytes [es (List (Prod (List Nat) Nat))] Nat
      (match es
        (nil 0)
        ((cons e t) (match t (nil (match e ((mk h kl) (Nat.add 88 kl)))) ((cons e2 u) 64)))))
    ;; a node's bytes: NODE_CHILDREN_OFF 269 and its 32 slots'
    (defrec VsM.hamt.bytesN [] (n Nat) [es (List (Prod (List Nat) Nat)), shift Nat] Nat
      (zero 269)
      ((succ j) (Nat.add (VsM.hamt.slotBytes (VsM.hamt.inSlot es shift j)) (rec j es shift))))
    (def VsM.hamt.nodeBytes [es (List (Prod (List Nat) Nat)), shift Nat] Nat (VsM.hamt.bytesN 32 es shift))
    ;; the classes of the nodes an assoc writes (hamt.vs node_assoc, its rebuilds and make_two_entry_node's chain): the
    ;; node at each level of the key's path in the NEW map's trie, from the root node down to the one that holds the key
    ;; inline, each of its bytes' class (node_class). The trie of a set of keys is one (an assoc splits a slot only when
    ;; two keys share it). es: the new map's entries. None past a node of 10,240 B (class 15) and at a collision
    ;; bucket (two keys alike past MAX_SHIFT 125)
    (defrec VsM.hamt.pathN [] (fuel Nat) [es (List (Prod (List Nat) Nat)), h (List Nat), shift Nat] (Option (List Nat))
      (zero Option.none)
      ((succ f)
       (if (VsM.lt 10240 (VsM.hamt.nodeBytes es shift))
         Option.none
         (match (VsM.hamt.inSlot es shift (VsM.hamt.slice h shift))
           (nil Option.none)
           ((cons e t)
            (match t
              (nil (Option.some [(VsM.sizeClass (VsM.hamt.nodeBytes es shift))]))
              ((cons e2 u)
               (if (VsM.lt 125 (Nat.add shift 5))
                 Option.none
                 (match (rec f (List.cons e t) h (Nat.add shift 5))
                   (none Option.none)
                   ((some cs) (Option.some (List.cons (VsM.sizeClass (VsM.hamt.nodeBytes es shift)) cs))))))))))))
    (def VsM.hamt.path [es (List (Prod (List Nat) Nat)), h (List Nat)] (Option (List Nat)) (VsM.hamt.pathN 26 es h 0))])

;; ── the other ops with a rule ────────────────────────────────────────────────────────────────────────────────────────

(def op-decls
  '[;; the inline kinds: the same kind and payload; two references: the same block
    (def VsM.scalarEq [a VsM.V, b VsM.V] Bool
      (match a
        (vnil (match b (vnil true) (_ false)))
        ((vbool x) (match b ((vbool y) (VsM.beqB x y)) (_ false)))
        ((vlong i) (match b ((vlong j) (VsM.Int.eq i j)) (_ false)))
        ((vdouble x) (match b ((vdouble y) (VsM.Ord.isEq (VsM.Ord.ofDbls x y))) (_ false)))
        ((vchar x) (match b ((vchar y) (Nat.beq x y)) (_ false)))
        ((vkw x) (match b ((vkw y) (VsM.listEq x y)) (_ false)))
        ((vsym x) (match b ((vsym y) (VsM.listEq x y)) (_ false)))
        ((vref l) (match b ((vref m) (Nat.beq l m)) (_ false)))))
    (def VsM.seqItems [b VsM.B] (Option (List VsM.V))
      (match b ((bvec items) (Option.some items)) ((blist items) (Option.some items)) (_ Option.none)))
    (defrec VsM.allEq [f (=> VsM.V VsM.V (Option Bool))] (xs (List VsM.V)) [ys (List VsM.V)] (Option Bool)
      (nil (Option.some (VsM.isNil ys)))
      ((cons x t)
       (match ys
         (nil (Option.some false))
         ((cons y u) (match (f x y) (none Option.none) ((some e) (if e (rec t u) (Option.some false))))))))
    ;; two blocks: strings by their units, vectors and lists item by item; any other pair is no claim (none)
    (def VsM.equalsB [f (=> VsM.V VsM.V (Option Bool)), bx VsM.B, by VsM.B] (Option Bool)
      (match bx
        ((bstr x) (match by ((bstr y) (Option.some (VsM.listEq x y))) (_ Option.none)))
        (_ (match (VsM.seqItems bx)
             (none Option.none)
             ((some xs) (match (VsM.seqItems by) (none Option.none) ((some ys) (VsM.allEq f xs ys))))))))
    ;; Clojure's = to depth n: none is no claim
    (defrec VsM.equalsN [H VsM.Heap] (n Nat) [a VsM.V, b VsM.V] (Option Bool)
      (zero Option.none)
      ((succ j)
       (if (VsM.or (VsM.Num.isNum (VsM.numOf H a)) (VsM.Num.isNum (VsM.numOf H b)))
         (Option.some (VsM.Num.equals (VsM.numOf H a) (VsM.numOf H b)))
         (match a
           ((vref l)
            (match b
              ((vref m)
               (if (Nat.beq l m)
                 (Option.some true)
                 (match (VsM.blkAt H l)
                   (none Option.none)
                   ((some bx) (match (VsM.blkAt H m) (none Option.none) ((some by) (VsM.equalsB (rec j) bx by)))))))
              (_ (Option.some false))))
           (_ (Option.some (VsM.scalarEq a b)))))))
    (def VsM.op.equals [a VsM.V, b VsM.V, s VsM.S] VsM.Res
      (match (VsM.equalsN (VsM.S.heap s) (Nat.succ (VsM.Heap.next (VsM.S.heap s))) a b)
        (none (VsM.Res.noclaim "equals" s))
        ((some e) (VsM.retBool s e))))

    ;; the kind of a value
    (inductive VsM.K []
      (knil) (kbool) (klong) (kdouble) (kbig) (kratio) (kdec) (kchar) (kkw) (ksym) (kstr) (kbin) (kvec) (kmap)
      (kset) (klist) (kcons) (kentry) (klazy) (kfn) (kcell) (ktrans) (kstruct) (kreduced) (kbad))
    (def VsM.kindOfB [b VsM.B] VsM.K
      (match b
        ((bstr s) VsM.K.kstr)
        ((bbin bytes) VsM.K.kbin)
        ((bbox v) (match v ((vlong i) VsM.K.klong) ((vdouble bits) VsM.K.kdouble) (_ VsM.K.kbad)))
        ((bexact kind n d)
         (match kind (zero VsM.K.kbig) ((succ j) (match j (zero VsM.K.kratio) ((succ i) VsM.K.kdec)))))
        ((bvec items) VsM.K.kvec)
        ((bmap array entries) VsM.K.kmap)
        ((bset items) VsM.K.kset)
        ((blist items) VsM.K.klist)
        ((bcons h t) VsM.K.kcons)
        ((bentry k v) VsM.K.kentry)
        ((blazy thunk v) VsM.K.klazy)
        ((bfn code caps) VsM.K.kfn)
        ((bcell kind v) VsM.K.kcell)
        ((btrans kind live items) VsM.K.ktrans)
        ((bstruct type fields) VsM.K.kstruct)
        ((breduced v) VsM.K.kreduced)))
    (def VsM.kindOf [H VsM.Heap, v VsM.V] VsM.K
      (match v
        (vnil VsM.K.knil)
        ((vbool b) VsM.K.kbool)
        ((vlong i) VsM.K.klong)
        ((vdouble bits) VsM.K.kdouble)
        ((vchar c) VsM.K.kchar)
        ((vkw s) VsM.K.kkw)
        ((vsym s) VsM.K.ksym)
        ((vref l) (match (VsM.blkAt H l) (none VsM.K.kbad) ((some b) (VsM.kindOfB b))))))
    (def VsM.K.isNil [x VsM.K] Bool (match x (knil true) (_ false)))
    (def VsM.K.isBool [x VsM.K] Bool (match x (kbool true) (_ false)))
    (def VsM.K.isNumber [x VsM.K] Bool
      (match x (klong true) (kdouble true) (kbig true) (kratio true) (kdec true) (_ false)))
    (def VsM.K.isInteger [x VsM.K] Bool (match x (klong true) (kbig true) (_ false)))
    (def VsM.K.isDouble [x VsM.K] Bool (match x (kdouble true) (_ false)))
    (def VsM.K.isRatio [x VsM.K] Bool (match x (kratio true) (_ false)))
    (def VsM.K.isString [x VsM.K] Bool (match x (kstr true) (_ false)))
    (def VsM.K.isChar [x VsM.K] Bool (match x (kchar true) (_ false)))
    (def VsM.K.isKeyword [x VsM.K] Bool (match x (kkw true) (_ false)))
    (def VsM.K.isSymbol [x VsM.K] Bool (match x (ksym true) (_ false)))
    (def VsM.K.isVector [x VsM.K] Bool (match x (kvec true) (kentry true) (_ false)))
    (def VsM.K.isMap [x VsM.K] Bool (match x (kmap true) (_ false)))
    (def VsM.K.isSet [x VsM.K] Bool (match x (kset true) (_ false)))
    (def VsM.K.isList [x VsM.K] Bool (match x (klist true) (_ false)))
    (def VsM.K.isSeq [x VsM.K] Bool (match x (klist true) (kcons true) (klazy true) (_ false)))
    (def VsM.K.isFn [x VsM.K] Bool (match x (kfn true) (_ false)))
    (def VsM.K.isReduced [x VsM.K] Bool (match x (kreduced true) (_ false)))
    (def VsM.pred1 [vs (List VsM.V), s VsM.S, f (=> VsM.K Bool)] VsM.Res
      (VsM.args1 vs (fun [a VsM.V] (VsM.retBool s (f (VsM.kindOf (VsM.S.heap s) a)))) (VsM.arity s)))

    ;; collections
    (def VsM.op.vector [vs (List VsM.V), s VsM.S] VsM.Res
      (match (VsM.slots vs s) ((mk vs1 s1) (VsM.retBlock s1 (VsM.B.bvec vs1)))))
    (def VsM.op.list [vs (List VsM.V), s VsM.S] VsM.Res
      (match (VsM.slots vs s) ((mk vs1 s1) (VsM.retBlock s1 (VsM.B.blist vs1)))))
    (def VsM.op.count [a VsM.V, s VsM.S] VsM.Res
      (match a
        (vnil (VsM.retLong s 0))
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((bstr x) (VsM.retLong s (Int.ofNat (VsM.len x))))
              ((bbin bytes) (VsM.retLong s (Int.ofNat (VsM.len bytes))))
              ((bvec items) (VsM.retLong s (Int.ofNat (VsM.len items))))
              ((bmap array entries) (VsM.retLong s (Int.ofNat (VsM.len entries))))
              ((bset items) (VsM.retLong s (Int.ofNat (VsM.len items))))
              ((blist items) (VsM.retLong s (Int.ofNat (VsM.len items))))
              ((bentry k v) (VsM.retLong s 2))
              ((bcons h t) (VsM.Res.noclaim "count" s))
              ((blazy thunk v) (VsM.Res.noclaim "count" s))
              (_ (VsM.Res.stuck "UnsupportedOperationException" s))))))
        (_ (VsM.Res.stuck "UnsupportedOperationException" s))))
    ;; conj onto a vector: a new block of the old items and the new one; every reference gains the new block as a
    ;; holder
    (def VsM.op.conj [a VsM.V, v VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((bvec items)
               (match (VsM.slot (VsM.holdAll s (VsM.refsOf items)) v)
                 ((mk v1 s1) (VsM.retBlock s1 (VsM.B.bvec (VsM.append items [v1]))))))
              ((blist items)
               (match (VsM.slot (VsM.holdAll s (VsM.refsOf items)) v)
                 ((mk v1 s1) (VsM.retBlock s1 (VsM.B.blist (List.cons v1 items))))))
              (_ (VsM.Res.noclaim "conj" s))))))
        (_ (VsM.Res.noclaim "conj" s))))
    ;; a vector's transient (semantics.md §Transients): `transient` answers a builder holding the vector's items,
    ;; `conj!` pushes onto the builder in place (its block rewritten, the same reference answered) and `persistent!`
    ;; answers one new vector of its items. A vector's builder is not marked: after `persistent!` it stays a builder.
    ;; Maps' and sets' transients have no rule yet
    (def VsM.setBlk [s VsM.S, l Nat, b VsM.B] VsM.S
      (match (VsM.Heap.cell (VsM.S.heap s) l)
        (none s)
        ((some cell) (VsM.S.withHeap s (VsM.Heap.set (VsM.S.heap s) l (VsM.Cell.withBlk cell b))))))
    (def VsM.op.transient [a VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((bvec items) (VsM.retBlock (VsM.holdAll s (VsM.refsOf items)) (VsM.B.btrans 0 true items)))
              (_ (VsM.Res.noclaim "transient" s))))))
        (_ (VsM.Res.noclaim "transient" s))))
    (def VsM.op.conjT [a VsM.V, v VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((btrans kind live items)
               (match kind
                 (zero (match (VsM.slot s v)
                         ((mk v1 s1) (VsM.Res.ok a (VsM.setBlk s1 l (VsM.B.btrans 0 live (VsM.append items [v1])))))))
                 ((succ j) (VsM.Res.noclaim "conjT" s))))
              (_ (VsM.Res.noclaim "conjT" s))))))
        (_ (VsM.Res.noclaim "conjT" s))))
    (def VsM.op.persistent [a VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((btrans kind live items)
               (match kind
                 (zero (VsM.retBlock (VsM.holdAll s (VsM.refsOf items)) (VsM.B.bvec items)))
                 ((succ j) (VsM.Res.noclaim "persistent" s))))
              (_ (VsM.Res.noclaim "persistent" s))))))
        (_ (VsM.Res.noclaim "persistent" s))))
    (def VsM.op.nth [a VsM.V, i VsM.V, s VsM.S] VsM.Res
      (match (VsM.numOf (VsM.S.heap s) i)
        ((long n)
         (match a
           ((vref l)
            (match (VsM.blkAt (VsM.S.heap s) l)
              (none (VsM.Res.stuck "dangling" s))
              ((some b)
               (match (VsM.seqItems b)
                 (none (VsM.Res.noclaim "nth" s))
                 ((some items)
                  (if (VsM.Int.isNeg n)
                    (VsM.throw s "IndexOutOfBoundsException")
                    (match (VsM.nth items (VsM.Int.toNat n))
                      (none (VsM.throw s "IndexOutOfBoundsException"))
                      ((some v) (VsM.Res.ok v s)))))))))
           (_ (VsM.Res.noclaim "nth" s))))
        (_ (VsM.Res.stuck "ClassCastException" s))))
    (def VsM.op.first [a VsM.V, s VsM.S] VsM.Res
      (match a
        (vnil (VsM.Res.ok VsM.V.vnil s))
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((bcons h t) (VsM.Res.ok h s))
              (_ (match (VsM.seqItems b)
                   (none (VsM.Res.noclaim "first" s))
                   ((some items) (match items (nil (VsM.Res.ok VsM.V.vnil s)) ((cons v t) (VsM.Res.ok v s))))))))))
        (_ (VsM.Res.stuck "IllegalArgumentException" s))))

    ;; cells. A committed write holds the new version and drops the one it replaced, and advances the epoch
    (def VsM.cellSet [s VsM.S, l Nat, cell VsM.Cell, kind Nat, old VsM.V, v VsM.V] VsM.S
      (match (VsM.slot s v)
        ((mk v1 s1)
         (VsM.dropAll (VsM.S.withHeap s1 (VsM.Heap.set (VsM.S.heap s1) l (VsM.Cell.withBlk cell (VsM.B.bcell kind v1))))
                      (VsM.refOf old)))))
    (def VsM.casWon [s VsM.S, l Nat] VsM.S
      (match s
        ((mk H c tr)
         (match H
           ((mk cells next epoch scopes)
            (VsM.S.mk (VsM.Heap.mk cells next (Nat.succ epoch) scopes) c (List.cons (VsM.Ev.casWon l epoch) tr)))))))
    (def VsM.op.cell [kind Nat, v VsM.V, s VsM.S] VsM.Res
      (match (VsM.slot s v) ((mk v1 s1) (VsM.retBlock s1 (VsM.B.bcell kind v1)))))
    ;; the cell a value names, with its kind and content
    (def VsM.cellOf [H VsM.Heap, a VsM.V] (Option (Prod Nat (Prod Nat VsM.V)))
      (match a
        ((vref l)
         (match (VsM.blkAt H l)
           (none Option.none)
           ((some b) (match b ((bcell kind v) (Option.some (Prod.mk l (Prod.mk kind v)))) (_ Option.none)))))
        (_ Option.none)))
    ;; a deref hands the value out: the scope it is handed out in keeps it
    (def VsM.op.deref [a VsM.V, s VsM.S] VsM.Res
      (match (VsM.cellOf (VsM.S.heap s) a)
        (none (VsM.Res.noclaim "deref" s))
        ((some p) (match p ((mk l kv) (match kv ((mk kind v) (VsM.Res.ok v (VsM.keep s v)))))))))
    (def VsM.op.reset [a VsM.V, v VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.Heap.cell (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some cell)
            (match (VsM.Cell.blk cell)
              ((bcell kind old) (VsM.Res.ok v (VsM.casWon (VsM.cellSet s l cell kind old v) l)))
              (_ (VsM.Res.stuck "ClassCastException" s))))))
        (_ (VsM.Res.stuck "ClassCastException" s))))
    (def VsM.op.cas [a VsM.V, expect VsM.V, v VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.Heap.cell (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some cell)
            (match (VsM.Cell.blk cell)
              ((bcell kind old)
               (if (VsM.scalarEq old expect)
                 (VsM.retBool (VsM.casWon (VsM.cellSet s l cell kind old v) l) true)
                 (VsM.retBool s false)))
              (_ (VsM.Res.stuck "ClassCastException" s))))))
        (_ (VsM.Res.stuck "ClassCastException" s))))
    (def VsM.op.reduced [v VsM.V, s VsM.S] VsM.Res
      (match (VsM.slot s v) ((mk v1 s1) (VsM.retBlock s1 (VsM.B.breduced v1)))))

    ;; maps (§2.3), keyed by keywords. A keyword key is found by its text (eq_raw: a keyword = a keyword by its text)
    (defrec VsM.lookupKw [] (ps (List (Prod VsM.V VsM.V))) [k VsM.V] (Option VsM.V)
      (nil Option.none)
      ((cons p t) (match p ((mk a v) (if (VsM.scalarEq a k) (Option.some v) (rec t k))))))
    ;; `get` of a keyword key in a map: its value, else the default. It allocates nothing: a keyword of at most 2,000
    ;; bytes of text probes through the thread's key scratch (program_runtime.vs pm_hm_get3 → pg_hm_get_kw; MEASURED
    ;; 2026-12-12, probe 14: no class moves). nil and the other keys take the mint path, which has no rule yet
    (def VsM.op.get [a VsM.V, k VsM.V, d VsM.V, s VsM.S] VsM.Res
      (match k
        ((vkw x)
         (if (VsM.lt (VsM.len x) 2000)
           (match a
             ((vref l)
              (match (VsM.blkAt (VsM.S.heap s) l)
                (none (VsM.Res.stuck "dangling" s))
                ((some b)
                 (match b
                   ((bmap array entries)
                    (match (VsM.lookupKw entries k) (none (VsM.Res.ok d s)) ((some v) (VsM.Res.ok v s))))
                   (_ (VsM.Res.noclaim "get" s))))))
             (_ (VsM.Res.noclaim "get" s)))
           (VsM.Res.noclaim "get" s)))
        (_ (VsM.Res.noclaim "get" s))))
    ;; a value as ident_raw (program_runtime.vs:13456) compares it: a box by what it holds. None for a double or an
    ;; exact number, which compare across representations (numv, xnum_eq) and have no rule here
    (def VsM.identView [H VsM.Heap, v VsM.V] (Option VsM.V)
      (match v
        ((vdouble x) Option.none)
        ((vref l) (match (VsM.blkAt H l)
                    (none (Option.some v))
                    ((some b) (match b
                                ((bbox x) (match x ((vdouble y) Option.none) (_ (Option.some x))))
                                ((bexact kind n d) Option.none)
                                (_ (Option.some v))))))
        (_ (Option.some v))))
    ;; ident_raw where the model can tell: nil, booleans, keywords by their text, longs in i32 by value (numv), a block
    ;; by its reference. False for every other pair: an upper bound, the map itself being the cheaper answer, and for
    ;; such a pair the value held and the new one are equal when ident_raw holds (a string's content, a char's bytes)
    (def VsM.identSame [a VsM.V, b VsM.V] Bool
      (match a
        (vnil (VsM.scalarEq a b))
        ((vbool x) (VsM.scalarEq a b))
        ((vkw x) (VsM.scalarEq a b))
        ((vlong i) (VsM.and (VsM.inI32 i) (VsM.scalarEq a b)))
        ((vref l) (VsM.scalarEq a b))
        (_ false)))
    ;; the entries with k's value v, else with (k v) after them (an array map keeps its order of insertion)
    (defrec VsM.putKw [] (ps (List (Prod VsM.V VsM.V))) [k VsM.V, v VsM.V] (List (Prod VsM.V VsM.V))
      (nil [(Prod.mk k v)])
      ((cons p t) (match p ((mk a b) (if (VsM.scalarEq a k) (List.cons (Prod.mk a v) t) (List.cons p (rec t k v)))))))
    ;; the references the new map keeps of the old one's entries: every key, every value but k's
    (defrec VsM.refsBut [] (ps (List (Prod VsM.V VsM.V))) [k VsM.V] (List Nat)
      (nil List.nil)
      ((cons p t) (match p ((mk a b) (if (VsM.scalarEq a k)
                                         (VsM.append (VsM.refOf a) (rec t k))
                                         (VsM.append (VsM.refOf a) (VsM.append (VsM.refOf b) (rec t k))))))))
    ;; passoc's probe of a key of n canonical bytes (program_runtime.vs:25407), every block made and freed in it: the
    ;; key's mint, k7tokey → kw_key → kmap.vs tks — its staging block (km_alloc_sized: class 4 to 64 B) and the leaf
    ;; string_create copies it into (STRING_BYTES_OFF 24 and the bytes); pg_kp (hm_contains_key_off): two class-3
    ;; blocks; a key held, pg_rt_get's (hm_get_off): one class-4 block. MEASURED 2026-12-12, probe 14, beside the
    ;; observer's nil: class 3 three, class 4 one, two when the key is held
    (def VsM.assocProbe [s VsM.S, n Nat, held Bool] VsM.S
      (VsM.S.stage (VsM.S.stage (VsM.S.stage (VsM.S.stage s (if (Nat.ble n 64) 4 (VsM.sizeClass n)) 1 1)
                                              (VsM.sizeClass (Nat.add 24 n)) 1 1)
                                3 2 2)
                   4 (if held 1 0) (if held 1 0)))
    ;; hm_assoc's writes: a new root (alloc_block 7) and the nodes of k's path (VsM.hamt.path). MEASURED 2026-12-12,
    ;; probe 14: class 7 two for a node of at most 3 entries; class 7 and class 8 for 4
    (def VsM.assocPut [s VsM.S, ps (List (Prod VsM.V VsM.V)), k VsM.V] VsM.Res
      (if (VsM.hamt.allKeyed ps)
        (match (VsM.hamt.keyInfo k)
          (none (VsM.Res.noclaim "assoc" s))
          ((some ki)
           (match ki
             ((mk h kl)
              (match (VsM.hamt.path (VsM.hamt.infos ps) h)
                (none (VsM.Res.noclaim "assoc" s))
                ((some cs) (match (VsM.allocL s (VsM.B.bmap (Nat.ble (VsM.len ps) 8) ps) 7 (List.cons 7 cs))
                             ((mk l s1) (VsM.Res.ok (VsM.V.vref l) s1)))))))))
        (VsM.Res.noclaim "assoc" s)))
    (def VsM.assocNew [s VsM.S, entries (List (Prod VsM.V VsM.V)), k VsM.V, v VsM.V] VsM.Res
      (match (VsM.slot (VsM.holdAll s (VsM.refsBut entries k)) v)
        ((mk v1 s1) (VsM.assocPut s1 (VsM.putKw entries k v1) k))))
    ;; `assoc` of a keyword key on a map, as program_runtime.vs passoc runs it: the probe, then the map itself when the
    ;; key holds a value identical to the new one, else a new map, its value stored as a slot (VsM.slot) and every
    ;; reference it keeps gaining it as a holder, as conj's does
    (def VsM.op.assoc [a VsM.V, k VsM.V, v VsM.V, s VsM.S] VsM.Res
      (match a
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((bmap array entries)
               (match (VsM.mapKey k)
                 (none (VsM.Res.noclaim "assoc" s))
                 ((some kb)
                  (match (VsM.lookupKw entries k)
                    (none (VsM.assocNew (VsM.assocProbe s (VsM.len kb) false) entries k v))
                    ((some old)
                     (match (VsM.identView (VsM.S.heap s) old)
                       (none (VsM.Res.noclaim "assoc" s))
                       ((some o)
                        (match (VsM.identView (VsM.S.heap s) v)
                          (none (VsM.Res.noclaim "assoc" s))
                          ((some w)
                           (if (VsM.identSame o w)
                             (VsM.Res.ok a (VsM.assocProbe s (VsM.len kb) true))
                             (VsM.assocNew (VsM.assocProbe s (VsM.len kb) true) entries k v)))))))))))
              (_ (VsM.Res.noclaim "assoc" s))))))
        (_ (VsM.Res.noclaim "assoc" s))))])

;; ── the evaluator ────────────────────────────────────────────────────────────────────────────────────────────────────

(def eval-decls-1
  '[(defrec VsM.codeAt [] (cs (List (Prod Nat VsM.E))) [n Nat] (Option VsM.E)
      (nil Option.none)
      ((cons c t) (match c ((mk k e) (if (Nat.beq k n) (Option.some e) (rec t n))))))
    (defrec VsM.varAt [] (vs (List (Prod (List Nat) VsM.V))) [name (List Nat)] (Option VsM.V)
      (nil Option.none)
      ((cons c t) (match c ((mk k v) (if (VsM.listEq k name) (Option.some v) (rec t name))))))
    (def VsM.truthy [v VsM.V] Bool (match v (vnil false) ((vbool b) b) (_ true)))
    (defrec VsM.lits [] (vs (List VsM.V)) [] VsM.Es
      (nil VsM.Es.enil)
      ((cons v t) (VsM.Es.econs (VsM.E.lit v) (rec t))))
    ;; the arguments, left to right
    (defrec VsM.evArgs [ih VsM.EvalFn, env (List VsM.V)] (es VsM.Es) [s VsM.S] VsM.ResL
      (enil (VsM.ResL.ok List.nil s))
      ((econs e rest)
       (match (ih env e s)
         ((ok v s1) (match (rec rest s1)
                      ((ok vs s2) (VsM.ResL.ok (List.cons v vs) s2))
                      ((stop r) (VsM.ResL.stop r))))
         ((thrown v s1) (VsM.ResL.stop (VsM.Res.thrown v s1)))
         ((recur vs s1) (VsM.ResL.stop (VsM.Res.recur vs s1)))
         ((timeout s1) (VsM.ResL.stop (VsM.Res.timeout s1)))
         ((noclaim why s1) (VsM.ResL.stop (VsM.Res.noclaim why s1)))
         ((stuck cls s1) (VsM.ResL.stop (VsM.Res.stuck cls s1))))))
    ;; a scope closes with the value its form answers, or with the exception it throws
    (def VsM.Res.close [r VsM.Res] VsM.Res
      (match r
        ((ok v s) (VsM.Res.ok v (VsM.closeScope s v)))
        ((thrown v s) (VsM.Res.thrown v (VsM.closeScope s v)))
        ((recur vs s) (VsM.Res.stuck "recur" s))
        ((timeout s) (VsM.Res.timeout s))
        ((noclaim why s) (VsM.Res.noclaim why s))
        ((stuck cls s) (VsM.Res.stuck cls s))))
    ;; the application of a closure: its body in a scope of its own, over its arguments (the last one local 0), then
    ;; what it captured
    (def VsM.apply [p VsM.Prog, ih VsM.EvalFn, f VsM.V, args (List VsM.V), s VsM.S] VsM.Res
      (match f
        ((vref l)
         (match (VsM.blkAt (VsM.S.heap s) l)
           (none (VsM.Res.stuck "dangling" s))
           ((some b)
            (match b
              ((bfn code caps)
               (match (VsM.codeAt (VsM.Prog.code p) code)
                 (none (VsM.Res.stuck "no-code" s))
                 ((some body) (VsM.Res.close (ih (VsM.revAppend args caps) body (VsM.pushScope s))))))
              (_ (VsM.Res.noclaim "invoke" s))))))
        ((vkw k) (VsM.Res.noclaim "invoke" s))
        (_ (VsM.Res.stuck "ClassCastException" s))))
    (defrec VsM.pick [env (List VsM.V)] (is (List Nat)) [] (Option (List VsM.V))
      (nil (Option.some List.nil))
      ((cons i t) (match (VsM.nth env i)
                    (none Option.none)
                    ((some v) (match (rec t) (none Option.none) ((some vs) (Option.some (List.cons v vs))))))))
    (def VsM.evLam [env (List VsM.V), code Nat, caps (List Nat), s VsM.S] VsM.Res
      (match (VsM.pick env caps)
        (none (VsM.Res.stuck "unbound-local" s))
        ((some vs) (match (VsM.slots vs s) ((mk vs1 s1) (VsM.retBlock s1 (VsM.B.bfn code vs1)))))))
    ;; one iteration of a loop in a scope of its own; a recur closes it with the new values and runs the loop again
    ;; over them, one fuel lower
    (def VsM.evLoop [ih VsM.EvalFn, env (List VsM.V), body VsM.E, vs (List VsM.V), s VsM.S] VsM.Res
      (match (ih (VsM.revAppend vs env) body (VsM.pushScope s))
        ((ok v s1) (VsM.Res.ok v (VsM.closeScope s1 v)))
        ((thrown v s1) (VsM.Res.thrown v (VsM.closeScope s1 v)))
        ((recur vs1 s1) (ih env (VsM.E.loop1 (VsM.lits vs1) body) (VsM.closeScopeL s1 vs1)))
        ((timeout s1) (VsM.Res.timeout s1))
        ((noclaim why s1) (VsM.Res.noclaim why s1))
        ((stuck cls s1) (VsM.Res.stuck cls s1))))
    (def VsM.evTry [ih VsM.EvalFn, env (List VsM.V), body VsM.E, handler VsM.E, s VsM.S] VsM.Res
      (match (ih env body s)
        ((ok v s1) (VsM.Res.ok v s1))
        ((thrown v s1) (ih (List.cons v env) handler s1))
        ((recur vs s1) (VsM.Res.recur vs s1))
        ((timeout s1) (VsM.Res.timeout s1))
        ((noclaim why s1) (VsM.Res.noclaim why s1))
        ((stuck cls s1) (VsM.Res.stuck cls s1))))

    ;; deep values: a slot read as a location-free value, to depth n. A fn, a cell or an unrealized lazy seq is none
    (defrec VsM.obsList [f (=> VsM.V (Option VsM.D))] (vs (List VsM.V)) [] (Option VsM.Ds)
      (nil (Option.some VsM.Ds.dsnil))
      ((cons v t) (match (f v)
                    (none Option.none)
                    ((some d) (match (rec t) (none Option.none) ((some ds) (Option.some (VsM.Ds.dscons d ds))))))))
    (defrec VsM.obsPairs [f (=> VsM.V (Option VsM.D))] (ps (List (Prod VsM.V VsM.V))) [] (Option VsM.Ds)
      (nil (Option.some VsM.Ds.dsnil))
      ((cons p t)
       (match p
         ((mk a b)
          (match (f a)
            (none Option.none)
            ((some da)
             (match (f b)
               (none Option.none)
               ((some db)
                (match (rec t)
                  (none Option.none)
                  ((some ds) (Option.some (VsM.Ds.dscons da (VsM.Ds.dscons db ds)))))))))))))
    (def VsM.optD [g (=> VsM.Ds VsM.D), o (Option VsM.Ds)] (Option VsM.D)
      (match o (none Option.none) ((some ds) (Option.some (g ds)))))
    (def VsM.observeB [f (=> VsM.V (Option VsM.D)), b VsM.B] (Option VsM.D)
      (match b
        ((bstr x) (Option.some (VsM.D.dstr x)))
        ((bbox v) (f v))
        ((bexact kind n d) (Option.some (VsM.D.dexact kind n d)))
        ((bvec items) (VsM.optD VsM.D.dvec (VsM.obsList f items)))
        ((bmap array entries) (VsM.optD VsM.D.dmap (VsM.obsPairs f entries)))
        ((bset items) (VsM.optD VsM.D.dset (VsM.obsList f items)))
        ((blist items) (VsM.optD VsM.D.dlist (VsM.obsList f items)))
        ((bentry k v) (VsM.optD VsM.D.dvec (VsM.obsList f [k v])))
        (_ Option.none)))
    (defrec VsM.observeN [H VsM.Heap] (n Nat) [v VsM.V] (Option VsM.D)
      (zero Option.none)
      ((succ j)
       (match v
         (vnil (Option.some VsM.D.dnil))
         ((vbool b) (Option.some (VsM.D.dbool b)))
         ((vlong i) (Option.some (VsM.D.dlong i)))
         ((vdouble bits) (Option.some (VsM.D.ddouble bits)))
         ((vchar c) (Option.some (VsM.D.dchar c)))
         ((vkw x) (Option.some (VsM.D.dkw x)))
         ((vsym x) (Option.some (VsM.D.dsym x)))
         ((vref l) (match (VsM.blkAt H l) (none Option.none) ((some b) (VsM.observeB (rec j) b)))))))
    (def VsM.observe [H VsM.Heap, v VsM.V] (Option VsM.D) (VsM.observeN H (Nat.succ (Nat.succ (VsM.Heap.next H))) v))

    ;; a location-free value made a value of the heap (a host call's answer): a map's entries, key then value
    (defrec VsM.pairsGo [] (vs (List VsM.V)) [pending (Option VsM.V)] (List (Prod VsM.V VsM.V))
      (nil List.nil)
      ((cons v t) (match pending
                    (none (rec t (Option.some v)))
                    ((some a) (List.cons (Prod.mk a v) (rec t (the (Option VsM.V) Option.none)))))))
    (def VsM.pairs [vs (List VsM.V)] (List (Prod VsM.V VsM.V)) (VsM.pairsGo vs Option.none))])

(def eval-decls-2
  '[(defrec-mutual []
      (VsM.inject (d VsM.D) [s VsM.S] (Prod VsM.V VsM.S)
        (dnil (Prod.mk VsM.V.vnil s))
        ((dbool b) (Prod.mk (VsM.V.vbool b) s))
        ((dlong i) (VsM.mkLong s i))
        ((ddouble bits) (VsM.mkDouble s bits))
        ((dchar c) (Prod.mk (VsM.V.vchar c) s))
        ((dstr x) (VsM.mkBlock s (VsM.B.bstr x)))
        ((dkw x) (Prod.mk (VsM.V.vkw x) s))
        ((dsym x) (Prod.mk (VsM.V.vsym x) s))
        ((dlist xs) (match (rec xs s) ((mk vs s1) (VsM.mkBlock s1 (VsM.B.blist vs)))))
        ((dvec xs) (match (rec xs s) ((mk vs s1) (VsM.mkBlock s1 (VsM.B.bvec vs)))))
        ((dmap kvs) (match (rec kvs s) ((mk vs s1) (VsM.mkBlock s1 (VsM.B.bmap true (VsM.pairs vs))))))
        ((dset xs) (match (rec xs s) ((mk vs s1) (VsM.mkBlock s1 (VsM.B.bset vs)))))
        ((dexact kind n d) (VsM.mkBlock s (VsM.B.bexact kind n d))))
      (VsM.injects (ds VsM.Ds) [s VsM.S] (Prod (List VsM.V) VsM.S)
        (dsnil (Prod.mk List.nil s))
        ((dscons d rest)
         (match (rec d s)
           ((mk v s1) (match (VsM.slot s1 v)
                        ((mk v1 s2) (match (rec rest s2) ((mk vs s3) (Prod.mk (List.cons v1 vs) s3))))))))))
    (def VsM.evHost [h VsM.Host, cap (List Nat), op (List Nat), vs (List VsM.V), s VsM.S] VsM.Res
      (match (VsM.obsList (VsM.observe (VsM.S.heap s)) vs)
        (none (VsM.Res.noclaim "host-args" s))
        ((some ds)
         (match (VsM.Host.answer h cap op ds)
           (none (VsM.Res.noclaim "host" (VsM.S.emit s (VsM.Ev.host cap op ds))))
           ((some d) (VsM.Res.ofProd (VsM.inject d (VsM.S.emit s (VsM.Ev.host cap op ds)))))))))
    ;; the checked `Any` boundary: type 0 is any; the other codes are unit 1's and have no rule yet
    ;; the rung's reading of longs (jit_wasm.vs): an INT32 box holds a long in i32 range
    (def VsM.int32P [H VsM.Heap, v VsM.V] Bool (match (VsM.numOf H v) ((long i) (VsM.inI32 i)) (_ false)))
    (def VsM.s32 [m Nat] Int (if (VsM.lt m 2147483648N) (Int.ofNat m) (Int.negSucc (Nat.sub 4294967295N m))))
    (def VsM.hi32 [i Int] Int (VsM.shr64 i (Int.ofNat 32)))
    (def VsM.lo32 [i Int] Int (VsM.s32 (Nat.mod (VsM.u64 i) 4294967296N)))
    ;; the rung's boxing of a raw long where a value is needed: an INT32 box in i32 range (box-i32), past it
    ;; vs.core/rt-lng-bits over its two words, each an INT32 box first, and the long's own box
    (def VsM.boxRaw [s VsM.S, i Int] (Prod VsM.V VsM.S)
      (if (VsM.inI32 i)
        (VsM.mkLong s i)
        (match (VsM.mkLong s (VsM.hi32 i))
          ((mk w1 s1) (match (VsM.mkLong s1 (VsM.lo32 i)) ((mk w2 s2) (VsM.mkLong s2 i)))))))
    ;; THE BIT DOOR (jit_wasm.vs w5-emit-rung-bit-door): an operand the rung does not class, when it is a Long past
    ;; i32, is read through the num-bnot row, whose answer is boxed; the operand itself goes on
    (def VsM.door [s VsM.S, v VsM.V] VsM.Res
      (match (VsM.numOf (VsM.S.heap s) v)
        ((long i) (if (VsM.inI32 i) (VsM.Res.ok v s) (match (VsM.mkLong s (VsM.not64 i)) ((mk w s1) (VsM.Res.ok v s1)))))
        (_ (VsM.Res.ok v s))))
    ;; a cast the translator writes for the rung (vs.vsm.translate/frame): 0 none · 1 THE BIT DOOR · 2 the guard's test of
    ;; a parameter (w5-emit-guard-test-one: an INT32 box passes) · 3 the boxing of a raw long; another makes no claim
    (def VsM.evCast [t Nat, v VsM.V, s VsM.S] VsM.Res
      (match t
        (zero (VsM.Res.ok v s))
        ((succ t1)
         (match t1
           (zero (VsM.door s v))
           ((succ t2)
            (match t2
              (zero (VsM.Res.ok (VsM.V.vbool (VsM.int32P (VsM.S.heap s) v)) s))
              ((succ t3)
               (match t3
                 (zero (match v ((vlong i) (VsM.Res.ofProd (VsM.boxRaw s i))) (_ (VsM.Res.ok v s))))
                 ((succ t4)
                  (match t4
                    ;; 4: a loop's carry scope — its keep block, made at the loop's entry and freed at its exit
                    ;; (tally.vs tally_keep_set → tl_scope_keepblk; U7 S2); the loop's value passes through unchanged
                    (zero (VsM.Res.ok v (VsM.S.stage s 5 1 1)))
                    ((succ t5) (VsM.Res.noclaim "cast" s))))))))))))])

(def step-decl
  '(def VsM.step [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, ih VsM.EvalFn, env (List VsM.V), e VsM.E, s VsM.S]
     VsM.Res
     (match e
       ((lit v) (VsM.Res.ok v s))
       ((loc i) (match (VsM.nth env i) (none (VsM.Res.stuck "unbound-local" s)) ((some v) (VsM.Res.ok v s))))
       ((glob name) (match (VsM.varAt (VsM.Prog.vars p) name)
                      (none (VsM.Res.stuck "unbound-var" s))
                      ((some v) (VsM.Res.ok v s))))
       ((let1 e1 body) (VsM.Res.bind (ih env e1 s) (fun [v VsM.V, s1 VsM.S] (ih (List.cons v env) body s1))))
       ((if1 c t f) (VsM.Res.bind (ih env c s)
                                  (fun [v VsM.V, s1 VsM.S] (if (VsM.truthy v) (ih env t s1) (ih env f s1)))))
       ((seq2 a b) (VsM.Res.bind (ih env a s) (fun [v VsM.V, s1 VsM.S] (ih env b s1))))
       ((lam code arity caps) (VsM.evLam env code caps s))
       ((app f args)
        (VsM.Res.bind (ih env f s)
                      (fun [fv VsM.V, s1 VsM.S]
                           (VsM.ResL.bind (VsM.evArgs ih env args s1)
                                          (fun [vs (List VsM.V), s2 VsM.S] (VsM.apply p ih fv vs s2))))))
       ((prim op args)
        (VsM.ResL.bind (VsM.evArgs ih env args s)
                       (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.sink (VsM.prim p ih op vs (VsM.S.tick s1 op))))))
       ((primRaw op args)
        (VsM.ResL.bind (VsM.evArgs ih env args s)
                       (fun [vs (List VsM.V), s1 VsM.S] (VsM.prim p ih op vs (VsM.S.tick s1 op)))))
       ((loop1 inits body)
        (VsM.ResL.bind (VsM.evArgs ih env inits s) (fun [vs (List VsM.V), s1 VsM.S] (VsM.evLoop ih env body vs s1))))
       ((recur1 args)
        (VsM.ResL.bind (VsM.evArgs ih env args s) (fun [vs (List VsM.V), s1 VsM.S] (VsM.Res.recur vs s1))))
       ((throw1 e1) (VsM.Res.bind (ih env e1 s) (fun [v VsM.V, s1 VsM.S] (VsM.Res.thrown v s1))))
       ((try1 body handler) (VsM.evTry ih env body handler s))
       ((host cap op args)
        (VsM.ResL.bind (VsM.evArgs ih env args s) (fun [vs (List VsM.V), s1 VsM.S] (VsM.evHost h cap op vs s1))))
       ((evalf form) (VsM.Res.noclaim "evalf" s))
       ((resolve name) (VsM.Res.noclaim "resolve" s))
       ((cast t e1) (VsM.Res.bind (ih env e1 s) (fun [v VsM.V, s1 VsM.S] (VsM.evCast t v s1)))))))

(def eval-decls-3
  '[(defrec VsM.ev [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched] (n Nat) [env (List VsM.V), e VsM.E, s VsM.S]
      VsM.Res
      (zero (VsM.Res.timeout s))
      ((succ j) (VsM.step p g h sc (rec j) env e s)))
    (def VsM.Res.toAns [r VsM.Res] VsM.Ans
      (match r
        ((ok v s) (VsM.Ans.done (VsM.Out.mk (VsM.R.ok v) (VsM.S.heap s) (VsM.S.cost s) (VsM.rev (VsM.S.trace s)))))
        ((thrown v s)
         (VsM.Ans.done (VsM.Out.mk (VsM.R.thrown v) (VsM.S.heap s) (VsM.S.cost s) (VsM.rev (VsM.S.trace s)))))
        ((recur vs s) (VsM.Ans.stuck "recur" (VsM.rev (VsM.S.trace s))))
        ((timeout s) (VsM.Ans.timeout (VsM.rev (VsM.S.trace s))))
        ((noclaim why s) (VsM.Ans.noclaim why (VsM.rev (VsM.S.trace s))))
        ((stuck cls s) (VsM.Ans.stuck cls (VsM.rev (VsM.S.trace s))))))
    ;; VsM.eval: structural on the fuel
    (def VsM.eval [p VsM.Prog, g VsM.Grant, h VsM.Host, sc VsM.Sched, n Nat, env (List VsM.V), e VsM.E, H VsM.Heap]
      VsM.Ans
      (VsM.Res.toAns (VsM.ev p g h sc n env e (VsM.S.mk H VsM.Cost.zero List.nil))))
    (def VsM.Ans.trace [a VsM.Ans] (List VsM.Ev)
      (match a ((timeout tr) tr) ((noclaim why tr) tr) ((stuck cls tr) tr) ((done o) (VsM.Out.trace o))))
    (def VsM.Host.none [] VsM.Host
      (VsM.Host.mk (fun [cap (List Nat), op (List Nat), args VsM.Ds] (the (Option VsM.D) Option.none))))
    ;; a closed term run with no program, no grant, a host that answers nothing, from the empty heap
    (def VsM.evalClosed [n Nat, e VsM.E] VsM.Ans
      (VsM.eval (VsM.Prog.mk List.nil List.nil) (VsM.Grant.mk List.nil List.nil) VsM.Host.none
                (VsM.Sched.mk List.nil) n List.nil e VsM.Heap.empty))
    (def VsM.answerOf [a VsM.Ans] (Option VsM.D)
      (match a
        ((timeout tr) Option.none)
        ((noclaim why tr) Option.none)
        ((stuck cls tr) Option.none)
        ((done o) (match (VsM.Out.r o) ((ok v) (VsM.observe (VsM.Out.heap o) v)) ((thrown v) Option.none)))))
    ;; the class of what was thrown: a struct's type
    (def VsM.thrownClass [H VsM.Heap, v VsM.V] (List Nat)
      (match v
        ((vref l) (match (VsM.blkAt H l)
                    (none List.nil)
                    ((some b) (match b ((bstruct type fields) type) (_ List.nil)))))
        (_ List.nil)))])

;; ── the ops' rules: VsM.prim's arm for each op that has one, over p ih vs s ──────────────────────────────────────────

(def rules
  "an op's constructor → its rule, a surface term of type VsM.Res over p (the program), ih (the evaluator one fuel
   lower), vs (the arguments, evaluated) and s (the state)"
  '{"add" (VsM.num2 vs s (VsM.arith VsM.Ar.add false))
    "sub" (VsM.num2 vs s (VsM.arith VsM.Ar.sub false))
    "mul" (VsM.num2 vs s (VsM.arith VsM.Ar.mul false))
    "inc" (VsM.num1 vs s (fun [a VsM.Num, s1 VsM.S] (VsM.arith VsM.Ar.add false a (VsM.Num.long 1) s1)))
    "dec" (VsM.num1 vs s (fun [a VsM.Num, s1 VsM.S] (VsM.arith VsM.Ar.sub false a (VsM.Num.long 1) s1)))
    "neg" (VsM.num1 vs s VsM.op.neg)
    "quot" (VsM.num2 vs s (VsM.longDiv VsM.Int.tdiv "quot"))
    "rem" (VsM.num2 vs s (VsM.longDiv VsM.Int.tmod "rem"))
    "mod" (VsM.num2 vs s (VsM.longDiv VsM.Int.fmod "mod"))
    "div" (VsM.num2 vs s VsM.op.div)
    "addPromoting" (VsM.num2 vs s (VsM.arith VsM.Ar.add true))
    "subPromoting" (VsM.num2 vs s (VsM.arith VsM.Ar.sub true))
    "mulPromoting" (VsM.num2 vs s (VsM.arith VsM.Ar.mul true))
    "incPromoting" (VsM.num1 vs s (fun [a VsM.Num, s1 VsM.S] (VsM.arith VsM.Ar.add true a (VsM.Num.long 1) s1)))
    "decPromoting" (VsM.num1 vs s (fun [a VsM.Num, s1 VsM.S] (VsM.arith VsM.Ar.sub true a (VsM.Num.long 1) s1)))
    "lt" (VsM.num2 vs s (VsM.op.cmp VsM.Ord.isLt "lt"))
    "le" (VsM.num2 vs s (VsM.op.cmp VsM.Ord.isLe "le"))
    "gt" (VsM.num2 vs s (VsM.op.cmp VsM.Ord.isGt "gt"))
    "ge" (VsM.num2 vs s (VsM.op.cmp VsM.Ord.isGe "ge"))
    "numEquals" (VsM.num2 vs s (VsM.op.cmp VsM.Ord.isEq "num-equals"))
    "bitAnd" (VsM.long2 vs s VsM.and64)
    "bitOr" (VsM.long2 vs s VsM.or64)
    "bitXor" (VsM.long2 vs s VsM.xor64)
    "bitNot" (VsM.long1 vs s VsM.not64)
    "bitAndNot" (VsM.long2 vs s VsM.andNot64)
    "bitShiftLeft" (VsM.long2 vs s VsM.shl64)
    "bitShiftRight" (VsM.long2 vs s VsM.shr64)
    "unsignedBitShiftRight" (VsM.long2 vs s VsM.ushr64)
    "long" (VsM.num1 vs s VsM.op.long)
    "double" (VsM.num1 vs s VsM.op.double)
    "equals" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.op.equals a b s)) (VsM.arity s))
    "identical" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.retBool s (VsM.scalarEq a b))) (VsM.arity s))
    "nilP" (VsM.pred1 vs s VsM.K.isNil)
    "booleanP" (VsM.pred1 vs s VsM.K.isBool)
    "numberP" (VsM.pred1 vs s VsM.K.isNumber)
    "integerP" (VsM.pred1 vs s VsM.K.isInteger)
    "doubleP" (VsM.pred1 vs s VsM.K.isDouble)
    "ratioP" (VsM.pred1 vs s VsM.K.isRatio)
    "stringP" (VsM.pred1 vs s VsM.K.isString)
    "charP" (VsM.pred1 vs s VsM.K.isChar)
    "keywordP" (VsM.pred1 vs s VsM.K.isKeyword)
    "symbolP" (VsM.pred1 vs s VsM.K.isSymbol)
    "vectorP" (VsM.pred1 vs s VsM.K.isVector)
    "mapP" (VsM.pred1 vs s VsM.K.isMap)
    "setP" (VsM.pred1 vs s VsM.K.isSet)
    "listP" (VsM.pred1 vs s VsM.K.isList)
    "seqP" (VsM.pred1 vs s VsM.K.isSeq)
    "fnP" (VsM.pred1 vs s VsM.K.isFn)
    "vector" (VsM.op.vector vs s)
    "list" (VsM.op.list vs s)
    "conj" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.op.conj a b s)) (VsM.arity s))
    "transient" (VsM.args1 vs (fun [a VsM.V] (VsM.op.transient a s)) (VsM.arity s))
    "conjT" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.op.conjT a b s)) (VsM.arity s))
    "persistent" (VsM.args1 vs (fun [a VsM.V] (VsM.op.persistent a s)) (VsM.arity s))
    "nth" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.op.nth a b s)) (VsM.arity s))
    "get" (match vs
            (nil (VsM.arity s))
            ((cons a t)
             (match t
               (nil (VsM.arity s))
               ((cons k u)
                (match u
                  (nil (VsM.op.get a k VsM.V.vnil s))
                  ((cons d w) (match w (nil (VsM.op.get a k d s)) ((cons x y) (VsM.arity s)))))))))
    "assoc" (VsM.args3 vs (fun [a VsM.V, k VsM.V, v VsM.V] (VsM.op.assoc a k v s)) (VsM.Res.noclaim "assoc" s))
    "count" (VsM.args1 vs (fun [a VsM.V] (VsM.op.count a s)) (VsM.arity s))
    "first" (VsM.args1 vs (fun [a VsM.V] (VsM.op.first a s)) (VsM.arity s))
    "atom" (VsM.args1 vs (fun [a VsM.V] (VsM.op.cell 0 a s)) (VsM.arity s))
    "deref" (VsM.args1 vs (fun [a VsM.V] (VsM.op.deref a s)) (VsM.arity s))
    "reset" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.op.reset a b s)) (VsM.arity s))
    "swap" (match vs
             (nil (VsM.arity s))
             ((cons a t)
              (match t
                (nil (VsM.arity s))
                ((cons f more)
                 (match (VsM.cellOf (VsM.S.heap s) a)
                   (none (VsM.Res.stuck "ClassCastException" s))
                   ((some q)
                    (match q
                      ((mk l kv)
                       (match kv
                         ((mk kind old)
                          (VsM.Res.bind (VsM.apply p ih f (List.cons old more) s)
                                        (fun [v VsM.V, s1 VsM.S] (VsM.op.reset a v s1)))))))))))))
    "compareAndSet" (VsM.args3 vs (fun [a VsM.V, b VsM.V, c VsM.V] (VsM.op.cas a b c s)) (VsM.arity s))
    "volatile" (VsM.args1 vs (fun [a VsM.V] (VsM.op.cell 1 a s)) (VsM.arity s))
    "vreset" (VsM.args2 vs (fun [a VsM.V, b VsM.V] (VsM.op.reset a b s)) (VsM.arity s))
    "reduced" (VsM.args1 vs (fun [a VsM.V] (VsM.op.reduced a s)) (VsM.arity s))
    "reducedP" (VsM.pred1 vs s VsM.K.isReduced)
    "apply" (match vs
              (nil (VsM.arity s))
              ((cons f t)
               (match t
                 (nil (VsM.arity s))
                 ((cons xs more)
                  (match more
                    (nil (match xs
                           (vnil (VsM.apply p ih f List.nil s))
                           ((vref l) (match (VsM.blkAt (VsM.S.heap s) l)
                                       (none (VsM.Res.stuck "dangling" s))
                                       ((some b) (match (VsM.seqItems b)
                                                   (none (VsM.Res.noclaim "apply" s))
                                                   ((some items) (VsM.apply p ih f items s))))))
                           (_ (VsM.Res.stuck "IllegalArgumentException" s))))
                    ((cons y z) (VsM.Res.noclaim "apply" s)))))))})

(def ruled-ops
  "the constructors of VsM.Op that have a rule, in VsM.Op's order"
  (filterv (fn [c] (contains? rules c)) (map first ops)))

(defn- units [s] (mapv (fn [c] (int c)) s))

(def generated-decls
  "VsM.Op.idx, VsM.S.tick and VsM.prim: one arm an op, in VsM.Op's order"
  [(list 'def 'VsM.Op.idx '[o VsM.Op] 'Nat
         (cons 'match (cons 'o (map-indexed (fn [i [c _]] (list (symbol c) i)) ops))))
   '(def VsM.S.tick [s VsM.S, o VsM.Op] VsM.S
      (match s ((mk H c tr) (VsM.S.mk H (VsM.Cost.op c (VsM.Op.idx o)) tr))))
   (list 'def 'VsM.prim '[p VsM.Prog, ih VsM.EvalFn, o VsM.Op, vs (List VsM.V), s VsM.S] 'VsM.Res
         (cons 'match
               (cons 'o
                     (map (fn [[c kw]]
                            (list (symbol c)
                                  (or (get rules c) (list 'VsM.Res.noclaim (subs (str kw) 1) 's))))
                          ops))))])

(def decls
  "VsM's declarations, in order"
  (vec (concat base-decls universe-decls heap-decls number-decls op-decls eval-decls-1 eval-decls-2
               generated-decls [step-decl] eval-decls-3)))

;; ── the checked environment ──────────────────────────────────────────────────────────────────────────────────────────

(defn build
  "the prelude's environment with `ds` declared in order: {:env env :failed [[name message] …]}. A declaration the
   elaborator or the kernel refuses is reported and left out, so one run shows every refusal"
  [ds]
  (reduce (fn [acc d]
            (try {:env (surf/run-decl (:env acc) d {}) :failed (:failed acc)}
                 (catch :default e
                   (update acc :failed conj [(surf/decl-name d) (ex-message e)]))))
          {:env (pre/env) :failed []}
          ds))

(def ^:private cache (atom nil))

(defn env
  "the checked environment of VsM: the prelude, then `decls`. Throws, naming the first declaration refused"
  []
  (or @cache
      (let [r (build decls)]
        (when (seq (:failed r))
          (throw (ex-info (str "vs.vsm.model: " (count (:failed r)) " declarations refused; the first: "
                               (first (first (:failed r))) ": " (second (first (:failed r))))
                          {:failed (:failed r)})))
        (reset! cache (:env r)))))

;; ── the short form (§2.6) as kernel terms ────────────────────────────────────────────────────────────────────────────

(defn- c [nm] [:const nm []])
(defn- app [f & args] (k/mk-app f args))
(def ^:private nat-t (c "Nat"))
(def ^:private l0 [:zero])

(defn- str-term [s] (surf/string-term s))
(defn- list-of [T xs] (surf/list-term l0 T xs))
(defn- nat-list [xs] (list-of nat-t (map (fn [n] [:nat n]) xs)))

(defn- fail! [& parts] (throw (ex-info (str "vs.vsm.model: " (apply str parts)) {:vsm/term true})))

(declare term)

(defn- es-term [xs]
  (reduce (fn [acc x] (app (c "VsM.Es.econs") (term x) acc)) (c "VsM.Es.enil") (rseq (vec xs))))

(defn- op-term [kw]
  (let [ctor (get op-ctor kw)]
    (when (nil? ctor) (fail! "no op " (pr-str kw) " in VsM.Op"))
    (c (str "VsM.Op." ctor))))

(defn term
  "the kernel term of a short form: a VsM.V ([:vnil] [:vbool b] [:vlong i] [:vdouble bits] [:vchar c] [:vkw \"s\"]
   [:vsym \"s\"] [:vref l]) or a VsM.E ([:lit v] [:loc i] [:glob \"name\"] [:let1 e body] [:if1 c t f] [:seq2 a b]
   [:lam code arity [caps]] [:app f [args]] [:prim :op [args]] [:primRaw :op [args]] [:loop1 [inits] body] [:recur1 [args]] [:throw1 e]
   [:try1 body handler] [:host \"cap\" \"op\" [args]] [:evalf form] [:resolve name] [:cast t e])"
  [x]
  (when-not (and (vector? x) (keyword? (first x))) (fail! "not a short form: " (pr-str x)))
  (let [[h a b d] x]
    (case h
      :vnil (c "VsM.V.vnil")
      :vbool (app (c "VsM.V.vbool") (if a (c "Bool.true") (c "Bool.false")))
      :vlong (app (c "VsM.V.vlong") (surf/int-term a))
      :vdouble (app (c "VsM.V.vdouble") [:nat a])
      :vchar (app (c "VsM.V.vchar") [:nat a])
      :vkw (app (c "VsM.V.vkw") (str-term a))
      :vsym (app (c "VsM.V.vsym") (str-term a))
      :vref (app (c "VsM.V.vref") [:nat a])
      :lit (app (c "VsM.E.lit") (term a))
      :loc (app (c "VsM.E.loc") [:nat a])
      :glob (app (c "VsM.E.glob") (str-term a))
      :let1 (app (c "VsM.E.let1") (term a) (term b))
      :if1 (app (c "VsM.E.if1") (term a) (term b) (term d))
      :seq2 (app (c "VsM.E.seq2") (term a) (term b))
      :lam (app (c "VsM.E.lam") [:nat a] [:nat b] (nat-list d))
      :app (app (c "VsM.E.app") (term a) (es-term b))
      :prim (app (c "VsM.E.prim") (op-term a) (es-term b))
      :primRaw (app (c "VsM.E.primRaw") (op-term a) (es-term b))
      :loop1 (app (c "VsM.E.loop1") (es-term a) (term b))
      :recur1 (app (c "VsM.E.recur1") (es-term a))
      :throw1 (app (c "VsM.E.throw1") (term a))
      :try1 (app (c "VsM.E.try1") (term a) (term b))
      :host (app (c "VsM.E.host") (str-term a) (str-term b) (es-term d))
      :evalf (app (c "VsM.E.evalf") (term a))
      :resolve (app (c "VsM.E.resolve") (term a))
      :cast (app (c "VsM.E.cast") [:nat a] (term b))
      (fail! "no constructor " (pr-str h) " in VsM.V or VsM.E"))))

(declare datum double-bits)

(defn- ds-term [xs]
  (reduce (fn [acc x] (app (c "VsM.Ds.dscons") (datum x) acc)) (c "VsM.Ds.dsnil") (rseq (vec xs))))

(defn datum
  "a VS value as a kernel term of type VsM.D: nil, a boolean, a long, a string, a keyword, a symbol, a list, a
   vector, a map (its entries key then value), a set"
  [v]
  (cond (nil? v) (c "VsM.D.dnil")
        (boolean? v) (app (c "VsM.D.dbool") (if v (c "Bool.true") (c "Bool.false")))
        (integer? v) (app (c "VsM.D.dlong") (surf/int-term v))
        (double? v) (app (c "VsM.D.ddouble") [:nat (double-bits v)])
        (string? v) (app (c "VsM.D.dstr") (str-term v))
        (keyword? v) (app (c "VsM.D.dkw") (str-term (subs (str v) 1)))
        (symbol? v) (app (c "VsM.D.dsym") (str-term (str v)))
        (vector? v) (app (c "VsM.D.dvec") (ds-term v))
        (map? v) (app (c "VsM.D.dmap") (ds-term (mapcat (fn [[a b]] [a b]) v)))
        (set? v) (app (c "VsM.D.dset") (ds-term (seq v)))
        (sequential? v) (app (c "VsM.D.dlist") (ds-term v))
        :else (fail! "no VsM.D for " (pr-str v))))

;; ── a program, a grant ───────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private e-t (c "VsM.E"))
(def ^:private v-t (c "VsM.V"))
(def ^:private str-t [:app [:const "List" [l0]] nat-t])

(defn- pair-term [A B a b] (k/mk-app [:const "Prod.mk" [l0 l0]] [A B a b]))
(defn- pair-type [A B] (k/mk-app [:const "Prod" [l0 l0]] [A B]))

(defn prog-term
  "a program {:code {id E} :vars {\"ns/name\" V}} (short forms) as a kernel term of type VsM.Prog"
  [{:keys [code vars]}]
  (app (c "VsM.Prog.mk")
       (list-of (pair-type nat-t e-t)
                (map (fn [id] (pair-term nat-t e-t [:nat id] (term (get code id)))) (sort (keys code))))
       (list-of (pair-type str-t v-t)
                (map (fn [nm] (pair-term str-t v-t (str-term nm) (term (get vars nm)))) (sort (keys vars))))))

(defn- constraint-term [x]
  (let [[h a b] x]
    (case h
      :pathPrefix (app (c "VsM.Constraint.pathPrefix") (str-term a) (str-term b))
      :hostIn (app (c "VsM.Constraint.hostIn") (str-term a) (list-of str-t (map str-term b)))
      (fail! "no constructor " (pr-str h) " in VsM.Constraint"))))

(defn grant-term
  "a grant {:caps [\"cap\" …] :constraints [[:pathPrefix \"cap\" \"prefix\"] [:hostIn \"cap\" [\"host\" …]] …]} as a kernel
   term of type VsM.Grant"
  [{:keys [caps constraints]}]
  (app (c "VsM.Grant.mk")
       (list-of str-t (map str-term caps))
       (list-of (c "VsM.Constraint") (map constraint-term constraints))))

;; ── compile data: blocks in the short form ───────────────────────────────────────────────────────────────────────────

(defn- bool-term [b] (if b (c "Bool.true") (c "Bool.false")))
(defn- v-list [vs] (list-of v-t (map term vs)))

(defn block-term
  "a block in the short form as a kernel term of type VsM.B: [:bstr \"s\"] [:bbin [byte …]] [:bbox V] [:bexact kind n d]
   [:bvec [V …]] [:bmap array? [[k v] …]] [:bset [V …]] [:blist [V …]] [:bcons h t] [:bentry k v] [:bfn code [V …]]
   [:bcell kind V] [:bstruct \"type\" [V …]] [:breduced V]"
  [x]
  (let [[h a b d] x]
    (case h
      :bstr (app (c "VsM.B.bstr") (str-term a))
      :bbin (app (c "VsM.B.bbin") (nat-list a))
      :bbox (app (c "VsM.B.bbox") (term a))
      :bexact (app (c "VsM.B.bexact") [:nat a] (surf/int-term b) (surf/int-term d))
      :bvec (app (c "VsM.B.bvec") (v-list a))
      :bmap (app (c "VsM.B.bmap") (bool-term a)
                 (list-of (pair-type v-t v-t) (map (fn [kv] (pair-term v-t v-t (term (nth kv 0)) (term (nth kv 1)))) b)))
      :bset (app (c "VsM.B.bset") (v-list a))
      :blist (app (c "VsM.B.blist") (v-list a))
      :bcons (app (c "VsM.B.bcons") (term a) (term b))
      :bentry (app (c "VsM.B.bentry") (term a) (term b))
      :bfn (app (c "VsM.B.bfn") [:nat a] (v-list b))
      :bcell (app (c "VsM.B.bcell") [:nat a] (term b))
      :bstruct (app (c "VsM.B.bstruct") (str-term a) (v-list b))
      :breduced (app (c "VsM.B.breduced") (term a))
      (fail! "no constructor " (pr-str h) " in VsM.B"))))

(defn data-term
  "a program's compile data, a vector of blocks in the short form (block i is location i), as a List VsM.B"
  [blocks]
  (list-of (c "VsM.B") (map block-term blocks)))

(defn double-bits
  "the IEEE 754 binary64 bit pattern of the double x, as a Nat"
  [x]
  (let [inf (* 1.0e308 10.0)]
    (cond (not (= x x)) 9221120237041090560
          (= x inf) 9218868437227405312
          (= x (- inf)) 18442240474082181120N
          (= x 0.0) (if (< (/ 1.0 x) 0.0) 9223372036854775808N 0)
          :else
          (let [neg (< x 0.0)
                a (if neg (- x) x)
                [m e] (loop [m a e 0]
                        (cond (>= m 2.0) (recur (/ m 2.0) (+ e 1))
                              (< m 1.0) (recur (* m 2.0) (- e 1))
                              :else [m e]))
                mag (if (< e -1022)
                      ;; subnormal: a = frac · 2^-1074
                      (long (loop [r m i (+ e 1074)] (if (zero? i) r (recur (* r 2.0) (- i 1)))))
                      (+ (* (+ e 1023) 4503599627370496) (long (* (- m 1.0) 4503599627370496.0))))]
            (if neg (+' mag 9223372036854775808N) mag)))))
