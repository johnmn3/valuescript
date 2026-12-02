(ns vs.toolchain.scan
  "vs.toolchain.scan — the inside of a source form, scanned in the runtime's typed loop shape: one fn the three
   splitters of records.py's split_forms rule share (vs.toolchain.records/split-forms, vs.toolchain.session/split-forms,
   vs.toolchain.mintplan/split-forms). Each walks the bytes between top-level forms itself and calls form-end at a
   bracket opened at depth 0.

   THE SHAPE (MEASURED, bench/perfc/records-speed/micro11-14, 2026-12-01, wasmtime): a loop stays unboxed, 10-20 ns a
   byte, while its body is byte reads (.charCodeAt), arithmetic, `<` / `>=` tests in if / cond, nested loops of the same
   and an aget / aset of an int-array parameter, its bounds from count or a parameter through (+ x 0); a let, an and, an
   or, an = or a call anywhere in the body puts every iteration on the boxed path, 360-1,080 ns a byte. form-end over
   the 165 sources the records tree names (15.8 MB): 701 ms; the byte-at-a-time splitter 24,690 ms; the spans identical
   (micro13)." {:vs/lang true})

(defn form-end
  "inside a form: from p at depth d (>= 1), the position just past the closer that brings the depth to 0, n when the
   text ends first. Typed throughout: if / cond on < and >= only, no let, and, or or = (each puts the loop on the
   boxed path, ~0.4-1 us a byte; bench/perfc/records-speed/micro12.vs)"
  [t n p d]
  (let [n (+ n 0)]
    (loop [i (+ p 0) depth (+ d 0)]
      (if (>= i n)
        n
        (cond
          (< (.charCodeAt t i) 34) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 35)                                   ;; " a string: past its closing quote
          (recur (+ 1 (loop [q (+ i 1)]
                        (if (>= q n) q
                            (if (< (.charCodeAt t q) 34) (recur (+ q 1))
                                (if (< (.charCodeAt t q) 35) q
                                    (if (< (.charCodeAt t q) 92) (recur (+ q 1))
                                        (if (< (.charCodeAt t q) 93) (recur (+ q 2)) (recur (+ q 1)))))))))
                 depth)
          (< (.charCodeAt t i) 40) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 41) (recur (+ i 1) (+ depth 1))        ;; (
          (< (.charCodeAt t i) 42) (if (< depth 2) (+ i 1) (recur (+ i 1) (- depth 1)))   ;; )
          (< (.charCodeAt t i) 59) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 60)                                   ;; ; a comment: to its newline
          (recur (loop [q i] (if (>= q n) q (if (< (.charCodeAt t q) 10) (recur (+ q 1)) (if (< (.charCodeAt t q) 11) q (recur (+ q 1))))))
                 depth)
          (< (.charCodeAt t i) 91) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 92) (recur (+ i 1) (+ depth 1))        ;; [
          (< (.charCodeAt t i) 93)                                   ;; \ a char: the byte after it, then its alphanumerics
          (recur (loop [q (+ i 2)]
                   (if (>= q n) q
                       (if (cond (< (.charCodeAt t q) 48) false (< (.charCodeAt t q) 58) true (< (.charCodeAt t q) 65) false
                                 (< (.charCodeAt t q) 91) true (< (.charCodeAt t q) 97) false (< (.charCodeAt t q) 123) true
                                 (< (.charCodeAt t q) 170) false (< (.charCodeAt t q) 171) true (< (.charCodeAt t q) 178) false
                                 (< (.charCodeAt t q) 180) true (< (.charCodeAt t q) 181) false (< (.charCodeAt t q) 182) true
                                 (< (.charCodeAt t q) 185) false (< (.charCodeAt t q) 187) true (< (.charCodeAt t q) 188) false
                                 (< (.charCodeAt t q) 191) true (< (.charCodeAt t q) 192) false (< (.charCodeAt t q) 215) true
                                 (< (.charCodeAt t q) 216) false (< (.charCodeAt t q) 247) true (< (.charCodeAt t q) 248) false
                                 :else true)
                         (recur (+ q 1)) q)))
                 depth)
          (< (.charCodeAt t i) 93) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 94) (if (< depth 2) (+ i 1) (recur (+ i 1) (- depth 1)))   ;; ]
          (< (.charCodeAt t i) 123) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 124) (recur (+ i 1) (+ depth 1))       ;; {
          (< (.charCodeAt t i) 125) (recur (+ i 1) depth)
          (< (.charCodeAt t i) 126) (if (< depth 2) (+ i 1) (recur (+ i 1) (- depth 1)))  ;; }
          :else (recur (+ i 1) depth))))))
