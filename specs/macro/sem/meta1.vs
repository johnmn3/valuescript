;; A form's metadata crosses a user macro (EVE-IN-LANDING-PLAN E1): the reader's ^ marks on the macro's arguments ride
;; through its expansion, and metadata the macro attaches with with-meta reaches the compiler — a deftype field's
;; ^:volatile-mutable / ^:unsynchronized-mutable (eve's host-deftype and defmaphandle), a defn name's ^:private.
(ns sem.meta1)
(defprotocol P (getv [this]) (setv [this x]))
(defmacro dt [n fields & body] `(deftype ~n ~fields ~@body))
(dt Cell [^:volatile-mutable v]
  P (getv [_] v) (setv [this x] (set! v x) this))
(let [c (Cell. 1)] (setv c 2) (println "SEM" (getv c)))
(defmacro dt2 [n fields & body]
  `(deftype ~n ~(mapv (fn [f] (with-meta f {:unsynchronized-mutable true})) fields) ~@body))
(dt2 Cell2 [v]
  P (getv [_] v) (setv [this x] (set! v x) this))
(let [c (Cell2. 1)] (setv c 3) (println "SEM" (getv c)))
(defmacro qt [x] `(quote ~x))
(println "SEM" (meta (qt ^{:k 1} s)) (meta (qt ^:k [1 2])))
(defmacro mm [x] (pr-str (meta x)))
(println "SEM" (mm ^:foo sym))
(defmacro defp [n] `(defn ~(with-meta n {:private true}) [] 7))
(defp hid)
(println "SEM" (:private (meta #'hid)) (hid))
