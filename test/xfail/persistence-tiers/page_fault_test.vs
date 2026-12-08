;; gaps: G12 G6 · constraints: L14/C6 L14/C18 L14/M2
(ns page-fault-test
  "L14 C6 / C18 / M2 (G12, G6) — readers resolve a child through its page CID, as VSv1 did (1b37d45e:src/vs/eve/sio.js:713
   parseExtCIDAddr): a slot whose page this slab does not hold is a PAGE FAULT — the kernel's exception tag, caught at the
   read row (program_runtime.vs pm_serve), served by the installed tier (vs.tier) or, when no tier serves it,
   java.lang.IllegalStateException naming the CID (plan C6: 'a slot whose page CID names no page and no tier throws
   IllegalStateException naming the CID'). The tamper goes through the wasm-memory-* ops at the slot's address
   (rt-addr: the value's slab offset; a map root's child slot is at +261, its page CID at +261..276).
   Fails today: rt-addr / rt-page-tier! / rt-kstat-pages / rt-slot-text do not exist on the committed builder, and its
   kernel traps (`unreachable`, uncatchable) on a slot whose CID names another page."
  (:require [clojure.test :refer [deftest is testing]]
            [vs.tier :as tier]))

(defn- flip-cid-byte!
  "flips bit 6 of byte 3 of the page CID in m's root child slot"
  [m]
  (let [a (+ (vs.core/rt-addr m) 261 3)]
    (wasm-memory-write-u8 a 0 (bit-xor (wasm-memory-read-u8 a 0) 64))))

(defn- fault-message [thunk]
  (try (thunk) :no-fault
       (catch :default e [(get e :vs-type) (ex-message e)])))

(deftest tampered-cid-is-a-named-fault
  (testing "no tier: a read of a child whose stored page CID names no page throws IllegalStateException naming the CID"
    (tier/install! nil)
    (let [m (zipmap (range 40) (range 40))
          _ (flip-cid-byte! m)
          [cls msg] (fault-message (fn [] (get m 7)))]
      (is (= "java.lang.IllegalStateException" cls))
      (is (re-find #"^page [0-9a-f]{32} is not resident and no tier serves it$" (str msg)))))
  (testing "a tier that has no page of that CID: the same exception, saying so"
    (tier/install! (tier/store-tier {}))
    (let [m (zipmap (range 40) (range 40))
          _ (flip-cid-byte! m)
          [cls msg] (fault-message (fn [] (get m 7)))]
      (is (= "java.lang.IllegalStateException" cls))
      (is (re-find #"^page [0-9a-f]{32} is not resident and the tier has no page of that CID$" (str msg))))
    (tier/install! nil))
  (testing "the fault is counted (rt-kstat-pages)"
    (is (pos? (:faults (tier/stats))))))

(deftest a-root-resolves-through-its-page
  (testing "a value's slot as text (rt-slot-text) resolves back to the value (rt-slot-value): the local page"
    (let [m (zipmap (range 300) (map (fn [i] (* 10 i)) (range 300)))]
      (is (= 344 (count (tier/root-text m))))
      (is (= m (tier/root-value (tier/root-text m))))))
  (testing "text that is not one slot answers nil"
    (is (nil? (tier/root-value "not a slot")))))

(deftest pages-export-as-text
  (testing "this slab's pages are listed by CID and each exports as the base64 of its whole 1 MB region"
    (let [ids (tier/page-ids)]
      (is (pos? (count ids)))
      (is (every? (fn [c] (re-find #"^[0-9a-f]{32}$" c)) ids))
      (is (= 1398104 (count (tier/page-text (first ids)))))
      (is (nil? (tier/page-text (apply str (repeat 32 "0"))))))))
