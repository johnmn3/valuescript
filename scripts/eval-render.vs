;; eval-render.vs — the printer `vs eval` and `vs -e` print a program's last value with (vs-wasm-leg, EVAL CONTRACT).
;;
;; One expression: a fn of one value to the string the builder's boot interpreter prints for it — its printer $rend
;; (kernel/wasm/interpreter.wat), arm for arm, over the compiled path's values. vs-wasm-leg splices it into the program
;; itself, `(let [vs--eval-v <the last top-level form>] (println (<this> vs--eval-v)))`, so the program gains no
;; top-level form and a RUN-TRIP keeps its form number (a prelude's forms would shift it). The arms:
;;   nil · true · false                 nil · true · false
;;   a keyword · a symbol · a string    :ns/name · ns/name · its bytes, raw (no quotes, no escapes)
;;   an integer                         its decimal
;;   a float                            ##NaN · ##Inf · ##-Inf · `-` then the magnitude; else the integral part's exact
;;                                      decimal, `.`, and the fraction rounded to six digits (+0.5, truncated; a carry
;;                                      out of the sixth digit is dropped, as $wf64 drops it) with trailing zeros
;;                                      trimmed down to one — 2.5, 0.333333, 2147483648.0. From 9.2e18 up $wf64 traps;
;;                                      here the value's own `str`
;;   a map · vector · set · seq         { k v k v } · [ … ] · #{ … } · ( … ), elements space-separated, each by these arms
;;   anything else                      its `str` ($rend's opaque `#<tk:N>` tag names a block, which a compiled value is not)
;; A float whose value is integral and in i32 range is an integer on the compiled path (`(float? 2.0)` is false; a
;; map's integer key is stored as a float, and prints as the integer), so it prints as one: `2`, where the
;; interpreter, which kept the reader's FLOAT64, printed `2.0`. -0.0 stays a float: `0.0`, as $wf64 prints it.
;; THE FLOAT ARM'S TWO LOOPS are their own fns, bound around the printer (still one expression, no top-level form):
;; inline in the printer's cond, the compiler's emit stage spent ~3 s of a new expression's ~3.4 s compile on them —
;; MEASURED 2026-12-01 3:10 AM ET (box, load ~8; the builder alone, `compile pair` of a spliced `(+ 1 2 9)`): 3.40 s
;; user with the printer inline, 0.31 s for the bare form; this shape 2.0 s, the same output arm for arm.
(let [vs-eval-frac
      ;; the fraction rounded to six digits (+0.5, truncated), trailing zeros trimmed down to one
      (fn [v ip]
        (loop [s (subs (str (+ 1000000 (mod (long (+ (* (- v ip) 1000000) 0.5)) 1000000))) 1)]
          (if (and (> (count s) 1) (= (subs s (dec (count s))) "0"))
            (recur (subs s 0 (dec (count s))))
            s)))
      vs-eval-int
      ;; the integral part's exact decimal, as $wdec writes it from the i64: halve to below 2^53 (exact on an
      ;; integral float), then multiply back in base-10^8 limbs (the value's `str` rounds past 2^53)
      (fn [ip]
        (loop [m ip f 1]
          (if (>= m 9007199254740992)
            (recur (/ m 2) (* f 2))
            (let [lo (* (rem m 100000000) f)
                  hi (+ (* (quot m 100000000) f) (quot lo 100000000))
                  lo (rem lo 100000000)]
              (if (zero? hi) (str lo) (str hi (subs (str (+ 100000000 lo)) 1)))))))]
(fn vs-eval-render [v]
  (cond
    (nil? v) "nil"
    (true? v) "true"
    (false? v) "false"
    (keyword? v) (str ":" (if (namespace v) (str (namespace v) "/") "") (name v))
    (symbol? v) (str v)
    (string? v) v
    (number? v)
    (cond
      (NaN? v) "##NaN"
      (infinite? v) (if (pos? v) "##Inf" "##-Inf")
      (not (float? v)) (str v)
      ;; an integral float in i32 range is an integer the runtime stored as a float (a map's key: `{1 2}`'s key is
      ;; `float?`); -0.0 stays a float, as $wf64 prints it (`0.0`)
      ;; the range is tested BEFORE `long` is called: Clojure's `long` refuses a double past the long range (the
      ;; IllegalArgumentException "Value out of range for long: 1.0E20"), so `(= v (long v))` first made the bare
      ;; literal `1e20` throw out of the printer (L12 round 6; `(println 1e20)` was never affected)
      (and (<= -2147483648 v) (<= v 2147483647) (= v (long v)) (not (and (zero? v) (neg? (/ 1.0 v))))) (str (long v))
      (neg? v) (str "-" (vs-eval-render (- v)))
      (>= v 9.2e18) (str v)
      :else (let [ip (long v)] (str (vs-eval-int ip) "." (vs-eval-frac v ip))))
    ;; THE TYPED MAPS — values vs.core marks with a class in :vs-type. Each class below is spelled in two pieces, its
    ;; package and `.Name`, never as one token: this printer is spliced into the program's own text, and THE JAVA
    ;; PRELUDE's scan (vs-wasm-leg java_scan, rule Q) reads a whole class token in a string as a class file to load
    ;; (so `(Class/forName "a.b.C")` finds its file) — a prelude composed for the printer puts its forms in front of
    ;; the program's, and every RUN-TRIP form number moves by that count, against this contract's first line.
    ;; MEASURED 2026-10-25 (eval-parity, 14 DIFF rows: throw-str, throw-exinfo, throw-after-print, throw-vec,
    ;; throw-kw, throw-nil, catch-rethrow): `vs -e '(throw "boom")'` read `RUN-TRIP form 140 throw boom` where the
    ;; bank reads form 0 — the three tags composed vs/interop.vs, java/util/TimeZone.vs, java/util/Date.vs,
    ;; java/lang/Object.vs, java/lang/Class.vs and `(ns user)`: 73 + 39 + 11 + 6 + 10 + 1 = 140 forms, and 74 KB
    ;; compiled in front of every one-line eval; and with vs.interop loaded the analyzer routes `str` to
    ;; vs.interop/java-str, so the 4 rows exinfo / jserror read Throwable.toString (`clojure.lang.ExceptionInfo: m
    ;; {:a 1}`) where the plain program's `str` of the typed ExceptionInfo renders its map, the listed answer.
    ;; `vs-wasm-leg --java-libs` of the spliced program is empty now (the launcher's self-test holds it).
    ;; A sorted map is none of these and is not asked: its comparator would get the keyword. MEASURED before (2026-12-26):
    ;; `(sorted-map-by > 1 :a 2 :b)` as a line's last value ended in a ClassCastException
    (map? v)
    (let [cls (if (sorted? v) nil (get v :vs-type))]
      (cond
        ;; a def with no init holds Clojure's Var$Unbound (core.vs prog-h-unbound, a map naming its var): the boot interpreter's
        ;; `(def x)` had no value and printed nil, and so does this (MEASURED before, eval-parity def-novalue: the marker map
        ;; `{:vs-type clojure.lang.Var$Unbound :var #'user/x}`)
        (= cls (str "clojure.lang" ".Var$Unbound")) "nil"
        ;; an instant (the reader's #inst, the map {:vs-type "java.util.Date" :millis <epoch ms>} java.util.Date's shim
        ;; makes) prints as Clojure prints it — pr-str's own #inst form, the one println prints; the map arm below spelled
        ;; the raw map out and the eval path printed it blank (eval-parity: #inst supported, Oct 16 2026)
        (= cls (str "java.util" ".Date")) (pr-str v)
        ;; a Class value (the `type` of an instant is one) is an opaque value, not a map to spell out: its `str`, as the
        ;; :else arm reads any opaque value — `class java.util.Date`
        (= cls (str "java.lang" ".Class")) (str v)
        :else (str "{" (apply str (interpose " " (map (fn [e] (str (vs-eval-render (key e)) " " (vs-eval-render (val e)))) v))) "}")))
    (vector? v) (str "[" (apply str (interpose " " (map vs-eval-render v))) "]")
    (set? v) (str "#{" (apply str (interpose " " (map vs-eval-render v))) "}")
    (seq? v) (str "(" (apply str (interpose " " (map vs-eval-render v))) ")")
    :else (str v))))
