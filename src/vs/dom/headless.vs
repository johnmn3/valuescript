(ns vs.dom.headless
  "vs.dom.headless — eve's eve.dom.headless, the one public API under its mirrored name (John's layering, 2026-11-26;
   INSPECT-SIMULATOR-PLAN U1 L10): eve's own implementation, every public name. vs.dom is the program-facing DOM over
   it; a program names vs.dom / vs.dom.*, never eve.dom.*."
  (:refer-clojure :exclude [SVG reset-page! write-value exec-frame take-calls! tick-animation-frame!])
  (:require [eve.dom.headless :as e]))

(def SVG e/SVG)
(def reset-page! e/reset-page!)
(def write-value e/write-value)
(def exec-frame e/exec-frame)
(def take-calls! e/take-calls!)
(def tick-animation-frame! e/tick-animation-frame!)
