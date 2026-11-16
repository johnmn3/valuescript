(ns eve.host
  "MEASUREMENT SHIM (lane M eve-pin, 2026-11-16) — NOT eve's adapter and never to be shipped or vendored.

   eve's own ValueScript core adapter (eve/adapters/core/vs/src/eve/host.vs) writes eve.host's vocabulary as macros,
   by one macro that writes the others; the shipped CLI's compile refuses every user macro (X 2 … the macro
   eve.host/defcore is not loaded), so no eve namespace that reaches eve.host compiles. This file puts the
   FUNCTION-LIKE names in its place as plain functions over clojure.core, so one question can be measured: what does
   the compiler make of the eve code BEHIND that refusal? It proves nothing about speed (a call where eve's macro
   leaves clojure.core's own call) and nothing about the four names that must be macros — locking, field,
   extend-default, defdelay are ABSENT here, and a namespace that uses one is refused at its use."
  (:refer-clojure :exclude [aget aset alength aclone byte-array short-array int-array
                            long-array float-array double-array object-array into-array
                            to-array unchecked-byte unchecked-short unchecked-int
                            unchecked-long unchecked-add-int unchecked-multiply-int
                            unchecked-inc-int unchecked-dec-int unchecked-add
                            unchecked-multiply unchecked-inc unsigned-bit-shift-right
                            long double class volatile! volatile? vswap!
                            transient persistent! conj! assoc! dissoc! disj! pop!
                            bytes shorts ints longs floats doubles objects booleans
                            swap! reset! compare-and-set!]))

(defn aget ([a i] (clojure.core/aget a i)) ([a i j] (clojure.core/aget a i j)))
(defn aset ([a i v] (clojure.core/aset a i v)) ([a i j v] (clojure.core/aset a i j v)))
(defn alength [a] (clojure.core/alength a))
(defn aclone [a] (clojure.core/aclone a))
(defn byte-array ([x] (clojure.core/byte-array x)) ([n x] (clojure.core/byte-array n x)))
(defn short-array ([x] (clojure.core/short-array x)) ([n x] (clojure.core/short-array n x)))
(defn int-array ([x] (clojure.core/int-array x)) ([n x] (clojure.core/int-array n x)))
(defn long-array ([x] (clojure.core/long-array x)) ([n x] (clojure.core/long-array n x)))
(defn float-array ([x] (clojure.core/float-array x)) ([n x] (clojure.core/float-array n x)))
(defn double-array ([x] (clojure.core/double-array x)) ([n x] (clojure.core/double-array n x)))
(defn object-array [x] (clojure.core/object-array x))
(defn into-array ([x] (clojure.core/into-array x)) ([t x] (clojure.core/into-array t x)))
(defn to-array [x] (clojure.core/to-array x))
(defn unchecked-byte [x] (clojure.core/unchecked-byte x))
(defn unchecked-short [x] (clojure.core/unchecked-short x))
(defn unchecked-int [x] (clojure.core/unchecked-int x))
(defn unchecked-long [x] (clojure.core/unchecked-long x))
(defn unchecked-add-int [a b] (clojure.core/unchecked-add-int a b))
(defn unchecked-multiply-int [a b] (clojure.core/unchecked-multiply-int a b))
(defn unchecked-inc-int [a] (clojure.core/unchecked-inc-int a))
(defn unchecked-dec-int [a] (clojure.core/unchecked-dec-int a))
(defn unchecked-add [a b] (clojure.core/unchecked-add a b))
(defn unchecked-multiply [a b] (clojure.core/unchecked-multiply a b))
(defn unchecked-inc [a] (clojure.core/unchecked-inc a))
(defn unsigned-bit-shift-right [a n] (clojure.core/unsigned-bit-shift-right a n))
(defn long [x] (clojure.core/long x))
(defn double [x] (clojure.core/double x))
(defn class [x] (clojure.core/class x))
(defn volatile! [x] (clojure.core/volatile! x))
(defn volatile? [x] (clojure.core/volatile? x))
(defn vswap! [v f & more] (clojure.core/vreset! v (apply f (clojure.core/deref v) more)))
(defn transient [c] (clojure.core/transient c))
(defn persistent! [c] (clojure.core/persistent! c))
(defn conj! ([c x] (clojure.core/conj! c x)))
(defn assoc! ([c k v] (clojure.core/assoc! c k v)))
(defn dissoc! ([c k] (clojure.core/dissoc! c k)))
(defn disj! ([c k] (clojure.core/disj! c k)))
(defn pop! [c] (clojure.core/pop! c))
(defn bytes [x] (clojure.core/bytes x))
(defn shorts [x] (clojure.core/shorts x))
(defn ints [x] (clojure.core/ints x))
(defn longs [x] (clojure.core/longs x))
(defn floats [x] (clojure.core/floats x))
(defn doubles [x] (clojure.core/doubles x))
(defn objects [x] (clojure.core/objects x))
(defn booleans [x] (clojure.core/booleans x))
(defn swap! [a f & more] (apply clojure.core/swap! a f more))
(defn reset! [a v] (clojure.core/reset! a v))
(defn compare-and-set! [a o n] (clojure.core/compare-and-set! a o n))
(defn token [] (clojure.core/volatile! nil))
(defn const-bytes [x] (clojure.core/byte-array x))
(defn const-objects [x] (clojure.core/object-array x))
