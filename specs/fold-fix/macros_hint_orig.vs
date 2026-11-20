(defn f6-hint [form]
  (let [m (if (-js-obj? form) (-js-get form "_meta") nil)]
    (if (and (-truthy? m) (form-map? m))
      (let [n (vs.form-runtime/formCount m)]
        (loop [i 0]
          (if (< i (- n 1))
            (if (and (reader-keyword? (-fnth m i))
                     (= (.-name (-fnth m i)) "combiner"))
              (-fnth m (+ i 1))
              (recur (+ i 2)))
            nil)))
      nil)))
