(ns cm.jvmstat3)
;; Are the JVM statics Eve's flat code leans on served by VS at this pin? One line a probe; a trip is caught and named.
(defn probe [what f] (println (str "JVM|" what "|" (try (pr-str (f)) (catch Throwable e (str "TRIP " (.getMessage e)))))))
(probe "alength of a byte-array" (fn [] (alength (byte-array 8))))
(probe "aclone of a byte-array" (fn [] (alength (aclone (byte-array 8)))))
(probe "aget of a byte holding -1" (fn [] (let [a (byte-array 2)] (aset-byte a 0 -1) (aget a 0))))
(probe "(bit-and (long (aget b 0)) 0xFF) of -1" (fn [] (let [a (byte-array 2)] (aset-byte a 0 -1) (bit-and (long (aget a 0)) 0xFF))))
(probe "unchecked-int of 4294967295" (fn [] (unchecked-int 4294967295)))
(probe "bit-shift-left 1 40" (fn [] (bit-shift-left 1 40)))
