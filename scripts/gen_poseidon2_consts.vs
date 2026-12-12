(ns gen-poseidon2-consts
  "gen_poseidon2_consts.vs — writes src/vs/kernel/wasm/poseidon2_consts.vs, the VALUES of the kernel's crypto constants
   page (the VS port of the former scripts/gen-poseidon2-consts, a Python script: its output byte for byte): the BN254
   Fr field constants (P, R^2 mod P, one, -P^-1 mod 2^32) and the 80 TaceoLabs Poseidon2 t=3 (x^5) round constants,
   extracted mechanically — never retyped — from the vendored Noir crate:

     aegis/noir/vendor/poseidon2/src/bn254/consts.nr :: x5_3_config()
         first_full_rc   [4][3]   the 4 opening full rounds, 3 state words each
         partial_rc      [56]     the 56 partial rounds (state word 0 only)
         second_full_rc  [4][3]   the 4 closing full rounds

   Every 256-bit value is written as four 64-bit limbs, LEAST significant first, each the hex text of one
   (wasm/i64-const \"0x...\") — so limb k lands at byte 8k of the value's 32-byte little-endian memory image (the field's
   boundary encoding). The file's header names the source path and the source's sha256 (computed here: the program
   carries its own SHA-256, constants derived from the primes); every round constant carries the source's own hex
   literal as a comment, so the table can be audited against consts.nr by eye.

     scripts/gen-poseidon2-consts                 write src/vs/kernel/wasm/poseidon2_consts.vs
     scripts/gen-poseidon2-consts --check         regenerate in memory and compare (exit 1 on drift)
     scripts/gen-poseidon2-consts --src <file>    read consts.nr from <file> (the driver stages it under build/ for the run: default the parent repo's vendor tree)

   (bash: scripts/gen-poseidon2-consts runs this program from the repository root: bin/vs run
   scripts/gen_poseidon2_consts.vs [--check] [--src <consts.nr>]). Exit 0 OK · 1 drift (--check) or a malformed source ·
   2 usage."
  (:require [vs.file :as file]
            [clojure.string :as str]))

(def P (reduce (fn [a c] (+ (* a 16N) (long (str/index-of "0123456789abcdef" (str c)))))
               0N "30644e72e131a029b85045b68181585d2833e84879b9709143e1f593f0000001"))
(def N32-EXPECTED 0xEFFFFFFF)                    ; field_bn254.vs CONST_N32
(def src-rel "aegis/noir/vendor/poseidon2/src/bn254/consts.nr")
(def out-rel "src/vs/kernel/wasm/poseidon2_consts.vs")
(def config-fn "x5_3_config")

(defn- fail [msg] (println (str "gen-poseidon2-consts: " msg)) (System/exit 1))

;; ── SHA-256 (the header names the source's digest; constants derived, not typed: the first 32 bits of the fractional
;;    parts of the square roots of the first 8 primes and the cube roots of the first 64) ──────────────────────────────

(def M32 0xFFFFFFFF)
(defn- primes [n] (take n (filter (fn [k] (and (> k 1) (not-any? (fn [d] (zero? (mod k d))) (range 2 (inc (long (Math/sqrt k))))))) (iterate inc 2))))
(defn- iroot
  "floor of the k-th root of the bigint n, by bisection"
  [k n]
  (loop [lo 0N hi (+ 1N n)]
    (if (<= (- hi lo) 1N)
      lo
      (let [mid (quot (+ lo hi) 2N)
            p (reduce * (repeat k mid))]
        (if (<= p n) (recur mid hi) (recur lo mid))))))
(def two32 4294967296N)
(def two32-shift (fn [n] (reduce * (repeat n 2N))))
(def H0 (mapv (fn [p] (long (mod (iroot 2 (* (bigint p) (two32-shift 64))) two32))) (primes 8)))
(def K (mapv (fn [p] (long (mod (iroot 3 (* (bigint p) (two32-shift 96))) two32))) (primes 64)))

(defn- rotr [x n] (bit-and (bit-or (bit-shift-right x n) (bit-shift-left x (- 32 n))) M32))
(defn- add32 [a b] (bit-and (+ a b) M32))

(defn- schedule [blk]
  (loop [w (vec blk) i 16]
    (if (= i 64)
      w
      (let [w15 (nth w (- i 15)) w2 (nth w (- i 2))
            s0 (bit-xor (rotr w15 7) (rotr w15 18) (bit-shift-right w15 3))
            s1 (bit-xor (rotr w2 17) (rotr w2 19) (bit-shift-right w2 10))]
        (recur (conj w (add32 (add32 (nth w (- i 16)) s0) (add32 (nth w (- i 7)) s1))) (inc i))))))

(defn- compress [h blk]
  (let [w (schedule blk)
        [a b c d e f g hh]
        (reduce (fn [[a b c d e f g hh] i]
                  (let [s1 (bit-xor (rotr e 6) (rotr e 11) (rotr e 25))
                        ch (bit-xor (bit-and e f) (bit-and (bit-xor e M32) g))
                        t1 (add32 (add32 (add32 hh s1) (add32 ch (nth K i))) (nth w i))
                        s0 (bit-xor (rotr a 2) (rotr a 13) (rotr a 22))
                        mj (bit-xor (bit-and a b) (bit-and a c) (bit-and b c))
                        t2 (add32 s0 mj)]
                    [(add32 t1 t2) a b c (add32 d t1) e f g]))
                h (range 64))]
  (mapv add32 h [a b c d e f g hh])))

(defn sha256-hex
  "the SHA-256 digest of the byte string s (one character per byte), as 64 lowercase hex digits"
  [s]
  (let [n (count s)
        zeros (mod (- 55 n) 64)
        bits (* n 8)
        bs (vec (concat (map (fn [i] (.charCodeAt s i)) (range n))
                        [128] (repeat zeros 0)
                        (map (fn [k] (bit-and (bit-shift-right bits (* 8 (- 7 k))) 255)) (range 8))))
        blocks (partition 64 bs)
        h (reduce (fn [h blk]
                    (compress h (mapv (fn [j] (+ (* (nth blk (* 4 j)) 16777216) (* (nth blk (+ 1 (* 4 j))) 65536)
                                                 (* (nth blk (+ 2 (* 4 j))) 256) (nth blk (+ 3 (* 4 j)))))
                                      (range 16))))
                  H0 blocks)]
    (apply str (map (fn [x] (format "%08x" x)) h))))

;; ── the source ──

(defn- strip-comments [text]
  (-> text (str/replace #"(?s)/\*.*?\*/" "") (str/replace #"//[^\n]*" "")))

(defn- matching
  "the index just past the bracket matching text[i] (an open-ch)"
  [text i open-ch close-ch]
  (loop [j i depth 0]
    (cond (>= j (count text)) (fail (str "unbalanced " open-ch close-ch " from offset " i))
          (= (nth text j) open-ch) (recur (inc j) (inc depth))
          (= (nth text j) close-ch) (if (= depth 1) (inc j) (recur (inc j) (dec depth)))
          :else (recur (inc j) depth))))

(defn- config-body [text]
  (let [m (re-find (re-pattern (str "\\bfn\\s+" config-fn "\\s*\\(\\s*\\)")) text)
        _ (when-not m (fail (str "no fn " config-fn "() in the source")))
        i (str/index-of text "{" (+ (str/index-of text m) (count m)))]
    (subs text i (matching text i \{ \}))))

(defn- field-array [body name]
  (let [m (re-find (re-pattern (str "\\b" name "\\s*:\\s*\\[")) body)
        _ (when-not m (fail (str config-fn "(): no field " name)))
        i (dec (+ (str/index-of body m) (count m)))]
    (subs body i (matching body i \[ \]))))

(defn- tok-val [tok]
  (if (str/starts-with? tok "0x")
    (reduce (fn [a c] (+ (* a 16N) (long (str/index-of "0123456789abcdef" (str c))))) 0N (str/lower-case (subs tok 2)))
    (reduce (fn [a c] (+ (* a 10N) (long (str/index-of "0123456789" (str c))))) 0N tok)))

(defn- parse-array
  "a Noir array literal of hex/decimal integers (nested) -> nested vectors of [value source-literal]"
  [s]
  (let [tokens (vec (re-seq #"\[|\]|0x[0-9a-fA-F]+|[0-9]+" s))
        pos (atom 0)]
    (letfn [(parse []
              (let [tok (nth tokens @pos)]
                (swap! pos inc)
                (cond (= tok "[") (loop [out []]
                                    (if (= (nth tokens @pos) "]")
                                      (do (swap! pos inc) out)
                                      (recur (conj out (parse)))))
                      (= tok "]") (fail "unexpected ] in an array literal")
                      :else [(tok-val tok) (str/lower-case tok)])))]
      (let [v (parse)]
        (when-not (= @pos (count tokens)) (fail "trailing tokens after an array literal"))
        v))))

(defn- two-pow [n] (reduce * (repeat n 2N)))
(defn- hex-digits [v]
  (loop [v v out ()]
    (if (zero? v) (apply str out) (recur (quot v 16N) (cons (nth "0123456789abcdef" (long (mod v 16N))) out)))))
(defn- pad-left [s n] (str (apply str (repeat (- n (count s)) "0")) s))
(defn- limbs [v]
  (mapv (fn [k] (str "\"0x" (pad-left (hex-digits (mod (quot v (two-pow (* 64 k))) (two-pow 64))) 16) "\"")) (range 4)))
(defn- fe-vec [v] (str "[" (str/join " " (limbs v)) "]"))

(defn- check-value [v what]
  (when-not (and (>= v 0N) (< v P)) (fail (str what " is not a canonical field element (>= P)"))))

(defn- rows [arr n-rows n-cols name]
  (when (or (not= (count arr) n-rows)
            (some (fn [r] (or (not (vector? r)) (some (fn [x] (not (string? (second x)))) r) (not= (count r) n-cols))) arr))
    (fail (str config-fn "(): " name " is not [" n-rows "][" n-cols "]")))
  (vec (mapcat (fn [r row] (map-indexed (fn [i [v lit]] (check-value v (str name "[" r "][" i "]")) [v lit (str "[" r "][" i "]")]) row))
               (range) arr)))

(defn- flat [arr n name]
  (when (or (not= (count arr) n) (some (fn [x] (not (string? (second x)))) arr))
    (fail (str config-fn "(): " name " is not [" n "]")))
  (vec (map-indexed (fn [k [v lit]] (check-value v (str name "[" k "]")) [v lit (str "[" k "]")]) arr)))

(defn- pad-right [s n] (str s (apply str (repeat (- n (count s)) " "))))
(defn- table
  "(def <name> [<value> …]) with one value per line, each followed by its index and source literal"
  [name entries]
  (let [last-k (dec (count entries))]
    (str/join "\n"
              (cons (str "(def " name)
                    (map-indexed (fn [k [v lit where]]
                                   (str (if (= k 0) "  [" "   ") (fe-vec v) (if (= k last-k) "])" "  ")
                                        "   ;; " (pad-right where 7) " " lit))
                                 entries)))))

(defn- inv-n32 []
  (let [m two32
        inv (reduce (fn [x _] (mod (* x (- 2N (mod (* P x) m))) m)) 1N (range 6))]
    (mod (- m inv) m)))

(defn generate [raw]
  (let [digest (sha256-hex raw)
        body (config-body (strip-comments raw))
        arr (fn [name] (parse-array (field-array body name)))
        fst (rows (arr "first_full_rc") 4 3 "first_full_rc")
        part (flat (arr "partial_rc") 56 "partial_rc")
        snd (rows (arr "second_full_rc") 4 3 "second_full_rc")
        r2 (mod (two-pow 512) P)
        n32 (inv-n32)
        _ (when-not (= n32 (bigint N32-EXPECTED))
            (fail (str "-P^-1 mod 2^32 = 0x" (hex-digits n32) ", not the field_bn254.vs CONST_N32")))
        out [";; poseidon2_consts.vs — GENERATED by vs/scripts/gen-poseidon2-consts. Do not edit by hand: regenerate."
             ";;"
             ";; The VALUES of the kernel's crypto constants page (design: docs/vs-crypto-libs/kernel-wasm-crypto-plan.md"
             ";; §KW1): the BN254 Fr field constants field_bn254.vs computes with, and the 80 TaceoLabs Poseidon2 t=3 (x^5)"
             ";; round constants, byte-for-byte from"
             ";;"
             (str ";;   source   " src-rel " :: " config-fn "()")
             (str ";;   sha256   " digest)
             ";;"
             ";; Every 256-bit value is a vector of four 64-bit limbs, LEAST significant first, each the hex text of one"
             ";; (wasm/i64-const \"0x…\"): limb k is byte 8k of the value's 32-byte little-endian image, the field's boundary"
             ";; encoding. Every value is canonical (< P); each round constant's comment is its [round][word] (or [round])"
             ";; index and the source's own hex literal. P, R^2 and -P^-1 mod 2^32 are not in the source: the generator"
             ";; computes them from P and checks N32 against field_bn254.vs."
             ";;"
             ";; Consumer: poseidon2.vs builds the constants-page init `crypto_consts_write` from these at kernel-build time"
             ";; (four (wasm/i64-store … (wasm/i64-const \"0x…\") :memory data) per value); the init stores the round"
             ";; constants canonical and converts them to Montgomery form in place. Data only — no forms, no host state."
             ";;"
             ";;   regenerate:  vs/scripts/gen-poseidon2-consts          verify:  vs/scripts/gen-poseidon2-consts --check"
             ""
             "(ns vs.kernel.wasm.poseidon2_consts {:vs/lang true})"
             ""
             ";; ── BN254 Fr field constants (field_bn254.vs CONST_P / CONST_R2 / CONST_ONE / CONST_N32) ──"
             ""
             (str ";; P = 0x" (pad-left (hex-digits P) 64))
             (str "(def field-p " (fe-vec P) ")")
             ";; R^2 mod P, R = 2^256 (the to-Montgomery multiplier)"
             (str "(def field-r2 " (fe-vec r2) ")")
             ";; 1 (canonical; the from-Montgomery multiplier)"
             (str "(def field-one " (fe-vec 1N) ")")
             ";; -P^-1 mod 2^32 (one 32-bit limb: the low half of an i64 written with wasm/i64-store32)"
             (str "(def field-n32 \"0x" (pad-left (hex-digits n32) 8) "\")")
             ""
             ";; ── Poseidon2 t=3 round constants, canonical, in permutation (= memory) order ──"
             ""
             ";; first_full_rc [4][3], row-major: round r, state word i at index 3r+i (poseidon2.vs PS_RC_FIRST)"
             (table "first-full-rc" fst)
             ""
             ";; partial_rc [56]: round r's constant, added to state word 0 (poseidon2.vs PS_RC_PART)"
             (table "partial-rc" part)
             ""
             ";; second_full_rc [4][3], row-major: round r, state word i at index 3r+i (poseidon2.vs PS_RC_SECOND)"
             (table "second-full-rc" snd)
             ""]]
    {:text (str/join "\n" out)
     :summary (str config-fn "() sha256 " (subs digest 0 16) "… — " (count fst) " + " (count part) " + " (count snd) " round constants")}))

(let [args (vec *command-line-args*)
      check? (boolean (some #{"--check"} args))
      i (or (first (keep-indexed (fn [k a] (when (= a "--src") k)) args)) -1)
      bad? (or (some (fn [a] (not (#{"--check" "--src"} a))) (if (neg? i) args (concat (subvec args 0 i) (subvec args (min (count args) (+ i 2))))))
               (and (not (neg? i)) (>= (inc i) (count args))))
      src (if (neg? i) "build/gen-stage/consts.nr" (nth args (inc i)))]
  (if bad?
    (do (println "usage: gen-poseidon2-consts [--check] [--src <consts.nr>]") (System/exit 2))
    (let [raw (try (file/read-file src)
                   (catch Exception e (fail (str "no source " src " (the vendored Noir crate lives in the parent repository; pass --src)"))))
          {:keys [text summary]} (generate raw)]
      (if check?
        (let [have (try (file/read-file out-rel) (catch Exception e nil))]
          (if (= have text)
            (println (str "gen-poseidon2-consts: OK " out-rel " matches " summary))
            (do (println (str "gen-poseidon2-consts: DRIFT " out-rel " does not match a fresh generation from " summary))
                (System/exit 1))))
        (do (file/write-file out-rel text)
            (println (str "gen-poseidon2-consts: wrote " out-rel " from " summary)))))))
