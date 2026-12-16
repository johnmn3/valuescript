(ns meter-schedule-test
  "MW-0 — vs.meter.schedule: σ v1 as data. S0 has a row for every opcode the toolchain's encoder can emit — read off
   vs/src/vs/wasm/encode.vs itself, its opcode tables and its instruction writes, so an opcode the encoder gains
   without a row fails here — and is wasmtime 45's weights; S1, S2, S3 carry the rows the brief names; schedule-id is
   stable across computations and moves with any one row and with the injector's version."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.meter.schedule :as s]))

;; ── the encoder's opcodes, read from its source ─────────────────────────────────────────────────────────────────
;; encode.vs writes an instruction in exactly these ways (read 2026-10-19 at df92ae397):
;;  - its opcode tables, six defns answering an opcode per DSL head (and type): every non-zero integer in them is an
;;    opcode (0 is \"no such instruction\"); a 0xfc-prefixed one is written 0xfc00 + its index (unary-opcode);
;;  - (b! st x), a byte at the instruction's head: the integers in x are opcodes, but a b! right after a b! is that
;;    instruction's immediate (a block type, a memory index, a computed sub-opcode), and after a prefix byte (0xfc,
;;    0xfe) the next form's b! writes are its sub-opcode — a literal, or the integers of a computed one
;;    (`(b! st (if w? 0x49 0x48))`, read since 2026-12-04);
;;  - three builder calls: wb/i32-const writes 0x41 and wb/f64-const 0x44 (wasm_builder.vs:437-448), jw/wuni-code-end
;;    the body's end 0x0b (jit_wasm.vs:11391-11392).

(def ^:private tables '[binop-opcode cmp-opcode unary-opcode float-binop load-opcode store-opcode])
(def ^:private builder-ops {'wb/i32-const 0x41 'wb/f64-const 0x44 'jw/wuni-code-end 0x0b})

(defn- encode-source []
  (try (slurp "src/vs/wasm/encode.vs")
       (catch :default e (slurp "vs/src/vs/wasm/encode.vs"))))

(defn- ints-in [form] (filter integer? (tree-seq coll? seq form)))

(defn- encoder-key "the encoder's own opcode number as an S0 key: 0xfc00 + i is the 0xfc-prefixed i" [v]
  (if (> v 0xff) (s/op-key (quot v 256) (rem v 256)) v))

(defn- b-call? [f] (and (seq? f) (= 'b! (first f)) (= 3 (count f))))
(defn- b-lit [f] (let [x (nth f 2)] (if (integer? x) x nil)))

(defn- subops
  "the sub-opcodes the b! writes that open a sequence inside form write: a literal, or each integer of a computed one
   (`(b! st (if w? 0x49 0x48))`, an atomic's width choosing its sub-opcode)"
  [form]
  (cond (b-call? form) (ints-in (nth form 2))
        (seq? form) (let [xs (vec form)]
                      (vec (mapcat (fn [i] (let [e (nth xs i)]
                                             (cond (and (b-call? e) (or (= i 0) (not (b-call? (nth xs (dec i))))))
                                                   (ints-in (nth e 2))
                                                   (seq? e) (subops e)
                                                   :else [])))
                                   (range (count xs)))))
        :else []))

(defn- writes
  "the opcodes form's b! writes put at an instruction's head"
  [form]
  (if (not (coll? form))
    []
    (let [xs (vec (if (map? form) (mapcat identity form) form))]
      (loop [i 0 acc []]
        (if (>= i (count xs))
          acc
          (let [e (nth xs i) prev (if (> i 0) (nth xs (dec i)) nil)]
            (cond
              (and (b-call? e) (b-call? prev)) (recur (inc i) acc)
              (and (b-call? e) (contains? #{0xfc 0xfe} (b-lit e)))
              (let [n (if (< (inc i) (count xs)) (nth xs (inc i)) nil)]
                (recur (+ i 2) (into acc (map (fn [sub] (s/op-key (b-lit e) sub)) (if n (subops n) [])))))
              (b-call? e) (recur (inc i) (into acc (ints-in (nth e 2))))
              :else (recur (inc i) (into acc (writes e))))))))))

(defn- encoder-opcodes
  "every opcode encode.vs can emit, as S0 keys"
  []
  (let [forms (read-string (str "[" (encode-source) "]"))
        defn-of (fn [nm] (first (filter (fn [f] (and (seq? f) (contains? #{'defn 'defn-} (first f)) (= nm (second f))))
                                        forms)))
        from-tables (mapcat (fn [nm] (map encoder-key (remove zero? (ints-in (drop 3 (defn-of nm)))))) tables)
        from-builder (keep (fn [f] (if (seq? f) (get builder-ops (first f)) nil)) (tree-seq coll? seq forms))]
    (set (concat from-tables (writes forms) from-builder))))

(deftest s0-has-a-row-for-every-opcode-the-encoder-emits
  (let [found (encoder-opcodes)]
    (testing "the reading found the encoder's opcodes (120 at df92ae397), the tables', the writes' and the builder's"
      (is (>= (count found) 120))
      (is (every? found [0x6a 0x7c 0xa0 0x46 0x61 0xb7 0xa5 0x28 0x36            ; tables
                         (s/op-key 0xfc 2) (s/op-key 0xfc 6)                     ; unary-opcode's 0xfc00 + i
                         0x20 0x21 0x22 0x04 0x05 0x0b 0x02 0x03 0x0c 0x0d 0x10 0x1a 0x00 0x3f 0x42 0x45 0x50
                         (s/op-key 0xfe 0x10) (s/op-key 0xfe 0x11) (s/op-key 0xfe 0x17) (s/op-key 0xfe 0x18)
                         (s/op-key 0xfe 0x48) (s/op-key 0xfe 0x1e)                ; the atomics' sub-opcodes
                         0x41 0x44])))
    ;; This case asserted 0x40 absent (as the empty block type) until 2026-12-04: the encoder writes memory.grow itself
    ;; since its kernel arms (encode.vs wasm/memory-grow, "0x40 0x00"), at an instruction's head after its operand's enc!,
    ;; so 0x40 is an opcode it emits and S0 has its row. The block-type guard is held on the reader directly.
    (testing "memory.grow is the encoder's own write"
      (is (contains? found 0x40)))
    (testing "no immediate read as an opcode: a block type, a memory index, a raw sub-opcode"
      (is (= [0x02] (writes '((b! st 0x02) (b! st 0x40)))) "a block type: the b! right after an opcode's b! is its immediate")
      (is (not (contains? found 0xff)))
      (is (not (contains? found 0x17)) "0xfe 0x17's sub-opcode is not an operator of its own"))
    ;; This case asserted 0x11 absent ("0xfe 0x11's sub-opcode is not call_indirect") until 2026-12-04: the encoder
    ;; writes call_indirect itself since wasm/call-indirect (encode.vs, "0x11 typeidx tableidx"), at an instruction's head.
    (testing "call_indirect is the encoder's own write, and the computed atomic sub-opcodes are read"
      (is (contains? found 0x11))
      (is (every? found [(s/op-key 0xfe 0x49) (s/op-key 0xfe 0x1f) (s/op-key 0xfe 0x25) (s/op-key 0xfe 0x26)])))
    (testing "every one has an S0 row"
      (is (= [] (vec (sort (remove (fn [k] (contains? (:s0 s/sigma-v1) k)) found))))))))

;; ── S0 ────────────────────────────────────────────────────────────────────────────────────────────────────────────

(deftest s0-v1-is-wasmtime-45s-default-weights
  (let [s0 (:s0 s/sigma-v1)]
    (testing "0 for nop drop block loop unreachable return else end, and for nothing else"
      (is (= #{"nop" "drop" "block" "loop" "unreachable" "return" "else" "end"}
             (set (map (fn [k] (get s/mnemonics k)) (filter (fn [k] (= 0 (get s0 k))) (keys s0)))))))
    (testing "1 for every other operator"
      (is (every? (fn [c] (or (= c 0) (= c 1))) (vals s0)))
      (is (= (- (count s0) 8) (count (filter (fn [c] (= c 1)) (vals s0)))))
      (is (= 1 (s/cost 0x04)) "if: some cost is incurred with the conditional check")
      (is (= 1 (s/cost 0x10)))
      (is (= 1 (s/cost (s/op-key 0xfe 0x48)))))
    (testing "an operator outside σ v1 has no row: SIMD, GC, legacy exceptions, an unassigned byte"
      (is (nil? (s/cost (s/op-key 0xfd 0))))
      (is (nil? (s/cost (s/op-key 0xfb 0))))
      (is (nil? (s/cost 0x06)))
      (is (nil? (s/cost 0x17))))))

(deftest the-tables-are-built-as-builder-code-is
  ;; schedule.vs THE TABLES ARE BUILT AS BUILDER CODE IS: the loops give the rows the sequence pipeline gave, in its
  ;; order — the five one-byte tables, then 0xfc's 18, 0xfe's 18 plain and its 49 read-modify-writes (operation outer)
  (is (= 278 (count s/instructions)))
  (is (= [0x00 "unreachable"] (first s/instructions)))
  (is (= [(s/op-key 0xfc 0) "i32.trunc_sat_f32_s"] (nth s/instructions 193)))
  (is (= [(s/op-key 0xfe 0x00) "memory.atomic.notify"] (nth s/instructions 211)))
  (is (= [(s/op-key 0xfe 0x1f) "i64.atomic.rmw.add"] (nth s/instructions 230)))
  (is (= [(s/op-key 0xfe 0x4e) "i64.atomic.rmw32.cmpxchg_u"] (nth s/instructions 277)))
  (is (= (into {} s/instructions) s/mnemonics))
  (is (= 278 (count s/s0-v1)))
  (is (= s/s0-v1 (:s0 s/sigma-v1))))

(deftest the-operator-table
  (testing "one row per key and per mnemonic; every key has an S0 row and a name"
    (is (= (count s/instructions) (count (set (map first s/instructions)))))
    (is (= (count s/instructions) (count (set (map second s/instructions)))))
    (is (= (set (keys (:s0 s/sigma-v1))) (set (map first s/instructions)))))
  (testing "the opcodes the wasm spec gives them"
    (is (= "i32.add" (get s/mnemonics 0x6a)))
    (is (= "f64.reinterpret_i64" (get s/mnemonics 0xbf)))
    (is (= "i64.extend32_s" (get s/mnemonics 0xc4)))
    (is (= "memory.copy" (get s/mnemonics (s/op-key 0xfc 10))))
    (is (= "table.fill" (get s/mnemonics (s/op-key 0xfc 17))))
    (is (= "atomic.fence" (get s/mnemonics (s/op-key 0xfe 3))))
    (is (= "i32.atomic.rmw.add" (get s/mnemonics (s/op-key 0xfe 0x1e))))
    (is (= "i64.atomic.rmw32.sub_u" (get s/mnemonics (s/op-key 0xfe 0x2b))))
    (is (= "i32.atomic.rmw.cmpxchg" (get s/mnemonics (s/op-key 0xfe 0x48))))
    (is (= "i64.atomic.rmw32.cmpxchg_u" (get s/mnemonics (s/op-key 0xfe 0x4e))))
    (is (= "try_table" (get s/mnemonics 0x1f)))))

;; ── S1, S2, S3 ────────────────────────────────────────────────────────────────────────────────────────────────────

(deftest s1-the-variable-operators
  (let [s1 (:s1 s/sigma-v1)
        row (fn [nm] (get s1 (first (first (filter (fn [[k n]] (= n nm)) s/instructions)))))]
    (testing "memory.grow per page; memory.fill / copy / init per byte; table.init / copy / fill / grow per element"
      (is (= :page (:unit (row "memory.grow"))))
      (is (every? (fn [nm] (= :byte (:unit (row nm)))) ["memory.fill" "memory.copy" "memory.init"]))
      (is (every? (fn [nm] (= :element (:unit (row nm)))) ["table.init" "table.copy" "table.fill" "table.grow"]))
      (is (= 8 (count s1))))
    (testing "every S1 operator has an S0 row, its count on top of the stack, a rate"
      (is (every? (fn [[k r]] (and (= 1 (s/cost k)) (= 0 (:operand r)) (integer? (:per-unit r)))) s1)))
    (testing "v1 charges them flat, as wasmtime 45 does: the S0 cost whatever the count"
      (is (= 1 (s/variable-charge (s/op-key 0xfc 11) 65536)))
      (is (= 1 (s/variable-charge 0x40 600)))
      (is (= 1 (s/variable-charge 0x6a 9)) "an operator with no S1 row charges its S0 cost"))
    (testing "a rate is a rate: σ with memory.fill at 2 a byte charges 1 + 2n"
      (is (= 2049 (s/variable-charge-under (assoc-in s/sigma-v1 [:s1 (s/op-key 0xfc 11) :per-unit] 2) (s/op-key 0xfc 11) 1024))))))

(deftest s2-calls-and-the-logical-stack
  (testing "every entry of a defined function pays 1 (wasmtime's fuel_consumed: 1 at function entry)"
    (is (= 1 (:entry-fee (:s2 s/sigma-v1)))))
  (testing "a frame: 64 activation bytes + the locals' bytes + the operand stack's maximum"
    (is (= 64 (s/frame-bytes [] 0)))
    (is (= (+ 64 4 8 8 16) (s/frame-bytes [:i32 :i64 :f64] 16)))
    (is (= (+ 64 16 8 4) (s/frame-bytes [:v128 :ref :f32] 0)))))

(def ^:private wasi-imports
  ;; the shipped artifacts' imports (scripts/check-imports; vs/docs/abi.md `| imports |`)
  #{"args_sizes_get" "args_get" "environ_sizes_get" "environ_get" "fd_prestat_get" "path_open" "fd_read" "fd_write"
    "fd_close" "fd_filestat_get" "clock_time_get" "poll_oneoff" "proc_exit" "path_filestat_get"
    "path_create_directory" "path_unlink_file" "path_remove_directory" "path_rename" "fd_readdir" "random_get"})

(deftest s3-the-host-imports
  (let [wasi (:wasi_snapshot_preview1 (:s3 s/sigma-v1))
        host (:vs.host (:s3 s/sigma-v1))]
    (testing "a row for each of the 20 WASI functions the artifacts import, and no other"
      (is (= 20 (count wasi-imports)))
      (is (= wasi-imports (set (keys wasi)))))
    (testing "a row for each op family vs.host writes"
      (is (= #{"analytics" "binding" "do" "fetch" "http" "idb" "kv" "net" "opfs" "prove" "sql" "timer" "worker"}
             (set (keys host))))
      (is (= [:delete :get :list :listx :put] (:verbs (get host "kv")))))
    (testing "every S3 row is :uncalibrated, with no charge"
      (is (every? (fn [r] (and (= :uncalibrated (:status r)) (nil? (:charge r)))) (concat (vals wasi) (vals host)))))
    (testing "a measure names an operand the import has"
      (is (every? (fn [[nm r]]
                    (every? (fn [[_ i]] (< i (count (first (:sig r))))) (:measure r)))
                  wasi))
      (is (= [[:u32-at 3]] (:measure (get wasi "fd_write"))))
      (is (= [[:param 1]] (:measure (get wasi "random_get"))))
      (is (= [] (:measure (get wasi "clock_time_get")))))))

;; ── the id ────────────────────────────────────────────────────────────────────────────────────────────────────────

(defn- hex64? [s] (and (= 64 (count s)) (every? (fn [i] (contains? (set (map str "0123456789abcdef")) (subs s i (inc i))))
                                                (range 64))))

;; the id of σ under this injector's version
(defn- id-of [sigma] (s/schedule-id-under sigma s/injector-version))

(deftest schedule-id-is-stable-and-moves-with-any-row
  (let [id (s/schedule-id)]
    (testing "sha256: and 64 hex digits, the same on a second computation"
      (is (= "sha256:" (subs id 0 7)))
      (is (hex64? (subs id 7)))
      (is (= id (s/schedule-id)))
      (is (= id (s/schedule-id-under s/sigma-v1 s/injector-version))))
    (testing "the same σ built in another order is the same id"
      (is (= id (id-of (into {} (reverse (vec s/sigma-v1))))))
      (is (= id (id-of (assoc s/sigma-v1 :s0 (into {} (reverse (vec (:s0 s/sigma-v1)))))))))
    (testing "one row changed is a new id"
      (is (not= id (id-of (assoc-in s/sigma-v1 [:s0 0x6a] 2))))
      (is (not= id (id-of (assoc-in s/sigma-v1 [:s0 0x01] 1))))
      (is (not= id (id-of (assoc-in s/sigma-v1 [:s1 0x40 :per-unit] 1))))
      (is (not= id (id-of (assoc-in s/sigma-v1 [:s2 :entry-fee] 0))))
      (is (not= id (id-of (assoc-in s/sigma-v1 [:s3 :wasi_snapshot_preview1 "fd_write" :charge] 5))))
      (is (not= id (id-of (update s/sigma-v1 :s0 dissoc 0x6a)))))
    (testing "another injector version is a new id"
      (is (not= id (s/schedule-id-under s/sigma-v1 "vs.toolchain.meter/2"))))
    (testing "the id is printed for the unit's report"
      (println "MW-0 schedule-id" id)
      (is true))))

(deftest the-canonical-text
  (is (= "{:a 1 :b [nil true false \"x\"]}" (s/canonical {:b [nil true false "x"] :a 1})))
  (is (= "#{1 2 3}" (s/canonical #{3 1 2})))
  (is (= "{1 :x 16646216 :y}" (s/canonical {(s/op-key 0xfe 0x48) :y 1 :x})))
  (is (= :refused (try (s/canonical {:a 1.5}) (catch :default e :refused))))
  (is (= :refused (try (s/canonical {:a "a b"}) (catch :default e :refused))) "a space is outside the alphabet"))
