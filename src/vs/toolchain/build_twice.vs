(ns vs.toolchain.build-twice
  "vs.toolchain.build-twice — the determinism proof's checker (Bazel build-out IMPL-PLAN §4.1 determinism
   proofs, §7 admissions; lane W4-C for the Go/glojure sister). A sister compiler's outputs may write tier 3 only
   after build-twice: the same target built twice — different directories, different order — gives byte-equal
   outputs. The builds themselves are the rule's actions (engine A) or the operator's commands; this checker
   reads the two output sets and compares sha256 digests, pair by pair (vs.toolchain.sha256, the kernel digest).

   compare: [[name bytes-a bytes-b] …] -> {:pairs [{:name :a <hex> :b <hex> :equal bool} …] :equal bool
   :tier3 :admitted | :tier-2-only}. :tier-2-only is the §7 admission's answer when any pair differs: the rule
   states tier-2-only for this sister until fixed."
  {:vs/lang true}
  (:require [vs.toolchain.sha256 :as sha]))

(defn compare-pairs
  [triples]
  (let [pairs (mapv (fn [[n a b]]
                      (let [da (sha/hex a) db (sha/hex b)]
                        {:name n :a da :b db :equal (= da db)}))
                    triples)
        ok (and (seq pairs) (every? :equal pairs))]
    {:pairs pairs :equal (boolean ok) :tier3 (if ok :admitted :tier-2-only)}))
