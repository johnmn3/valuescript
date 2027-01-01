;; main.vs — what the translator's caller sees. In the spelling of vs.toolchain.modc-surface.
;;
;; A module of its own memory and no imports. One run:
;;   (input n)          a run begins: answers where the module's n bytes go
;;   (names n)          the same for a names file: the named mode
;;   (base n)           the same for the output's base name
;;   (run mode split)   0, or 1: no valid module, or 3: a valid one that is not taken; the reason is the text (message),
;;                      and (offset) the byte of the module it is about, 0 for none in particular
;;   (next)             after a 0, one more stretch of the output: 1, or 0: that was all. Every stretch before it is gone.
;;                      A module may still turn out as `run` says, 1 or 3, after some stretches: `next` answers 2 then
;;                      and (status) has it; what was written is no output
;;   (file-now)         the file the stretch begins, a text; 0: it goes on with the one before
;;   (pieces) (npieces) its bytes: so many pairs of words, start and end
;; A text is its length, a word, and its bytes. The caller's own copy of anything is made before the next call.

(ns main)

;; what a run makes: a module's C · its code for the interpreter · of a list of signatures, the interpreter's adapters in C
(const RUN-C 0) (const RUN-IR 1) (const RUN-ADAPTERS 2)
(global MODE 0)

(defn room-for "n bytes for the caller to fill; 0: the memory has no room for them" [n]
  (let [p 0] (if (guard bail (set! p (alloc n))) 0 p)))

(defn input [n]
  (set! HP HEAP) (set! TOP (shl (memory-size) 16))
  (set! NAMES-AT 0) (set! NAMES-END 0) (set! NAMED 0) (set! FILE-BASE "out") (set! SHA 0) (set! TX 0)
  (set! MSG 0) (set! STATUS 0) (set! NAME-NOW 0) (set! AT 0) (set! READING 0)
  (let [p (room-for (+ n 16))] (set! IN p) (set! IN-END (+ p n)) p))

(defn names [n]
  (let [p (room-for (+ n 16))] (set! NAMES-AT p) (set! NAMES-END (+ p n)) (set! NAMED 1) p))

(defn base [n]
  (let [p (room-for (+ n 4))] (when p (st p 0 n) (set! FILE-BASE p) (set! p (+ p 4))) p))

(defn run [mode split]
  (set! STATUS 0)
  (if (guard bail
        (out-start)
        (set! SPLIT split) (set! MODE mode)
        (switch mode
          (RUN-C (read-module) (check-module) (emit-start))
          (RUN-IR (read-module) (check-module) (ir-start))
          (RUN-ADAPTERS (adapters-start))
          (else (bad "no such mode"))))
    STATUS
    0))

(defn next [] (let [r 0] (if (guard bail (set! r (switch :i32 MODE (RUN-C (emit-next)) (RUN-IR (ir-next)) (else (adapters-next))))) 2 r)))
(defn status [] STATUS)
(defn message [] MSG)
(defn offset "the byte of the module the refusal is about; 0: of none in particular" []
  (cond AT (- AT IN) READING (- P IN) :else 0))
(defn file-now [] NAME-NOW)
(defn pieces [] (cut) (ld PIECES V_AT))
(defn npieces [] (div (vlen PIECES) 2))

(export input names base run next status message offset file-now pieces npieces)
