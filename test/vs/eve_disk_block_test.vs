(ns eve-disk-block-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.base.atom :as ed]))

;; vs-test-timeout: 300 — MEASURED 2026-12-02 3:04 PM ET on a 4-core box, the native front (aot/build.c's engine): this
;; file compiles in 130 s; the runner's 60 s default walls it.

;; FORMAT-DECISIONS §13 (eve, 2026-12-02): an atom is a block — one class-0 block [0x21][root][name hash][0 x5] of the
;; domain's slab — and a value references one as [0xEE 0xDB 0x21][block]. vs.base.atom is ValueScript's participant
;; (eve_disk_test.vs tests its codec through the vs.atom facade, whose names only delegate here). Like that file's K2 row,
;; each row here needs a domain, so it runs under vs-eve-host's doorbell with EVE_DISK_TEST_STATE an --eve-root:
;;   vs-eve-host --dir <vs>::/ --eve-root S --env EVE_DISK_TEST_STATE=S --env VS_EVE_WINDOW_MB=24 eve_disk_block_test.wasm
;; (each join! maps seven class windows of VS_EVE_WINDOW_MB and close! keeps them mapped, so this file's five joins at the
;; default 64 MiB pass the 2 GiB the host maps — MEASURED: "vs.mmap: no room for a window"; 24 holds class 5's first
;; 16 MiB),
;; and under a plain `wasmtime run` (`vs test`) each row holds the host contract instead (joining throws). The other
;; half — eve and this participant sharing an atom stored in another atom's value, each side making one — is eve's
;; test/coop (coop.orchestrator/an-atom-in-an-atom-across-eve-and-wasm).

(defn- with-domain
  "(f d base) over a fresh domain under EVE_DISK_TEST_STATE when vs-eve-host serves one; else the host contract."
  [tag f]
  (let [state (System/getenv "EVE_DISK_TEST_STATE")]
    (if (and (System/getenv "VS_EVE_DOORBELL") state)
      (let [base (str state "/" tag "-" (System/currentTimeMillis))
            d (ed/join! base)]
        (try (f d base) (finally (ed/close! d))))
      (is (thrown? Exception (ed/join! (str "/eve-disk-test-no-host/" tag)))
          "without vs-eve-host's doorbell a domain cannot be joined (vs.mmap throws, naming the host)"))))

(defn- registry [d] {:domain d :slot 0})

(deftest a-new-named-atom-is-a-block
  (with-domain "s13-named"
    (fn [d base]
      (let [a (ed/named-atom d "s13/a")
            w (ed/atom-block-words a)]
        (testing "a new name makes a block of the slab, never a slot"
          (is (neg? (:slot a)) "its loc is a block's, (- -1 block)")
          (is (= 256 (ed/slot-capacity d)) "the root's slot table is as the domain was made: no slot claimed")
          (is (= 33 (nth w 0)) "+0: the i32 0x00000021")
          (is (= -1 (nth w 1)) "+4: the root pointer, NIL (the atom holds nil)")
          (is (= -1038975914 (nth w 2)) "+8: the FNV-1a hash of \"s13/a\"")
          (is (= [0 0 0 0 0] (subvec w 3)) "+12..+31: written 0")
          (is (= 1 (ed/atom-count a)) "one count: the registry's"))
        (testing "the registry maps the name to the block's 0x21 reference, read back as the atom's handle"
          (is (= {"s13/a" a} (ed/value (registry d))))
          (is (= a (ed/named-atom d "s13/a")) "looked up again, not made again")
          (is (= 1 (ed/atom-count a))))
        (testing "deref and swap go through the block's +4 word"
          (is (nil? (ed/value a)))
          (ed/reset-value! a {:n 1 :v [1 2 3]})
          (ed/update-in! a [:n] inc)
          (is (= {:n 2 :v [1 2 3]} (ed/value a)))
          (is (= 2 (ed/get-in* a [:n])))
          (is (not= -1 (nth (ed/atom-block-words a) 1)) "+4 names the root now"))
        (testing "a second join of the same files finds it by name"
          (let [d2 (ed/join! base)]
            (try
              (let [a2 (ed/named-atom d2 "s13/a")]
                (is (= (:slot a) (:slot a2)))
                (is (= {:n 2 :v [1 2 3]} (ed/value a2))))
              (finally (ed/close! d2)))))))))

(deftest a-slot-atom-of-an-older-domain-still-reads-and-writes
  (with-domain "s13-slot"
    (fn [d _]
      ;; a domain written before §13: the registry maps the name to a slot index, and the slot's word is the root
      (ed/reset-value! {:domain d :slot 7} {:old true})
      (ed/assoc-in! (registry d) ["old/a"] 7)
      (let [a (ed/named-atom d "old/a")]
        (is (= 7 (:slot a)) "the name resolves to its slot")
        (is (= {:old true} (ed/value a)))
        (ed/update-in! a [:n] (fnil inc 0))
        (is (= {:old true :n 1} (ed/value a)) "written through the slot's word")
        (is (nil? (ed/atom-block-words a)) "a slot has no block")
        (is (= 256 (ed/slot-capacity d)))))))

(deftest an-atom-is-a-reference-in-a-value
  (with-domain "s13-ref"
    (fn [d base]
      (let [outer (ed/named-atom d "s13/outer")
            inner (ed/new-atom d {:count 0})]
        (testing "an anonymous atom: a block whose name hash is 0, held by its maker's count"
          (is (neg? (:slot inner)))
          (is (= 33 (nth (ed/atom-block-words inner) 0)))
          (is (= 0 (nth (ed/atom-block-words inner) 2)))
          (is (= 1 (ed/atom-count inner)))
          (is (= {:count 0} (ed/value inner))))
        (testing "an atom as another atom's whole value: the root pointer names its block, read back as its handle"
          (ed/reset-value! outer inner)
          (is (= (:slot inner) (- -1 (nth (ed/atom-block-words outer) 1))))
          (is (= inner (ed/value outer)))
          (is (= 2 (ed/atom-count inner)) "outer's root holds it: one count more")
          (ed/update! (ed/value outer) update :count inc)
          (is (= {:count 1} (ed/value inner)) "swapped through the handle the read gave")
          (ed/reset-value! outer {:moved :on})
          (is (= 1 (ed/atom-count inner)) "outer's root let it go: its maker's count is left"))
        (testing "inside a collection"
          (if (ed/atom-refs-counted? inner)
            (do (ed/reset-value! outer {:child inner :n 1})
                (is (= inner (ed/get-in* outer [:child])) "the 0x21 reference reads back as the handle")
                (is (= 2 (ed/atom-count inner)) "the map holds it: counted by the tally")
                (ed/update! (ed/get-in* outer [:child]) update :count inc)
                (is (= {:count 2} (ed/value inner)))
                ;; the old node's free and the map's are parked by the write and run at a flush (throttled), so the
                ;; counts are read after one, as eve's atom_block_test reads them
                (ed/assoc-in! outer [:n] 2)
                (ed/flush! d)
                (is (= 2 (ed/atom-count inner)) "a path copy holds it once and the old node's free lets it go once")
                (ed/reset-value! outer {:moved :on})
                (ed/flush! d)
                (is (= 1 (ed/atom-count inner)) "let go with the map"))
            (do (is (thrown-with-msg? Exception #"eve.tally must count" (ed/reset-value! outer {:child inner}))
                    "this build's vendored eve.tally reads no 0x21 (no :atom kind): the store is refused, never left uncounted")
                (is (= {:moved :on} (ed/value outer)) "nothing was written")
                (is (= 1 (ed/atom-count inner)) "nothing was counted"))))
        (testing "what no value may hold"
          (is (thrown-with-msg? Exception #"root table" (ed/reset-value! outer (registry d)))
              "a slot atom is its domain's root, never a value")
          (is (thrown-with-msg? Exception #"root table" (ed/reset-value! outer {:x (registry d)}))
              "nor inside one")
          (let [d2 (ed/join! (str base "-other"))]
            (try
              (let [other (ed/new-atom d2 1)]
                (is (thrown-with-msg? Exception #"different slab domain" (ed/reset-value! outer other))
                    "another domain's atom: its block offset names nothing here"))
              (finally (ed/close! d2))))
          (is (thrown-with-msg? Exception #"no map key" (ed/reset-value! outer {inner 1})) "an atom is no map key")
          (is (thrown-with-msg? Exception #"no map key" (ed/reset-value! outer #{inner})) "and no set element")
          (is (= {:moved :on} (ed/value outer)) "every refused store left the value as it was")
          (is (= 1 (ed/atom-count inner))))))))

(deftest lists-read-back
  ;; read-coll's list loop carries a memory read; until jit_wasm.vs's carry marks left F3r's interval-floor keys
  ;; (w5-cxmark, 2026-12-02, 8659cf2600) its recur kept that local at keep index 2147483646 and the kernel's
  ;; tally_keep_set trapped `unreachable` on every list read — eve's round-trip values among them. It passes once the
  ;; pair this file is compiled by carries that emitter.
  (with-domain "lists"
    (fn [d _]
      (let [a (ed/named-atom d "l/a")]
        (ed/reset-value! a (list 1 2 3))
        (is (= '(1 2 3) (ed/value a)) "a list as the root")
        (ed/reset-value! a {:l (list 1 2 3) :by {"x" {:seq (list 2 4 6) :tags #{:a}}}})
        (is (= {:l '(1 2 3) :by {"x" {:seq '(2 4 6) :tags #{:a}}}} (ed/value a)) "lists inside maps")
        (is (= '(2 4 6) (ed/get-in* a [:by "x" :seq])) "a list read by path")))))

(deftest an-atom-reference-reads-only-in-its-domain
  (testing "the scalar codec has no domain: a 0x21 reference names a block of the domain it is read from"
    (is (thrown-with-msg? Exception #"only inside its domain" (ed/eve-value [238 219 33 0 0 0 0])))))
