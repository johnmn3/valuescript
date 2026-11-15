(ns wbuf-record-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit.wasm-builder :as wasm-builder]))

;; The module byte store: the mb as a 'WBUF' slab RECORD (wasm_builder.vs, "THE SLAB
;; BYTE STORE").
;;
;; What this pins, by execution (the record and its blocks are minted with
;; `frame-create` and read / written with the frame family; the
;; `-wasm-buffer-slab-*` bodies are called directly):
;;
;;   1. the shape table — 54 slots: chunks, len, the 47 field names sorted by name, then
;;      `_selfNameOff` (slot 49) and the four per-member memo slots (50..53) appended past
;;      the sorted range — in ONE order with the f1 WAT's $hgwb* arms and jit_wasm.vs's
;;      literal slot indices (a change to any one of the three without the others fails here);
;;   2. the byte store's semantics on the slab rep: append / len / patch / f64 /
;;      the contiguous copy-out — byte masking, little-endian word packing, and a
;;      store that crosses a chunk boundary;
;;   3. the int-keyed 'WBMP' / 'WBST' reps behind the four collection fields:
;;      put-overwrites, put-appends past the initial capacity (the block doubles),
;;      absent keys read the default, set membership.

(deftest wbuf-shape-table
  (testing "54 slots: chunks, len, the 47 fields sorted by name, then the appended _selfNameOff (UNIT 37) and the U39 memo quartet"
    (is (= 54 wasm-builder/wbuf-slot-count))
    (is (= 52 (count wasm-builder/wbuf-slot-names)))
    ;; the order, literally — program-runtime.wat's $hgwb* table is this list (sorted by name;
    ;; the pin is the literal list, so it does not depend on `sort` at test time)
    (is (= ["_anodeCtorFi" "_applyArrFi" "_applyBase" "_arityType" "_boolBox" "_boxBoolFi" "_boxNilFi" "_collBase" "_constEnv" "_coreNameFi" "_defStoreFuncIdx" "_eqFuncidx" "_fnCtorFi" "_fnTableEnv" "_funcMultiMax" "_funcrefParamSlots" "_hostAbi" "_hostCallAbi" "_kernelFrame" "_mcnFi" "_mkcloFi" "_multiArity" "_multiMaxArity" "_numboxScratch" "_objmodelArmFi" "_pcFi" "_r1Fi" "_readerBase" "_readerCtorFi" "_recurCounterFrame" "_refslotNilNorm" "_scanActive" "_scanBase" "_selfFuncidx" "_selfSlot" "_slabFormFi" "_slotFnEnv" "_slotRemap" "_strFi" "_strFrame" "_symsliceFi" "_uniCall" "_uninternFi" "_wbBridgeBase" "_wbFrame" "_wcallFi" "_whpFrame" "_selfNameOff" "_w39ParamEnvFn" "_w39ParamEnv" "_w39PairsFn" "_w39Pairs"]
           wasm-builder/wbuf-slot-names)))
  (testing "the slot indices jit_wasm.vs's writers and the f1 arms spell literally"
    (is (= 5  (wasm-builder/wasm-buffer-slot "_arityType")))
    (is (= 17 (wasm-builder/wasm-buffer-slot "_funcrefParamSlots")))
    (is (= 25 (wasm-builder/wasm-buffer-slot "_numboxScratch")))
    (is (= 29 (wasm-builder/wasm-buffer-slot "_readerBase")))
    (is (= 31 (wasm-builder/wasm-buffer-slot "_recurCounterFrame")))
    (is (= 32 (wasm-builder/wasm-buffer-slot "_refslotNilNorm")))
    (is (= 33 (wasm-builder/wasm-buffer-slot "_scanActive")))
    (is (= 34 (wasm-builder/wasm-buffer-slot "_scanBase")))
    (is (= 35 (wasm-builder/wasm-buffer-slot "_selfFuncidx")))
    (is (= 38 (wasm-builder/wasm-buffer-slot "_slotFnEnv")))
    (is (= 39 (wasm-builder/wasm-buffer-slot "_slotRemap")))
    (is (= 41 (wasm-builder/wasm-buffer-slot "_strFrame")))
    (is (= 43 (wasm-builder/wasm-buffer-slot "_uniCall")))
    (is (= 46 (wasm-builder/wasm-buffer-slot "_wbFrame")))
    (is (= 48 (wasm-builder/wasm-buffer-slot "_whpFrame")))
    (is (= 49 (wasm-builder/wasm-buffer-slot "_selfNameOff")))   ;; UNIT 37: appended past the sorted range
    (is (= 50 (wasm-builder/wasm-buffer-slot "_w39ParamEnvFn")))   ;; U39: the per-member memo quartet
    (is (= 53 (wasm-builder/wasm-buffer-slot "_w39Pairs")))
    (is (= 8  (wasm-builder/wasm-buffer-slot "_boxNilFi")))
    (is (= 7  (wasm-builder/wasm-buffer-slot "_boxBoolFi")))
    (is (= 13 (wasm-builder/wasm-buffer-slot "_eqFuncidx")))
    (is (= 2  (wasm-builder/wasm-buffer-slot "_anodeCtorFi")))
    (is (= -1 (wasm-builder/wasm-buffer-slot "_noSuchField")))))

(defn- slab-bytes [mb]
  (let [n (wasm-builder/-wasm-buffer-slab-len mb)]
    (loop [i 0 acc []]
      (if (< i n) (recur (inc i) (conj acc (wasm-builder/-wasm-buffer-slab-byte-at mb i))) acc))))

(deftest wbuf-slab-byte-store
  (testing "a fresh record is empty and every slot nil"
    (let [mb (wasm-builder/wasm-buf-new)]
      (is (= 54 (frame-count mb)))
      (is (= 0 (wasm-builder/-wasm-buffer-slab-len mb)))
      (is (wasm-builder/-wasm-buffer-absent? (frame-slot-offset mb 0)))      ;; an empty slot reads nil (or a raw 0)
      (is (wasm-builder/-wasm-buffer-absent? (frame-slot-offset mb 39)))))
  (testing "append masks to a byte, keeps order, patch overwrites in place"
    (let [mb (wasm-builder/wasm-buf-new)]
      (wasm-builder/-wasm-buffer-slab-byte mb 0)
      (wasm-builder/-wasm-buffer-slab-byte mb 0x61)
      (wasm-builder/-wasm-buffer-slab-byte mb 0x173)          ;; & 0xff -> 0x73
      (wasm-builder/-wasm-buffer-slab-byte mb 255)
      (wasm-builder/-wasm-buffer-slab-byte mb 256)            ;; -> 0
      (is (= 5 (wasm-builder/-wasm-buffer-slab-len mb)))
      (is (= [0 0x61 0x73 255 0] (slab-bytes mb)))
      (wasm-builder/-wasm-buffer-slab-patch mb 1 0x6d)
      (wasm-builder/-wasm-buffer-slab-patch mb 3 0x180)       ;; -> 0x80
      (is (= [0 0x6d 0x73 0x80 0] (slab-bytes mb)))))
  (testing "the word packing is little-endian and a byte-3 write does not disturb its neighbours"
    (let [mb (wasm-builder/wasm-buf-new)]
      (doseq [b [1 2 3 0x80 5 6 7 0xff]] (wasm-builder/-wasm-buffer-slab-byte mb b))
      (is (= [1 2 3 0x80 5 6 7 0xff] (slab-bytes mb)))
      (wasm-builder/-wasm-buffer-slab-patch mb 7 0x7f)
      (wasm-builder/-wasm-buffer-slab-patch mb 4 0x11)
      (is (= [1 2 3 0x80 0x11 6 7 0x7f] (slab-bytes mb)))))
  (testing "the eight f64 bytes land LE in the slab store (`wasm-buffer-put-f64` is one body for both reps: it only appends)"
    (doseq [x [0.0 1.0 -2.5 42.0 3.141592653589793 1.0e300 -0.0]]
      (let [slab (wasm-builder/wasm-buf-new)
            lo   (nth (wasm-builder/wasm-buffer-f64-bits x) 0)
            hi   (nth (wasm-builder/wasm-buffer-f64-bits x) 1)
            want [(bit-and lo 0xff) (bit-and (bit-shift-right lo 8) 0xff)
                  (bit-and (bit-shift-right lo 16) 0xff) (bit-and (bit-shift-right lo 24) 0xff)
                  (bit-and hi 0xff) (bit-and (bit-shift-right hi 8) 0xff)
                  (bit-and (bit-shift-right hi 16) 0xff) (bit-and (bit-shift-right hi 24) 0xff)]]
        (doseq [b want] (wasm-builder/-wasm-buffer-slab-byte slab b))
        (is (= want (slab-bytes slab)))
        (is (= 8 (wasm-builder/-wasm-buffer-slab-len slab))))))
  (testing "the copy-out block carries the length and the bytes; the store crosses a chunk boundary"
    (let [mb (wasm-builder/wasm-buf-new)]
      (loop [i 0] (when (< i 8200) (wasm-builder/-wasm-buffer-slab-byte mb (bit-and i 0xff)) (recur (inc i))))
      (is (= 8200 (wasm-builder/-wasm-buffer-slab-len mb)))
      (is (= 0x00 (wasm-builder/-wasm-buffer-slab-byte-at mb 0)))
      (is (= 0xff (wasm-builder/-wasm-buffer-slab-byte-at mb 8191)))
      (is (= 0x07 (wasm-builder/-wasm-buffer-slab-byte-at mb 8199)))   ;; 8199 & 0xff
      (let [out (wasm-builder/-wasm-buffer-slab-u8 mb)]
        (is (= 8200 (frame-slot-int out 0)))
        (is (= (+ 1 2050) (frame-count out)))
        ;; word 1 of the copy-out = bytes 0..3 = 00 01 02 03 LE
        (is (= 0x03020100 (frame-slot-int out 1)))))))

(deftest wbuf-int-keyed-collections
  (testing "a dict slot: absent -> default, put, overwrite, growth past the first block"
    (let [mb (wasm-builder/wasm-buf-new)]
      (is (= -1 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 3 -1)))
      (wasm-builder/wasm-buffer-map-put mb 39 3 30)
      (wasm-builder/wasm-buffer-map-put mb 39 4 40)
      (is (= 30 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 3 -1)))
      (is (= 40 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 4 -1)))
      (is (= 9  (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 9 9)))
      (wasm-builder/wasm-buffer-map-put mb 39 3 31)
      (is (= 31 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 3 -1)))
      (loop [k 10] (when (< k 40) (wasm-builder/wasm-buffer-map-put mb 39 k (* k 100)) (recur (inc k))))
      (is (= 3100 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 31 -1)))
      (is (= 31 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 3 -1)))
      (is (= 40 (wasm-builder/wasm-buffer-map-get-or (frame-slot-offset mb 39) 4 -1)))
      (is (= 32 (frame-slot-int (frame-slot-offset mb 39) 0)))))
  (testing "a set slot: membership, idempotent add, growth"
    (let [mb (wasm-builder/wasm-buf-new)]
      (is (= false (wasm-builder/wasm-buffer-set-has (frame-slot-offset mb 17) 2)))
      (wasm-builder/wasm-buffer-set-add mb 17 2)
      (wasm-builder/wasm-buffer-set-add mb 17 2)
      (wasm-builder/wasm-buffer-set-add mb 17 5)
      (is (= true (wasm-builder/wasm-buffer-set-has (frame-slot-offset mb 17) 2)))
      (is (= true (wasm-builder/wasm-buffer-set-has (frame-slot-offset mb 17) 5)))
      (is (= false (wasm-builder/wasm-buffer-set-has (frame-slot-offset mb 17) 3)))
      (is (= 2 (frame-slot-int (frame-slot-offset mb 17) 0)))
      (loop [k 100] (when (< k 120) (wasm-builder/wasm-buffer-set-add mb 17 k) (recur (inc k))))
      (is (= 22 (frame-slot-int (frame-slot-offset mb 17) 0)))
      (is (= true (wasm-builder/wasm-buffer-set-has (frame-slot-offset mb 17) 119))))))
