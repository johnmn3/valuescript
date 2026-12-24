(ns vs.net.pages
  "vs.net.pages — the one public API (John's layering, 2026-11-26; INSPECT-SIMULATOR-PLAN U1 L8): eve.net.pages's every public name
   (eve's implementation, eve.net's bytes: eve.bin binaries since eve's U2, 2026-12-09), and the names the old VS namespace (vs.base.net.pages, base) offered that eve's do not
   take. A name both define is eve's here; a caller of the old meaning (a byte string) stays on the base until U1b moves it
   onto the binary. A program names this namespace."
  (:refer-clojure :exclude [region-base write-pages read-pages page-b64 b64-page install! installed stats page-bytes page-ids page-extent page-text root-text root-value store-tier region-bytes kstat-tier run-policy! bound! working-set! tier-stats pinned window-tier sql-store browser-store page-store-tier save! restore])
  (:require [eve.net.pages :as e]
            [vs.base.net.pages :as b0]))

;; eve.net.pages
(def region-base e/region-base)
(def write-pages e/write-pages)
(def read-pages e/read-pages)
(def page-b64 e/page-b64)
(def b64-page e/b64-page)

;; what the old net.pages offered (its names that eve's do not take), through vs.base.net.pages
(def install! b0/install!)
(def installed b0/installed)
(def stats b0/stats)
(def page-bytes b0/page-bytes)
(def page-ids b0/page-ids)
(def page-extent b0/page-extent)
(def page-text b0/page-text)
(def root-text b0/root-text)
(def root-value b0/root-value)
(def store-tier b0/store-tier)
(def region-bytes b0/region-bytes)
(def kstat-tier b0/kstat-tier)
(def run-policy! b0/run-policy!)
(def bound! b0/bound!)
(def working-set! b0/working-set!)
(def tier-stats b0/tier-stats)
(def pinned b0/pinned)
(def window-tier b0/window-tier)
(def sql-store b0/sql-store)
(def browser-store b0/browser-store)
(def page-store-tier b0/page-store-tier)
(def save! b0/save!)
(def restore b0/restore)
