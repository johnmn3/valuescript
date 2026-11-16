(in-ns 'vs.core)
(defn prog-h-fold-line-chunks [t n]
  (let [k (prog-h-lzcount n)]
    (if (< 0 k)
      (let [s (if (deferred-text? t) (materialise-text! t) t)]
        (if (line-range-leaf? s)
          (let [len (rt-strlen s)]
            (if (if (< 0 len) (< len 2147483647) false)
              (prog-h-line-chunks (line-range s 0 len (line-range-lim s len)) k)
              (rt-nil)))
          (rt-nil)))
      (rt-nil))))
(in-ns 'vs.analyzer)
