(ns gen-regex-names
  "gen_regex_names.vs — the rx_n section of program_runtime.vs: the Unicode character-name table that \\N{name} looks up
   (JDK 21 Character.codePointOf's map). The VS port of the former scripts/gen-regex-names, a Python script: its output
   byte for byte.

     scripts/gen-regex-names <workdir> [--fetch] [--out <file>]   write the DSL text (default: stdout); --fetch downloads
                                                                  UnicodeData.txt + NameAliases.txt (Unicode 15.0.0) into <workdir>
     scripts/gen-regex-names <workdir> --check                    exit 1 unless the generated region of
                                                                  src/vs/kernel/wasm/program_runtime.vs is current
     bin/vs run scripts/gen_regex_names.vs <workdir> [--check | --out <file>]
                                                                  (the bash driver stages <workdir>'s two files under the
                                                                  repository, where a program can read, and does the --fetch:
                                                                  a VS program cannot start curl)

   The JDK's map (verified entry-for-entry against a full probe of OpenJDK 21's Character.codePointOf over every candidate
   name in the UCD): every FORMAL name (UnicodeData field 1, excluding <label> lines and First/Last range lines —
   Hangul-syllable and CJK-ideograph names are derived by the JVM for getName but are NOT in this map, so \\N refuses
   them, as the JVM does), plus one name for each <label> codepoint (the controls and kin), taken by the JDK's own
   construction:
     1. field 10 (the Unicode 1.0 name), where it is not itself a formal name of another codepoint;
     2. else the figment alias, where one exists (U+0080 PADDING CHARACTER, U+0081 HIGH OCTET PRESET,
        U+0099 SINGLE GRAPHIC CHARACTER INTRODUCER);
     3. else — field 10 was shadowed by a formal name — the abbreviation alias (the one instance:
        U+0007, whose field 10 \"BELL\" is U+1F514's formal name, resolves as BEL).
   Control and other abbreviation aliases are NOT in the map (U+0084 INDEX resolves nothing), and correction/alternate
   aliases are not either. 34,887 entries.

   Encoding (the rx_uniblob mechanism: i64 stores of constants into an arena buffer, no data segment):
     dict    — every word of frequency >= 2 in first-use order as varint length + bytes;
     entries — the names in byte order, word-front-coded in blocks of 128: per entry a varint count of
               words shared with the previous name, then per remaining word a varint item (0 = end of
               name, 1 = a literal word follows as varint length + bytes, w + 2 = dict word w);
     index   — per block, varints: the block's entries offset and its cps offset;
     cps     — one varint per entry, the entry's codepoint.
   The lookup ($rx_nfind) walks the index linearly (273 blocks), then the block's entries, decoding names in place —
   nothing but the blob itself is materialised."
  (:require [vs.file :as file]
            [clojure.string :as str]))

(def piece 160)          ; stores per blob piece (the DSL port's ingest limit, as rx_u2blob)
(def block 128)          ; entries per front-coding block
(def port-path "src/vs/kernel/wasm/program_runtime.vs")

(defn- fail [msg] (println (str "gen-regex-names: " msg)) (System/exit 1))

(defn- hex [s] (reduce (fn [a c] (+ (* a 16) (long (str/index-of "0123456789ABCDEFabcdef" (str c)))))
                       0 (str/replace (str/upper-case s) "abcdef" "ABCDEF")))

(defn- read-lines [p] (str/split-lines (try (file/read-file p) (catch Exception e (fail (str "cannot read " p))))))

(defn- name-map [work]
  (let [{:keys [formal field10 label-cps]}
        (reduce (fn [{:keys [formal field10 label-cps] :as acc} line]
                  (let [f (str/split line #";" -1)
                        cp (hex (nth f 0))
                        nm (nth f 1)]
                    (if (or (str/ends-with? nm ", First>") (str/ends-with? nm ", Last>"))
                      acc
                      (let [acc (if (str/starts-with? nm "<")
                                  (assoc acc :label-cps (conj label-cps cp))
                                  (assoc acc :formal (assoc formal nm cp)))
                            f10 (when (> (count f) 10) (nth f 10))]
                        (if (and f10 (seq f10)) (assoc-in acc [:field10 cp] f10) acc)))))
                {:formal {} :field10 {} :label-cps []}
                (remove str/blank? (read-lines (str work "/UnicodeData.txt"))))
        {:keys [figment abbrev]}
        (reduce (fn [acc line]
                  (let [s (str/trim line)]
                    (if (or (str/blank? s) (str/starts-with? s "#"))
                      acc
                      (let [p (str/split s #";" -1)
                            cp (hex (nth p 0))]
                        (cond (= (nth p 2) "figment") (assoc-in acc [:figment cp] (nth p 1))
                              (= (nth p 2) "abbreviation") (if (contains? (:abbrev acc) cp) acc (assoc-in acc [:abbrev cp] (nth p 1)))
                              :else acc)))))
                {:figment {} :abbrev {}}
                (read-lines (str work "/NameAliases.txt")))]
    ;; a label cp can recur (set semantics of the old dict: first-insertion order, each once)
    (reduce (fn [names cp]
              (let [f10 (get field10 cp)
                    n (cond (and f10 (not (contains? formal f10))) f10        ; rule 1: the Unicode 1.0 name
                            (contains? figment cp) (get figment cp)           ; rule 2: a figment alias
                            (and (contains? field10 cp) (contains? abbrev cp)) (get abbrev cp) ; rule 3: the abbreviation (BEL)
                            :else nil)]
                (if n (assoc names n cp) names)))
            formal (distinct label-cps))))

(defn- varint [n]
  (loop [n n out []]
    (let [b (bit-and n 127) n (bit-shift-right n 7)]
      (if (pos? n) (recur n (conj out (bit-or b 128))) (conj out b)))))

(defn- bytes-of [w] (mapv (fn [i] (long (.charCodeAt w i))) (range (count w))))

(defn- encode [names]
  (let [items (vec (sort-by first (seq names)))
        _ (when-not (= (count items) 34887) (fail (str "expected 34887 names, got " (count items))))
        words-of (fn [n] (str/split n #" " -1))
        _ (when (> (apply max (map (fn [[n _]] (count (words-of n))) items)) 16) (fail "a name has more than 16 words"))
        freq (frequencies (mapcat (fn [[n _]] (words-of n)) items))
        ;; most frequent first (ties alphabetical): the words a name uses most get the one-byte ids
        dict-words (vec (sort-by (fn [w] [(- (get freq w)) w]) (filter (fn [w] (>= (get freq w) 2)) (keys freq))))
        dict-id (zipmap dict-words (range))
        dict-blob (vec (mapcat (fn [w] (let [b (bytes-of w)] (concat (varint (count b)) b))) dict-words))
        entries-off (count dict-blob)
        {:keys [entries cps index]}
        (reduce (fn [{:keys [entries cps index]} blk]
                  (let [index (into (into index (varint (count entries))) (varint (count cps)))
                        [entries cps]
                        (loop [rows blk prev [] entries entries cps cps]
                          (if (empty? rows)
                            [entries cps]
                            (let [[n cp] (first rows)
                                  ws (words-of n)
                                  sh (loop [k 0] (if (and (< k (count prev)) (< k (count ws)) (= (nth prev k) (nth ws k))) (recur (inc k)) k))
                                  e (reduce (fn [e w]
                                              (if (contains? dict-id w)
                                                (into e (varint (+ (get dict-id w) 2)))
                                                (let [b (bytes-of w)] (into (into (into e (varint 1)) (varint (count b))) b))))
                                            (varint sh) (drop sh ws))]
                              (recur (rest rows) ws (into (into entries e) (varint 0)) (into cps (varint cp))))))]
                    {:entries entries :cps cps :index index}))
                {:entries [] :cps [] :index []}
                (partition-all block items))
        index-off (+ entries-off (count entries))
        cps-off (+ index-off (count index))
        blob (-> dict-blob (into entries) (into index) (into cps))]
    [blob {:total (count blob) :ndict (count dict-words) :dict-bytes entries-off
           :entries-off entries-off :entries-bytes (count entries) :nentries (count items)
           :index-off index-off :index-bytes (count index) :nblocks (quot (+ (count items) (dec block)) block)
           :cps-off cps-off :cps-bytes (count cps)}]))

(defn- signed64 [blob k]
  (let [at (fn [i] (let [j (+ (* k 8) i)] (if (< j (count blob)) (nth blob j) 0)))
        lo (+ (at 0) (* (at 1) 256) (* (at 2) 65536) (* (at 3) 16777216))
        hi (+ (at 4) (* (at 5) 256) (* (at 6) 65536) (* (at 7) 16777216))
        hs (if (>= hi 2147483648) (- hi 4294967296) hi)]
    (+ (* hs 4294967296) lo)))

(defn- commas [n]
  (let [s (str n)]
    (loop [s s out ()]
      (if (<= (count s) 3)
        (str/join "," (cons s out))
        (recur (subs s 0 (- (count s) 3)) (cons (subs s (- (count s) 3)) out))))))
(defn- right [s w] (str (apply str (repeat (- w (count s)) " ")) s))

(defn- emit [blob st]
  (let [stores (quot (+ (count blob) 7) 8)
        pieces (quot (+ stores (dec piece)) piece)
        {:keys [total ndict dict-bytes entries-off entries-bytes nentries index-off index-bytes nblocks cps-off cps-bytes]} st
        lines
        (concat
         ["     ;; BEGIN GENERATED rx_n (vs/scripts/gen-regex-names)"
          "     ;; the third Unicode blob — GENERATED by vs/scripts/gen-regex-names from the Unicode 15.0 UCD: the"
          "     ;; character-name table of JDK 21 Character.codePointOf (34,887 names: every formal name and the control"
          "     ;; characters' names; no derived Hangul or CJK names, as on the JVM), materialised once per compile that"
          "     ;; uses \\N ($rx_nametab) and searched in place ($rx_nfind):"
          (str "     ;;   dict    at      0, " (right (commas dict-bytes) 6) " bytes, " (commas ndict) " words (a name's words of frequency >= 2; rarer words ride as literals)")
          (str "     ;;   entries at " (right (commas entries-off) 6) ", " (right (commas entries-bytes) 6) " bytes, " (commas nentries) " entries (names in order, word-front-coded in blocks of 128)")
          (str "     ;;   index   at " (right (commas index-off) 6) ", " (right (commas index-bytes) 6) " bytes, " (right (str nblocks) 5) " blocks (each block's entries and cps offsets)")
          (str "     ;;   cps     at " (right (commas cps-off) 6) ", " (right (commas cps-bytes) 6) " bytes, " (commas nentries) " code points (a varint each, in entry order)")
          "     (wasm/defn- rx_nconst [k]"
          (str "       (wasm/when (wasm/= k 0) (wasm/return " total "))")
          (str "       (wasm/when (wasm/= k 1) (wasm/return " ndict "))   ;; dict words")
          (str "       (wasm/when (wasm/= k 2) (wasm/return " entries-off "))   ;; entries offset")
          (str "       (wasm/when (wasm/= k 3) (wasm/return " nentries "))   ;; entries")
          (str "       (wasm/when (wasm/= k 4) (wasm/return " index-off "))   ;; index offset")
          (str "       (wasm/when (wasm/= k 5) (wasm/return " nblocks "))   ;; blocks")
          (str "       (wasm/when (wasm/= k 6) (wasm/return " cps-off "))   ;; cps offset")
          "       0)"
          "     (wasm/defn- rx_nblob {:return :none} [d]"
          (str "       ;; in " pieces " pieces of at most " piece " stores, each a field the DSL port's ingest takes whole")]
         (map (fn [i] (str "       (rx_nblob_" i " d)" (when (= i pieces) ")"))) (range 1 (inc pieces)))
         (mapcat (fn [p]
                   (let [ks (filter (fn [k] (< k stores)) (map (fn [s] (+ (* p piece) s)) (range piece)))]
                     (cons (str "     (wasm/defn- rx_nblob_" (inc p) " {:return :none} [d]")
                           (map (fn [k] (str "       (wasm/i64-store d (wasm/i64-const \"" (signed64 blob k) "\") :offset " (* k 8) ")"
                                             (when (= k (last ks)) ")")))
                                ks))))
                 (range pieces))
         ["     ;; END GENERATED rx_n"])]
    (str (str/join "\n" lines) "\n")))

(let [args (vec *command-line-args*)
      work (first args)
      flags (rest args)
      check? (some #{"--check"} flags)
      out (second (drop-while (fn [a] (not= a "--out")) flags))]
  (when-not work (println "usage: gen-regex-names <workdir> [--fetch] [--out <file>] | <workdir> --check") (System/exit 2))
  (let [names (name-map work)]
    (doseq [[probe want] [["SNOWMAN" 0x2603] ["BEL" 7] ["BELL" 0x1F514] ["NULL" 0] ["LINE FEED (LF)" 10] ["BACKSPACE" 8]
                          ["LATIN SMALL LETTER A" 0x61]]]
      (when-not (= (get names probe) want) (fail (str "probe " probe " is " (get names probe) ", not " want))))
    (when (or (contains? names "HANGUL SYLLABLE GA") (contains? names "CJK UNIFIED IDEOGRAPH-4E00")) (fail "a derived name is in the map"))
    (when (or (contains? names "ALERT") (contains? names "INDEX") (contains? names "CSI")) (fail "an alias that is not in the JDK's map is in it"))
    (let [[blob st] (encode names)
          text (emit blob st)]
      (if check?
        (let [src (file/read-file port-path)
              b (str/index-of src "     ;; BEGIN GENERATED rx_n")
              end-mark "     ;; END GENERATED rx_n"
              e (+ (str/index-of src end-mark) (count end-mark))
              cur (str (subs src b e) "\n")]
          (if (= cur text)
            (println "gen-regex-names: rx_n region is current")
            (do (println "gen-regex-names: program_runtime.vs rx_n region is STALE") (System/exit 1))))
        (do (when-not out (fail "no --out file (the bash driver passes one)"))
            (file/write-file out text)
            (println (str "gen-regex-names: " (commas (:total st)) " blob bytes, " (commas (:nentries st)) " names -> " out)))))))
