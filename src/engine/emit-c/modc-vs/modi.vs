(ns modvs.modi
  "modi — ModI (src/engine/emit-c/spike/modc/ModI.java) in .vs: one wasm module in, the interpreter tier's IR (.vsi,
   read by src/engine/aot/vs-interp.c) out, byte-identical to the Java translator's (BUILD-CUTOVER §5b R7 / P2).

     modi <module.wasm> <out.vsi>
     modi --batch <list> [--reps N]     list: `in.wasm out.vsi` a line; one process, per-module translate times

   The module's structure is vs.toolchain.wasm's reader (`parse`: sections, imports, types, function types, bodies,
   exports, globals, start; `instr-end`: an instruction's length). What that reader leaves (tables, memories, tags,
   data and element segments, the operands of an instruction, the 64-bit constants) is read here, in a user namespace,
   so a constant is a 64-bit long under Clojure's bit operations (a user namespace, not under `vs.`: the analyzer
   treats a `vs.` name as the language's own; byte data is cut with the byte view, `.slice` / `.-length`) (the reader is a language namespace: its numbers are
   doubles with 32-bit bit operations, and cannot carry an i64 constant exactly).

   The translation is ModI's, step for step: the same type stack and control stack, the same lazy entries (a
   local.get or a constant names its value until something needs it in a slot), the same retargeting of a producer
   into local.set/tee, the same immediate forms and fused compare-and-branches, the same signature numbering (a
   refused function's call_indirect signatures stay numbered, as ModI's do). A function an opcode outside the ISA
   refuses is written refused with ModI's message (Endive's opcode names, the table below)."
  (:require [vs.toolchain.wasm :as w]
            [vs.toolchain.bytes :as by]))

;; ── Endive's opcode names (run.endive.wasm.types.OpCode, wasm 1.2.0: `hex-opcode:NAME`), for refusal messages
(def ^:private optable-text
  "
   0:UNREACHABLE 1:NOP 2:BLOCK 3:LOOP 4:IF 5:ELSE 8:THROW a:THROW_REF b:END c:BR d:BR_IF e:BR_TABLE f:RETURN 
   10:CALL 11:CALL_INDIRECT 12:RETURN_CALL 13:RETURN_CALL_INDIRECT 14:CALL_REF 15:RETURN_CALL_REF 1a:DROP 
   1b:SELECT 1c:SELECT_T 1f:TRY_TABLE 20:LOCAL_GET 21:LOCAL_SET 22:LOCAL_TEE 23:GLOBAL_GET 24:GLOBAL_SET 
   25:TABLE_GET 26:TABLE_SET 28:I32_LOAD 29:I64_LOAD 2a:F32_LOAD 2b:F64_LOAD 2c:I32_LOAD8_S 2d:I32_LOAD8_U 
   2e:I32_LOAD16_S 2f:I32_LOAD16_U 30:I64_LOAD8_S 31:I64_LOAD8_U 32:I64_LOAD16_S 33:I64_LOAD16_U 34:I64_LOAD32_S 
   35:I64_LOAD32_U 36:I32_STORE 37:I64_STORE 38:F32_STORE 39:F64_STORE 3a:I32_STORE8 3b:I32_STORE16 3c:I64_STORE8 
   3d:I64_STORE16 3e:I64_STORE32 3f:MEMORY_SIZE 40:MEMORY_GROW 41:I32_CONST 42:I64_CONST 43:F32_CONST 44:F64_CONST 
   45:I32_EQZ 46:I32_EQ 47:I32_NE 48:I32_LT_S 49:I32_LT_U 4a:I32_GT_S 4b:I32_GT_U 4c:I32_LE_S 4d:I32_LE_U 
   4e:I32_GE_S 4f:I32_GE_U 50:I64_EQZ 51:I64_EQ 52:I64_NE 53:I64_LT_S 54:I64_LT_U 55:I64_GT_S 56:I64_GT_U 
   57:I64_LE_S 58:I64_LE_U 59:I64_GE_S 5a:I64_GE_U 5b:F32_EQ 5c:F32_NE 5d:F32_LT 5e:F32_GT 5f:F32_LE 60:F32_GE 
   61:F64_EQ 62:F64_NE 63:F64_LT 64:F64_GT 65:F64_LE 66:F64_GE 67:I32_CLZ 68:I32_CTZ 69:I32_POPCNT 6a:I32_ADD 
   6b:I32_SUB 6c:I32_MUL 6d:I32_DIV_S 6e:I32_DIV_U 6f:I32_REM_S 70:I32_REM_U 71:I32_AND 72:I32_OR 73:I32_XOR 
   74:I32_SHL 75:I32_SHR_S 76:I32_SHR_U 77:I32_ROTL 78:I32_ROTR 79:I64_CLZ 7a:I64_CTZ 7b:I64_POPCNT 7c:I64_ADD 
   7d:I64_SUB 7e:I64_MUL 7f:I64_DIV_S 80:I64_DIV_U 81:I64_REM_S 82:I64_REM_U 83:I64_AND 84:I64_OR 85:I64_XOR 
   86:I64_SHL 87:I64_SHR_S 88:I64_SHR_U 89:I64_ROTL 8a:I64_ROTR 8b:F32_ABS 8c:F32_NEG 8d:F32_CEIL 8e:F32_FLOOR 
   8f:F32_TRUNC 90:F32_NEAREST 91:F32_SQRT 92:F32_ADD 93:F32_SUB 94:F32_MUL 95:F32_DIV 96:F32_MIN 97:F32_MAX 
   98:F32_COPYSIGN 99:F64_ABS 9a:F64_NEG 9b:F64_CEIL 9c:F64_FLOOR 9d:F64_TRUNC 9e:F64_NEAREST 9f:F64_SQRT 
   a0:F64_ADD a1:F64_SUB a2:F64_MUL a3:F64_DIV a4:F64_MIN a5:F64_MAX a6:F64_COPYSIGN a7:I32_WRAP_I64 
   a8:I32_TRUNC_F32_S a9:I32_TRUNC_F32_U aa:I32_TRUNC_F64_S ab:I32_TRUNC_F64_U ac:I64_EXTEND_I32_S 
   ad:I64_EXTEND_I32_U ae:I64_TRUNC_F32_S af:I64_TRUNC_F32_U b0:I64_TRUNC_F64_S b1:I64_TRUNC_F64_U 
   b2:F32_CONVERT_I32_S b3:F32_CONVERT_I32_U b4:F32_CONVERT_I64_S b5:F32_CONVERT_I64_U b6:F32_DEMOTE_F64 
   b7:F64_CONVERT_I32_S b8:F64_CONVERT_I32_U b9:F64_CONVERT_I64_S ba:F64_CONVERT_I64_U bb:F64_PROMOTE_F32 
   bc:I32_REINTERPRET_F32 bd:I64_REINTERPRET_F64 be:F32_REINTERPRET_I32 bf:F64_REINTERPRET_I64 c0:I32_EXTEND_8_S 
   c1:I32_EXTEND_16_S c2:I64_EXTEND_8_S c3:I64_EXTEND_16_S c4:I64_EXTEND_32_S d0:REF_NULL d1:REF_IS_NULL 
   d2:REF_FUNC d3:REF_EQ d4:REF_AS_NON_NULL d5:BR_ON_NULL d6:BR_ON_NON_NULL fb00:STRUCT_NEW 
   fb01:STRUCT_NEW_DEFAULT fb02:STRUCT_GET fb03:STRUCT_GET_S fb04:STRUCT_GET_U fb05:STRUCT_SET fb06:ARRAY_NEW 
   fb07:ARRAY_NEW_DEFAULT fb08:ARRAY_NEW_FIXED fb09:ARRAY_NEW_DATA fb0a:ARRAY_NEW_ELEM fb0b:ARRAY_GET 
   fb0c:ARRAY_GET_S fb0d:ARRAY_GET_U fb0e:ARRAY_SET fb0f:ARRAY_LEN fb10:ARRAY_FILL fb11:ARRAY_COPY 
   fb12:ARRAY_INIT_DATA fb13:ARRAY_INIT_ELEM fb14:REF_TEST fb15:REF_TEST_NULL fb16:CAST_TEST fb17:CAST_TEST_NULL 
   fb18:BR_ON_CAST fb19:BR_ON_CAST_FAIL fb1a:ANY_CONVERT_EXTERN fb1b:EXTERN_CONVERT_ANY fb1c:REF_I31 
   fb1d:I31_GET_S fb1e:I31_GET_U fc00:I32_TRUNC_SAT_F32_S fc01:I32_TRUNC_SAT_F32_U fc02:I32_TRUNC_SAT_F64_S 
   fc03:I32_TRUNC_SAT_F64_U fc04:I64_TRUNC_SAT_F32_S fc05:I64_TRUNC_SAT_F32_U fc06:I64_TRUNC_SAT_F64_S 
   fc07:I64_TRUNC_SAT_F64_U fc08:MEMORY_INIT fc09:DATA_DROP fc0a:MEMORY_COPY fc0b:MEMORY_FILL fc0c:TABLE_INIT 
   fc0d:ELEM_DROP fc0e:TABLE_COPY fc0f:TABLE_GROW fc10:TABLE_SIZE fc11:TABLE_FILL fd00:V128_LOAD 
   fd01:V128_LOAD8x8_S fd02:V128_LOAD8x8_U fd03:V128_LOAD16x4_S fd04:V128_LOAD16x4_U fd05:V128_LOAD32x2_S 
   fd06:V128_LOAD32x2_U fd07:V128_LOAD8_SPLAT fd08:V128_LOAD16_SPLAT fd09:V128_LOAD32_SPLAT fd0a:V128_LOAD64_SPLAT 
   fd0b:V128_STORE fd0c:V128_CONST fd0d:I8x16_SHUFFLE fd0e:I8x16_SWIZZLE fd0f:I8x16_SPLAT fd10:I16x8_SPLAT 
   fd11:I32x4_SPLAT fd12:I64x2_SPLAT fd13:F32x4_SPLAT fd14:F64x2_SPLAT fd15:I8x16_EXTRACT_LANE_S 
   fd16:I8x16_EXTRACT_LANE_U fd17:I8x16_REPLACE_LANE fd18:I16x8_EXTRACT_LANE_S fd19:I16x8_EXTRACT_LANE_U 
   fd1a:I16x8_REPLACE_LANE fd1b:I32x4_EXTRACT_LANE fd1c:I32x4_REPLACE_LANE fd1d:I64x2_EXTRACT_LANE 
   fd1e:I64x2_REPLACE_LANE fd1f:F32x4_EXTRACT_LANE fd20:F32x4_REPLACE_LANE fd21:F64x2_EXTRACT_LANE 
   fd22:F64x2_REPLACE_LANE fd23:I8x16_EQ fd24:I8x16_NE fd25:I8x16_LT_S fd26:I8x16_LT_U fd27:I8x16_GT_S 
   fd28:I8x16_GT_U fd29:I8x16_LE_S fd2a:I8x16_LE_U fd2b:I8x16_GE_S fd2c:I8x16_GE_U fd2d:I16x8_EQ fd2e:I16x8_NE 
   fd2f:I16x8_LT_S fd30:I16x8_LT_U fd31:I16x8_GT_S fd32:I16x8_GT_U fd33:I16x8_LE_S fd34:I16x8_LE_U fd35:I16x8_GE_S 
   fd36:I16x8_GE_U fd37:I32x4_EQ fd38:I32x4_NE fd39:I32x4_LT_S fd3a:I32x4_LT_U fd3b:I32x4_GT_S fd3c:I32x4_GT_U 
   fd3d:I32x4_LE_S fd3e:I32x4_LE_U fd3f:I32x4_GE_S fd40:I32x4_GE_U fd41:F32x4_EQ fd42:F32x4_NE fd43:F32x4_LT 
   fd44:F32x4_GT fd45:F32x4_LE fd46:F32x4_GE fd47:F64x2_EQ fd48:F64x2_NE fd49:F64x2_LT fd4a:F64x2_GT fd4b:F64x2_LE 
   fd4c:F64x2_GE fd4d:V128_NOT fd4e:V128_AND fd4f:V128_ANDNOT fd50:V128_OR fd51:V128_XOR fd52:V128_BITSELECT 
   fd53:V128_ANY_TRUE fd54:V128_LOAD8_LANE fd55:V128_LOAD16_LANE fd56:V128_LOAD32_LANE fd57:V128_LOAD64_LANE 
   fd58:V128_STORE8_LANE fd59:V128_STORE16_LANE fd5a:V128_STORE32_LANE fd5b:V128_STORE64_LANE 
   fd5c:V128_LOAD32_ZERO fd5d:V128_LOAD64_ZERO fd5e:F32x4_DEMOTE_LOW_F64x2_ZERO fd5f:F64x2_PROMOTE_LOW_F32x4 
   fd60:I8x16_ABS fd61:I8x16_NEG fd62:I8x16_POPCNT fd63:I8x16_ALL_TRUE fd64:I8x16_BITMASK 
   fd65:I8x16_NARROW_I16x8_S fd66:I8x16_NARROW_I16x8_U fd67:F32x4_CEIL fd68:F32x4_FLOOR fd69:F32x4_TRUNC 
   fd6a:F32x4_NEAREST fd6b:I8x16_SHL fd6c:I8x16_SHR_S fd6d:I8x16_SHR_U fd6e:I8x16_ADD fd6f:I8x16_ADD_SAT_S 
   fd70:I8x16_ADD_SAT_U fd71:I8x16_SUB fd72:I8x16_SUB_SAT_S fd73:I8x16_SUB_SAT_U fd74:F64x2_CEIL fd75:F64x2_FLOOR 
   fd76:I8x16_MIN_S fd77:I8x16_MIN_U fd78:I8x16_MAX_S fd79:I8x16_MAX_U fd7a:F64x2_TRUNC fd7b:I8x16_AVGR_U 
   fd7c:I16x8_EXTADD_PAIRWISE_I8x16_S fd7d:I16x8_EXTADD_PAIRWISE_I8x16_U fd7e:I32x4_EXTADD_PAIRWISE_I16x8_S 
   fd7f:I32x4_EXTADD_PAIRWISE_I16x8_U fd80:I16x8_ABS fd81:I16x8_NEG fd82:I16x8_Q15MULR_SAT_S fd83:I16x8_ALL_TRUE 
   fd84:I16x8_BITMASK fd85:I16x8_NARROW_I32x4_S fd86:I16x8_NARROW_I32x4_U fd87:I16x8_EXTEND_LOW_I8x16_S 
   fd88:I16x8_EXTEND_HIGH_I8x16_S fd89:I16x8_EXTEND_LOW_I8x16_U fd8a:I16x8_EXTEND_HIGH_I8x16_U fd8b:I16x8_SHL 
   fd8c:I16x8_SHR_S fd8d:I16x8_SHR_U fd8e:I16x8_ADD fd8f:I16x8_ADD_SAT_S fd90:I16x8_ADD_SAT_U fd91:I16x8_SUB 
   fd92:I16x8_SUB_SAT_S fd93:I16x8_SUB_SAT_U fd94:F64x2_NEAREST fd95:I16x8_MUL fd96:I16x8_MIN_S fd97:I16x8_MIN_U 
   fd98:I16x8_MAX_S fd99:I16x8_MAX_U fd9b:I16x8_AVGR_U fd9c:I16x8_EXTMUL_LOW_I8x16_S 
   fd9d:I16x8_EXTMUL_HIGH_I8x16_S fd9e:I16x8_EXTMUL_LOW_I8x16_U fd9f:I16x8_EXTMUL_HIGH_I8x16_U fda0:I32x4_ABS 
   fda1:I32x4_NEG fda3:I32x4_ALL_TRUE fda4:I32x4_BITMASK fda7:I32x4_EXTEND_LOW_I16x8_S 
   fda8:I32x4_EXTEND_HIGH_I16x8_S fda9:I32x4_EXTEND_LOW_I16x8_U fdaa:I32x4_EXTEND_HIGH_I16x8_U fdab:I32x4_SHL 
   fdac:I32x4_SHR_S fdad:I32x4_SHR_U fdae:I32x4_ADD fdb1:I32x4_SUB fdb5:I32x4_MUL fdb6:I32x4_MIN_S 
   fdb7:I32x4_MIN_U fdb8:I32x4_MAX_S fdb9:I32x4_MAX_U fdba:I32x4_DOT_I16x8_S fdbc:I32x4_EXTMUL_LOW_I16x8_S 
   fdbd:I32x4_EXTMUL_HIGH_I16x8_S fdbe:I32x4_EXTMUL_LOW_I16x8_U fdbf:I32x4_EXTMUL_HIGH_I16x8_U fdc0:I64x2_ABS 
   fdc1:I64x2_NEG fdc3:I64x2_ALL_TRUE fdc4:I64x2_BITMASK fdc7:I64x2_EXTEND_LOW_I32x4_S 
   fdc8:I64x2_EXTEND_HIGH_I32x4_S fdc9:I64x2_EXTEND_LOW_I32x4_U fdca:I64x2_EXTEND_HIGH_I32x4_U fdcb:I64x2_SHL 
   fdcc:I64x2_SHR_S fdcd:I64x2_SHR_U fdce:I64x2_ADD fdd1:I64x2_SUB fdd5:I64x2_MUL fdd6:I64x2_EQ fdd7:I64x2_NE 
   fdd8:I64x2_LT_S fdd9:I64x2_GT_S fdda:I64x2_LE_S fddb:I64x2_GE_S fddc:I64x2_EXTMUL_LOW_I32x4_S 
   fddd:I64x2_EXTMUL_HIGH_I32x4_S fdde:I64x2_EXTMUL_LOW_I32x4_U fddf:I64x2_EXTMUL_HIGH_I32x4_U fde0:F32x4_ABS 
   fde1:F32x4_NEG fde3:F32x4_SQRT fde4:F32x4_ADD fde5:F32x4_SUB fde6:F32x4_MUL fde7:F32x4_DIV fde8:F32x4_MIN 
   fde9:F32x4_MAX fdea:F32x4_PMIN fdeb:F32x4_PMAX fdec:F64x2_ABS fded:F64x2_NEG fdef:F64x2_SQRT fdf0:F64x2_ADD 
   fdf1:F64x2_SUB fdf2:F64x2_MUL fdf3:F64x2_DIV fdf4:F64x2_MIN fdf5:F64x2_MAX fdf6:F64x2_PMIN fdf7:F64x2_PMAX 
   fdf8:I32x4_TRUNC_SAT_F32X4_S fdf9:I32x4_TRUNC_SAT_F32X4_U fdfa:F32x4_CONVERT_I32x4_S fdfb:F32x4_CONVERT_I32x4_U 
   fdfc:I32x4_TRUNC_SAT_F64x2_S_ZERO fdfd:I32x4_TRUNC_SAT_F64x2_U_ZERO fdfe:F64x2_CONVERT_LOW_I32x4_S 
   fdff:F64x2_CONVERT_LOW_I32x4_U fe00:MEM_ATOMIC_NOTIFY fe01:MEM_ATOMIC_WAIT32 fe02:MEM_ATOMIC_WAIT64 
   fe03:ATOMIC_FENCE fe10:I32_ATOMIC_LOAD fe11:I64_ATOMIC_LOAD fe12:I32_ATOMIC_LOAD8_U fe13:I32_ATOMIC_LOAD16_U 
   fe14:I64_ATOMIC_LOAD8_U fe15:I64_ATOMIC_LOAD16_U fe16:I64_ATOMIC_LOAD32_U fe17:I32_ATOMIC_STORE 
   fe18:I64_ATOMIC_STORE fe19:I32_ATOMIC_STORE8 fe1a:I32_ATOMIC_STORE16 fe1b:I64_ATOMIC_STORE8 
   fe1c:I64_ATOMIC_STORE16 fe1d:I64_ATOMIC_STORE32 fe1e:I32_ATOMIC_RMW_ADD fe1f:I64_ATOMIC_RMW_ADD 
   fe20:I32_ATOMIC_RMW8_ADD_U fe21:I32_ATOMIC_RMW16_ADD_U fe22:I64_ATOMIC_RMW8_ADD_U fe23:I64_ATOMIC_RMW16_ADD_U 
   fe24:I64_ATOMIC_RMW32_ADD_U fe25:I32_ATOMIC_RMW_SUB fe26:I64_ATOMIC_RMW_SUB fe27:I32_ATOMIC_RMW8_SUB_U 
   fe28:I32_ATOMIC_RMW16_SUB_U fe29:I64_ATOMIC_RMW8_SUB_U fe2a:I64_ATOMIC_RMW16_SUB_U fe2b:I64_ATOMIC_RMW32_SUB_U 
   fe2c:I32_ATOMIC_RMW_AND fe2d:I64_ATOMIC_RMW_AND fe2e:I32_ATOMIC_RMW8_AND_U fe2f:I32_ATOMIC_RMW16_AND_U 
   fe30:I64_ATOMIC_RMW8_AND_U fe31:I64_ATOMIC_RMW16_AND_U fe32:I64_ATOMIC_RMW32_AND_U fe33:I32_ATOMIC_RMW_OR 
   fe34:I64_ATOMIC_RMW_OR fe35:I32_ATOMIC_RMW8_OR_U fe36:I32_ATOMIC_RMW16_OR_U fe37:I64_ATOMIC_RMW8_OR_U 
   fe38:I64_ATOMIC_RMW16_OR_U fe39:I64_ATOMIC_RMW32_OR_U fe3a:I32_ATOMIC_RMW_XOR fe3b:I64_ATOMIC_RMW_XOR 
   fe3c:I32_ATOMIC_RMW8_XOR_U fe3d:I32_ATOMIC_RMW16_XOR_U fe3e:I64_ATOMIC_RMW8_XOR_U fe3f:I64_ATOMIC_RMW16_XOR_U 
   fe40:I64_ATOMIC_RMW32_XOR_U fe41:I32_ATOMIC_RMW_XCHG fe42:I64_ATOMIC_RMW_XCHG fe43:I32_ATOMIC_RMW8_XCHG_U 
   fe44:I32_ATOMIC_RMW16_XCHG_U fe45:I64_ATOMIC_RMW8_XCHG_U fe46:I64_ATOMIC_RMW16_XCHG_U 
   fe47:I64_ATOMIC_RMW32_XCHG_U fe48:I32_ATOMIC_RMW_CMPXCHG fe49:I64_ATOMIC_RMW_CMPXCHG 
   fe4a:I32_ATOMIC_RMW8_CMPXCHG_U fe4b:I32_ATOMIC_RMW16_CMPXCHG_U fe4c:I64_ATOMIC_RMW8_CMPXCHG_U 
   fe4d:I64_ATOMIC_RMW16_CMPXCHG_U fe4e:I64_ATOMIC_RMW32_CMPXCHG_U   ")

;; ── small helpers ───────────────────────────────────────────────────────────────────────────────────────────────

(defn- ws
  "the space/newline-separated words of t"
  [t]
  (let [n (count t)]
    (loop [i 0 st -1 out []]
      (if (< i n)
        (let [c (.charCodeAt t i) sep (or (= c 32) (= c 10))]
          (cond (and sep (>= st 0)) (recur (+ i 1) -1 (conj out (subs t st i)))
                sep (recur (+ i 1) -1 out)
                (< st 0) (recur (+ i 1) i out)
                :else (recur (+ i 1) st out)))
        (if (>= st 0) (conj out (subs t st n)) out)))))

(defn- hexval [t]
  (loop [i 0 r 0]
    (if (< i (count t))
      (let [c (.charCodeAt t i) d (if (<= c 57) (- c 48) (+ 10 (- c 97)))] (recur (+ i 1) (+ (* r 16) d)))
      r)))

(def ^:private opname
  (into {} (map (fn [e] (let [k (.indexOf e ":")] [(hexval (subs e 0 k)) (subs e (+ k 1))])) (ws optable-text))))

(defn- ends-with? [s x] (and (>= (count s) (count x)) (= (subs s (- (count s) (count x))) x)))
(defn- starts-with? [s x] (and (>= (count s) (count x)) (= (subs s 0 (count x)) x)))
(defn- has? [s x] (>= (.indexOf s x) 0))

(defn- unsupported [msg] (throw (ex-info msg {:modi/unsupported true})))
(defn- unsupported? [e] (true? (:modi/unsupported (ex-data e))))

;; ── LEB128 and raw bytes over 64-bit longs ──────────────────────────────────────────────────────────────────────

(defn- ru "the unsigned LEB128 at p" [s p]
  (loop [p p r 0 sh 0]
    (let [c (.charCodeAt s p) r (bit-or r (bit-shift-left (bit-and c 127) sh))]
      (if (< c 128) r (recur (+ p 1) r (+ sh 7))))))

(defn- rs "the signed LEB128 at p, as a 64-bit long" [s p]
  (loop [p p r 0 sh 0]
    (let [c (.charCodeAt s p) r (bit-or r (bit-shift-left (bit-and c 127) sh)) sh (+ sh 7)]
      (if (< c 128)
        (if (and (< sh 64) (not= 0 (bit-and c 64))) (bit-or r (bit-shift-left -1 sh)) r)
        (recur (+ p 1) r sh)))))

(defn- le "the n-byte little-endian value at p" [s p n]
  (loop [i (- n 1) r 0]
    (if (< i 0) r (recur (- i 1) (bit-or (bit-shift-left r 8) (.charCodeAt s (+ p i)))))))

(def ^:private M32 0xffffffff)
(defn- lo32 [v] (bit-and v M32))
(defn- hi32 [v] (unsigned-bit-shift-right v 32))
(defn- int32 "Java's (int) v: the low 32 bits, signed" [v]
  (let [x (bit-and v M32)] (if (>= x 2147483648) (- x 4294967296) x)))

;; ── the ISA: names in order; aot/vs-interp.c's ISA list must equal it ───────────────────────────────────────────

(def ^:private NUMERIC (ws (str
  "I32_EQZ I32_EQ I32_NE I32_LT_S I32_LT_U I32_GT_S I32_GT_U I32_LE_S I32_LE_U I32_GE_S I32_GE_U "
  "I32_CLZ I32_CTZ I32_POPCNT I32_ADD I32_SUB I32_MUL I32_DIV_S I32_DIV_U I32_REM_S I32_REM_U I32_AND "
  "I32_OR I32_XOR I32_SHL I32_SHR_S I32_SHR_U I32_ROTL I32_ROTR "
  "I64_EQZ I64_EQ I64_NE I64_LT_S I64_LT_U I64_GT_S I64_GT_U I64_LE_S I64_LE_U I64_GE_S I64_GE_U "
  "I64_CLZ I64_CTZ I64_POPCNT I64_ADD I64_SUB I64_MUL I64_DIV_S I64_DIV_U I64_REM_S I64_REM_U I64_AND "
  "I64_OR I64_XOR I64_SHL I64_SHR_S I64_SHR_U I64_ROTL I64_ROTR "
  "F32_EQ F32_NE F32_LT F32_GT F32_LE F32_GE F64_EQ F64_NE F64_LT F64_GT F64_LE F64_GE "
  "F32_ABS F32_NEG F32_CEIL F32_FLOOR F32_TRUNC F32_NEAREST F32_SQRT F32_ADD F32_SUB F32_MUL F32_DIV "
  "F32_MIN F32_MAX F32_COPYSIGN F64_ABS F64_NEG F64_CEIL F64_FLOOR F64_TRUNC F64_NEAREST F64_SQRT F64_ADD "
  "F64_SUB F64_MUL F64_DIV F64_MIN F64_MAX F64_COPYSIGN "
  "I32_WRAP_I64 I32_TRUNC_F32_S I32_TRUNC_F32_U I32_TRUNC_F64_S I32_TRUNC_F64_U I64_EXTEND_I32_S "
  "I64_EXTEND_I32_U I64_TRUNC_F32_S I64_TRUNC_F32_U I64_TRUNC_F64_S I64_TRUNC_F64_U F32_CONVERT_I32_S "
  "F32_CONVERT_I32_U F32_CONVERT_I64_S F32_CONVERT_I64_U F32_DEMOTE_F64 F64_CONVERT_I32_S F64_CONVERT_I32_U "
  "F64_CONVERT_I64_S F64_CONVERT_I64_U F64_PROMOTE_F32 I32_EXTEND_8_S I32_EXTEND_16_S I64_EXTEND_8_S "
  "I64_EXTEND_16_S I64_EXTEND_32_S I32_TRUNC_SAT_F32_S I32_TRUNC_SAT_F32_U I32_TRUNC_SAT_F64_S "
  "I32_TRUNC_SAT_F64_U I64_TRUNC_SAT_F32_S I64_TRUNC_SAT_F32_U I64_TRUNC_SAT_F64_S I64_TRUNC_SAT_F64_U")))

(def ^:private IMM (ws (str
  "I32_ADD I32_MUL I32_AND I32_OR I32_XOR I32_SHL I32_SHR_S I32_SHR_U I32_EQ I32_NE I32_LT_S I32_LT_U "
  "I32_GT_S I32_GT_U I32_LE_S I32_LE_U I32_GE_S I32_GE_U "
  "I64_ADD I64_MUL I64_AND I64_OR I64_XOR I64_SHL I64_SHR_S I64_SHR_U I64_EQ I64_NE I64_LT_S I64_LT_U "
  "I64_GT_S I64_GT_U I64_LE_S I64_LE_U I64_GE_S I64_GE_U I32_ROTL I32_ROTR I64_ROTL I64_ROTR")))

(def ^:private FUSED (ws (str
  "BR_EQ BR_NE BR_LT_S BR_LT_U BR_GT_S BR_GT_U BR_LE_S BR_LE_U BR_GE_S BR_GE_U "
  "BR_EQ_I BR_NE_I BR_LT_S_I BR_LT_U_I BR_GT_S_I BR_GT_U_I BR_LE_S_I BR_LE_U_I BR_GE_S_I BR_GE_U_I "
  "BRG BRGNOT")))

(def ^:private NEG
  (into {} (map (fn [pr] (let [k (.indexOf pr ":")] [(subs pr 0 k) (subs pr (+ k 1))]))
                (ws "EQ:NE NE:EQ LT_S:GE_S LT_U:GE_U GT_S:LE_S GT_U:LE_U LE_S:GT_S LE_U:GT_U GE_S:LT_S GE_U:LT_U"))))

(def ^:private OTHER (ws (str
  "UNREACHABLE BR BRIF BRIFNOT BRTABLE BROUT RET RET0 LOOP TRY THROW THROWREF CALL CALLI "
  "MOV CONST32 CONST64 SELECT GGET GSET REFFUNC "
  "LD32 LD64 LD8S32 LD8U LD16S32 LD16U LD8S64 LD16S64 LD32S64 LD32U ST8 ST16 ST32 ST64 "
  "MSIZE MGROW MFILL MCOPY MINIT DDROP "
  "ALD8 ALD16 ALD32 ALD64 AST8 AST16 AST32 AST64 "
  "AADD8 AADD16 AADD32 AADD64 ASUB8 ASUB16 ASUB32 ASUB64 AAND8 AAND16 AAND32 AAND64 "
  "AOR8 AOR16 AOR32 AOR64 AXOR8 AXOR16 AXOR32 AXOR64 AXCHG8 AXCHG16 AXCHG32 AXCHG64 "
  "ACMPXCHG8 ACMPXCHG16 ACMPXCHG32 ACMPXCHG64 AWAIT32 AWAIT64 ANOTIFY AFENCE "
  "TGET TSET TSIZE TGROW TFILL TCOPY TINIT EDROP "
  "CALLN CALLIN RETN")))

(def ^:private ISA (vec (concat OTHER NUMERIC (map (fn [s] (str s "_I")) IMM) FUSED)))
(def ^:private OP (zipmap ISA (range (count ISA))))
(def ^:private NUMERIC-SET (set NUMERIC))

(def ^:private SWAP
  (into {} (map (fn [pr] (let [k (.indexOf pr ":")] [(subs pr 0 k) (subs pr (+ k 1))]))
                (ws "LT_S:GT_S LT_U:GT_U GT_S:LT_S GT_U:LT_U LE_S:GE_S LE_U:GE_U GE_S:LE_S GE_U:LE_U EQ:EQ NE:NE ADD:ADD MUL:MUL AND:AND OR:OR XOR:XOR"))))

(defn- op [name]
  (let [k (get OP name)] (if (nil? k) (throw (ex-info (str "not in the ISA: " name) {})) k)))

(defn- unary? [n]
  (or (ends-with? n "_EQZ") (ends-with? n "_CLZ") (ends-with? n "_CTZ") (ends-with? n "_POPCNT")
      (and (starts-with? n "F")
           (some (fn [u] (ends-with? n u)) ["_ABS" "_NEG" "_CEIL" "_FLOOR" "_TRUNC" "_NEAREST" "_SQRT"]))
      (has? n "_WRAP_") (has? n "_EXTEND") (has? n "_TRUNC_") (has? n "_CONVERT_") (has? n "_DEMOTE_")
      (has? n "_PROMOTE_")))

(defn- result-of [n]
  (if (some (fn [c] (ends-with? n c))
            ["_EQZ" "_EQ" "_NE" "_LT" "_GT" "_LE" "_GE" "_LT_S" "_LT_U" "_GT_S" "_GT_U" "_LE_S" "_LE_U" "_GE_S" "_GE_U"])
    "i"
    (let [p (subs n 0 3)] (cond (= p "I32") "i" (= p "I64") "l" (= p "F32") "f" :else "d"))))

;; ── value types ─────────────────────────────────────────────────────────────────────────────────────────────────

(defn- vt-end "the offset after the value type at p" [s p]
  (let [t (.charCodeAt s p)] (if (or (= t 0x63) (= t 0x64)) (w/leb-end s (+ p 1)) (+ p 1))))

(defn- letter "ModI.letter of the value type whose first byte is t" [t]
  (cond (= t 0x7f) "i" (= t 0x7e) "l" (= t 0x7d) "f" (= t 0x7c) "d"
        (or (= t 0x70) (= t 0x6f) (= t 0x69) (= t 0x63) (= t 0x64) (= t 0x6e) (= t 0x6d) (= t 0x6c) (= t 0x6b)
            (= t 0x6a) (= t 0x71) (= t 0x72) (= t 0x73) (= t 0x74)) "r"
        (= t 0x7b) (unsupported "value type V128")
        :else (unsupported (str "value type " t))))

(defn- read-vts "n value types from p -> [first-bytes end]" [s p n]
  (loop [i 0 p p out []]
    (if (< i n) (recur (+ i 1) (vt-end s p) (conj out (.charCodeAt s p))) [out p])))

(defn- read-type "type at [a b): [param-bytes result-bytes]" [s a]
  (let [np (ru s (+ a 1)) [ps q] (read-vts s (w/leb-end s (+ a 1)) np)
        nr (ru s q) [rs _] (read-vts s (w/leb-end s q) nr)]
    [ps rs]))

(defn- letters [ts] (mapv letter ts))
(defn- sig-str [[ps rs]] (str (apply str (map letter ps)) ":" (apply str (map letter rs))))

;; ── the output: little-endian 32-bit words; strings and byte runs padded to a word ─────────────────────────────
;; An Out is a volatile vector of items: a number is one word, a string is its bytes (padded on write).

(defn- out [] (volatile! (transient [])))
(defn- u32 [o v] (vswap! o conj! (lo32 v)))
(defn- u64 [o v] (u32 o (lo32 v)) (u32 o (hi32 v)))
(defn- obytes [o x] (u32 o (.-length x)) (vswap! o conj! x))
(defn- pad4 [n] (* 4 (quot (+ n 3) 4)))

(defn- out-size [items]
  (reduce (fn [a x] (if (number? x) (+ a 4) (+ a (pad4 (.-length x))))) 0 items))

(defn- put-items [buf p items]
  (reduce (fn [p x]
            (if (number? x)
              (do (by/put8 buf p (bit-and x 255))
                  (by/put8 buf (+ p 1) (bit-and (unsigned-bit-shift-right x 8) 255))
                  (by/put8 buf (+ p 2) (bit-and (unsigned-bit-shift-right x 16) 255))
                  (by/put8 buf (+ p 3) (bit-and (unsigned-bit-shift-right x 24) 255))
                  (+ p 4))
              (let [n (.-length x) q (if (> n 0) (by/put-str buf p x) p) e (+ p (pad4 n))]
                (loop [q (+ p n)] (when (< q e) (by/put8 buf q 0) (recur (+ q 1))))
                e)))
          p items))

;; ── the module ──────────────────────────────────────────────────────────────────────────────────────────────────

(defn- sec [m id] (w/section m id))

(defn- const-first
  "the first instruction of the constant expression at p -> [opcode operand]"
  [s p]
  (let [o (.charCodeAt s p) q (+ p 1)]
    (cond (= o 0x41) [o (rs s q)]
          (= o 0x42) [o (rs s q)]
          (= o 0x43) [o (le s q 4)]
          (= o 0x44) [o (le s q 8)]
          (= o 0x23) [o (ru s q)]
          (= o 0xd2) [o (ru s q)]
          (= o 0xd0) [o 0]
          (= o 0x0b) [nil 0]
          :else [o 0])))

(defn- const-end "the offset after the constant expression at p" [s p]
  (loop [p p] (if (= (.charCodeAt s p) 0x0b) (+ p 1) (recur (w/instr-end s p)))))

(defn- const-expr
  "ModI.constExpr: kind 0 = bits, 1 = global.get g, 2 = ref.null, 3 = ref.func f"
  [o [opc v]]
  (cond (nil? opc) (unsupported "empty constant expression")
        (or (= opc 0x41) (= opc 0x43)) (do (u32 o 0) (u64 o (lo32 v)))
        (or (= opc 0x42) (= opc 0x44)) (do (u32 o 0) (u64 o v))
        (= opc 0x23) (do (u32 o 1) (u64 o v))
        (= opc 0xd0) (do (u32 o 2) (u64 o 0))
        (= opc 0xd2) (do (u32 o 3) (u64 o v))
        :else (unsupported (str "constant expression " (get opname opc)))))

(defn- limits-at "limits at p -> [flags min max-or-nil end]" [s p]
  (let [fl (ru s p) q (w/leb-end s p) mn (ru s q) q2 (w/leb-end s q)]
    (if (odd? fl) [fl mn (ru s q2) (w/leb-end s q2)] [fl mn nil q2])))

(defn- read-module
  "the module's tables for the translation"
  [bytes]
  (let [m (w/parse bytes) s (:bytes m)
        ntypes (:ntypes m)
        types (mapv (fn [t] (read-type s (first (w/type-range m t)))) (range ntypes))
        imps (:imports m)
        ;; import fields re-read here as longs: [kind module-name name payload-offset]
        imp (mapv (fn [x] (let [[a b] (:module x) [c d] (:name x) q (+ d 1)]
                            {:kind (:kind x) :module (.slice s a b) :name (.slice s c d) :at q}))
                  imps)
        fimps (filterv (fn [x] (= 0 (:kind x))) imp)
        timps (filterv (fn [x] (= 1 (:kind x))) imp)
        mimps (filterv (fn [x] (= 2 (:kind x))) imp)
        gimps (filterv (fn [x] (= 3 (:kind x))) imp)
        tagimps (filterv (fn [x] (= 4 (:kind x))) imp)
        _ (doseq [x imp] (when (> (:kind x) 4) (unsupported (str "import of a " (:kind x) " (" (:module x) "." (:name x) ")"))))
        ;; globals: [valtype-byte mutable? init]
        gdefs (mapv (fn [g] (let [[a _] (w/global-range m g) q (vt-end s a)]
                              [(.charCodeAt s a) (= 1 (.charCodeAt s q)) (const-first s (+ q 1))]))
                    (range (:nglobals m)))
        gimp-t (mapv (fn [x] (let [q (:at x)] [(.charCodeAt s q) (= 1 (.charCodeAt s (vt-end s q)))])) gimps)
        tags-sec (sec m 13)
        tag-defs (if tags-sec
                   (let [n (ru s (first tags-sec))]
                     (loop [i 0 p (w/leb-end s (first tags-sec)) out []]
                       (if (< i n) (recur (+ i 1) (w/leb-end s (+ p 1)) (conj out (ru s (+ p 1)))) out)))
                   [])
        tag-tis (into (mapv (fn [x] (ru s (+ (:at x) 1))) tagimps) tag-defs)
        tables (let [t (sec m 4)]
                 (if t
                   (let [n (ru s (first t))]
                     (loop [i 0 p (w/leb-end s (first t)) out []]
                       (if (< i n)
                         (let [rt (.charCodeAt s p) [fl mn mx e] (limits-at s (vt-end s p))]
                           (recur (+ i 1) e (conj out [rt mn mx])))
                         out)))
                   []))
        timp-t (mapv (fn [x] (let [q (:at x) rt (.charCodeAt s q) [fl mn mx e] (limits-at s (vt-end s q))] [rt mn mx])) timps)
        mems (let [t (sec m 5)]
               (if t
                 (let [n (ru s (first t))]
                   (loop [i 0 p (w/leb-end s (first t)) out []]
                     (if (< i n)
                       (let [[fl mn mx e] (limits-at s p)] (recur (+ i 1) e (conj out [fl mn mx])))
                       out)))
                 []))
        mimp-t (mapv (fn [x] (let [[fl mn mx e] (limits-at s (:at x))] [fl mn mx])) mimps)
        datas (let [t (sec m 11)]
                (if t
                  (let [n (ru s (first t))]
                    (loop [i 0 p (w/leb-end s (first t)) out []]
                      (if (< i n)
                        (let [fl (ru s p) q (w/leb-end s p)
                              [mi q] (if (= fl 2) [(ru s q) (w/leb-end s q)] [0 q])
                              [off q] (if (= fl 1) [nil q] [(const-first s q) (const-end s q)])
                              len (ru s q) q (w/leb-end s q)]
                          (recur (+ i 1) (+ q len) (conj out {:active (not= fl 1) :mem mi :off off :data (.slice s q (+ q len))})))
                        out)))
                  []))
        elems (let [t (sec m 9)]
                (if t
                  (let [n (ru s (first t))]
                    (loop [i 0 p (w/leb-end s (first t)) out []]
                      (if (< i n)
                        (let [fl (ru s p) q (w/leb-end s p)
                              [ti q] (if (or (= fl 2) (= fl 6)) [(ru s q) (w/leb-end s q)] [0 q])
                              active (= 0 (bit-and fl 1))
                              [off q] (if active [(const-first s q) (const-end s q)] [nil q])
                              q (if (or (= fl 1) (= fl 2) (= fl 3)) (+ q 1) (if (or (= fl 5) (= fl 6) (= fl 7)) (vt-end s q) q))
                              cnt (ru s q) q (w/leb-end s q)
                              [inits q] (loop [j 0 q q acc []]
                                          (if (< j cnt)
                                            (if (< fl 4)
                                              (recur (+ j 1) (w/leb-end s q) (conj acc [0xd2 (ru s q)]))
                                              (recur (+ j 1) (const-end s q) (conj acc (const-first s q))))
                                            [acc q]))]
                          (recur (+ i 1) q (conj out {:kind (if active 0 (if (= fl 3) 2 (if (= fl 7) 2 1)))
                                                     :table ti :off off :inits inits})))
                        out)))
                  []))]
    {:m m :s s :types types :imp imp :nfi (count fimps) :fimps fimps :gimps gimps :gimp-t gimp-t :gdefs gdefs
     :timps timps :timp-t timp-t :tables tables :mimps mimps :mimp-t mimp-t :mems mems
     :tagimps tagimps :tag-tis tag-tis :datas datas :elems elems
     :sigs (volatile! []) :sig-idx (volatile! {})
     :refused (volatile! 0) :words (volatile! 0) :slots-max (volatile! 0) :refusals (volatile! [])}))

(defn- sig-of [M sg]
  (let [k (get @(:sig-idx M) sg)]
    (if k k (let [n (count @(:sigs M))] (vswap! (:sigs M) conj sg) (vswap! (:sig-idx M) assoc sg n) n))))

(defn- ftype [M f] ((:types M) (w/func-type (:m M) f)))
(defn- ngi [M] (count (:gimps M)))
(defn- gtype [M g] (if (< g (ngi M)) (first ((:gimp-t M) g)) (first ((:gdefs M) (- g (ngi M))))))
(defn- tag-types [M tag] (letters (first ((:types M) ((:tag-tis M) tag)))))

;; ── one function ────────────────────────────────────────────────────────────────────────────────────────────────

(def ^:private CONST -1)

(defn- decode-body
  "defined function i's instructions from p to e -> [opcode-codes operand-positions]; a code is the opcode byte, or
   prefix * 256 + sub for 0xfb-0xfe. An instruction the reader cannot walk ends the list there, its code kept (the
   step refuses it)."
  [s p e]
  (loop [p p ops (transient []) pos (transient [])]
    (if (< p e)
      (let [b (.charCodeAt s p)
            [code at] (if (>= b 0xfb) [(+ (* b 256) (ru s (+ p 1))) (w/leb-end s (+ p 1))] [b (+ p 1)])
            q (w/instr-end s p)]
        (if (< q 0)
          [(persistent! (conj! ops code)) (persistent! (conj! pos at))]
          (recur q (conj! ops code) (conj! pos at))))
      [(persistent! ops) (persistent! pos)])))

(defn- writes-of
  "the locals each block-like instruction's body writes (local.set / local.tee), nested bodies included"
  [s ops pos]
  (let [n (count ops)]
    (loop [i 0 open [] wr {}]
      (if (< i n)
        (let [c (ops i)]
          (cond (or (= c 0x02) (= c 0x03) (= c 0x04) (= c 0x1f)) (recur (+ i 1) (conj open i) (assoc wr i #{}))
                (or (= c 0x21) (= c 0x22))
                (if (seq open)
                  (let [t (peek open)] (recur (+ i 1) open (assoc wr t (conj (wr t) (ru s (pos i))))))
                  (recur (+ i 1) open wr))
                (= c 0x0b)
                (if (seq open)
                  (let [b (peek open) open (pop open)]
                    (if (seq open)
                      (let [t (peek open)] (recur (+ i 1) open (assoc wr t (into (wr t) (wr b)))))
                      (recur (+ i 1) open wr)))
                  (recur (+ i 1) open wr))
                :else (recur (+ i 1) open wr)))
        wr))))

(defn- new-fn [M idx ty locals]
  {:M M :idx idx :s (:s M) :params (letters (first ty)) :results (letters (second ty))
   :locals locals :nloc (count locals)
   :sk (volatile! []) :src (volatile! []) :cv (volatile! [])
   :ctrls (volatile! []) :code (volatile! []) :csigs (volatile! []) :cset (volatile! #{})
   :max-depth (volatile! 0) :try-depth (volatile! 0) :last-dst (volatile! -1) :scratch (volatile! [])
   :writes nil :ins-at (volatile! 0)})

(defn- ctrl [kind height params results ld]
  (volatile! {:kind kind :height height :params params :results results :ld ld :fixups [] :loop-pc -1
              :else-fixup -1 :unreachable false}))
(defn- branch-types [c] (if (= (:kind c) "loop") (:params c) (:results c)))

(defn- canon [F d] (+ (:nloc F) d))
(defn- ssize [F] (count @(:sk F)))
(defn- grew [F] (when (> (ssize F) @(:max-depth F)) (vreset! (:max-depth F) (ssize F))))
(defn- push* [F k s v] (vswap! (:sk F) conj k) (vswap! (:src F) conj s) (vswap! (:cv F) conj v) (grew F))
(defn- push-canon [F k] (push* F k (canon F (ssize F)) 0) (canon F (- (ssize F) 1)))
(defn- push-local [F k l] (push* F k l 0))
(defn- push-const [F k bits] (push* F k CONST bits))
(defn- spop [F] (vswap! (:sk F) pop) (vswap! (:src F) pop) (vswap! (:cv F) pop))
(defn- depth-of [F ft] (- (ssize F) 1 ft))
(defn- src-at [F d] (nth @(:src F) d))
(defn- const? [F ft] (= CONST (src-at F (depth-of F ft))))
(defn- const-of [F ft] (nth @(:cv F) (depth-of F ft)))

(defn- pc [F] (count @(:code F)))
(defn- code-at [F i] (nth @(:code F) i))
(defn- code-set! [F i v] (vswap! (:code F) assoc i v))

(defn- emit
  "an instruction; dst-at: the operand index of a retargetable destination, or -1"
  [F dst-at opc operands]
  (let [at (pc F)]
    (vswap! (:code F) (fn [c] (into (conj c opc) operands)))
    (vreset! (:last-dst F) (if (>= dst-at 0) (+ at 1 dst-at) -1))))

(defn- label [F] (vreset! (:last-dst F) -1))

(defn- const-into [F slot k bits]
  (cond (or (= k "l") (= k "d")) (emit F 0 (op "CONST64") [slot (lo32 bits) (hi32 bits)])
        (= k "r") (emit F 0 (op "CONST64") [slot 0 0])
        :else (emit F 0 (op "CONST32") [slot (lo32 bits)])))

(defn- materialize [F d]
  (let [s (src-at F d) c (canon F d)]
    (when (not= s c)
      (if (= s CONST)
        (const-into F c (nth @(:sk F) d) (nth @(:cv F) d))
        (emit F 0 (op "MOV") [c s]))
      (vswap! (:src F) assoc d c))))

(defn- materialize-for [F height]
  (let [wr (get (:writes F) @(:ins-at F))]
    (loop [d 0]
      (when (< d (ssize F))
        (let [s (src-at F d)]
          (when (or (>= d height) (and (>= s 0) (< s (:nloc F)) (or (nil? wr) (contains? wr s))))
            (materialize F d)))
        (recur (+ d 1))))))

(defn- drop-last! [F st]
  (vswap! (:code F) (fn [c] (loop [c c] (if (> (count c) st) (recur (pop c)) c))))
  (label F))

(defn- cond-branch
  "a conditional branch on an i32 slot, fused with its producer when it is the last instruction emitted; the code
   index of the target operand"
  [F if-true cnd target]
  (let [ld @(:last-dst F)
        fused (when (and (>= cnd (:nloc F)) (>= ld 0) (= (code-at F ld) cnd))
                (let [st (- ld 1) o (ISA (code-at F st))]
                  (cond (= o "I32_EQZ")
                        (let [a (code-at F (+ st 2))]
                          (drop-last! F st)
                          (emit F -1 (op (if if-true "BRIFNOT" "BRIF")) [a target])
                          (- (pc F) 1))
                        :else
                        (let [imm (ends-with? o "_I") base (if imm (subs o 0 (- (count o) 2)) o)]
                          (cond (and (starts-with? base "I32_") (contains? NEG (subs base 4)))
                                (let [c (subs base 4) a (code-at F (+ st 2)) b (code-at F (+ st 3))]
                                  (drop-last! F st)
                                  (emit F -1 (op (str "BR_" (if if-true c (NEG c)) (if imm "_I" ""))) [a b target])
                                  (- (pc F) 1))
                                (= o "GGET")
                                (let [g (code-at F (+ st 2))]
                                  (drop-last! F st)
                                  (emit F -1 (op (if if-true "BRG" "BRGNOT")) [g target])
                                  (- (pc F) 1))
                                :else nil)))))]
    (if fused
      fused
      (do (emit F -1 (op (if if-true "BRIF" "BRIFNOT")) [cnd target]) (- (pc F) 1)))))

(defn- use! "a slot holding the entry's value (a constant is put in its own slot)" [F ft]
  (let [d (depth-of F ft)] (when (= CONST (src-at F d)) (materialize F d)) (src-at F d)))

(defn- spill-local [F l except]
  (loop [d 0] (when (< d (ssize F)) (when (and (not= d except) (= (src-at F d) l)) (materialize F d)) (recur (+ d 1)))))

(defn- move-to [F ts base]
  (let [n (count ts) from (- (ssize F) n)]
    (loop [i 0]
      (when (< i n)
        (let [d (+ from i) dst (canon F (+ base i)) s (src-at F d)]
          (when (not= s dst)
            (if (= s CONST) (const-into F dst (nth @(:sk F) d) (nth @(:cv F) d)) (emit F 0 (op "MOV") [dst s]))))
        (recur (+ i 1))))))

(defn- in-place? [F ts base]
  (let [n (count ts) from (- (ssize F) n)]
    (loop [i 0] (cond (>= i n) true (not= (src-at F (+ from i)) (canon F (+ base i))) false :else (recur (+ i 1))))))

(defn- target [F depth] (let [cs @(:ctrls F)] (nth cs (- (count cs) 1 depth))))
(defn- add-fixup! [t at] (vswap! t update :fixups conj at))

(defn- jump-to [F t]
  (let [c @t tgt (if (= (:kind c) "loop") (:loop-pc c) -1) out? (< (:ld c) @(:try-depth F))]
    (if out? (emit F -1 (op "BROUT") [tgt (:ld c)]) (emit F -1 (op "BR") [tgt]))
    (when (< tgt 0) (add-fixup! t (- (pc F) (if out? 2 1))))))

(declare emit-return)

(defn- branch-to [F depth]
  (let [t (target F depth) c @t]
    (if (and (= (:kind c) "func") (= 0 @(:try-depth F)))
      (emit-return F)
      (do (move-to F (branch-types c) (:height c)) (jump-to F t)))))

(defn- emit-return [F]
  (let [rs (:results F) nr (count rs)]
    (cond (= nr 0) (emit F -1 (op "RET0") [])
          (> nr 1) (let [base (- (ssize F) nr)]
                     (move-to F rs base)
                     (emit F -1 (op "RETN") [(canon F base) nr]))
          :else (let [d (- (ssize F) 1) s (src-at F d)
                      s (if (= s CONST)
                          (do (const-into F (canon F d) (nth @(:sk F) d) (nth @(:cv F) d)) (canon F d))
                          s)]
                  (emit F -1 (op "RET") [s])))))

(defn- block-sig "a block type at p -> [params results] as letters" [F p]
  (let [s (:s F) x (.charCodeAt s p)]
    (cond (= x 0x40) [[] []]
          (or (and (>= x 0x7b) (<= x 0x7f)) (= x 0x70) (= x 0x6f) (= x 0x69) (= x 0x63) (= x 0x64)) [[] [(letter x)]]
          :else (let [t ((:types (:M F)) (rs s p))] [(letters (first t)) (letters (second t))]))))

(defn- cur [F] (peek @(:ctrls F)))

(defn- end-of-block [F b]
  (let [c @b]
    (when-not (:unreachable c)
      (loop [d (:height c)] (when (< d (ssize F)) (materialize F d) (recur (+ d 1)))))
    (loop [] (when (> (ssize F) (:height c)) (spop F) (recur)))
    (doseq [k (:results c)] (push-canon F k))))

(defn- set-unreachable! [c] (vswap! c assoc :unreachable true))

(defn- add-csig! [F k]
  (when-not (contains? @(:cset F) k) (vswap! (:cset F) conj k) (vswap! (:csigs F) conj k)))

(defn- load-op [c]
  (cond (= c 0x28) ["LD32" "i"] (= c 0x2a) ["LD32" "f"] (= c 0x29) ["LD64" "l"] (= c 0x2b) ["LD64" "d"]
        (= c 0x2c) ["LD8S32" "i"] (= c 0x2d) ["LD8U" "i"] (= c 0x2e) ["LD16S32" "i"] (= c 0x2f) ["LD16U" "i"]
        (= c 0x30) ["LD8S64" "l"] (= c 0x31) ["LD8U" "l"] (= c 0x32) ["LD16S64" "l"] (= c 0x33) ["LD16U" "l"]
        (= c 0x34) ["LD32S64" "l"] (= c 0x35) ["LD32U" "l"] :else nil))

(defn- store-op [c]
  (cond (or (= c 0x36) (= c 0x38) (= c 0x3e)) "ST32" (or (= c 0x37) (= c 0x39)) "ST64"
        (or (= c 0x3a) (= c 0x3c)) "ST8" (or (= c 0x3b) (= c 0x3d)) "ST16" :else nil))

(defn- memarg-offset "operand(1) of a memarg at p: the offset (past a memory index when bit 6 is set)" [s p]
  (let [al (ru s p) q (w/leb-end s p)] (if (= 0 (bit-and al 64)) (ru s q) (ru s (w/leb-end s q)))))

(defn- atomic-parse
  "(I32|I64)_ATOMIC_(LOAD|STORE|RMW)(8|16|32)?(_(ADD|SUB|AND|OR|XOR|XCHG|CMPXCHG))?(_U)? -> [wide kind width rmw]"
  [n]
  (when (or (starts-with? n "I32_ATOMIC_") (starts-with? n "I64_ATOMIC_"))
    (let [wide (starts-with? n "I64") r (subs n 11)
          kind (cond (starts-with? r "LOAD") "LOAD" (starts-with? r "STORE") "STORE" (starts-with? r "RMW") "RMW" :else nil)]
      (when kind
        (let [r (subs r (count kind))
              [wd r] (cond (starts-with? r "8") [8 (subs r 1)] (starts-with? r "16") [16 (subs r 2)]
                           (starts-with? r "32") [32 (subs r 2)] :else [(if wide 64 32) r])
              r (if (ends-with? r "_U") (subs r 0 (- (count r) 2)) r)
              rmw (if (starts-with? r "_") (subs r 1) nil)]
          [wide kind wd rmw])))))

(defn- atomic! [F c p]
  (let [n (get opname c "")]
    (if (not (or (starts-with? n "MEM_ATOMIC_") (has? n "_ATOMIC_")))
      false
      (let [off (memarg-offset (:s F) p)]
        (cond
          (or (= n "MEM_ATOMIC_WAIT32") (= n "MEM_ATOMIC_WAIT64"))
          (let [to (use! F 0) ex (use! F 1) a (use! F 2)]
            (spop F) (spop F) (spop F)
            (emit F 0 (op (if (ends-with? n "64") "AWAIT64" "AWAIT32")) [(canon F (ssize F)) a ex to off])
            (push-canon F "i") true)
          (= n "MEM_ATOMIC_NOTIFY")
          (let [cnt (use! F 0) a (use! F 1)]
            (spop F) (spop F)
            (emit F 0 (op "ANOTIFY") [(canon F (ssize F)) a cnt off])
            (push-canon F "i") true)
          :else
          (let [pr (atomic-parse n)]
            (if (nil? pr)
              false
              (let [[wide kind wd rmw] pr rk (if wide "l" "i")]
                (cond (= kind "LOAD")
                      (let [a (use! F 0)] (spop F) (emit F 0 (op (str "ALD" wd)) [(canon F (ssize F)) a off]) (push-canon F rk) true)
                      (= kind "STORE")
                      (let [v (use! F 0) a (use! F 1)] (spop F) (spop F) (emit F -1 (op (str "AST" wd)) [a v off]) true)
                      (= rmw "CMPXCHG")
                      (let [rp (use! F 0) ex (use! F 1) a (use! F 2)]
                        (spop F) (spop F) (spop F)
                        (emit F 0 (op (str "ACMPXCHG" wd)) [(canon F (ssize F)) a ex rp off])
                        (push-canon F rk) true)
                      :else
                      (let [v (use! F 0) a (use! F 1)]
                        (spop F) (spop F)
                        (emit F 0 (op (str "A" rmw wd)) [(canon F (ssize F)) a v off])
                        (push-canon F rk) true))))))))))

(defn- numeric! [F c]
  (let [name (get opname c)]
    (if (or (nil? name) (not (contains? NUMERIC-SET name)))
      false
      (let [o (op name) res (result-of name)]
        (if (unary? name)
          (let [a (use! F 0)] (spop F) (emit F 0 o [(canon F (ssize F)) a]) (push-canon F res) true)
          (let [pfx (subs name 0 4) base (subs name 4)
                imm (when (or (= pfx "I32_") (= pfx "I64_"))
                      (let [wide (= pfx "I64_")
                            [imm-op k swapped]
                            (cond (const? F 0)
                                  (let [k (const-of F 0)]
                                    (if (= base "SUB")
                                      [(str pfx "ADD")
                                       (if wide (if (= k -9223372036854775808) k (- k)) (lo32 (- (int32 k))))
                                       false]
                                      [name k false]))
                                  (and (const? F 1) (contains? SWAP base)) [(str pfx (SWAP base)) (const-of F 1) true]
                                  :else [nil 0 false])]
                        (when (and imm-op (contains? OP (str imm-op "_I"))
                                   (or (not wide) (and (>= k -2147483648) (<= k 2147483647))))
                          [imm-op k swapped])))]
            (if imm
              (let [[imm-op k swapped] imm a (if swapped (use! F 0) (use! F 1))]
                (spop F) (spop F)
                (emit F 0 (op (str imm-op "_I")) [(canon F (ssize F)) a (lo32 k)])
                (push-canon F res) true)
              (let [b (use! F 0) a (use! F 1)]
                (spop F) (spop F)
                (emit F 0 o [(canon F (ssize F)) a b])
                (push-canon F res) true))))))))

(defn- refuse-op [F c] (unsupported (str "opcode " (get opname c (str c)) " in function " (:idx F))))

(defn- step [F c p]
  (let [s (:s F) M (:M F) cc (cur F) cv @cc
        block-like (or (= c 0x02) (= c 0x03) (= c 0x04) (= c 0x1f))
        skip (when (:unreachable cv)
               (cond block-like (let [dead (ctrl "block" (ssize F) [] [] @(:try-depth F))]
                                  (set-unreachable! dead) (vswap! (:ctrls F) conj dead) true)
                     (= c 0x05) (not= (:kind cv) "if")
                     (= c 0x0b) false
                     :else true))]
    (when-not skip
      (cond
        (= c 0x01) nil
        (= c 0x00) (do (emit F -1 (op "UNREACHABLE") []) (set-unreachable! cc))
        (or (= c 0x02) (= c 0x03) (= c 0x04))
        (let [[ps rs*] (block-sig F p)
              cnd (when (= c 0x04) (let [x (use! F 0)] (spop F) x))
              height (- (ssize F) (count ps))]
          (materialize-for F height)
          (let [b (ctrl (cond (= c 0x02) "block" (= c 0x03) "loop" :else "if") height ps rs* @(:try-depth F))]
            (vswap! (:ctrls F) conj b)
            (cond (= c 0x03) (do (label F) (vswap! b assoc :loop-pc (pc F)) (emit F -1 (op "LOOP") []))
                  (= c 0x04) (vswap! b assoc :else-fixup (cond-branch F false cnd -1)))))
        (= c 0x05)
        (let [b (cur F)]
          (when-not (:unreachable @b)
            (loop [d (:height @b)] (when (< d (ssize F)) (materialize F d) (recur (+ d 1))))
            (emit F -1 (op "BR") [-1])
            (add-fixup! b (- (pc F) 1)))
          (label F)
          (code-set! F (:else-fixup @b) (pc F))
          (vswap! b assoc :else-fixup -1 :unreachable false)
          (loop [] (when (> (ssize F) (:height @b)) (spop F) (recur)))
          (doseq [k (:params @b)] (push-canon F k)))
        (= c 0x0b)
        (let [b (cur F)]
          (if (= (:kind @b) "func")
            (when-not (:unreachable @b) (emit-return F))
            (do
              (vswap! (:ctrls F) pop)
              (if (= (:kind @b) "try")
                (do (vswap! (:try-depth F) dec)
                    (when-not (:unreachable @b)
                      (loop [d (:height @b)] (when (< d (ssize F)) (materialize F d) (recur (+ d 1))))
                      (emit F -1 (op "BROUT") [-1 @(:try-depth F)])
                      (add-fixup! b (- (pc F) 2)))
                    (end-of-block F b)
                    (vswap! b assoc :unreachable false))
                (do (end-of-block F b)
                    (when (>= (:else-fixup @b) 0) (code-set! F (:else-fixup @b) (pc F)))))
              (label F)
              (let [end (pc F)] (doseq [k (:fixups @b)] (code-set! F k end))))))
        (= c 0x0c) (do (branch-to F (ru s p)) (set-unreachable! cc))
        (= c 0x0d)
        (let [cnd (use! F 0) _ (spop F) depth (ru s p) t (target F depth) tc @t]
          (cond (and (= (:kind tc) "func") (= 0 @(:try-depth F)))
                (let [skp (cond-branch F false cnd -1)] (emit-return F) (label F) (code-set! F skp (pc F)))
                (and (= (:ld tc) @(:try-depth F)) (in-place? F (branch-types tc) (:height tc)))
                (let [at (cond-branch F true cnd (if (= (:kind tc) "loop") (:loop-pc tc) -1))]
                  (when-not (= (:kind tc) "loop") (add-fixup! t at)))
                :else
                (let [skp (cond-branch F false cnd -1)] (branch-to F depth) (label F) (code-set! F skp (pc F)))))
        (= c 0x0e)
        (let [ix (use! F 0) _ (spop F)
              n (ru s p)
              tg (loop [k 0 q (w/leb-end s p) acc []] (if (<= k n) (recur (+ k 1) (w/leb-end s q) (conj acc (ru s q))) acc))
              at (pc F)]
          (vswap! (:code F) (fn [cd] (into (conj cd (op "BRTABLE") ix n) (repeat (+ n 1) -1))))
          (label F)
          (loop [k 0]
            (when (<= k n)
              (let [slot (+ at 3 k) t (target F (tg k)) tc @t]
                (if (and (not (and (= (:kind tc) "func") (= 0 @(:try-depth F)))) (= (:ld tc) @(:try-depth F))
                         (in-place? F (branch-types tc) (:height tc)))
                  (if (= (:kind tc) "loop") (code-set! F slot (:loop-pc tc)) (add-fixup! t slot))
                  (do (label F) (code-set! F slot (pc F)) (branch-to F (tg k)))))
              (recur (+ k 1))))
          (set-unreachable! cc))
        (= c 0x0f) (do (branch-to F (- (count @(:ctrls F)) 1)) (set-unreachable! cc))
        (= c 0x10)
        (let [f (ru s p) t (ftype M f) n (count (first t)) d0 (canon F (- (ssize F) n))
              args (mapv (fn [q] (use! F (- n 1 q))) (range n))]
          (dotimes [_ n] (spop F))
          (add-csig! F (sig-of M (sig-str t)))
          (let [nr (count (second t))]
            (when (= nr 0) (vswap! (:scratch F) conj (+ (pc F) 1)))
            (emit F (if (= nr 1) 0 -1) (op (if (> nr 1) "CALLN" "CALL")) (into [d0 f n] args))
            (doseq [r (second t)] (push-canon F (letter r)))))
        (= c 0x11)
        (let [ti (ru s p) tb (ru s (w/leb-end s p)) t ((:types M) ti)
              ix (use! F 0) _ (spop F)
              n (count (first t)) d0 (canon F (- (ssize F) n)) sg (sig-of M (sig-str t))
              args (mapv (fn [q] (use! F (- n 1 q))) (range n))]
          (dotimes [_ n] (spop F))
          (add-csig! F sg)
          (let [nr (count (second t))]
            (when (= nr 0) (vswap! (:scratch F) conj (+ (pc F) 1)))
            (emit F (if (= nr 1) 0 -1) (op (if (> nr 1) "CALLIN" "CALLI")) (into [d0 tb sg ix n] args))
            (doseq [r (second t)] (push-canon F (letter r)))))
        (= c 0x1a) (spop F)
        (= c 0x1f)
        (let [[ps rs*] (block-sig F p)
              _ (materialize-for F (- (ssize F) (count ps)))
              q0 (let [x (.charCodeAt s p)] (if (or (= x 0x40) (and (>= x 0x63) (<= x 0x7f))) (vt-end s p) (w/leb-end s p)))
              nc (ru s q0)
              at (pc F)]
          (vswap! (:code F) conj (op "TRY") nc)
          (loop [k 0 q (w/leb-end s q0)]
            (when (< k nc)
              (let [kind (.charCodeAt s q) all (>= kind 2)
                    tag (if all 0 (ru s (+ q 1)))
                    lq (if all (+ q 1) (w/leb-end s (+ q 1)))
                    lbl (ru s lq)
                    t (target F lbl) tc @t
                    npay (+ (if all 0 (count (tag-types M tag))) (if (or (= kind 1) (= kind 3)) 1 0))]
                (vswap! (:code F) conj kind (if all 0 tag))
                (let [slot (pc F)]
                  (if (= (:kind tc) "loop")
                    (vswap! (:code F) conj (:loop-pc tc))
                    (do (vswap! (:code F) conj -1) (add-fixup! t slot))))
                (vswap! (:code F) conj (if (= (:kind tc) "func") 0 (:ld tc)) (canon F (:height tc)))
                (when (> (+ (:height tc) npay) @(:max-depth F)) (vreset! (:max-depth F) (+ (:height tc) npay)))
                (recur (+ k 1) (w/leb-end s lq)))))
          (label F)
          (vswap! (:ctrls F) conj (ctrl "try" (- (ssize F) (count ps)) ps rs* @(:try-depth F)))
          (vswap! (:try-depth F) inc))
        (= c 0x08)
        (let [tag (ru s p) n (count (tag-types M tag)) vals (mapv (fn [v] (use! F (- n 1 v))) (range n))]
          (dotimes [_ n] (spop F))
          (emit F -1 (op "THROW") (into [tag n] vals))
          (set-unreachable! cc))
        (= c 0x0a) (let [e (use! F 0)] (spop F) (emit F -1 (op "THROWREF") [e]) (set-unreachable! cc))
        (= c 0xd0) (push-const F "r" 0)
        (= c 0xd1) (let [r (use! F 0)] (spop F) (emit F 0 (op "I64_EQZ") [(canon F (ssize F)) r]) (push-canon F "i"))
        (= c 0xd2) (do (emit F 0 (op "REFFUNC") [(canon F (ssize F)) (ru s p)]) (push-canon F "r"))
        (= c 0xfe03) (emit F -1 (op "AFENCE") [])
        (or (= c 0x1b) (= c 0x1c))
        (let [cnd (use! F 0) b (use! F 1) a (use! F 2) k (nth @(:sk F) (depth-of F 2))]
          (spop F) (spop F) (spop F)
          (emit F 0 (op "SELECT") [(canon F (ssize F)) a b cnd])
          (push-canon F k))
        (= c 0x20) (let [l (ru s p)] (push-local F ((:locals F) l) l))
        (or (= c 0x21) (= c 0x22))
        (let [l (ru s p) top (- (ssize F) 1)]
          (spill-local F l top)
          (let [sv (src-at F top) ld @(:last-dst F)]
            (cond (and (= sv (canon F top)) (>= ld 0) (= (code-at F ld) sv))
                  (do (code-set! F ld l) (vreset! (:last-dst F) -1) (vswap! (:src F) assoc top l))
                  (= sv CONST) (do (const-into F l (nth @(:sk F) top) (nth @(:cv F) top)) (vreset! (:last-dst F) -1))
                  (not= sv l) (emit F -1 (op "MOV") [l sv])))
          (when (= c 0x21) (spop F)))
        (= c 0x23)
        (let [g (ru s p)
              k (when (>= g (ngi M))
                  (let [[vt mut [io iv]] ((:gdefs M) (- g (ngi M)))]
                    (when (not mut)
                      (cond (or (= io 0x41) (= io 0x43)) [(letter vt) (lo32 iv)]
                            (or (= io 0x42) (= io 0x44)) [(letter vt) iv]
                            :else nil))))]
          (if k
            (push-const F (first k) (second k))
            (do (emit F 0 (op "GGET") [(canon F (ssize F)) g]) (push-canon F (letter (gtype M g))))))
        (= c 0x24) (let [g (ru s p) v (use! F 0)] (spop F) (emit F -1 (op "GSET") [g v]))
        (= c 0x41) (push-const F "i" (lo32 (rs s p)))
        (= c 0x42) (push-const F "l" (rs s p))
        (= c 0x43) (push-const F "f" (le s p 4))
        (= c 0x44) (push-const F "d" (le s p 8))
        (= c 0xbc) (vswap! (:sk F) (fn [v] (assoc v (- (count v) 1) "i")))
        (= c 0xbe) (vswap! (:sk F) (fn [v] (assoc v (- (count v) 1) "f")))
        (= c 0xbd) (vswap! (:sk F) (fn [v] (assoc v (- (count v) 1) "l")))
        (= c 0xbf) (vswap! (:sk F) (fn [v] (assoc v (- (count v) 1) "d")))
        (= c 0x3f) (do (emit F 0 (op "MSIZE") [(canon F (ssize F))]) (push-canon F "i"))
        (= c 0x40) (let [v (use! F 0)] (spop F) (emit F 0 (op "MGROW") [(canon F (ssize F)) v]) (push-canon F "i"))
        (= c 0xfc0b) (let [n (use! F 0) v (use! F 1) d (use! F 2)] (spop F) (spop F) (spop F) (emit F -1 (op "MFILL") [d v n]))
        (= c 0xfc0a) (let [n (use! F 0) v (use! F 1) d (use! F 2)] (spop F) (spop F) (spop F) (emit F -1 (op "MCOPY") [d v n]))
        (= c 0xfc08) (let [n (use! F 0) v (use! F 1) d (use! F 2)] (spop F) (spop F) (spop F) (emit F -1 (op "MINIT") [(ru s p) d v n]))
        (= c 0xfc09) (emit F -1 (op "DDROP") [(ru s p)])
        (= c 0x25) (let [i (use! F 0)] (spop F) (emit F 0 (op "TGET") [(canon F (ssize F)) (ru s p) i]) (push-canon F "r"))
        (= c 0x26) (let [v (use! F 0) i (use! F 1)] (spop F) (spop F) (emit F -1 (op "TSET") [(ru s p) i v]))
        (= c 0xfc10) (do (emit F 0 (op "TSIZE") [(canon F (ssize F)) (ru s p)]) (push-canon F "i"))
        (= c 0xfc0f) (let [n (use! F 0) v (use! F 1)] (spop F) (spop F) (emit F 0 (op "TGROW") [(canon F (ssize F)) (ru s p) v n]) (push-canon F "i"))
        (= c 0xfc11) (let [n (use! F 0) v (use! F 1) i (use! F 2)] (spop F) (spop F) (spop F) (emit F -1 (op "TFILL") [(ru s p) i v n]))
        (= c 0xfc0e) (let [n (use! F 0) v (use! F 1) d (use! F 2)] (spop F) (spop F) (spop F)
                       (emit F -1 (op "TCOPY") [(ru s p) (ru s (w/leb-end s p)) d v n]))
        (= c 0xfc0c) (let [n (use! F 0) v (use! F 1) d (use! F 2)] (spop F) (spop F) (spop F)
                       (emit F -1 (op "TINIT") [(ru s (w/leb-end s p)) (ru s p) d v n]))
        (= c 0xfc0d) (emit F -1 (op "EDROP") [(ru s p)])
        :else
        (let [ld (load-op c) st (when-not ld (store-op c))]
          (cond ld (let [a (use! F 0)] (spop F) (emit F 0 (op (first ld)) [(canon F (ssize F)) a (memarg-offset s p)]) (push-canon F (second ld)))
                st (let [v (use! F 0) a (use! F 1)] (spop F) (spop F) (emit F -1 (op st) [a v (memarg-offset s p)]))
                (atomic! F c p) nil
                (numeric! F c) nil
                :else (refuse-op F c)))))))

(defn- translate-fn
  "defined function i (index idx) -> its Out (translated, or refused with ModI's message)"
  [M i]
  (let [m (:m M) s (:s M) idx (+ (:nfi M) i) o (out)]
    (try
      (let [ty (ftype M idx)
            b (w/body-start m idx) e (w/body-end m idx)
            ngrp (ru s b)
            [locs cs] (loop [g 0 q (w/leb-end s b) acc (letters (first ty))]
                        (if (< g ngrp)
                          (let [n (ru s q) q2 (w/leb-end s q) t (.charCodeAt s q2) k (letter t)]
                            (recur (+ g 1) (vt-end s q2) (into acc (repeat n k))))
                          [acc q]))
            [ops pos] (decode-body s cs e)
            F (assoc (new-fn M idx ty locs) :writes (writes-of s ops pos))
            f (ctrl "func" 0 [] (:results F) 0)]
        (vswap! (:ctrls F) conj f)
        (loop [k 0]
          (when (< k (count ops))
            (vreset! (:ins-at F) k)
            (step F (ops k) (pos k))
            (recur (+ k 1))))
        (let [stub (pc F) nr (count (:results F))]
          (label F)
          (cond (= nr 0) (emit F -1 (op "RET0") [])
                (= nr 1) (emit F -1 (op "RET") [(canon F 0)])
                :else (emit F -1 (op "RETN") [(canon F 0) nr]))
          (doseq [k (:fixups @f)] (code-set! F k stub))
          (when (< @(:max-depth F) nr) (vreset! (:max-depth F) nr)))
        ;; the frame: locals, the stack's depths, then one scratch slot a void call writes its (absent) result to
        (let [nslots (+ (:nloc F) @(:max-depth F) 1)]
          (doseq [k @(:scratch F)] (code-set! F k (- nslots 1)))
          (u32 o 0) (u32 o (count (:params F))) (u32 o (:nloc F)) (u32 o nslots)
          (u32 o (count @(:csigs F)))
          (doseq [x @(:csigs F)] (u32 o x))
          (u32 o (pc F))
          (doseq [x @(:code F)] (u32 o x))
          (vswap! (:words M) + (pc F))
          (when (> nslots @(:slots-max M)) (vreset! (:slots-max M) nslots))
          o))
      (catch Exception ex
        (if (unsupported? ex)
          (let [o (out)]
            (u32 o 1) (obytes o (ex-message ex))
            (vswap! (:refused M) inc)
            (when (< (count @(:refusals M)) 20) (vswap! (:refusals M) conj (str "f" idx ": " (ex-message ex))))
            o)
          (throw ex))))))

;; ── the module's IR (a table with no maximum reads as Endive's TableLimits default, 10,000,000) ─────────────────────────────────────────────────────────────────────────────────────────────

(defn- letter-code [l] (.charCodeAt l 0))

(defn emit-module
  "ModI.emit: the module bytes -> {:ir the .vsi bytes (a byte string) :words :refused :slots-max :refusals}"
  [bytes]
  (let [M (read-module bytes)
        m (:m M) s (:s M) o (out)
        nfi (:nfi M) nfd (:ndef m)]
    (u32 o 0x32495356)                                   ; "VSI2"
    (u32 o (count ISA))
    (doseq [x ISA] (obytes o x))
    (let [fsig (mapv (fn [f] (sig-of M (sig-str (ftype M f)))) (range (+ nfi nfd)))
          bodies (mapv (fn [i] (translate-fn M i)) (range nfd))]
      (u32 o (count @(:sigs M)))
      (doseq [x @(:sigs M)] (obytes o x))
      ;; imports, in the module's order
      (u32 o (count (:imp M)))
      (loop [xs (:imp M) fi 0 gi 0 ti 0]
        (when (seq xs)
          (let [x (first xs) k (:kind x)]
            (obytes o (:module x)) (obytes o (:name x))
            (cond (= k 0) (do (u32 o 0) (obytes o (sig-str (ftype M fi))) (recur (rest xs) (+ fi 1) gi ti))
                  (= k 1) (do (u32 o 1) (obytes o "") (recur (rest xs) fi gi ti))
                  (= k 2) (do (u32 o 2) (obytes o "") (recur (rest xs) fi gi ti))
                  (= k 3) (let [[vt mut] ((:gimp-t M) gi)]
                            (u32 o 3) (obytes o (str (letter vt) (if mut "m" "")))
                            (recur (rest xs) fi (+ gi 1) ti))
                  :else (do (u32 o 4) (obytes o (apply str (tag-types M ti))) (recur (rest xs) fi gi (+ ti 1)))))))
      (u32 o (:nexports m))
      (dotimes [e (:nexports m)]
        (obytes o (w/export-name m e)) (u32 o (w/export-kind m e)) (u32 o (w/export-index m e)))
      (u32 o nfi)
      (u32 o (+ nfi nfd))
      (doseq [x fsig] (u32 o x))
      (u32 o (ngi M))
      (u32 o (+ (ngi M) (count (:gdefs M))))
      (doseq [[vt mut init] (:gdefs M)]
        (u32 o (bit-or (letter-code (letter vt)) (if mut 0x100 0)))
        (const-expr o init))
      (u32 o (count (:timp-t M)))
      (u32 o (+ (count (:timp-t M)) (count (:tables M))))
      (doseq [[rt mn mx] (:timp-t M)]
        (when (not= rt 0x70) (unsupported (str "an imported table of " rt)))
        (u32 o mn) (u32 o (if (nil? mx) 10000000 (min mx M32))))
      (doseq [[rt mn mx] (:tables M)]
        (when (not= rt 0x70) (unsupported (str "a table of " rt)))
        (u32 o mn) (u32 o (if (nil? mx) 10000000 (min mx M32))))
      (let [ntags (count (:tag-tis M))]
        (u32 o (count (:tagimps M)))
        (u32 o ntags)
        (dotimes [t ntags] (obytes o (apply str (tag-types M t)))))
      (let [ms (into (:mimp-t M) (:mems M))]
        (u32 o (count (:mimp-t M)))
        (u32 o (count ms))
        (doseq [[fl mn mx] ms]
          (u32 o mn) (u32 o (if (nil? mx) 65536 (min mx 65536))) (u32 o (if (= 0 (bit-and fl 2)) 0 1))))
      (u32 o (count (:datas M)))
      (doseq [d (:datas M)]
        (if (:active d)
          (do (u32 o 1) (u32 o (:mem d)) (const-expr o (:off d)))
          (do (u32 o 0) (u32 o 0) (u32 o 0) (u64 o 0)))
        (obytes o (:data d)))
      (u32 o (count (:elems M)))
      (doseq [el (:elems M)]
        (if (= 0 (:kind el))
          (do (u32 o 0) (u32 o (:table el)) (const-expr o (:off el)))
          (do (u32 o (:kind el)) (u32 o 0) (u32 o 0) (u64 o 0)))
        (u32 o (count (:inits el)))
        (doseq [[io iv] (:inits el)]
          (cond (= io 0xd2) (u32 o iv)
                (= io 0xd0) (u32 o -1)
                :else (unsupported (str "element initializer " (get opname io))))))
      (u32 o (if (nil? (:start m)) -1 (:start m)))
      (u32 o nfd)
      (let [items (persistent! @o)
            bitems (mapv (fn [b] (persistent! @b)) bodies)
            n (+ (out-size items) (reduce + 0 (map out-size bitems)))
            buf (by/leaf n)
            p (put-items buf 0 items)]
        (reduce (fn [p b] (put-items buf p b)) p bitems)
        {:ir buf :words @(:words M) :refused @(:refused M) :slots-max @(:slots-max M) :refusals @(:refusals M)}))))

;; ── the command line ────────────────────────────────────────────────────────────────────────────────────────────

(defn- now [] 0) ;; no clock in this namespace (an analyze trip, "No such namespace: System"): times are taken outside

(defn- translate-file
  "one module: read, translate, write; -> [status ms] (status 0 written, 3 refused whole)"
  [in outp]
  (let [b (slurp-bytes in) t0 (now)]
    (try
      (let [r (emit-module b) t1 (now)]
        (spit outp (binary (:ir r)))
        (binding [*out* *err*]
          (println (str "emit-i: " in " " (count b) " B -> " outp " " (.-length (:ir r)) " B (" (:words r)
                        " code words, " (:refused r) " functions refused, widest frame " (:slots-max r)
                        " slots); translate " (- t1 t0) " ms"))
          (doseq [x (:refusals r)] (println (str "emit-i: refused " x))))
        [0 (- t1 t0)])
      (catch Exception e
        (if (unsupported? e)
          (do (binding [*out* *err*] (println (str "emit-i: not translated: " (ex-message e)))) [3 0])
          (throw e))))))

(declare ws-lines)

(defn- batch
  "translate every `in out` line of the list; prints per-module ms and the total"
  [lst reps]
  (let [lines (filterv (fn [l] (and (> (count l) 0) (not= (subs l 0 1) "#"))) (ws-lines (slurp lst)))]
    (loop [r 0 worst 0]
      (if (< r reps)
        (let [t0 (now)
              st (reduce (fn [acc l]
                           (let [[in outp] (ws l)
                                 [code ms] (try (translate-file in outp)
                                                (catch Exception e
                                                  (binding [*out* *err*] (println (str "emit-i: FAILED " in ": " (ex-message e))))
                                                  [1 0]))]
                             (println (str "T " in " " ms " " code))
                             (max acc code)))
                         0 lines)]
          (println (str "BATCH rep " r " modules " (count lines) " wall " (- (now) t0) " ms"))
          (recur (+ r 1) (max worst st)))
        worst))))

(defn- ws-lines [t]
  (let [n (count t)]
    (loop [i 0 st 0 out []]
      (cond (>= i n) (if (> n st) (conj out (subs t st n)) out)
            (= (.charCodeAt t i) 10) (recur (+ i 1) (+ i 1) (conj out (subs t st i)))
            :else (recur (+ i 1) st out)))))

(defn- exit! [n] (System/exit n))

(defn- main [a]
  (cond (and (>= (count a) 2) (= (a 0) "--batch"))
        (exit! (batch (a 1) (if (and (= (count a) 4) (= (a 2) "--reps")) (parse-long (a 3)) 1)))
        (= (count a) 2)
        (exit! (first (translate-file (a 0) (a 1))))
        :else
        (do (binding [*out* *err*] (println "usage: modi <module.wasm> <out.vsi> | modi --batch <list> [--reps N]"))
            (exit! 64))))

(by/init-bytes!)
(main (vec *command-line-args*))
