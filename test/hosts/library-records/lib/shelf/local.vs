(ns shelf.local
  "a file whose letfn functions get names of their compile alone")
(defn evens [n]
  (letfn [(ev? [k] (if (= k 0) true (od? (dec k))))
          (od? [k] (if (= k 0) false (ev? (dec k))))]
    (ev? n)))
