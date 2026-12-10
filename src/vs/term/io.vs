(ns vs.term.io
  "vs.term.io — the guest side of the terminal layer's host contract (vs/term/ARCHITECTURE.md).

   The ONLY namespace that touches the host. A terminal session reaches the host through four program-runtime
   arms, each one WASI call (vs/src/vs/kernel/wasm/program-runtime.wat, TERMINAL ARMS):

     (System/getenv name)     the environment: the host's announcement (VS_TERM) and the initial size
     (wasi/fd-read fd max)    one read of fd 0: the byte pump's bytes, in-band events included; nil at end of input
     (wasi/fd-filetype fd)    2 for a terminal (MEASURED on wasmtime 45.0.1), 0 for a pipe or a file
     (wasi/fd-ready? fd ms)   would a read block? — the busy guest's cooperative interrupt check

   Output is `print`: one string, one fd_write (program-runtime rt-write), so a redraw reaches the terminal whole.

   THE CONTRACT the host keeps (vs/term/SCOPE-DECISIONS.md, decision 2): when it has put the terminal in raw INPUT
   mode (no echo, no line discipline, no signals, output post-processing kept: \\n renders as \\r\\n) and pumps
   bytes, it sets VS_TERM=raw, and COLUMNS / LINES to the size at spawn; later sizes arrive IN-BAND on stdin as
   ESC [ 8 ; rows ; cols t, interrupts as the byte 0x03. Without VS_TERM=raw the guest edits nothing: it reads
   plain lines and writes no escape sequence."
  {:vs/lang true}
  (:require [System :as System]))

(defn getenv
  "the environment variable `k` as a string, nil when unset"
  [k]
  (System/getenv k))

(defn tty?
  "is descriptor `fd` a terminal? (WASI filetype 2, character device)"
  [fd]
  (= 2 (wasi/fd-filetype fd)))

(defn read-chunk
  "the next bytes the host has ready on stdin (at least one; the read blocks until then) as a byte string, nil at
   end of input"
  ([] (read-chunk 4096))
  ([n] (wasi/fd-read 0 n)))

(defn ready?
  "true when a read of stdin would not block within `ms` milliseconds (0: answer at once)"
  [ms]
  (wasi/fd-ready? 0 ms))

(defn write!
  "writes the string `s` to stdout byte for byte, in one write; nil"
  [s]
  (print s)
  nil)

(defn- parse-pos-int
  "the decimal digits of `s` as a positive number, nil when `s` is nil, empty, not all digits, or 0"
  [s]
  (if (or (nil? s) (= 0 (.-length s)))
    nil
    (loop [i 0 n 0]
      (if (= i (.-length s))
        (if (> n 0) n nil)
        (let [b (.charCodeAt s i)]
          (if (and (>= b 48) (<= b 57))
            (recur (inc i) (+ (* n 10) (- b 48)))
            nil))))))

(defn size
  "[rows cols] as the host announced them at spawn (LINES / COLUMNS), else [24 80]"
  []
  [(or (parse-pos-int (getenv "LINES")) 24)
   (or (parse-pos-int (getenv "COLUMNS")) 80)])

(defn mode
  "how this session meets its user:
     :raw     the host keeps the contract (VS_TERM=raw) and stdout is a terminal — the line editor runs; or the
              host keeps the contract AND relays stdout to the terminal itself (VS_TERM=raw-relay: the REPL host,
              which reads its guest's marks on that stream — vs/repl/vs-repl)
     :tty     stdin and stdout are a terminal the host left in its own (cooked) mode — plain lines; a prompt,
              no escapes
     :plain   anything else (a pipe, a file) — plain lines, no prompt, no escapes"
  []
  (cond
    (and (= "raw" (getenv "VS_TERM")) (tty? 1)) :raw
    (= "raw-relay" (getenv "VS_TERM")) :raw
    (and (tty? 0) (tty? 1)) :tty
    :else :plain))

;; the bytes read past the last line `next-line` answered (a chunk can carry several lines)
(def -pending (atom ""))

(defn- index-of-byte
  [s b from]
  (loop [i from]
    (cond (>= i (.-length s)) -1
          (= b (.charCodeAt s i)) i
          :else (recur (inc i)))))

(defn- strip-cr
  [line]
  (let [n (.-length line)]
    (if (and (> n 0) (= 13 (.charCodeAt line (dec n)))) (.slice line 0 (dec n)) line)))

(defn next-line
  "the next line of stdin without its \\n (a trailing \\r dropped too), nil at end of input; a last line with no
   \\n is answered whole. The plain-mode reader: the editor is never engaged."
  []
  (loop []
    (let [p @-pending
          j (index-of-byte p 10 0)]
      (if (>= j 0)
        (do (reset! -pending (.slice p (inc j)))
            (strip-cr (.slice p 0 j)))
        (let [chunk (read-chunk)]
          (if (nil? chunk)
            (if (> (.-length p) 0)
              (do (reset! -pending "") (strip-cr p))
              nil)
            (do (reset! -pending (vs.core/rt-bytes p chunk))   ; the language's byte join (a user namespace's `bytes` is core.clj's cast)
                (recur))))))))
