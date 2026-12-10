(ns veil.app.ansi
  "Minimal ANSI escape parser for terminal output (Phase 34.1 polish).

   Handles:
     - SGR sequences (\\e[Nm, \\e[N;Nm) → color/bold/italic/underline
     - Color-256 (\\e[38;5;Nm) + truecolor (\\e[38;2;R;G;Bm) → nearest
       Catppuccin tone
     - Cursor-movement / screen-erase / title / OSC etc — STRIPPED
       (they'd render as garbage in a <pre>); full cursor support
       would need a virtual screen buffer.

   `parse` returns a vector of {:text :class :fg :bg} runs suitable
   for direct hiccup rendering.

   Scans BYTES (`.-length`, `.slice`): escapes are ASCII and the text
   runs are byte slices joined back together."
  {:vs/lang true}
  (:refer-clojure :exclude [aget]))

;; ── SGR state ────────────────────────────────────────────────────

(def ^:private ansi-colors
  {30 "#45475a" 31 "#f38ba8" 32 "#a6e3a1" 33 "#f9e2af"
   34 "#89b4fa" 35 "#cba6f7" 36 "#94e2d5" 37 "#bac2de"
   90 "#6c7086" 91 "#f38ba8" 92 "#a6e3a1" 93 "#f9e2af"
   94 "#89b4fa" 95 "#cba6f7" 96 "#94e2d5" 97 "#cdd6f4"})

(defn- initial-state []
  {:fg nil :bg nil :bold false :italic false :underline false :reverse false})

(defn- apply-sgr
  "Apply one SGR numeric parameter to the state. Extended 38;5;N and
   48;5;N are the caller's problem (parsed as a group)."
  [state n]
  (cond
    (= n 0)  (initial-state)
    (= n 1)  (assoc state :bold true)
    (= n 3)  (assoc state :italic true)
    (= n 4)  (assoc state :underline true)
    (= n 7)  (assoc state :reverse true)
    (= n 22) (assoc state :bold false)
    (= n 23) (assoc state :italic false)
    (= n 24) (assoc state :underline false)
    (= n 27) (assoc state :reverse false)
    (and (>= n 30) (<= n 37)) (assoc state :fg (get ansi-colors n))
    (and (>= n 40) (<= n 47)) (assoc state :bg (get ansi-colors (- n 10)))
    (and (>= n 90) (<= n 97)) (assoc state :fg (get ansi-colors n))
    (and (>= n 100) (<= n 107)) (assoc state :bg (get ansi-colors (- n 10)))
    (= n 39) (assoc state :fg nil)
    (= n 49) (assoc state :bg nil)
    :else state))

(defn- c256->hex
  "8-bit palette → hex. Standard 16 map onto ansi-colors; 16-231 is
   a 6×6×6 RGB cube; 232-255 is a 24-step grayscale."
  [n]
  (cond
    (< n 16) (get ansi-colors (cond (< n 8) (+ 30 n) :else (+ 82 n)))
    (< n 232)
    (let [n2 (- n 16)
          r (quot n2 36)
          g (quot (mod n2 36) 6)
          b (mod n2 6)
          step (fn [v] (if (zero? v) 0 (+ 55 (* 40 v))))
          rr (step r) gg (step g) bb (step b)
          pad (fn [x] (let [s (.toString x 16)]
                        (if (< (count s) 2) (str "0" s) s)))]
      (str "#" (pad rr) (pad gg) (pad bb)))
    :else
    (let [v (+ 8 (* (- n 232) 10))
          pad (fn [x] (let [s (.toString x 16)]
                        (if (< (count s) 2) (str "0" s) s)))]
      (str "#" (pad v) (pad v) (pad v)))))

(defn- parse-params
  "Parse a ';'-separated numeric parameter list into a vector of
   ints. Empty entries count as 0."
  [s]
  (let [parts (.split s ";")
        out (js/Array.)]
    (loop [i 0]
      (if (>= i (.-length parts))
        (vec out)
        (let [p (aget parts i)]
          (.push out (if (= "" p) 0 (long (js/parseInt p 10))))
          (recur (inc i)))))))

(defn- apply-params
  "Apply a full SGR parameter vector to state, handling the compound
   38;5;N / 38;2;R;G;B / 48;5;N / 48;2;R;G;B sequences."
  [state params]
  (loop [i 0 st state]
    (if (>= i (count params))
      st
      (let [p (nth params i)]
        (cond
          (and (or (= p 38) (= p 48))
               (< (+ i 2) (count params))
               (= 5 (nth params (inc i))))
          (let [n (nth params (+ i 2))
                hex (c256->hex n)
                fg? (= p 38)]
            (recur (+ i 3) (if fg? (assoc st :fg hex) (assoc st :bg hex))))

          (and (or (= p 38) (= p 48))
               (< (+ i 4) (count params))
               (= 2 (nth params (inc i))))
          (let [r (nth params (+ i 2))
                g (nth params (+ i 3))
                b (nth params (+ i 4))
                pad (fn [x] (let [s (.toString x 16)]
                              (if (< (count s) 2) (str "0" s) s)))
                hex (str "#" (pad r) (pad g) (pad b))
                fg? (= p 38)]
            (recur (+ i 5) (if fg? (assoc st :fg hex) (assoc st :bg hex))))

          :else
          (recur (inc i) (apply-sgr st p)))))))

;; ── Parse ─────────────────────────────────────────────────────────

(defn parse
  "Turn an ANSI-bearing string into a vector of {:text :fg :bg :bold
   :italic :underline} runs. Non-SGR escapes are discarded (the
   terminal panel doesn't simulate a cursor-positioning screen)."
  [text]
  (if (or (nil? text) (= "" text))
    []
    (let [n (.-length text)]
      (loop [i 0
             state (initial-state)
             buf ""
             out []]
        (if (>= i n)
          (if (= "" buf) out (conj out (assoc state :text buf)))
          (let [ch (.slice text i (inc i))]
            (cond
              ;; Start of ESC sequence.
              (and (= "\u001b" ch) (< (inc i) n))
              (let [c2 (.slice text (inc i) (+ i 2))]
                (cond
                  ;; CSI: ESC [ … final
                  (= "[" c2)
                  (let [end (loop [j (+ i 2)]
                              (if (>= j n) j
                                (let [c (.slice text j (inc j))
                                      code (.charCodeAt c 0)]
                                  (if (and (>= code 0x40) (<= code 0x7e))
                                    j
                                    (recur (inc j))))))
                        final (if (< end n) (.slice text end (inc end)) "")
                        params-str (.slice text (+ i 2) end)
                        out2 (if (= "" buf) out (conj out (assoc state :text buf)))]
                    (if (= "m" final)
                      (recur (inc end) (apply-params state (parse-params params-str))
                             "" out2)
                      ;; Drop non-SGR CSI (cursor moves, erases, etc.)
                      (recur (inc end) state "" out2)))

                  ;; OSC: ESC ] … BEL  or  ESC ] … ESC \
                  (= "]" c2)
                  (let [end (loop [j (+ i 2)]
                              (cond
                                (>= j n) j
                                (= "\u0007" (.slice text j (inc j))) (inc j)
                                (and (< (inc j) n)
                                     (= "\u001b" (.slice text j (inc j)))
                                     (= "\\" (.slice text (inc j) (+ j 2))))
                                (+ j 2)
                                :else (recur (inc j))))
                        out2 (if (= "" buf) out (conj out (assoc state :text buf)))]
                    (recur end state "" out2))

                  ;; Other 2-char escapes (ESC c, ESC =, …) — drop.
                  :else
                  (let [out2 (if (= "" buf) out (conj out (assoc state :text buf)))]
                    (recur (+ i 2) state "" out2))))

              ;; Backspace — drop the last char from buf.
              (= "\u0008" ch)
              (recur (inc i) state (if (= "" buf) buf (.slice buf 0 (dec (.-length buf)))) out)

              ;; CR alone (no LF) — Bash prints \r\n; the CR is
              ;; spurious for <pre>. Drop it.
              (and (= "\r" ch)
                   (< (inc i) n)
                   (= "\n" (.slice text (inc i) (+ i 2))))
              (recur (inc i) state buf out)

              ;; Plain character.
              :else
              (recur (inc i) state (str buf ch) out))))))))
