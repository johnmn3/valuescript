(ns vs.toolchain.lpy-prove
  "Layer-2 proof for an lpy (Python / Basilisp) leg (IMPL-PLAN §3.6, W4-B).

   §3.6 says Layer-2 extracts imports from the built module (pure-VS wasm
   reader) and requires proven ⊆ inferred. An lpy compile product is a
   hash-based .pyc / .lpyc running on the shared wasm CPython runtime, not
   a per-target wasm module, so this namespace's reading (a proposal for
   W4-D, measured on mini_paths.py) is:

     * ceiling — prove-module over python.wasm (the runtime's WASI import
       section, mapped by vs.toolchain.build-proof/preview1-caps).
     * unit proven — WASI calls logged by wasmtime (WASMTIME_LOG wasi=trace)
       while executing the unit, minus the interpreter-startup baseline,
       with clock-id and fd-class refinement (a Realtime clock_time_get
       proves only wall-clock; a file fd ≥ 3 does not prove cli stdio).

   inferred ⊋ proven is budget headroom, not an error. New namespace: no records."
  {:vs/lang true}
  (:require [clojure.string :as str]
            [vs.toolchain.build-proof :as proof]))

(def stdio-caps
  "cli stdio interfaces, stripped from file-fd read/write"
  #{"wasi:cli/stdin" "wasi:cli/stdout" "wasi:cli/stderr"})

(defn- between
  "substring of s after open-token and before the next close-token, or nil"
  [s open close]
  (let [i (str/index-of s open)]
    (when i
      (let [start (+ i (count open))
            j (str/index-of s close start)]
        (when j (subs s start j))))))

(defn parse-wasi-line
  "one WASMTIME_LOG wiggle line -> a call map, or nil (result lines and non-calls drop)"
  [line]
  (when (and (string? line)
             (str/index-of line "function=\"")
             (not (str/index-of line "result=")))
    (let [fn (between line "function=\"" "\"")
          clock (between line "id=" " ")
          fd-s (between line "fd=Fd(" ")")]
      (when fn
        {:fn fn
         :clock clock
         :fd (when fd-s (parse-long fd-s))}))))

(defn parse-wasi-trace
  "full WASMTIME_LOG text -> a vector of call maps, section order"
  [text]
  (vec (keep parse-wasi-line (str/split-lines (or text "")))))

(defn call-key
  "identity of a call for baseline subtraction: clocks by id, fd ops by
   function + file|stdio class (the exact fd number is not required for caps)"
  [rec]
  (let [fname (:fn rec)]
    (cond
      (or (= fname "clock_time_get") (= fname "clock_res_get"))
      [:clock fname (or (:clock rec) "?")]
      (or (= fname "fd_read") (= fname "fd_write") (= fname "fd_close") (= fname "fd_seek")
          (= fname "fd_tell") (= fname "fd_fdstat_get") (= fname "fd_filestat_get")
          (= fname "fd_sync") (= fname "fd_datasync") (= fname "fd_pread") (= fname "fd_pwrite")
          (= fname "fd_advise") (= fname "fd_allocate") (= fname "fd_filestat_set_size")
          (= fname "fd_filestat_set_times") (= fname "fd_fdstat_set_flags") (= fname "fd_renumber"))
      (let [fd (:fd rec)
            cls (if (and fd (<= fd 2)) :stdio :file)]
        [:fd fname cls])
      :else [:fn fname])))

(defn caps-for-call
  "preview1-caps of this call, refined: clock id selects one clock; a file
   fd drops cli stdio names that the import-section table conservatively
   unions in."
  [rec]
  (let [raw (or (get proof/preview1-caps (:fn rec)) #{})
        fname (:fn rec)]
    (cond
      (or (= fname "clock_time_get") (= fname "clock_res_get"))
      (let [id (:clock rec)]
        (cond
          (or (= id "Realtime") (= id "Wall")) #{"wasi:clocks/wall-clock"}
          (= id "Monotonic") #{"wasi:clocks/monotonic-clock"}
          :else raw))
      (and (:fd rec) (> (:fd rec) 2)
           (or (= fname "fd_read") (= fname "fd_write") (= fname "fd_pread") (= fname "fd_pwrite")))
      (into #{} (remove (fn [c] (contains? stdio-caps c)) raw))
      :else raw)))

(defn count-keys
  "call records -> map of call-key -> count"
  [recs]
  (reduce (fn [m r]
            (let [k (call-key r)]
              (assoc m k (inc (or (get m k) 0)))))
          {} recs))

(defn attributed-records
  "unit records whose call-key occurs more often than in the baseline"
  [unit-recs baseline-recs]
  (let [bc (count-keys baseline-recs)
        uc (count-keys unit-recs)]
    (filterv (fn [r] (> (or (get uc (call-key r)) 0)
                        (or (get bc (call-key r)) 0)))
             unit-recs)))

(defn proven-set
  "the unit's proven capability set: caps of attributed (unit minus baseline) calls"
  [unit-recs baseline-recs]
  (into #{} (mapcat caps-for-call (attributed-records unit-recs baseline-recs))))

(defn run-caps
  "caps of every call in recs (no baseline subtraction) — the raw run, including startup"
  [recs]
  (into #{} (mapcat caps-for-call recs)))

(defn drift
  "inferred vs proven -> {:ok? :headroom :extra}. ok? is proven ⊆ inferred."
  [inferred proven]
  (let [headroom (into #{} (remove proven) inferred)
        extra (into #{} (remove inferred) proven)]
    {:ok? (empty? extra)
     :headroom headroom
     :extra extra
     :inferred inferred
     :proven proven}))
