;; gaps: G11 T14 · constraints: L14/C7 L05/C12
(ns slab-enc-test
  "L14 C7 / L05 C12 — slab encryption at rest (G11, T14). Decided 2026-10-13: build the
   in-memory keystream encryption now; default ON for network atoms, default OFF for local atoms;
   VS_SLAB_ENCRYPT is the explicit switch (C7's named switch).

   These deftests pin the PROGRAM surface and the local default. The byte-level half of C7 — a
   known string written to a mapped slab must not appear in the backing page files, and must read
   back through the program; with VS_SLAB_ENCRYPT=0 it appears — is eve_mmap_tiers.py's `c7` leg
   in this directory (the plan's eve-mmap vehicle: the at-rest bytes are the host's files, not
   anything an in-process assertion can see).

   Fails today: (js/kr.ks_enable …) RUN-TRIPs on the committed builder — core.vs carries no
   prog--js--kr-ks_* rows and nothing roots the kernel's ks_* functions, so the call lands on the
   link's unreachable stub (the L05 C8 mechanism) — and boot-init has no encryption-policy step,
   so even the flag's boot state is nobody's doing. The fix (this unit): the four prog--js--kr-ks_*
   rows (core.vs), lk_host_roots rooting + the ks_sync program-link export (boot.vs), and
   boot-init's enc-policy! (environ -> enc_root/enc_init/enc_read_gak -> ks_enable) over the K1
   kernel build (kernel-rebuild KERNEL_KEYSTREAM=1, the ks_lowered marker). Green once a bake
   carries them."
  (:require [clojure.test :refer [deftest is testing]]))

(deftest local-default-is-off
  (testing "a local boot (no network markers, no switch) leaves the keystream off — the ruling's local default"
    (is (= 0 (js/kr.ks_enabled)))))

(deftest explicit-enable-sets-the-flag
  (testing "ks_enable over a program-supplied GAK (32 bytes at the ks scratch base, 1024) answers 1; the shared flag and this instance's mirror both read on; ks_disable turns it off again"
    (dotimes [i 32] (wasm-memory-write-u8 (+ 1024 i) 0 (+ 17 i)))
    (let [r  (js/kr.ks_enable 1024)
          f  (js/kr.ks_enabled)
          m  (js/kr.ks_sync)
          _  (js/kr.ks_disable)
          f2 (js/kr.ks_enabled)]
      (is (= 1 r))
      (is (= 1 f))
      (is (= 1 m))
      (is (= 0 f2)))))
