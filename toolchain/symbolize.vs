(ns vs.tool.symbolize
  "symbolize <names> < log — a log's function indices read back as names (vs/docs/abi.md): wasmtime prints
   `<wasm function N>` for a frame of a module with no `name` section, and `function[N]` in a validation error; each N
   the names file (`<funcidx>\\t<name>` lines, read by vs.toolchain.symtab; an index's last line names it) names
   becomes that name — `<wasm function N>` the name, `function[N]` `function[N]::<name>`, the texts wasmtime printed
   when the module carried one; a `function[N]::` is left as it is. An index the file does not name stays as it was.
   The log is stdin, the result stdout. The launcher's wall reasons do the same in awk (vs-wasm-leg `symbolize`)." {:vs/lang true}
  (:require [System :as System] [vs.toolchain.symtab :as tab]
            [vs.toolchain.bytes :as b])
  (:refer-clojure :exclude [aget alength int-array]))

(defn- read-stdin
  "every byte of stdin, one read of up to 64 KiB at a time"
  []
  (loop [parts []] (let [c (wasi/fd-read 0 65536)] (if (nil? c) (b/join-bytes parts) (recur (conj parts c))))))

(defn- digit? [c] (and (>= c 48) (<= c 57)))

(defn- digits-end "the end of the run of decimal digits at p in s" [s p n]
  (loop [q p] (if (and (< q n) (digit? (.charCodeAt s q))) (recur (+ q 1)) q)))

(defn- at? "does s hold lit at p" [s p n lit]
  (let [k (.-length lit)] (and (<= (+ p k) n) (= (.slice s p (+ p k)) lit))))

(defn- index-of "the decimal s spells over [a, z); -1 past ten digits (no function has such an index)" [s a z]
  (if (> (- z a) 10) -1 (loop [i a v 0] (if (< i z) (recur (+ i 1) (+ (* v 10) (- (.charCodeAt s i) 48))) v))))

(defn- name-at
  "the name the names give function f, or nil when no line names it"
  [names f]
  (let [last (:last names)]
    (when (and (>= f 0) (< f (alength last)) (>= (aget last f) 0))
      (let [k (aget last f)] (.slice (:bytes names) (aget (:at names) k) (aget (:end names) k))))))

(defn- match-end
  "at p: [the end of a `<wasm function N>` or a `function[N]` (with its `::`, when one follows), N's start and end,
   :wasm or :bracket] — nil when neither begins at p"
  [s p n]
  (cond
    (at? s p n "<wasm function ")
    (let [a (+ p 15) z (digits-end s a n)] (when (and (> z a) (at? s z n ">")) [(+ z 1) a z :wasm]))
    (at? s p n "function[")
    (let [a (+ p 9) z (digits-end s a n)]
      (when (and (> z a) (at? s z n "]")) [(if (at? s (+ z 1) n "::") (+ z 3) (+ z 1)) a z :bracket]))
    :else nil))

(defn symbolize
  "the log s with every match read back through the names"
  [s names]
  (let [n (.-length s)]
    (loop [p 0 from 0 out []]
      (if (>= p n)
        (b/join-bytes (conj out (.slice s from n)))
        (let [m (when (or (= 60 (.charCodeAt s p)) (= 102 (.charCodeAt s p))) (match-end s p n))]
          (if (nil? m)
            (recur (+ p 1) from out)
            (let [[e a z kind] m nm (name-at names (index-of s a z)) t (.slice s p e)
                  r (cond (= kind :wasm) (if (nil? nm) t nm)
                          (= e (+ z 3)) t                                        ;; function[N]:: stays
                          (or (nil? nm) (= nm "")) t
                          :else (str t "::" nm))]
              (recur e e (conj out (.slice s from p) r)))))))))

(let [args (vec *command-line-args*)]
  (if (not= (count args) 1)
    (do (println "usage: symbolize <names> < log") (System/exit 1))
    (let [names (or (tab/read-names (first args)) {:last (int-array 0)})]
      (b/init-bytes!)
      (print (symbolize (read-stdin) names)))))
