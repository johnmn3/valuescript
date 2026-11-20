(defn f6-hint [form]
  ;; the ^{:combiner C} hint's value form, or nil. A symbol's reader metadata is kept in the reader's side table and
  ;; read as its meta FORM (vs.core/rt-reader-meta-form, -agg-sym-meta's channel); a collection form carries _meta.
  ;; MEASURED 2026-11-14 (dev image 9fe98806, the walk's own form of (reduce ^{:combiner +} + 0 (range 100000))):
  ;; (-js-get rf "_meta") on the reducer symbol answers nothing, the analyzer's reader-symbol-meta-form the map
  ;; {:combiner +} — so no hinted reduce was ever classified (pair 23818e80 under vs-mesh, 4 workers: the hinted
  ;; reduce bumps neither dispatch counter, (fold + v) spawns 4). The canonical list (rt-reduce CTX SRC XF RF INIT)
  ;; built for the classifier carries no _meta of its own when its rf is a symbol: its hint is its rf's.
  (let [m0 (if (reader-symbol? form)
             (vs.core/rt-reader-meta-form form)
             (if (-js-obj? form) (-js-get form "_meta") nil))
        m (if (and (-truthy? m0) (form-map? m0))
            m0
            (if (and (vs.form-runtime/isList form)
                     (= (vs.form-runtime/formCount form) 6)
                     (reader-symbol? (-fnth form 4)))
              (vs.core/rt-reader-meta-form (-fnth form 4))
              nil))]
    (if (and (-truthy? m) (form-map? m))
      (let [n (vs.form-runtime/formCount m)]
        (loop [i 0]
          (if (< i (- n 1))
            (if (-kw-is? (-fnth m i) "combiner")
              (-fnth m (+ i 1))
              (recur (+ i 2)))
            nil)))
      nil)))
