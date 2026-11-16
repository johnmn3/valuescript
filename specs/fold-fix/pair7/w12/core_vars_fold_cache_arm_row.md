;; ── W12FIX2 roster-row fragment ─────────────────────────────────────────────
;; TARGET: vs/src/vs/core_vars.vs (core-var-table), pair-6 pin
;; (~/workspace/1brc-pickup/fermi/pair6/tree/vs/src/vs/core_vars.vs).
;;
;; core_vars.vs is NEVER MINTED. This row rides the kernel context records at
;; landing: when the pair is next baked/landed with this core_vars.vs in the
;; tree, the bake reads "fold-cache-arm!" into the template's core-name
;; roster (header cell 508), so a compiled program can resolve
;; vs.core/fold-cache-arm! — and, the name being a template root, the land's
;; core walk retains fold-cache-arm!'s body and its closure
;; (prog-h-fold-cache, prog-h-fold-slice-key, and the consult inside
;; prog-h-fold-slices, itself reachable from the already-rostered `fold`).
;; That is the whole landing errand: in the landed pair the program's
;; fold-cache-arm! IS the image's defn arming the image's single atom, and
;; fold consults that same atom — the session-vehicle atom split (see
;; ../STATUS.md) cannot occur.
;;
;; PLACEMENT: immediately after the W8/D22 "fold"/"split" rows — the cache's
;; arming root belongs with the fold engine's roots it serves.
;;
;; ANCHOR (verbatim, occurs once):
;;
;;   "fold"
;;   "split"
;;   ;; CC-STREAM / CC-WAIT (2026-10-11): the stream and waitable-set names are rostered once, in the UP1 FINISH
;;
;; REPLACEMENT:
;;
;;   "fold"
;;   "split"
;;   ;; W12 (2026-11-13, roster row landed via W12FIX2): the content cache's arming
;;   ;; root. `fold-cache-arm!` is defined in core.vs (with prog-h-fold-cache and
;;   ;; the consult inside prog-h-fold-slices) but was never rostered, so no
;;   ;; compiled program could resolve it and the production core image dropped
;;   ;; the whole surface (pair-6 core names: fold-cache-arm! 0 hits, measured
;;   ;; W12FIX 2026-11-14). Roster-only name: not in intern.vs's band.
;;   "fold-cache-arm!"
;;   ;; CC-STREAM / CC-WAIT (2026-10-11): the stream and waitable-set names are rostered once, in the UP1 FINISH
;;
;; VERIFY after applying: grep -c '"fold-cache-arm!"' core_vars.vs == 1 and
;; scripts/check-intern-table passes on the roster extracts (the bake's own
;; check; core_vars.vs header names it).
