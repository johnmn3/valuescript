;; GENERATED from vs/test/eve-kernel/numbers.cases by vs/test/eve-kernel/gen-probes — do not edit: edit the cases.
(ns eve-kernel-test.numbers
    "KE-1's numbers cases — test code, not eve's (the number rows eve's resident code calls (KE-0 §10.1.4): not=, int and the unchecked casts, min / max, double, parse-long, the variadic + * bit-or, int?, compare): each case of vs/test/eve-kernel/numbers.cases a thunk here, so
   that the same thunk runs on the JVM and, compiled into the codec test kernel by toolchain/eve-kernel (`--set codec`),
   inside it — where eve.net.codec/encode images what it answers. (run i) is case i's value.")

#_{:clj-kondo/ignore [:type-mismatch]}
(def cases
  ;; Case rows are test data: a coercion applied to a value already of the target type
  ;; ((double 2.5), (boolean false), (char \z), (unchecked-int \b)) is a case the kernel must answer,
  ;; not redundant code — the per-form kondo ignores below carry that reason.
     [(fn [] [(not= 1 2) (not= 1 1) (not= 1 1.0) (not= [1] [1]) (not= "a" "a") (not= nil false) (not= :a :b)])
      (fn [] [(int 5) (int -7.9) (int 2147483647) (unchecked-int \b) (int 3.99) (int -2147483648)])
      (fn [] [(unchecked-int 4294967297) (unchecked-int -1) (unchecked-int 2147483648) (unchecked-int 3.7) (unchecked-int \b) (unchecked-int 9223372036854775807)])
      (fn [] [(unchecked-long 5) (unchecked-long 2.9) (unchecked-long -2.9) (unchecked-long 9223372036854775807)])
      (fn [] [(unchecked-byte 127) (unchecked-byte 128) (unchecked-byte 255) (unchecked-byte -129) (unchecked-byte 300) (unchecked-byte 0)])
      (fn [] [(unchecked-multiply-int 65536 65536) (unchecked-multiply-int 3 -7) (unchecked-multiply-int 2147483647 2) (unchecked-multiply-int 46341 46341)])
      (fn [] [(min 1 2) (min 3 -1) (max 1 2) (max -5 -3) (min 1.5 2) (max 1 2.5) (min 2 2.0) (max 2 2.0) (max 0.0 -0.0) (min 0.0 -0.0)])
      (fn [] [(double 3) #_{:clj-kondo/ignore [:redundant-primitive-coercion]} (double 2.5) (double -1) (double 9007199254740993)])
      (fn [] [(parse-long "123") (parse-long "-45") (parse-long "+7") (parse-long "1.5") (parse-long "") (parse-long "9223372036854775807") (parse-long "9223372036854775808") (parse-long " 5") (parse-long "12a") (parse-long "-")])
      (fn [] [(+ 1 2 3) (+ 1 2 3 4) (+ 1 2 3 4 5) (+ 1 2.5 3 4) (* 2 3 4) (* 2 3 4 5) (* 2 3 4.5)])
      (fn [] [(bit-or 1 2 4) (bit-or 1 2 4 8) (bit-or 1 2 4 8 16) (bit-or 1 2 4 8 16 32)])
      (fn [] [(int? 5) (int? 5.0) (int? nil) (int? 9223372036854775807) (int? "5")])
      (fn [] [(compare 1 2) (compare 2.5 1) (compare "a" "b") (compare "b" "a") (compare "abc" "ab") (compare :a :b) (compare :b/c :a) (compare nil 1) (compare [1 2] [1 3]) (compare [2] [1 1]) (compare false true) (compare \a \b)])])

(defn run [i] ((nth cases i)))
