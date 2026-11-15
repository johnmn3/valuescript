;; enc_module.vs — collator for a STANDALONE enc.wasm: alloc + sha256 + aes +
;; enc over one env/memory import — the fast-path gate for K-7 (the key ring)
;; WITHOUT the whole-kernel rebuild. Nothing here ships; kernel.vs splices
;; enc/body itself. NB the ns is underscore-spelled (path-derived).
;;
;; The stand-ins below are the tally.vs entries alloc.vs reaches (the kernel splices tally.vs, which needs most of the
;; kernel beside it, so it cannot ride here). MEASURED 2026-10-31 (model-migration V21, D2-43): this collator had stopped
;; building — `vs-to-wat: unknown fn desc_bytes_for` — once alloc.vs began calling THE DESCRIPTOR's helpers (the
;; descriptor columns of a version-5 page); `scripts/kernel-module-build --out <dir> enc` reads that error again if the
;; stand-ins fall behind alloc.vs's calls. enc.vs itself reaches no retire.vs or tally.vs entry since V21 (the EEK pool's
;; batches are areas of the key ring's region, not rt_alloc_manual blocks), so retire.vs's stand-in is gone.

(ns vs.kernel.wasm.enc_module {:vs/lang true}
  (:require [vs.kernel.wasm.alloc  :as a]
            [vs.kernel.wasm.sha256 :as sha]
            [vs.kernel.wasm.aes    :as aes]
            [vs.kernel.wasm.enc    :as enc]))

(def tally-stand-ins
  '[;; tally.vs's log, forget and domain entries: no log is ever open here, nothing is ever counted, and every page is the
    ;; runtime domain's
    (wasm/defn- tl_log_note
      {:return :none}
      [r]
      (wasm/when (wasm/zero? r) (wasm/return)))
    (wasm/defn- tl_forget
      {:return :none}
      [off]
      (wasm/when (wasm/zero? off) (wasm/return)))
    (wasm/defn- alloc_domain_of_id [id]
      (wasm/if (wasm/bit-and id 1073741824)
        (wasm/bit-and (wasm/shr-u id 16) 16383)
        0))
    ;; the thread's release (alloc_release_thread_pages calls it first): the tally keeps no per-thread backing here
    (wasm/defn- tally_thread_release [] 0)
    ;; THE ALLOCATOR'S DESCRIPTOR HELPERS, copied from tally.vs as they stand (a page's layout must be the kernel's:
    ;; alloc.vs sizes every version-5 page's descriptor columns by them) — with the two globals they read
    (wasm/global PAGE_DESC_VERSION         5)
    (wasm/global STATUS_PENDING            3)
    (wasm/defn- alloc_page_dt_bytes [page]
      (wasm/if (wasm/<u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                        (wasm/global-get PAGE_DESC_VERSION))
        0
        (desc_bytes_for (read_total_blocks page))))
    (wasm/defn- alloc_desc_status {:return :none} [page idx s]
      (wasm/when (wasm/>=u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                           (wasm/global-get PAGE_DESC_VERSION))
        (wasm/atomic-store :i32
          (wasm/+ (wasm/- (wasm/+ page (read_data_off page)) (desc_bytes_for (read_total_blocks page)))
                  (wasm/* idx 4))
          s)))
    (wasm/defn- alloc_desc_pending [page idx]
      (wasm/when (wasm/<u (wasm/i32-load (wasm/+ page (wasm/global-get PHV2_VERSION)) :memory data)
                          (wasm/global-get PAGE_DESC_VERSION))
        (wasm/return 0))
      (wasm/= (wasm/atomic-load :i32
                (wasm/+ (wasm/- (wasm/+ page (read_data_off page)) (desc_bytes_for (read_total_blocks page)))
                        (wasm/* idx 4)))
              (wasm/global-get STATUS_PENDING)))
    (wasm/defn- desc_bytes_for [n]
      (wasm/bit-and (wasm/+ (wasm/* n (wasm/global-get DESC_COL_BYTES_BM)) 15) -16))])

(def module-form
  (apply list
    (cons 'wasm/module
      (cons '(wasm/import env/memory :memory 1 32768 :shared :as data)
        (reduce into [] [a/body sha/body aes/body enc/body tally-stand-ins])))))
