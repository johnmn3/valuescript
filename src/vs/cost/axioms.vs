(ns vs.cost.axioms
  "vs.cost.axioms — the axiom table of the cost rules (type-system unit 7, docs/type-system/U7-cost-certificates.md
   §2.5): what ONE call of a primitive, one that returns, may allocate. The inference (vs.cost.infer) and the checker
   (vs.cost.check) read the same table; a certificate names it by `axioms-id`, so a bound proved under one table
   checks under no other.

   A row is keyed [op reps], reps the representation of each argument (\"raw\" an in-flight scalar, \"box\" a number in
   a handle, \"any\" anything else: §2.3). Its fields:

     :blocks    blocks of classes 0-14 the call allocates, at most (what vs.memstat/lap! counts)
     :size      per argument, a coefficient on that argument's size added to :blocks (absent: none)
     :c15       class-15 BYTES the call grows, at most; ABSENT means not bounded, and a definition using the row then
                has no class-15 bound (it can prove an :alloc bound in blocks, never :no-alloc)
     :c15-size  per argument, as :size, for :c15
     :kept      of the blocks the call allocates, how many its result may hold
     :holds     true when the result may also hold what its ARGUMENTS hold (a collection shares the one it was built
                from); absent for a result that holds nothing of them (a number, a boolean)
     :of        the receiver the row was read for: the op dispatches on its first argument, and the row bounds it for
                that kind alone. vs.cost.infer/cir-of writes the op only where unit 1 types the receiver so (any other
                receiver is an :any node); a hand-written CIR asserts it
     :pin       the deftest that measures the row (test/vs/u7_axiom_pins_test.vs)
     :why       the code the numbers were read from

   Values are integers or [num den]. A number here is read from the code :why names and confirmed by the row's pin; a
   pin that measures more than its row fails, and the row is corrected, never the pin (§2.5). A pin measures ONE MORE
   call of the primitive (vs.cost.pin/marginal, or n more trips of a loop of it): :blocks and :c15. :kept is read from
   the code and not measured — the live census cannot tell one call's blocks from none (vs.cost.pin/resolution).

   What no row covers, measured 2026-12-11 on the shipped pair and so outside every bound until it has a row or a rule:
   - a `loop` that conj's grows class 15 while it runs (a conj loop of 100,000: 1,560,688 B, released at a later
     flush; one persistent conj alone: 0) — which is why the conj rows carry no :c15;
   - the blocks the runtime allocates FOR a call beside the values it makes (gap TS-U7.9, vs.cost.pin's docstring):
     THE TALLY's scope log (1 chunk when a scope first owns something) and keep block (1 at a scope's second kept
     value), a carrying loop's entry (3 blocks), a long result's box at a call through a fn value (1). A bound
     proved from this table is over the values' blocks alone."
  (:require [clojure.string :as str]
            [vs.meter.schedule :as sched]
            [vs.toolchain.sha256 :as sha256]))

(defn- pin [nm] (str "u7_axiom_pins_test/" nm))

(defn- raw
  "a row for an op the rung emits as wasm instructions over in-flight scalars: no kernel call, nothing allocated"
  [nm why]
  {:blocks 0 :c15 0 :kept 0 :pin (pin nm) :why why})

(def ^:private compare-why
  "src/vs/wasm/backend.vs:2863 d-emit-compare: one wasm compare of two in-flight operands (jit_wasm.vs:7776 w5-compare?)")
(def ^:private arith-why
  "src/vs/wasm/backend.vs:867 d-rung-fold: an i64 or f64 instruction per operand, a long's overflow checked in line (backend.vs:843 d-long-checked); jit_wasm.vs:7777 w5-arith?")
(def ^:private step-why
  "src/vs/wasm/backend.vs:897 d-rung-step: add or subtract the constant 1 on an in-flight operand")
(def ^:private bit-why
  "src/vs/wasm/backend.vs:916 d-rung-bit: one i64 instruction on in-flight operands (jit_wasm.vs:7778 w5-bitwise?)")
(def ^:private divmod-why
  "src/vs/wasm/backend.vs:1621 d-rung-divmod: i64 division on two in-flight longs; a zero divisor does not return")

;; one persistent conj onto a vector, read from the kernel:
;;   program_runtime.vs:29994 rt-vconj -> :22759 vj! -> kernel vec_conj_off (vec.vs:863): one staging slot (:864),
;;   freed before it returns (:870), around vec_conj (vec.vs:711), which allocates
;;     the tail leaf      1   (:730 empty · :743 room in the tail · :756 a full tail)
;;     trie nodes       <= 6   a full tail pushed down: push_tail (:456) one node a level, or the tree grown a level,
;;                             one new root node (:791) and new_path's one a level below it; a level is 5 bits of
;;                             shift and shift is at most 30 for a count under 2^30
;;     the root           1   (write_vec_root, :498)
;;   so 9 blocks, 8 of them in the result. meta_carry (program_runtime.vs:27047) allocates nothing.
;; A raw number is boxed to be stored: at most one more block (program_runtime.vs:21809 cbox_i32: a permanent box per
;; value in -1024..65535, made at the value's first boxing; any other value a fresh 32 B box), held by the result.
(def ^:private conj-why
  "src/vs/kernel/wasm/vec.vs:863 vec_conj_off: 1 staging slot, freed at :870; vec.vs:711 vec_conj: 1 tail leaf, at most 6 trie nodes (push_tail :456, or a grown level :791 with new_path), 1 root (:498)")

(def rows
  {["vector" []] {:blocks 1 :c15 0 :kept 1 :pin (pin "vector-empty")
                  :why "src/vs/kernel/wasm/vec.vs:137 vec_create: one root block (alloc_vec_root, vec.vs:131, class 7)"}
   ["conj" ["any" "raw"]] {:blocks 10 :kept 9 :holds true :of "vector" :pin (pin "conj-any-raw")
                           :why (str conj-why "; and 1 box for the raw number (program_runtime.vs:21809 cbox_i32)")}
   ["conj" ["any" "box"]] {:blocks 9 :kept 8 :holds true :of "vector" :pin (pin "conj-any-box") :why conj-why}
   ["conj" ["any" "any"]] {:blocks 9 :kept 8 :holds true :of "vector" :pin (pin "conj-any-any") :why conj-why}
   ["count" ["any"]] {:blocks 0 :c15 0 :kept 0 :of "vector" :pin (pin "count-any")
                      :why "src/vs/kernel/wasm/vec.vs:712 vec_count: the root's count field, read"}
   ["fn" []] {:blocks 1 :kept 1 :pin (pin "fn-closure")
              :why "src/vs/kernel/wasm/closures.vs:438 clo_new: one block of 24 + 4 B a capture (alloc_sized, closures.vs:427)"}
   ["<" ["raw" "raw"]] (raw "lt-raw" compare-why)
   [">" ["raw" "raw"]] (raw "gt-raw" compare-why)
   ["<=" ["raw" "raw"]] (raw "le-raw" compare-why)
   [">=" ["raw" "raw"]] (raw "ge-raw" compare-why)
   ["+" ["raw" "raw"]] (raw "add-raw" arith-why)
   ["-" ["raw" "raw"]] (raw "sub-raw" arith-why)
   ["*" ["raw" "raw"]] (raw "mul-raw" arith-why)
   ["inc" ["raw"]] (raw "inc-raw" step-why)
   ["dec" ["raw"]] (raw "dec-raw" step-why)
   ["quot" ["raw" "raw"]] (raw "quot-raw" divmod-why)
   ["rem" ["raw" "raw"]] (raw "rem-raw" divmod-why)
   ["bit-and" ["raw" "raw"]] (raw "bit-and-raw" bit-why)
   ["bit-or" ["raw" "raw"]] (raw "bit-or-raw" bit-why)
   ["bit-xor" ["raw" "raw"]] (raw "bit-xor-raw" bit-why)})

(defn row
  "the row of op at these argument representations, or nil"
  [op reps]
  (get rows [op reps]))

;; ── the table's id ──────────────────────────────────────────────────────────────────────────────────────────────
;; vs.meter.schedule/canonical writes a value in σ's alphabet (letters, digits and _ . - / :), which an op's name
;; (`<`, `+`) and a row's :why are not written in. So a string is escaped first, one to one: a character of that
;; alphabet other than `_` stands for itself, and any other printable ASCII character is `_` and its two hex digits.
(def ^:private plain (set (map str "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-/:")))
(def ^:private ascii " !\"#$%&'()*+,-./0123456789:;<=>?@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~")
(def ^:private hex "0123456789abcdef")

(defn- esc [s]
  (apply str
         (map (fn [i]
                (let [ch (subs s i (inc i))]
                  (if (contains? plain ch)
                    ch
                    (let [j (str/index-of ascii ch)]
                      (when (nil? j)
                        (throw (ex-info (str "vs.cost.axioms: a character outside printable ASCII in " (pr-str s)) {:in s})))
                      (str "_" (subs hex (quot (+ 32 j) 16) (inc (quot (+ 32 j) 16)))
                           (subs hex (rem (+ 32 j) 16) (inc (rem (+ 32 j) 16))))))))
              (range (count s)))))

(defn- escaped [x]
  (cond (string? x) (esc x)
        (map? x) (into {} (map (fn [[k v]] [(escaped k) (escaped v)]) x))
        (vector? x) (mapv escaped x)
        :else x))

(defn id-of
  "the id of an axiom table: \"sha256:\" and the SHA-256 of its canonical text, strings escaped as above"
  [table]
  (str "sha256:" (sha256/hex (sched/canonical (escaped table)))))

(def ^:private id (atom nil))

(defn axioms-id
  "the id of `rows`, the table this build's inference and checker read"
  []
  (or @id (reset! id (id-of rows))))
