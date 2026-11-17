(ns sem.di1)
;; definterface (eve.flat.chunk's IBuf, cut): a deftype implementing it, its methods called as members — from a helper
;; fn, from another method of the type, and from a macro's expansion; the type answers instance? of the interface
(definterface IBuf
  (^long pos [])
  (u8 [^long v])
  (u16 [^long v]))
(deftype Buf [^:unsynchronized-mutable ^long p ^long width]
  IBuf
  (pos [_] p)
  (u8 [_ v] (set! p (+ p v)) nil)
  (u16 [this v] (.u8 this v) (.u8 this (* width v)) nil))
(defn- buf-u8 [w v] (.u8 w v))
(defmacro twice [x] `(do ~x ~x))
(let [b (Buf. 0 10)]
  (twice (buf-u8 b 3))
  (.u16 b 1)
  (println "SEM" (.pos b) (instance? IBuf b) (instance? IBuf 1)))
