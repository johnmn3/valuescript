;; E1 (EVE-IN-LANDING-PLAN): D1 / D2 reduced — TransientEveVector's whole method set through a macro: a ^:volatile-mutable field
;; set! in methods whose closures capture their params. Before the fix (mx-call-loaded printed the expansion without its
;; metadata): `RUN-TRIP … deref: not an atom or volatile` — flat1's D2 message. JVM Clojure 1.12.0: D1B [:a :b] 2 9 :a
(ns d1b.main)
(defprotocol ITV (-assoc-n! [t i x]) (-pop! [t]) (-assoc! [t k x]) (-conj! [t x]) (-persistent! [t]))
(defn- edit [sio v f] (let [v' (f v)] (when-not (= (count v) (count v')) (vec sio)) v'))
(defn- conj!-owned [sio v x] (if (nil? sio) (conj v x) (edit sio v #(conj % x))))
(defmacro host-deftype [type-name fields & body]
  (list 'do `(deftype ~type-name ~fields ~@body) nil))
(do
  (host-deftype TV [^:volatile-mutable v sio]
    ITV
    (-assoc-n! [this i x] (set! v (edit sio v #(assoc % i x))) this)
    (-pop! [this] (set! v (edit sio v pop)) this)
    (-assoc! [this k x] (set! v (edit sio v #(assoc % k x))) this)
    (-conj! [this x] (set! v (conj!-owned sio v x)) this)
    (-persistent! [_] v)
    clojure.lang.Counted
    (count [_] (count v))
    clojure.lang.Indexed
    (nth [_ i] (nth v i))
    (nth [_ i nf] (nth v i nf))
    clojure.lang.ILookup
    (valAt [_ k] (get v k))
    (valAt [_ k nf] (get v k nf)))
  (defn ->tv [v] (TV. v nil)))
(let [t (->tv [1 2])]
  (-conj! t 3) (-assoc-n! t 0 :a) (-pop! t) (-assoc! t 1 :b)
  (println "D1B" (-persistent! t) (count t) (nth t 9 9) (get t 0)))
