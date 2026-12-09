(ns vs.net.bytes
  "vs.net.bytes — eve.net.bytes, the one public API under its name (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN
   U1 L8): eve.net's bytes, which are eve.bin binaries since eve's U2 (2026-12-09: eve.net.bytes is a thin API over
   eve.bin, and no vector of 0..255 is a byte value of eve.net's — one handed in is refused, {:type :not-binary}) — hex,
   base64 (eve.encoding's codec slots: on VS the kernel's rows), little-endian words, views and joins, UTF-8, and the
   binary's own reads: bcount (a binary is not sized by `count` on VS: eve.bin/length), ubyte, bin?. of-ints makes a
   binary of literal bytes (constants and tests); host-bytes / of-host / as-bin are the host edge. A program's binary
   value is vs.bin (the core's B1, whose (vs.bin/eve b) is eve's binary over it); this namespace is eve.net's. (The
   byte-string library that was vs.net.bytes is vs.base.net.bytes, retiring as its callers move onto the binary.)"
  (:refer-clojure :exclude [hex-portable hex hex-value unhex-portable unhex utf8 code-points units->str decode-cp utf8->str to-b64-portable to-b64 from-b64-portable from-b64 u32le u32be read-u32le slice join bin? bcount ubyte nonempty? of-host as-bin host-bytes of-ints generate zeros all-zero? xor-byte])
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
(def u32be e/u32be)
(def read-u32le e/read-u32le)
(def slice e/slice)
(def join e/join)
(def bin? e/bin?)
(def bcount e/bcount)
(def ubyte e/ubyte)
(def nonempty? e/nonempty?)
(def of-host e/of-host)
(def as-bin e/as-bin)
(def host-bytes e/host-bytes)
(def of-ints e/of-ints)
(def generate e/generate)
(def zeros e/zeros)
(def all-zero? e/all-zero?)
(def xor-byte e/xor-byte)
