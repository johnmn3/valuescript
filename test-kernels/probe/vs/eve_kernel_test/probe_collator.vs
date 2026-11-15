;; probe_collator.vs — the PROBE test kernel (KE-1, eve-core completion): the codec test kernel (codec_collator.vs) cut
;; to what eve-core, the codec test set and the drivers reach. Every function the shipped kernel's module body defines
;; (vs.kernel.wasm.kernel, less the shipped eve set's closure dispatch) is kept only when a root reaches it through the
;; names its body spells; every global, tag, table and import is kept. The roots: every eve-core function, every function
;; of the codec test set (GENERATED beside codec_collator.vs), the kernel functions the drivers call by export, and what
;; the kept forms name (a table's elem segment). So one
;; probe build is a fraction of a test kernel's (eve-core's own probes: a kind's cases run on it before any full build);
;; the test kernel (codec_collator.vs) is the proof. Built by scripts/kernel-rebuild with
;; KERNEL_COLLATOR=vs.eve-kernel-test.probe-collator and VS_LIB_ROOTS naming vs/test-kernels/probe and
;; vs/test-kernels/codec. Never shipped.

(ns vs.eve-kernel-test.probe-collator {:vs/lang true}
  (:require [vs.kernel.wasm.kernel :as kernel]
            [vs.kernel.wasm.eve-core :as core]
            [vs.eve-kernel-test.eve-codec :as ec]))

(def shipped-dispatch '#{ec_dispatch0 ec_dispatch1 ec_dispatch2 ec_dispatch3})

;; the kernel functions the drivers (vs/test/eve-kernel/kernel_*.py) call by export
(def driver-roots '[hm_create string_to_symbol xxh3_128 sha256 alloc_block])

(defn- defn-form? [f] (and (seq? f) (or (= 'wasm/defn (first f)) (= 'wasm/defn- (first f)))))

(defn- syms-of
  "acc with every symbol the form f spells"
  [f acc]
  (cond (symbol? f) (conj acc f)
        (or (seq? f) (vector? f)) (reduce (fn [a x] (syms-of x a)) acc f)
        (map? f) (reduce (fn [a e] (syms-of (val e) (syms-of (key e) a))) acc f)
        :else acc))

;; `reduce into` as kernel.vs splices (its note: the two-vector concat fast path mis-orders)
(def whole
  (reduce into []
    [(reduce (fn [acc f]
               (if (and (defn-form? f) (contains? shipped-dispatch (second f))) acc (conj acc f)))
             [] kernel/module-body)
     ec/body]))

(def by-name (reduce (fn [m f] (if (defn-form? f) (assoc m (second f) f) m)) {} whole))

(def reached
  (loop [todo (reduce into [] [(map second (filter defn-form? core/body))
                               (map second (filter defn-form? ec/body))
                               driver-roots
                               ;; what a table's elem segment names (rt_native.vs table-body)
                               (syms-of (vec (remove defn-form? whole)) #{})])
         seen #{}]
    (if (empty? todo)
      seen
      (let [x (peek todo) todo (pop todo)]
        (if (or (contains? seen x) (nil? (get by-name x)))
          (recur todo seen)
          (recur (into todo (filter (fn [s] (and (get by-name s) (not (contains? seen s))))
                                    (syms-of (drop 2 (get by-name x)) #{})))
                 (conj seen x)))))))

(def module-body
  (reduce (fn [acc f] (if (and (defn-form? f) (not (contains? reached (second f)))) acc (conj acc f))) [] whole))

(def module-form
  (apply list (cons 'wasm/module module-body)))
