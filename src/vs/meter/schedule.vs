(ns vs.meter.schedule
  "vs.meter.schedule — the cost schedule σ, as data (metering brief MW-0; plan §4.1–4.2).
   σ says what a metered run charges: the injected counter
   (vs.toolchain.meter, MW-1) reads it and writes it into a module; the profile run (MW-2) names it by its id. The
   semantics — pre-charge, exhaustion, variable operators, call frames — are vs/docs/metering.md.

   THE TIERS.
     S0  every operator σ defines, opcode -> cost. v1 is wasmtime 45's default fuel weights (crates/environ
         tunables.rs default_operator_cost; plan §2.1): 0 for nop drop block loop unreachable return else end, 1 for
         every other operator. An operator with no S0 row is outside σ: a module carrying one cannot be metered under it.
     S1  the variable operators — memory.grow per page, memory.fill / copy / init per byte, table.init / copy / fill /
         grow per element: which operand carries the count, its unit, the rate. The charge is the S0 cost plus rate x
         count, taken from the operand before the operator runs. v1's rate is 0: wasmtime 45 charges these flat
         (plan §3.1, M1: a 600-page grow and a 64 KiB fill cost what a 1-page / 16-byte one does), and v1 is defined to
         equal wasmtime 45 fuel to the unit — the identity the admission profile and its re-check rest on (plan §7).
     S2  calls: the entry fee every entry of a defined function pays (wasmtime's `fuel_consumed: 1` at function entry,
         func_environ.rs: the per-entry unit plan §7 measured as fuel = counter + entries), and the frame rule of the
         logical stack: a frame is the activation's bytes + its params' and locals' bytes + its maximum operand stack's
         bytes, at the value sizes below (finite-wasm's stack model as NEAR instantiates it: prepare_v3.rs). The stack
         LIMIT is not σ's: like the budget it is a parameter of the run, set by the determinism profile (MW-3).
     S3  the host imports: each wasi_snapshot_preview1 function the shipped artifacts import (20, scripts/check-imports)
         and each op family the vs.host bridge writes (13, src/vs/host.vs) — what a call is measured by (its unit and
         where the count comes from). Every row is :uncalibrated with :charge nil: no price is proposed without its
         measurement (rule 19; MW-7 — plan §7 reports S3 as measured calls and bytes).

   OPCODE KEYS. A one-byte operator is its byte; a prefixed one (0xfc, 0xfe) is prefix x 65536 + its u32 sub-opcode
   (op-key) — 0xfc000a is memory.copy, 0xfe0048 i32.atomic.rmw.cmpxchg. v1 defines the core instruction set of Wasm 3.0
   less SIMD (0xfd) and GC (0xfb), plus threads (0xfe): the shipped artifacts carry no 0xfd or 0xfb operator
   (wasm2wat --enable-all, 2026-10-19: 144 distinct operators, every one an S0 row — docs/metering/MW-0-report-2026-10-19.md).

   THE ID. schedule-id = \"sha256:\" + sha256(canonical(σ) ‖ \"\\n\" ‖ injector-version): canonical is a fixed text of the
   data (canonical below), so any change to a row, and any change of the injector's version, is a new id — CosmWasm's
   \"a cost change bumps a version\", as a hash.

   Pure data and pure functions: no interop, no host call, no state."
  {:vs/lang true}
  (:require [vs.toolchain.sha256 :as sha256]))

;; the version string of the injector (vs.toolchain.meter, MW-1) that writes σ into a module. The injector bumps it
;; whenever its output for the same σ changes: two injectors that place charges differently are two schedules.
(def injector-version "vs.toolchain.meter/1")

(defn op-key
  "a prefixed operator's S0 key: its prefix (0xfc, 0xfe) x 65536 + its sub-opcode; an operator with no prefix is keyed
   by its opcode byte itself. One arity, as every function a program calls here: a program reaches this corpus namespace
   through the pair's rows, where a call of a function of two arities binds a trap (MEASURED, pair P2 of ts/unit-7,
   2026-12-14: `RUN-TRIP form 43 vs.meter.schedule/op-key`)"
  [prefix sub]
  (+ (* prefix 65536) sub))

;; ── the operators σ v1 defines: [key mnemonic], the mnemonic the text format writes ─────────────────────────────

(def ^:private control
  [[0x00 "unreachable"] [0x01 "nop"] [0x02 "block"] [0x03 "loop"] [0x04 "if"] [0x05 "else"]
   [0x08 "throw"] [0x0a "throw_ref"] [0x0b "end"] [0x0c "br"] [0x0d "br_if"] [0x0e "br_table"] [0x0f "return"]
   [0x10 "call"] [0x11 "call_indirect"] [0x12 "return_call"] [0x13 "return_call_indirect"]
   [0x14 "call_ref"] [0x15 "return_call_ref"] [0x1f "try_table"]
   [0xd5 "br_on_null"] [0xd6 "br_on_non_null"]])

(def ^:private parametric-variable-table
  [[0x1a "drop"] [0x1b "select"] [0x1c "select_t"]
   [0x20 "local.get"] [0x21 "local.set"] [0x22 "local.tee"] [0x23 "global.get"] [0x24 "global.set"]
   [0x25 "table.get"] [0x26 "table.set"]])

(def ^:private memory
  [[0x28 "i32.load"] [0x29 "i64.load"] [0x2a "f32.load"] [0x2b "f64.load"]
   [0x2c "i32.load8_s"] [0x2d "i32.load8_u"] [0x2e "i32.load16_s"] [0x2f "i32.load16_u"]
   [0x30 "i64.load8_s"] [0x31 "i64.load8_u"] [0x32 "i64.load16_s"] [0x33 "i64.load16_u"]
   [0x34 "i64.load32_s"] [0x35 "i64.load32_u"]
   [0x36 "i32.store"] [0x37 "i64.store"] [0x38 "f32.store"] [0x39 "f64.store"]
   [0x3a "i32.store8"] [0x3b "i32.store16"] [0x3c "i64.store8"] [0x3d "i64.store16"] [0x3e "i64.store32"]
   [0x3f "memory.size"] [0x40 "memory.grow"]])

(def ^:private numeric
  [[0x41 "i32.const"] [0x42 "i64.const"] [0x43 "f32.const"] [0x44 "f64.const"]
   [0x45 "i32.eqz"] [0x46 "i32.eq"] [0x47 "i32.ne"] [0x48 "i32.lt_s"] [0x49 "i32.lt_u"] [0x4a "i32.gt_s"]
   [0x4b "i32.gt_u"] [0x4c "i32.le_s"] [0x4d "i32.le_u"] [0x4e "i32.ge_s"] [0x4f "i32.ge_u"]
   [0x50 "i64.eqz"] [0x51 "i64.eq"] [0x52 "i64.ne"] [0x53 "i64.lt_s"] [0x54 "i64.lt_u"] [0x55 "i64.gt_s"]
   [0x56 "i64.gt_u"] [0x57 "i64.le_s"] [0x58 "i64.le_u"] [0x59 "i64.ge_s"] [0x5a "i64.ge_u"]
   [0x5b "f32.eq"] [0x5c "f32.ne"] [0x5d "f32.lt"] [0x5e "f32.gt"] [0x5f "f32.le"] [0x60 "f32.ge"]
   [0x61 "f64.eq"] [0x62 "f64.ne"] [0x63 "f64.lt"] [0x64 "f64.gt"] [0x65 "f64.le"] [0x66 "f64.ge"]
   [0x67 "i32.clz"] [0x68 "i32.ctz"] [0x69 "i32.popcnt"] [0x6a "i32.add"] [0x6b "i32.sub"] [0x6c "i32.mul"]
   [0x6d "i32.div_s"] [0x6e "i32.div_u"] [0x6f "i32.rem_s"] [0x70 "i32.rem_u"] [0x71 "i32.and"] [0x72 "i32.or"]
   [0x73 "i32.xor"] [0x74 "i32.shl"] [0x75 "i32.shr_s"] [0x76 "i32.shr_u"] [0x77 "i32.rotl"] [0x78 "i32.rotr"]
   [0x79 "i64.clz"] [0x7a "i64.ctz"] [0x7b "i64.popcnt"] [0x7c "i64.add"] [0x7d "i64.sub"] [0x7e "i64.mul"]
   [0x7f "i64.div_s"] [0x80 "i64.div_u"] [0x81 "i64.rem_s"] [0x82 "i64.rem_u"] [0x83 "i64.and"] [0x84 "i64.or"]
   [0x85 "i64.xor"] [0x86 "i64.shl"] [0x87 "i64.shr_s"] [0x88 "i64.shr_u"] [0x89 "i64.rotl"] [0x8a "i64.rotr"]
   [0x8b "f32.abs"] [0x8c "f32.neg"] [0x8d "f32.ceil"] [0x8e "f32.floor"] [0x8f "f32.trunc"] [0x90 "f32.nearest"]
   [0x91 "f32.sqrt"] [0x92 "f32.add"] [0x93 "f32.sub"] [0x94 "f32.mul"] [0x95 "f32.div"] [0x96 "f32.min"]
   [0x97 "f32.max"] [0x98 "f32.copysign"]
   [0x99 "f64.abs"] [0x9a "f64.neg"] [0x9b "f64.ceil"] [0x9c "f64.floor"] [0x9d "f64.trunc"] [0x9e "f64.nearest"]
   [0x9f "f64.sqrt"] [0xa0 "f64.add"] [0xa1 "f64.sub"] [0xa2 "f64.mul"] [0xa3 "f64.div"] [0xa4 "f64.min"]
   [0xa5 "f64.max"] [0xa6 "f64.copysign"]
   [0xa7 "i32.wrap_i64"] [0xa8 "i32.trunc_f32_s"] [0xa9 "i32.trunc_f32_u"] [0xaa "i32.trunc_f64_s"]
   [0xab "i32.trunc_f64_u"] [0xac "i64.extend_i32_s"] [0xad "i64.extend_i32_u"] [0xae "i64.trunc_f32_s"]
   [0xaf "i64.trunc_f32_u"] [0xb0 "i64.trunc_f64_s"] [0xb1 "i64.trunc_f64_u"] [0xb2 "f32.convert_i32_s"]
   [0xb3 "f32.convert_i32_u"] [0xb4 "f32.convert_i64_s"] [0xb5 "f32.convert_i64_u"] [0xb6 "f32.demote_f64"]
   [0xb7 "f64.convert_i32_s"] [0xb8 "f64.convert_i32_u"] [0xb9 "f64.convert_i64_s"] [0xba "f64.convert_i64_u"]
   [0xbb "f64.promote_f32"] [0xbc "i32.reinterpret_f32"] [0xbd "i64.reinterpret_f64"] [0xbe "f32.reinterpret_i32"]
   [0xbf "f64.reinterpret_i64"]
   [0xc0 "i32.extend8_s"] [0xc1 "i32.extend16_s"] [0xc2 "i64.extend8_s"] [0xc3 "i64.extend16_s"]
   [0xc4 "i64.extend32_s"]])

(def ^:private reference
  [[0xd0 "ref.null"] [0xd1 "ref.is_null"] [0xd2 "ref.func"] [0xd4 "ref.as_non_null"]])

(def ^:private prefix-fc                                   ;; saturating truncation, bulk memory, table
  [[0 "i32.trunc_sat_f32_s"] [1 "i32.trunc_sat_f32_u"] [2 "i32.trunc_sat_f64_s"] [3 "i32.trunc_sat_f64_u"]
   [4 "i64.trunc_sat_f32_s"] [5 "i64.trunc_sat_f32_u"] [6 "i64.trunc_sat_f64_s"] [7 "i64.trunc_sat_f64_u"]
   [8 "memory.init"] [9 "data.drop"] [10 "memory.copy"] [11 "memory.fill"]
   [12 "table.init"] [13 "elem.drop"] [14 "table.copy"] [15 "table.grow"] [16 "table.size"] [17 "table.fill"]])

(def ^:private prefix-fe-plain                             ;; threads: wait/notify, fence, atomic loads and stores
  [[0x00 "memory.atomic.notify"] [0x01 "memory.atomic.wait32"] [0x02 "memory.atomic.wait64"] [0x03 "atomic.fence"]
   [0x10 "i32.atomic.load"] [0x11 "i64.atomic.load"] [0x12 "i32.atomic.load8_u"] [0x13 "i32.atomic.load16_u"]
   [0x14 "i64.atomic.load8_u"] [0x15 "i64.atomic.load16_u"] [0x16 "i64.atomic.load32_u"]
   [0x17 "i32.atomic.store"] [0x18 "i64.atomic.store"] [0x19 "i32.atomic.store8"] [0x1a "i32.atomic.store16"]
   [0x1b "i64.atomic.store8"] [0x1c "i64.atomic.store16"] [0x1d "i64.atomic.store32"]])

;; the read-modify-writes, 0xfe 0x1e … 0x4e: seven operations, each in seven shapes, in this order
(def ^:private rmw-ops ["add" "sub" "and" "or" "xor" "xchg" "cmpxchg"])
(def ^:private rmw-shapes
  [["i32.atomic.rmw." ""] ["i64.atomic.rmw." ""] ["i32.atomic.rmw8." "_u"] ["i32.atomic.rmw16." "_u"]
   ["i64.atomic.rmw8." "_u"] ["i64.atomic.rmw16." "_u"] ["i64.atomic.rmw32." "_u"]])

;; THE TABLES ARE BUILT AS BUILDER CODE IS (vectors, loops, nth, conj, assoc; no sequence pipeline): the builder reads
;; them (vs.jit-wasm/def-meter! -> vs.toolchain.meter/inject -> cost), and there each value def is its record's value
;; module, linked into the pair. MEASURED before (2026-12-16, #18's probe pair e0f73ed7c8570cb0, its dev image, read
;; at macro time): `instructions`, then `(vec (concat control … (map …)))`, read [] while `control` read 22 rows,
;; `rmw-ops` 7 and `wasi-v1` 20, so `mnemonics` and `s0-v1` read {}, (cost 32) nil, and the injector refused every
;; σ-certified def's module at its first instruction ("an operator outside σ v1" {:op 32}); vs.jit-wasm/def-meter!
;; swallowed the refusal and the def ran unmetered. The producer: concat and map bound to prog--concat--5/--4 and
;; prog--map and answered right at every arity; the bare `vec` was the pair's ground row program/vecof
;; (call-by-name), which counted a delayed seq as a kernel vector — fixed there (builder_vec_items_test.vs). The
;; pipeline stays out all the same: realized in member code, a `for` reaches seq, rest and first BY NAME, the VSv1
;; bodies vs.core/vs-seq, vs-rest and vs-first, and vs-seq and vs-rest of a kernel list (what `range` builds there)
;; trip RUN-TRIP vs.core/cons-cell (MEASURED the same day, the same image).
;; A program that requires this namespace built the same tables right (278 rows, (cost 32) 1), on that pair and on main.
(def ^:private prefix-fe-rmw
  (loop [i 0 j 0 out []]
    (cond (>= i (count rmw-ops)) out
          (>= j (count rmw-shapes)) (recur (+ i 1) 0 out)
          :else (let [sh (nth rmw-shapes j)]
                  (recur i (+ j 1) (conj out [(+ (+ 0x1e (* 7 i)) j) (str (nth sh 0) (nth rmw-ops i) (nth sh 1))]))))))

;; A value def of this namespace calls no fn of this file: its init form is a root of the core (C, 2:30 PM ET
;; 2026-12-14: a callee it names stays in every program), and a program that requires the namespace reads its value
;; defs alone (vs.main.compose/carried-data). So `op-key`, `wasi` and `host` are written out where the tables use them.
(def instructions
  "every operator σ v1 defines, [key mnemonic] (op-key; the text format's name, `select_t` the typed select)"
  (let [plain [control parametric-variable-table memory numeric reference]
        prefixed [[0xfc prefix-fc] [0xfe prefix-fe-plain] [0xfe prefix-fe-rmw]]
        out (loop [t 0 r 0 out []]
              (cond (>= t (count plain)) out
                    (>= r (count (nth plain t))) (recur (+ t 1) 0 out)
                    :else (recur t (+ r 1) (conj out (nth (nth plain t) r)))))]
    (loop [t 0 r 0 out out]
      (cond (>= t (count prefixed)) out
            (>= r (count (nth (nth prefixed t) 1))) (recur (+ t 1) 0 out)
            :else (let [p (nth prefixed t)
                        row (nth (nth p 1) r)]
                    (recur t (+ r 1) (conj out [(+ (* (nth p 0) 65536) (nth row 0)) (nth row 1)])))))))

(def mnemonics
  "op-key -> mnemonic"
  (loop [i 0 m {}]
    (if (< i (count instructions))
      (let [row (nth instructions i)] (recur (+ i 1) (assoc m (nth row 0) (nth row 1))))
      m)))

;; ── S0 ────────────────────────────────────────────────────────────────────────────────────────────────────────────

;; wasmtime 45's zero-cost operators (default_operator_cost): they generate no code (nop, drop) or are control
;; flow the engine treats as free; `if` is not among them ("some cost is incurred with the conditional check"). A
;; vector, not a set: builder code reads this file (vs.toolchain.meter, through vs.jit-wasm/def-meter!), and a set
;; literal there calls vs.core/vs-hash-set, whose conj-slab-arm the pair has no row for (vs.cost.infer/in?)
(def ^:private zero-weight ["nop" "drop" "block" "loop" "unreachable" "return" "else" "end"])

(def s0-v1
  "S0 v1: op-key -> cost — wasmtime 45's default weights"
  (loop [i 0 m {}]
    (if (< i (count instructions))
      (let [row (nth instructions i)
            n (nth row 1)
            z (loop [j 0] (cond (>= j (count zero-weight)) false (= (nth zero-weight j) n) true :else (recur (+ j 1))))]
        (recur (+ i 1) (assoc m (nth row 0) (if z 0 1))))
      m)))

;; ── S1 ────────────────────────────────────────────────────────────────────────────────────────────────────────────

;; :operand is the count's place on the operand stack when the operator runs, 0 the top (it is the last operand of
;; every one of these); :unit what one count is; :per-unit the rate (v1: 0, wasmtime 45's flat charge — above)
(def s1-v1
  "S1 v1: op-key -> {:unit :operand :per-unit}, the variable operators"
  {0x40      {:unit :page :operand 0 :per-unit 0}          ;; memory.grow   [delta] -> old size
   (+ (* 0xfc 65536) 8)    {:unit :byte :operand 0 :per-unit 0}          ;; memory.init   [d s n]
   (+ (* 0xfc 65536) 10)   {:unit :byte :operand 0 :per-unit 0}          ;; memory.copy   [d s n]
   (+ (* 0xfc 65536) 11)   {:unit :byte :operand 0 :per-unit 0}          ;; memory.fill   [d v n]
   (+ (* 0xfc 65536) 12)   {:unit :element :operand 0 :per-unit 0}       ;; table.init    [d s n]
   (+ (* 0xfc 65536) 14)   {:unit :element :operand 0 :per-unit 0}       ;; table.copy    [d s n]
   (+ (* 0xfc 65536) 15)   {:unit :element :operand 0 :per-unit 0}       ;; table.grow    [v n] -> old size
   (+ (* 0xfc 65536) 17)   {:unit :element :operand 0 :per-unit 0}})     ;; table.fill    [i v n]

;; ── S2 ────────────────────────────────────────────────────────────────────────────────────────────────────────────

(def s2-v1
  "S2 v1: the entry fee and the frame rule of the logical stack"
  {:entry-fee 1
   :frame {:activation-bytes 64
           :value-bytes {:i32 4 :i64 8 :f32 4 :f64 8 :v128 16 :ref 8}}})

;; ── S3 ────────────────────────────────────────────────────────────────────────────────────────────────────────────

;; a WASI row: :sig the import's type as the shipped artifacts declare it ([params] [results]); :unit what a call is
;; measured in beyond the call itself (nil: the call only); :measure where the count comes from — [:param i] the
;; i-th operand's value, [:u32-at i] the u32 the host wrote at the address in operand i, read when the call returns
(defn wasi [params results unit measure]
  {:sig [params results] :unit unit :measure measure :charge nil :status :uncalibrated})

(def ^:private wasi-v1
  {"args_sizes_get"        {:sig [[:i32 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}
   "args_get"              {:sig [[:i32 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}          ;; argv is the workload's, recorded in it
   "environ_sizes_get"     {:sig [[:i32 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}
   "environ_get"           {:sig [[:i32 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}          ;; the environment likewise
   "fd_prestat_get"        {:sig [[:i32 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}
   "path_open"             {:sig [[:i32 :i32 :i32 :i32 :i32 :i64 :i64 :i32 :i32] [:i32]] :unit :byte :measure [[:param 3]] :charge nil :status :uncalibrated}
   "fd_read"               {:sig [[:i32 :i32 :i32 :i32] [:i32]] :unit :byte :measure [[:u32-at 3]] :charge nil :status :uncalibrated}
   "fd_write"              {:sig [[:i32 :i32 :i32 :i32] [:i32]] :unit :byte :measure [[:u32-at 3]] :charge nil :status :uncalibrated}
   "fd_close"              {:sig [[:i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}
   "fd_filestat_get"       {:sig [[:i32 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}
   "fd_readdir"            {:sig [[:i32 :i32 :i32 :i64 :i32] [:i32]] :unit :byte :measure [[:u32-at 4]] :charge nil :status :uncalibrated}
   "clock_time_get"        {:sig [[:i32 :i64 :i32] [:i32]] :unit nil :measure [] :charge nil :status :uncalibrated}
   "poll_oneoff"           {:sig [[:i32 :i32 :i32 :i32] [:i32]] :unit :subscription :measure [[:param 2]] :charge nil :status :uncalibrated}
   "proc_exit"             {:sig [[:i32] []] :unit nil :measure [] :charge nil :status :uncalibrated}
   "random_get"            {:sig [[:i32 :i32] [:i32]] :unit :byte :measure [[:param 1]] :charge nil :status :uncalibrated}
   "path_filestat_get"     {:sig [[:i32 :i32 :i32 :i32 :i32] [:i32]] :unit :byte :measure [[:param 3]] :charge nil :status :uncalibrated}
   "path_create_directory" {:sig [[:i32 :i32 :i32] [:i32]] :unit :byte :measure [[:param 2]] :charge nil :status :uncalibrated}
   "path_unlink_file"      {:sig [[:i32 :i32 :i32] [:i32]] :unit :byte :measure [[:param 2]] :charge nil :status :uncalibrated}
   "path_remove_directory" {:sig [[:i32 :i32 :i32] [:i32]] :unit :byte :measure [[:param 2]] :charge nil :status :uncalibrated}
   "path_rename"           {:sig [[:i32 :i32 :i32 :i32 :i32 :i32] [:i32]] :unit :byte :measure [[:param 2] [:param 5]] :charge nil :status :uncalibrated}})

;; a vs.host row: the verbs the guest writes (src/vs/host.vs), measured in bytes — the frame on fd 1 and its answer
;; line on fd 0, and for the two families a host also pushes to (http's requests, worker's messages) each event line.
;; Those bytes cross WASI fd_write / fd_read too: a family row attributes them, it does not add to them (MW-7 prices
;; the one or the other, never both)
(defn host [verbs events?]
  {:verbs verbs :unit :byte
   :measure (if events? [:frame :answer :event] [:frame :answer])
   :charge nil :status :uncalibrated})

(def ^:private host-v1
  {"analytics" {:verbs [:write] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "binding"   {:verbs [:fetch] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "do"        {:verbs [:fetch] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "fetch"     {:verbs [:get] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "http"      {:verbs [:respond] :unit :byte :measure [:frame :answer :event] :charge nil :status :uncalibrated}
   "idb"       {:verbs [:delete :get :keys :put] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "kv"        {:verbs [:delete :get :list :listx :put] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "net"       {:verbs [:accept :close :connect :listen :read :write] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "opfs"      {:verbs [:delete :list :read :write] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "prove"     {:verbs [:chonk :compile-noir :execute :prove :verify :vk] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "sql"       {:verbs [:exec] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "timer"     {:verbs [:count :wait] :unit :byte :measure [:frame :answer] :charge nil :status :uncalibrated}
   "worker"    {:verbs [:post] :unit :byte :measure [:frame :answer :event] :charge nil :status :uncalibrated}})

(def s3-v1
  "S3 v1: the host imports, every row :uncalibrated"
  {:wasi_snapshot_preview1 wasi-v1 :vs.host host-v1})

;; ── σ ─────────────────────────────────────────────────────────────────────────────────────────────────────────────

;; the exit codes a metered run ends with (vs/docs/metering.md): the budget ran out · the logical stack ran out.
;; 96 and 97 are free of every code the leg and the kernel use (0 1 2 65 75 77 78 80 87 102 115 134)
(def VS_METER_EXHAUSTED 96)
(def VS_METER_STACK_EXHAUSTED 97)

(def sigma-v1
  "σ v1"
  {:schedule "vs.meter.schedule" :version 1
   :s0 s0-v1 :s1 s1-v1 :s2 s2-v1 :s3 s3-v1
   :exit {:exhausted VS_METER_EXHAUSTED :stack-exhausted VS_METER_STACK_EXHAUSTED}})

;; Each function of σ comes as two of one arity each, `<f>-under` naming σ and `<f>` reading σ v1 (op-key's docstring
;; says why: a program cannot call a function of two arities in this corpus namespace)
(defn cost-under
  "the S0 cost of the operator at op-key k under σ sigma, nil when σ has no row for it"
  [sigma k]
  (get (:s0 sigma) k))

(defn cost
  "the S0 cost of the operator at op-key k under σ v1, nil when σ v1 has no row for it"
  [k]
  (cost-under sigma-v1 k))

(defn variable-charge-under
  "what a variable operator charges under σ sigma for a count of n units: its S0 cost + its S1 rate x n; an operator
   with no S1 row charges its S0 cost. A language namespace's `*` and `+` are the core's raw arithmetic, exact only
   below 2^53, and a count n (memory.fill's bytes reach 2^32) times a σ's rate can pass that: so the charge names
   the numeric tower, vs.core/num-*, by name"
  [sigma k n]
  (let [row (get (:s1 sigma) k)]
    (vs.core/num-add (cost-under sigma k) (if row (vs.core/num-mul (:per-unit row) n) 0))))

(defn variable-charge
  "variable-charge-under σ v1"
  [k n]
  (variable-charge-under sigma-v1 k n))

(defn frame-bytes-under
  "a callee's frame on the logical stack under σ sigma: the activation's bytes + the bytes of its params and locals
   (value types, :i32 :i64 :f32 :f64 :v128 :ref) + its maximum operand stack's bytes"
  [sigma local-types max-operand-bytes]
  ;; the sum is a loop, never (reduce + …): member code that passes `+` as a value trips on its name (MEASURED on pair
  ;; P4 of ts/unit-7, 2026-12-14: meter_schedule_test's s2 → `WALLED(run: form 49 +)`). The sum escapes, so it is the
  ;; numeric tower's, vs.core/num-add by name, as variable-charge-under's is
  (let [f (:frame (:s2 sigma)) vb (:value-bytes f) ts (vec local-types) n (count ts)]
    (loop [i 0 acc (vs.core/num-add (:activation-bytes f) max-operand-bytes)]
      (if (< i n) (recur (inc i) (vs.core/num-add acc (get vb (nth ts i)))) acc))))

(defn frame-bytes
  "frame-bytes-under σ v1"
  [local-types max-operand-bytes]
  (frame-bytes-under sigma-v1 local-types max-operand-bytes))

;; ── the canonical text, and the id ───────────────────────────────────────────────────────────────────────────────

;; the characters σ's strings and keywords are written in — a-z A-Z 0-9 _ . - / : — tested by byte: canonical text is
;; ASCII by construction, so its characters are its bytes. A test, not a set: builder code reads this file (zero-weight)
(defn- canon-byte? [c]
  (or (and (>= c 97) (<= c 122)) (and (>= c 65) (<= c 90)) (and (>= c 48) (<= c 57))
      (= c 95) (= c 46) (= c 45) (= c 47) (= c 58)))

(defn- canon-word [s]
  (loop [i 0]
    (when (< i (count s))
      (when-not (canon-byte? (.charCodeAt s i))
        (throw (ex-info (str "vs.meter.schedule: a character outside σ's alphabet in " (pr-str s)) {:in s})))
      (recur (inc i))))
  s)

;; canonical is builder code (σ's id is written where a certificate is, in the pair's member code: vs.cost.infer's kit
;; header says why): a reduce into a vector, an insertion that keeps it sorted, a loop that joins it — no sort (the
;; pair's is a lazy seq), no interpose, no fn of core passed as a value
(defn- text-before?
  "does string a sort before string b, as compare orders strings: code by code, a prefix first"
  [a b]
  (let [na (count a) nb (count b)]
    (loop [i 0]
      (cond (>= i na) (< na nb)
            (>= i nb) false
            :else (let [x (.charCodeAt a i) y (.charCodeAt b i)] (cond (< x y) true (< y x) false :else (recur (inc i))))))))

(defn- insert-by
  "v, ordered by (kf item) under text-before?, with x put after every item whose key does not sort after x's"
  [kf v x]
  (let [kx (kf x) n (count v)
        j (loop [j 0] (cond (>= j n) n (text-before? kx (kf (nth v j))) j :else (recur (inc j))))
        head (loop [i 0 out []] (if (< i j) (recur (inc i) (conj out (nth v i))) out))]
    (loop [i j out (conj head x)] (if (< i n) (recur (inc i) (conj out (nth v i))) out))))

(defn- join-sp "the strings of vector v, one space between" [v]
  (let [n (count v)] (loop [i 0 s ""] (if (< i n) (recur (inc i) (if (= 0 i) (nth v i) (str s " " (nth v i)))) s))))

(defn canonical
  "the canonical text of a σ value: nil true false · an integer in decimal · a keyword :ns/name · a string \"…\" ·
   a vector [a b …] in order · a set #{…} and a map {k v …} with their entries sorted by their canonical text — one
   space between tokens, nothing else. A float, or a character outside the alphabet, is refused: the text is ASCII, so
   its characters are the bytes the id hashes"
  [x]
  (cond
    (nil? x) "nil"
    (true? x) "true"
    (false? x) "false"
    (keyword? x) (canon-word (str ":" (if (namespace x) (str (namespace x) "/") "") (name x)))
    (string? x) (str "\"" (canon-word x) "\"")
    (integer? x) (str x)
    (number? x) (throw (ex-info (str "vs.meter.schedule: σ holds integers only, not " x) {:in x}))
    (map? x) (str "{" (join-sp (reduce (fn [acc p] (conj acc (str (nth p 0) " " (nth p 1)))) []
                                       (reduce (fn [v [k e]] (insert-by (fn [p] (nth p 0)) v [(canonical k) (canonical e)]))
                                               [] x)))
                  "}")
    (set? x) (str "#{" (join-sp (reduce (fn [v e] (insert-by (fn [t] t) v (canonical e))) [] x)) "}")
    (vector? x) (str "[" (join-sp (reduce (fn [acc e] (conj acc (canonical e))) [] x)) "]")
    :else (throw (ex-info (str "vs.meter.schedule: no canonical text for " (pr-str x)) {:in x}))))

(defn schedule-id-under
  "\"sha256:\" + the sha256 of canonical(sigma) ‖ \"\\n\" ‖ the injector's version"
  [sigma version]
  (str "sha256:" (sha256/hex (str (canonical sigma) "\n" (canon-word version)))))

(defn schedule-id
  "schedule-id-under σ v1 and this injector's version (injector-version)"
  []
  (schedule-id-under sigma-v1 injector-version))
