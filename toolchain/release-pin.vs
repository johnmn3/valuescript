(ns vs.tool.release-pin
  "release-pin — the release tool's pin, toolchain/release.pin (docs/release/RELEASE-MODEL.md \"the tool\"). bin/vs runs
   the pinned, precompiled toolchain/release.vs (a blob of the release store, sha256-verified) and never compiles it on
   a user's machine (John's M5 receipt docs/release/receipts/mac-20261206-1702.txt: a first `bin/vs upgrade` compiled
   the tool, which AOT-built the front, 1216 C files). The pin's `source` is a sha256 over toolchain/release.vs and
   every src/vs file its requires reach (sorted path ++ NUL ++ bytes); `direct` is the first 16 hex of
   sha256(toolchain/release.vs ++ src/vs/toolchain/release.vs), the cheap key bin/vs compares to note a developer's
   edit the pin does not cover.

   A release-tool edit commits without a compile (John 2026-12-07: the per-commit refusal was a bug, an artifact of the
   pin's first version): the source is ahead of its pinned build until the landing, as an edited corpus form reads
   STALE until its pair, and bin/vs runs the pinned tool meanwhile. The landing gates the pin (scripts/gate-battery
   gate 21, `check --strict`) and re-pins with `pin`, then `bin/vs release push`.

   Run from the tree root (the working directory preopened at /):
     bin/vs run toolchain/release-pin.vs keys
         `source <hex>`, `direct <hex16>`, `files …` for these sources
     bin/vs run toolchain/release-pin.vs check [--strict]
         RED: the pin's `wasm` row is not `wasm <sha256> <bytes>`; the front's release runner (src/vs/main/run.vs
         release-tool, bin/vs's vs_release_tool until 2026-12-08) compiles the tool or does not run the pin. A stale `direct` is RED with --strict (the landing), a NOTE without. A stale `source` alone
         (a library the tool requires moved in another lane) is a NOTE. Prints CHECK-RELEASE-PIN: OK or FAILED.
     bin/vs run toolchain/release-pin.vs pin <release.wasm> <store>
         put the module into <store>/sha256/<hex> and write toolchain/release.pin for these sources
         (build the module first: `bin/vs compile toolchain/release.vs -o <release.wasm>`)
   Exit 0 · 1 FAILED or refused · 2 usage."
  (:require [clojure.string :as str]
            [vs.toolchain.bytes :as b]
            [vs.toolchain.sha256 :as sha]))

(b/init-bytes!)

(def entry "toolchain/release.vs")
(def pin-file "toolchain/release.pin")

(defn- read-bytes
  "a tree file's bytes, nil when absent (the tree is the working directory, preopened at /)"
  [p]
  (let [r (wasi/path-read p)]
    (if (number? r)
      (let [r (wasi/path-read (str "/" p))] (if (number? r) nil r))
      r)))

(defn- must-read [p] (or (read-bytes p) (throw (ex-info (str "cannot read " p) {}))))

(defn- letter? [c] (let [x (.charCodeAt c 0)] (or (and (>= x 65) (<= x 90)) (and (>= x 97) (<= x 122)))))
(defn- name-char? [c] (or (letter? c) (let [x (.charCodeAt c 0)] (or (and (>= x 48) (<= x 57)) (= c "_") (= c ".") (= c "-")))))
(defn- space? [c] (contains? #{" " "\t" "\n" "\r" "\f"} c))

(defn bracket-names
  "every `[name` of a text: a `[`, any whitespace, then a letter and the name characters after it"
  [t]
  (let [n (count t) ch (fn [k] (subs t k (inc k)))]
    (loop [k 0 out []]
      (let [i (str/index-of t "[" k)]
        (if (nil? i)
          out
          (let [s (loop [j (inc i)] (if (and (< j n) (space? (ch j))) (recur (inc j)) j))]
            (if (and (< s n) (letter? (ch s)))
              (let [e (loop [j (inc s)] (if (and (< j n) (name-char? (ch j))) (recur (inc j)) j))]
                (recur e (conj out (subs t s e))))
              (recur (inc i) out))))))))

(defn requires
  "the names a source's (:require …) form names: the 4000 characters from its first `(:require`, cut at its closing
   paren, every `[name` in it"
  [t]
  (let [i (str/index-of t "(:require")]
    (if (nil? i)
      []
      (let [blk (subs t i (min (count t) (+ i 4000)))
            n (count blk)
            e (loop [k 0 d 0]
                (if (>= k n)
                  n
                  (let [c (subs blk k (inc k))]
                    (cond (= c "(") (recur (inc k) (inc d))
                          (= c ")") (if (= d 1) k (recur (inc k) (dec d)))
                          :else (recur (inc k) d)))))]
        (bracket-names (subs blk 0 e))))))

(defn ns-path
  "a vs.* namespace's source under src/vs, when the file exists"
  [ns]
  (when (str/starts-with? ns "vs.")
    (let [p (str "src/vs/" (apply str (map (fn [c] (case c "." "/" "-" "_" c)) (map str (subs ns 3)))) ".vs")]
      (when (read-bytes p) p))))

(defn closure
  "toolchain/release.vs and every src/vs file its requires reach, sorted"
  []
  (loop [seen #{} todo [entry]]
    (if (empty? todo)
      (vec (sort seen))
      (let [p (peek todo) todo (pop todo)]
        (if (contains? seen p)
          (recur seen todo)
          (recur (conj seen p)
                 (into todo (remove (fn [q] (or (nil? q) (contains? seen q))) (map ns-path (requires (must-read p)))))))))))

(defn keys-of
  "{:source <hex> :direct <hex16> :files [path…]} for the tree's current sources"
  []
  (let [fs (closure)]
    {:source (sha/hex (b/join-bytes (mapcat (fn [p] [p (b/byte-str 0) (must-read p)]) fs)))
     :direct (subs (sha/hex (b/join-bytes [(must-read entry) (must-read "src/vs/toolchain/release.vs")])) 0 16)
     :files fs}))

(defn pin-rows
  "{field [values…]} of a pin text (comment lines skipped)"
  [text]
  (into {} (keep (fn [l]
                   (let [f (remove (fn [x] (= x "")) (str/split l #" "))]
                     (when (and (seq f) (not (str/starts-with? (first f) "#"))) [(first f) (vec (rest f))])))
                 (str/split-lines (or text "")))))

(defn runner-body
  "the front's release runner: src/vs/main/run.vs's `(defn- release-tool` to the next top-level `(defn` (nil when it has
   none; bin/vs's vs_release_tool until 2026-12-08, when bin/vs became a stub)"
  [text]
  (let [t (or text "") i (str/index-of t "(defn- release-tool")]
    (when i
      (let [j (str/index-of t "\n(defn" (inc i))]
        (subs t i (or j (count t)))))))

(defn verdict
  "{:bad [reason…] :notes [note…]} of a pin text, the current keys, src/vs/main/run.vs's text, strict?"
  [pin k binvs strict]
  (let [rows (pin-rows pin)
        pdirect (first (get rows "direct"))
        psource (first (get rows "source"))
        w (get rows "wasm")
        stale (not= pdirect (:direct k))
        m (str "the pin's direct " (or pdirect "-") ", these sources " (:direct k)
               ": the release tool's source is ahead of its pinned build")
        body (runner-body binvs)]
    {:bad (vec (concat
                (when (and stale strict) [(str "STALE " m " — compile it, run `pin`, then bin/vs release push")])
                (when-not (and (= 2 (count w)) (= 64 (count (first w))) (every? (fn [c] (str/index-of "0123456789abcdef" c)) (map str (first w)))
                               (seq (second w)) (every? (fn [c] (str/index-of "0123456789" c)) (map str (second w))))
                  ["the wasm row is not `wasm <sha256> <bytes>`"])
                (cond (nil? body) ["src/vs/main/run.vs has no release-tool"]
                      (some (fn [w] (str/index-of body w)) ["compile-file" "edit-compile" "vs-tool" "aot-compile"])
                      ["src/vs/main/run.vs release-tool compiles the release tool"]
                      (nil? (str/index-of body "release.pin")) ["src/vs/main/run.vs release-tool does not run the pinned tool"]
                      :else nil)))
     :notes (vec (concat
                  (when (and stale (not strict)) [(str "NOTE " m "; bin/vs runs the pinned tool until the landing re-pins (gate 21)")])
                  (when (not= psource (:source k))
                    [(str "NOTE a library the release tool requires changed since its pin (source " (subs (str psource "----------------") 0 16)
                          ", these " (subs (:source k) 0 16) "); re-pin at the next release-tool landing")])))}))

(defn- check! [strict]
  (let [pin (read-bytes pin-file)]
    (if (nil? pin)
      (do (println "check-release-pin: toolchain/release.pin is missing") (println "CHECK-RELEASE-PIN: FAILED") 1)
      (let [k (keys-of)
            {:keys [bad notes]} (verdict pin k (read-bytes "src/vs/main/run.vs") strict)]
        (doseq [n notes] (println (str "check-release-pin: " n)))
        (if (seq bad)
          (do (doseq [x bad] (println (str "check-release-pin: " x))) (println "CHECK-RELEASE-PIN: FAILED") 1)
          (do (println (str "CHECK-RELEASE-PIN: OK (" (count (:files k)) " source files, tool "
                            (subs (first (get (pin-rows pin) "wasm")) 0 16) (if strict ", strict" "") ")"))
              0))))))

(defn pin-text
  "toolchain/release.pin's text for keys k and the module's sha256 and size"
  [k h n]
  (str "# toolchain/release.pin — the precompiled release tool bin/vs runs (toolchain/release-pin.vs; written by its\n"
       "# `pin` verb, never by hand). The module is a blob of the release store (r8-artifacts/records-image).\n"
       "source " (:source k) "\n" "direct " (:direct k) "\n" "wasm " h " " n "\n"))

(defn- pin! [wasm store]
  (let [bs (must-read wasm)
        h (sha/hex bs)
        dir (str store "/sha256")
        f (str dir "/" h)
        k (keys-of)]
    (wasi/path-create-directory store)
    (wasi/path-create-directory dir)
    (when (nil? (read-bytes f))
      (let [e (wasi/path-write f bs 0)]
        (when-not (= e 0) (throw (ex-info (str "cannot write " f " (errno " e ")") {})))))
    (let [e (wasi/path-write pin-file (pin-text k h (vs.core/byte-count bs)) 0)]
      (when-not (= e 0) (throw (ex-info (str "cannot write " pin-file " (errno " e ")") {}))))
    (println (str "release-pin: tool " (subs h 0 16) " (" (vs.core/byte-count bs) " bytes) pinned for these sources; publish it: bin/vs release push"))
    0))

(defn run [a]
  (let [v (first a)]
    (cond
      (and (= v "keys") (= 1 (count a)))
      (let [k (keys-of)]
        (println (str "source " (:source k)))
        (println (str "direct " (:direct k)))
        (println (str "files " (str/join " " (:files k))))
        0)
      (and (= v "check") (= 1 (count a))) (check! false)
      (and (= v "check") (= 2 (count a)) (= (second a) "--strict")) (check! true)
      (and (= v "pin") (= 3 (count a))) (pin! (nth a 1) (nth a 2))
      :else (do (println "usage: release-pin keys | check [--strict] | pin <release.wasm> <store> (see the ns doc)") 2))))

(System/exit (try (run (vec *command-line-args*))
                  (catch Exception e (println (str "release-pin: REFUSED " (ex-message e))) 1)))
