(ns vs.kernel-k-twins
  "vs.kernel-k-twins — hands vs.kernel-collections the kernel's own exports
   for the val / coll / map / sort families (kval.vs / kcoll.vs / kmap.vs /
   ksort.vs, spliced into kernel.vs). Kernel stratum. Exports: valTwin,
   collTwin, mapTwin, sortTwin; vs.kernel-collections calls them directly
   (kv-of / kc-of / km-of / ks-of).

   Each accessor checks that the kernel exports one probe function of its
   family (tvi / vcn / fkk / fskk) and returns the kernel's export object.
   A kernel without those exports makes the accessor THROW rather than
   answer null: there is no other implementation to fall back to. The
   `memory` argument is accepted and unused. Root-region probes live in
   kernel/wasm/enc_probe.vs. This namespace holds NO marshaling and no
   logic beyond that check."
  {:vs/lang true}
  (:refer-clojure :exclude [aget]))

(defn- -kernel-carries? [kx probe]
  (js/Boolean (and (js/Boolean kx) (js/Object.is (js/typeof (aget kx probe)) "function"))))

;; the kernel's own exports when it carries the bodies; THROWS otherwise
;; (there is no other implementation, so a silent null would be a wrong answer)
(defn- -twin [nm kx probe]
  (if (-kernel-carries? kx probe) kx
    (throw (js/Error. (str nm " twin: this kernel carries no twin bodies")))))

(defn valTwin [memory kx] (-twin "val" kx "tvi"))
(defn collTwin [memory kx] (-twin "coll" kx "vcn"))
(defn mapTwin [memory kx] (-twin "map" kx "fkk"))
(defn sortTwin [memory kx] (-twin "sort" kx "fskk"))
