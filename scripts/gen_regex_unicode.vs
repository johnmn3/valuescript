(ns gen-regex-unicode
  "gen_regex_unicode.vs — the second Unicode blob of the regex engine: the text between `BEGIN GENERATED rx_u2` and
   `END GENERATED rx_u2` in src/vs/kernel/wasm/program_runtime.vs. The VS port of the former
   scripts/gen-regex-unicode, a Python script: its output byte for byte.

   Inputs: the JDK 21 source java/lang/Character.java (tag jdk-21+35: Character.UnicodeScript's scriptStarts / scripts /
   aliases and Character.UnicodeBlock's blockStarts / blocks / names) and the Unicode 15.0 UCD (UnicodeData.txt,
   DerivedNormalizationProps.txt: the NFC tables — combining classes, canonical decompositions, compositions with the
   composition exclusions applied). Tooling only; the engine itself is .vs.

     scripts/gen-regex-unicode <workdir> [--fetch] [--out <file>]   write the DSL text (default: stdout); --fetch downloads
                                                                    the inputs (curl) into <workdir> when absent
     scripts/gen-regex-unicode <workdir> --check                    exit 0 when program_runtime.vs already holds exactly
                                                                    this text
     bin/vs run scripts/gen_regex_unicode.vs <workdir> [--check | --out <file>]
                                                                    (the bash driver stages <workdir>'s files under the
                                                                    repository, where a program can read, and does the
                                                                    --fetch: a VS program cannot start curl)

   Measured at generation (2026-10-13): 164 scripts and 164 aliases, 1,657 script runs, 328 blocks with 757 names, 378
   block runs; 922 combining characters in 581 runs, 2,061 canonical decompositions, 941 compositions; the blob is 39,160
   bytes in 7 streams (23,208 + 15,952)."
  (:require [vs.file :as file]
            [clojure.string :as str]))

(def port-path "src/vs/kernel/wasm/program_runtime.vs")
(def begin-line "     ;; BEGIN GENERATED rx_u2 (vs/scripts/gen-regex-unicode)\n")
(def end-line "     ;; END GENERATED rx_u2\n")

(defn- fail [msg] (println (str "gen-regex-unicode: " msg)) (System/exit 1))
(defn- read-text [p] (try (file/read-file p) (catch Exception e (fail (str "cannot read " p)))))
(defn- index-from [s sub from] (or (str/index-of s sub from) (fail (str "no " (pr-str sub) " in the source"))))

(defn- parse-base [s base]
  (reduce (fn [a c] (+ (* a base) (long (str/index-of "0123456789abcdef" (str/lower-case (str c)))))) 0 s))
(defn- hex [s] (parse-base (if (str/starts-with? s "0x") (subs s 2) s) 16))
(defn- varint [n]
  (loop [n n out []]
    (let [b (bit-and n 127) n (bit-shift-right n 7)]
      (if (pos? n) (recur n (conj out (bit-or b 128))) (conj out b)))))
(defn- bytes-of [w] (mapv (fn [i] (long (.charCodeAt w i))) (range (count w))))

(defn- strip-block-comments [s]
  (loop [s s out []]
    (let [i (str/index-of s "/*")]
      (if-not i
        (apply str (conj out s))
        (let [j (str/index-of s "*/" (+ i 2))]
          (if-not j
            (apply str (conj out s))
            (recur (subs s (+ j 2)) (conj out (subs s 0 i)))))))))
(defn- strip-line-comments [s]
  (str/join "\n" (map (fn [l] (let [i (str/index-of l "//")] (if i (subs l 0 i) l))) (str/split s #"\n" -1))))

(defn- jdk [work]
  (let [src (read-text (str work "/Character.java"))
        i (index-from src "public static enum UnicodeScript" 0)
        j (index-from src "private static final int[] scriptStarts" i)
        body (subs src i j)
        body (subs body (inc (str/index-of body "{")))
        body (strip-line-comments (strip-block-comments body))
        scripts0 (mapv second (re-seq #"\b([A-Z][A-Z0-9_]*)\s*[,;]" body))
        scripts (subvec scripts0 0 (inc (count (take-while (fn [s] (not= s "UNKNOWN")) scripts0))))
        ss (index-from src "private static final int[] scriptStarts" 0)
        se (index-from src "};" ss)
        starts (mapv (fn [m] (hex (second m))) (re-seq #"(0x[0-9A-Fa-f]+)\s*," (subs src ss se)))
        sc (index-from src "private static final UnicodeScript[] scripts" 0)
        sce (index-from src "};" sc)
        arr (mapv second (re-seq #"(?m)^\s*([A-Z][A-Z0-9_]*)\s*," (subs src sc sce)))
        _ (when-not (= (count arr) (count starts)) (fail "scriptStarts and scripts differ in length"))
        al (index-from src "aliases = HashMap.newHashMap(UNKNOWN.ordinal() + 1);" 0)
        seg (subs src al (index-from src "\n        }\n" al))
        aliases (mapv (fn [m] [(nth m 1) (nth m 2)]) (re-seq #"aliases\.put\(\"([A-Z]+)\",\s*([A-Z][A-Z0-9_]*)\)" seg))
        bi (index-from src "public static final class UnicodeBlock extends Subset" 0)
        bj (index-from src "private static final int[] blockStarts" bi)
        bms (re-seq #"public static final UnicodeBlock\s+([A-Z][A-Z0-9_]*)\s*=\s*new UnicodeBlock\(((?:[^;])*?)\);" (subs src bi bj))
        order (mapv second bms)
        blocks (into {} (map (fn [m] [(nth m 1) (mapv second (re-seq #"\"([^\"]*)\"" (nth m 2)))]) bms))
        bs (index-from src "private static final int[] blockStarts" 0)
        bse (index-from src "};" bs)
        bstarts (mapv (fn [m] (hex (second m))) (re-seq #"(0x[0-9A-Fa-f]+)\s*," (subs src bs bse)))
        bl (index-from src "private static final UnicodeBlock[] blocks" 0)
        ble (index-from src "};" bl)
        barr (mapv second (re-seq #"(?m)^\s*([A-Za-z_0-9]+)\s*," (subs src bl ble)))]
    [scripts starts arr aliases blocks order bstarts barr]))

(defn- ucd [work]
  (let [{:keys [ccc dec]}
        (reduce (fn [{:keys [ccc dec first-cp] :as acc} line]
                  (let [f (str/split line #";" -1)
                        cp (hex (nth f 0))
                        nm (nth f 1)]
                    (if (str/ends-with? nm ", First>")
                      (assoc acc :first-cp cp)
                      (let [rng (if (str/ends-with? nm ", Last>") (range first-cp (inc cp)) [cp])
                            c (parse-base (nth f 3) 10)
                            ccc (if (zero? c) ccc (reduce (fn [m k] (assoc m k c)) ccc rng))
                            d (nth f 5)
                            dec (if (and (seq d) (not (str/starts-with? d "<"))) (assoc dec cp (mapv hex (str/split d #" " -1))) dec)]
                        {:ccc ccc :dec dec :first-cp nil}))))
                {:ccc {} :dec {} :first-cp nil}
                (remove str/blank? (str/split-lines (read-text (str work "/UnicodeData.txt")))))
        excl (reduce (fn [s line]
                       (let [l (str/trim (first (str/split line #"#" -1)))]
                         (if (str/blank? l)
                           s
                           (let [[r prop] (map str/trim (take 2 (str/split l #";" -1)))]
                             (if (= prop "Full_Composition_Exclusion")
                               (if (str/includes? r "..")
                                 (let [[a b] (str/split r #"\.\." -1)] (into s (range (hex a) (inc (hex b)))))
                                 (conj s (hex r)))
                               s)))))
                     #{} (str/split-lines (read-text (str work "/DerivedNormalizationProps.txt"))))
        comp (vec (sort (keep (fn [[cp d]] (when (and (= (count d) 2) (not (contains? excl cp))) [(first d) (second d) cp])) dec)))]
    [ccc dec comp]))

(defn- streams [work]
  (let [[scripts starts arr aliases blocks order bstarts barr] (jdk work)
        sid (zipmap scripts (map inc (range)))
        bid (zipmap order (map inc (range)))
        run-stream (fn [sts nms shift idf]
                     (loop [sts sts nms nms prev 0 out []]
                       (if (empty? sts)
                         out
                         (recur (rest sts) (rest nms) (first sts)
                                (into out (varint (bit-or (bit-shift-left (- (first sts) prev) shift) (idf (first nms)))))))))
        s1 [:scriptruns (run-stream starts arr 8 (fn [nm] (get sid nm))) (count starts)]
        s2 [:blockruns (run-stream bstarts barr 9 (fn [nm] (if (= nm "null") 0 (get bid nm)))) (count bstarts)]
        name-rec (fn [nm id] (let [b (bytes-of nm)] (-> [(count b)] (into b) (conj id))))
        s3 [:scriptnames (vec (concat (mapcat (fn [nm] (name-rec nm (get sid nm))) scripts)
                                      (mapcat (fn [[al nm]] (name-rec al (get sid nm))) aliases)))
            (+ (count scripts) (count aliases))]
        bn (for [const order nm (get blocks const)] [const nm])
        s4 [:blocknames (vec (mapcat (fn [[const nm]]
                                       (let [b (bytes-of nm)
                                             _ (when-not (and (= nm (str/upper-case nm)) (< (count b) 256)) (fail (str "block name " nm)))
                                             id (get bid const)]
                                         (-> [(count b)] (into b) (conj (bit-and id 255) (bit-and (bit-shift-right id 8) 255)))))
                                     bn))
            (count bn)]
        [ccc dec comp] (ucd work)
        cps (vec (sort (keys ccc)))
        ranges (loop [i 0 out []]
                 (if (>= i (count cps))
                   out
                   (let [j (loop [j i] (if (and (< (inc j) (count cps)) (= (nth cps (inc j)) (inc (nth cps j)))
                                                (= (get ccc (nth cps (inc j))) (get ccc (nth cps i))))
                                         (recur (inc j)) j))]
                     (recur (inc j) (conj out [(nth cps i) (nth cps j) (get ccc (nth cps i))])))))
        [pts p] (reduce (fn [[pts p] [a b c]]
                          [(conj (if (> a p) (conj pts [p 0]) pts) [a c]) (inc b)])
                        [[] 0] ranges)
        pts (conj pts [p 0])
        m (reduce (fn [m [s c]] (if (and (seq m) (= (second (peek m)) c)) m (conj m [s c]))) [] pts)
        m (if (not= (first (first m)) 0) (into [[0 0]] m) m)
        s5 [:ccc (loop [m m prev 0 out []]
                   (if (empty? m) out
                       (let [[s c] (first m)]
                         (recur (rest m) s (into out (varint (bit-or (bit-shift-left (- s prev) 8) c)))))))
            (count m)]
        s6 [:decomp (loop [cs (sort (keys dec)) prev 0 out []]
                      (if (empty? cs) out
                          (let [cp (first cs) x (get dec cp)]
                            (recur (rest cs) cp (-> out (into (varint (- cp prev))) (into (varint (first x)))
                                                    (into (varint (if (> (count x) 1) (second x) 0))))))))
            (count dec)]
        s7 [:comp (loop [cs comp pd1 0 out []]
                    (if (empty? cs) out
                        (let [[d1 d2 cp] (first cs)]
                          (recur (rest cs) d1 (-> out (into (varint (- d1 pd1))) (into (varint d2)) (into (varint cp)))))))
            (count comp)]]
    [s1 s2 s3 s4 s5 s6 s7]))

(defn- pad-r [s w] (str s (apply str (repeat (- w (count s)) " "))))
(defn- pad-l [s w] (str (apply str (repeat (- w (count s)) " ")) s))

(defn- signed64 [blob k]
  (let [at (fn [i] (nth blob (+ (* k 8) i)))
        lo (+ (at 0) (* (at 1) 256) (* (at 2) 65536) (* (at 3) 16777216))
        hi (+ (at 4) (* (at 5) 256) (* (at 6) 65536) (* (at 7) 16777216))
        hs (if (>= hi 2147483648) (- hi 4294967296) hi)]
    (+ (* hs 4294967296) lo)))

(defn- dsl [streams]
  (let [prefix "rx_u2"
        offs (loop [ss streams off 0 out []]
               (if (empty? ss) out (recur (rest ss) (+ off (* 8 (quot (+ (count (second (first ss))) 7) 8))) (conj out off))))
        total (+ (last offs) (* 8 (quot (+ (count (second (last streams))) 7) 8)))
        blob (reduce (fn [blob [[_ b _] o]] (reduce (fn [bl [i x]] (assoc bl (+ o i) x)) blob (map-indexed vector b)))
                     (vec (repeat total 0)) (map vector streams offs))
        nwords (quot total 8)
        pieces-n (quot (+ nwords 159) 160)
        head ["     ;; the second Unicode blob — GENERATED by vs/scripts/gen-regex-unicode from JDK 21 java.lang.Character (UnicodeScript:"
              "     ;; scriptStarts/scripts/aliases; UnicodeBlock: blockStarts/blocks/names) and the Unicode 15.0 UCD (UnicodeData.txt,"
              "     ;; DerivedNormalizationProps.txt): streams, each 8-aligned in one blob decoded once per compile that needs it ($rx_u2tab):"]
        lines
        (concat
         head
         (map (fn [[[nm b cnt] o]] (str "     ;;   " (pad-r (name nm) 12) " at " (pad-l (str o) 6) ", " (pad-l (str (count b)) 6) " bytes, " (pad-l (str cnt) 5) " entries"))
              (map vector streams offs))
         [(str "     (wasm/defn- " prefix "const [k]")
          (str "       (wasm/when (wasm/= k 0) (wasm/return " total "))")]
         (mapcat (fn [i [[nm b cnt] o]]
                   [(str "       (wasm/when (wasm/= k " (+ 1 (* 2 i)) ") (wasm/return " o "))   ;; " (name nm) " offset")
                    (str "       (wasm/when (wasm/= k " (+ 2 (* 2 i)) ") (wasm/return " cnt "))   ;; " (name nm) " count")])
                 (range) (map vector streams offs))
         ["       0)"
          (str "     (wasm/defn- " prefix "blob {:return :none} [d]")
          (str "       ;; in " pieces-n " pieces of at most 160 stores, each a field the DSL port's ingest takes whole")]
         (map (fn [k] (str "       (" prefix "blob_" (inc k) " d)" (when (= k (dec pieces-n)) ")"))) (range pieces-n))
         (mapcat (fn [k]
                   (let [idx (range (* k 160) (min nwords (* (inc k) 160)))]
                     (cons (str "     (wasm/defn- " prefix "blob_" (inc k) " {:return :none} [d]")
                           (map (fn [w] (let [v (signed64 blob w)
                                              val (if (and (>= v -2147483648) (<= v 2147483647)) (str v) (str "(wasm/i64-const \"" v "\")"))]
                                          (str "       (wasm/i64-store d " val " :offset " (* w 8) ")" (when (= w (last idx)) ")"))))
                                idx))))
                 (range pieces-n)))]
    (str (str/join "\n" lines) "\n")))

(let [args (vec *command-line-args*)
      work (first args)
      flags (rest args)
      check? (some #{"--check"} flags)
      out (second (drop-while (fn [a] (not= a "--out")) flags))]
  (when-not work (println "usage: gen-regex-unicode <workdir> [--fetch] [--out <file>] | <workdir> --check") (System/exit 2))
  (let [text (dsl (streams work))]
    (if check?
      (let [port (read-text port-path)
            a (+ (str/index-of port begin-line) (count begin-line))
            b (str/index-of port end-line)
            same (= (subs port a b) text)]
        (println (str "gen-regex-unicode: program_runtime.vs " (if same "holds" "DIFFERS from") " the generated blob (" (count text) " bytes of text)"))
        (when-not same (System/exit 1)))
      (do (when-not out (fail "no --out file (the bash driver passes one)"))
          (file/write-file out text)
          (println (str "gen-regex-unicode: " (count text) " bytes of text -> " out))))))
