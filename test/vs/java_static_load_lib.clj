(ns java-static-load-lib
    "A Clojure library that READS Java statics as it loads: top-level defs of Byte/MIN_VALUE, Long/MAX_VALUE, Double/POSITIVE_INFINITY and a
   (long Byte/MIN_VALUE) — test.check's generators.cljc does exactly this (`(def byte (fmap core/byte (choose Byte/MIN_VALUE Byte/MAX_VALUE)))`,
   `(def ^:private POS_INFINITY Double/POSITIVE_INFINITY)`). Beside java_static_load_test.vs, which requires it.")

(def lo (long Byte/MIN_VALUE))
(def hi Byte/MAX_VALUE)
(def mx Long/MAX_VALUE)
(def pos-inf Double/POSITIVE_INFINITY)
(def nan Double/NaN)
(def fnan Float/NaN)
(def width (- hi lo))
