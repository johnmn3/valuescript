(ns vs.net.route
  "vs.net.route — eve's stored blob, addressed by XXH3-128 and sealed by SHA-256 (eve.net.route: WIRE.md §5, §7, §9, the
   v2 wire): a reference (address-hex ‖ seal-hex), a blob's body, routes and kind, and the STAMPED ROOT (kind 3: a root's
   256-byte own header, a region of its blob, inside the address and outside the seal) and the RECORD (kind 4: an attested
   record's image and its 128-byte band, its seal SHA-256(image ‖ band), aegis FORMAT.md §2.6). A face: eve's own implementation,
   its public surface as a vs.* namespace (INSPECT-SIMULATOR-PLAN U1, the vs.net row). A program names this namespace,
   never eve.net.route: the front finds an eve.* namespace for VS's own trees and eve's only (vs.main.compose
   eve-internal-requirer?), so atom.broker's Coordinator (broker.coordinator.aegis) reads a stamped root through here."
  (:refer-clojure :exclude [VERSION STAMPED HEADER ADDR SEAL seal seal-hex address address-hex seal-ok? address? seal? ref?
                            ref ref-address ref-seal blob stamped-blob parts split header-of body-of ref-ok? ref-of
                            route-all learned RECORD BAND record-blob sealed band-of])
  (:require [eve.net.route :as e]))

(def VERSION e/VERSION)
(def STAMPED e/STAMPED)
(def HEADER e/HEADER)
(def ADDR e/ADDR)
(def SEAL e/SEAL)
(def seal e/seal)
(def seal-hex e/seal-hex)
(def address e/address)
(def address-hex e/address-hex)
(def seal-ok? e/seal-ok?)
(def address? e/address?)
(def seal? e/seal?)
(def ref? e/ref?)
(def ref e/ref)
(def ref-address e/ref-address)
(def ref-seal e/ref-seal)
(def blob e/blob)
(def stamped-blob e/stamped-blob)
(def parts e/parts)
(def split e/split)
(def header-of e/header-of)
(def body-of e/body-of)
(def ref-ok? e/ref-ok?)
(def ref-of e/ref-of)
(def route-all e/route-all)
(def learned e/learned)
(def RECORD e/RECORD)
(def BAND e/BAND)
(def record-blob e/record-blob)
(def sealed e/sealed)
(def band-of e/band-of)
