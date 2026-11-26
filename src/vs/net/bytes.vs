(ns vs.net.bytes
  "vs.net.bytes — eve.net.bytes, the one public API under its name (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN
   U1 L8): eve.net's byte vectors (vectors of 0..255) — hex, base64 (eve.encoding's codec slots: on VS the kernel's
   rows), little-endian words, slices, joins, UTF-8. A program's binary value is vs.bin (the core's binary, B1; U1b);
   this namespace is eve.net's portable form of bytes, as eve.net reads and writes it. (The byte-string library that was
   vs.net.bytes is vs.base.net.bytes, retiring as its callers move onto the binary.)"
  (:refer-clojure :exclude [hex-portable hex hex-value unhex-portable unhex utf8 code-points units->str decode-cp utf8->str to-b64-portable to-b64 from-b64-portable from-b64 u32le read-u32le slice join])
  (:require [eve.net.bytes :as e]))

(def hex-portable e/hex-portable)
(def hex e/hex)
(def hex-value e/hex-value)
(def unhex-portable e/unhex-portable)
(def unhex e/unhex)
(def utf8 e/utf8)
(def code-points e/code-points)
(def units->str e/units->str)
(def decode-cp e/decode-cp)
(def utf8->str e/utf8->str)
(def to-b64-portable e/to-b64-portable)
(def to-b64 e/to-b64)
(def from-b64-portable e/from-b64-portable)
(def from-b64 e/from-b64)
(def u32le e/u32le)
(def read-u32le e/read-u32le)
(def slice e/slice)
(def join e/join)
