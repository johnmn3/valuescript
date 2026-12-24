;; THE TYPED CALL's park (jit_wasm.vs w5-typed-park): a typed call's long answer waits in a frame's i64 local. Only a rung
;; frame's scratch (numbox+2 .. numbox+4) and a host-call frame's scope block declare one; a plain uni frame's local there is
;; an i32 or absent. Before 2026-12-24 the park answered numbox+2 in every uni frame: a def whose whole body is a typed call
;; answering a long, over an argument with no rung op (`(typed (str nm "z"))`), wrote an i64 into that i32, vs.wasm.encode
;; refused the frame (`wasm/=: operand types disagree`) and the def fell to the host-call frame.
(ns typed-call-long-park-test
  (:require [clojure.test :refer [deftest is testing]]
            [vs.jit.wasm-builder :as wasm-builder]
            [vs.jit-wasm :as jw]))

(def numbox 5)
(defn frame [] (let [mb (wasm-builder/wasm-buf-new)] (jw/mark-numbox-scratch mb numbox) mb))

(deftest a-long-parks-only-in-an-i64
  (let [plain (jw/w5-env-empty) rung (jw/w5-rung-env (jw/w5-env-empty)) host (jw/w5-scb-env (jw/w5-env-empty) 9)]
    (testing "a plain uni frame declares no i64: the site is not typed"
      (is (= -1 (jw/w5-typed-park (frame) plain [["any"] "long"]))))
    (testing "a rung frame's first i64 scratch"
      (is (= 7 (jw/w5-typed-park (frame) rung [["any"] "long"]))))
    (testing "a host-call frame's scope block: f64, i32, i64"
      (is (= 11 (jw/w5-typed-park (frame) host [["any"] "long"]))))
    (testing "a double parks in the numbox and a handle in the i32 past it, in every frame"
      (is (= 5 (jw/w5-typed-park (frame) plain [["any"] "double"])))
      (is (= 6 (jw/w5-typed-park (frame) plain [["any"] "any"]))))))
