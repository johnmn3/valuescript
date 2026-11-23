;; runtime.vs — the `$` runtime on the WASM kernel ABI.
;;
;; The `$` runtime is the object every compiled VS expression calls
;; into. It ships as its own module `runtime.wasm` (wrapped by
;; runtime_module.vs), importing from the kernel modules (alloc, eve,
;; hamt, vec, list, string, …).
;;
;; Sections, in file order: arithmetic + comparisons, collection
;; readers, collection writers, strings, atoms, the compile-mode
;; call_indirect loop and closures, higher-order ops (map / filter /
;; reduce …), protocols / multimethods, and the remaining helpers.
;;
;; ── Invariants ───────────────────────────────────────────────────
;;
;; Invariant A (no scratch ABI). Every `runtime_*` export takes slab
;;   offsets in and returns a slab offset out. There is NO
;;   `env/scratch` import in this module — only `env/memory` (as
;;   `data`). Arithmetic reads operand payloads straight from `data`
;;   and writes the result block's payload straight to `data`.
;;
;; Invariant B (every value is a content-addressed slab block): every block is
;;   `[type_cid:16][payload]`. An INT32 block is 20 bytes: a 16-byte
;;   type-CID at off 0 followed by a 4-byte little-endian i32 payload
;;   at off 16 (the eve type system's primitive-value layout; the same
;;   layout `eve.vs`'s type-defs and `eve_type_cid_of`/`block_off`
;;   tautology assume). An INT32 block lives in size class 3 (32 B,
;;   alloc.vs `class_to_block_size`) — the smallest class that
;;   fits 20 bytes.
;;
;;   NOTE: this is deliberately NOT the "wire-format in
;;   scratch" shape (`eval.vs`'s `serial_write_i32`: a 1-byte
;;   `TAG_INT32`=3 followed by a 4-byte payload at off+1, staged in a
;;   scratch slot). The runtime ops here use the eve-block shape.
;;
;; ── Imports (the kernel fns the runtime calls) ───────────────────
;;
;; This module's `body` carries its own
;; `(wasm/import …)` forms so it compiles as a self-contained module that
;; round-trips through the vswat bridge. (The kernel module
;; in `kernel.vs` instead relies on same-module resolution after
;; splicing; `runtime.wasm` is a separate module that legitimately
;; imports kernel exports.)
;;
;;   env/memory       — the shared linear memory, bound as `data`.
;;   alloc/alloc_block — alloc.vs `(alloc_block class_idx) →
;;                       block_off | -1 (class oob) | -2 (alloc fail)`.

(ns vs.kernel.wasm.runtime {:vs/lang true})

(def body
  '[
     ;; ============================================================
     ;; Imports
     ;; ============================================================
     (wasm/import env/memory :memory 1 32768 :shared :as data)
     ;; alloc.vs alloc_block — claims a block in the requested size class and
     ;; returns its absolute offset in `data`. Class 3 (32 B) fits a
     ;; 20-byte INT32 block (and a 16-byte BOOL block).
     (wasm/import alloc/alloc_block [:i32] :- :i32)
     ;; eve.vs `eve_bool_cid(val, out_cid_off)` — stamp the 16-byte
     ;; BOOL value-block CID at out_cid_off: BOOL_TRUE_CID if `val` is
     ;; truthy, else BOOL_FALSE_CID. This is the grounded BOOL-CID
     ;; source the comparison ops need (see the comparisons section
     ;; below): a real kernel-pinned value-block CID obtained with NO
     ;; scratch / string staging on this side (Invariant A). Void
     ;; return — it writes straight into `data` at out_cid_off.
     (wasm/import eve/eve_bool_cid [:i32 :i32] :- :none)

     ;; ── collection-reader imports ────────────────────────────────
     ;; eve.vs `read_block_type_tag(block_off) → tag` —
     ;; read the single-byte type-tag at slab off 256 of a collection
     ;; block, returned as i32. The reader dispatch reads this once per
     ;; reader and branches on it (T_VEC=0x12 / T_MAP=0xED /
     ;; T_LIST=0x13). Same kernel surface the transpile.vs poly-count
     ;; bridge dispatches on.
     (wasm/import eve/read_block_type_tag [:i32] :- :i32)
     ;; the kernel's `=` (MD-1 C4): runtime_val_eq answers it
     (wasm/import eve/eve_val_eq [:i32 :i32] :- :i32)
     ;; L14 C5 / C6: every slot this module writes carries the child's page CID and image (the kernel's one slot
     ;; writer)
     (wasm/import eve/slot_store_root [:i32 :i32] :- :none)
     (wasm/import eve/slot_store_root_deferred [:i32 :i32] :- :none)   ;; Landing C (W2c Arm 1): a var root's slot, written pending
     ;; the two extcid.vs layout names this module reads (aegis/docs/extcid-v3/FORMAT.md §2.1): runtime.wasm is built
     ;; apart from kernel.vs, so it carries its own copy — equal to extcid.vs's, which scripts/check-extcid-consts
     ;; enforces (invariant A: never a second value)
     (wasm/global EXTCID_CORE        64)
     (wasm/global EXTCID_INNER_OFF   16)
     ;; eve.vs `eve_int32_cid(out_cid_off)` — stamp the 16-byte INT32
     ;; type-CID at out_cid_off. runtime_count's result is a fresh i32
     ;; (a kernel `*_count`, no INT32 operand to mirror), so it needs
     ;; this pinned-CID source (the INT32 analogue of eve_bool_cid).
     ;; Void return — writes straight into `data`. Invariant A holds.
     (wasm/import eve/eve_int32_cid [:i32] :- :none)
     ;; Monomorphic kernel counts — each `[root] → i32` where `root` IS
     ;; the collection block's slab offset (vec_count / hm_count /
     ;; list_count). runtime_count dispatches to the one matching the
     ;; type tag.
     (wasm/import vec/vec_count   [:i32] :- :i32)
     (wasm/import hamt/hm_count   [:i32] :- :i32)
     (wasm/import list/list_count [:i32] :- :i32)
     ;; ── sequence-construction import ──
     ;; list.vs `list_create() → empty_root` — allocs a fresh, empty
     ;; LIST root block (count 0, zero head ExtCID). runtime_cons / _seq
     ;; seed their result with it, then head-prepend value
     ;; blocks via list_conj_off. The vec→list walk (cons/seq over a vec)
     ;; folds list_conj_off from the TAIL backward so source order is
     ;; preserved in the resulting list. No new kernel ABI — list_create +
     ;; list_conj_off are existing list.vs exports.
     (wasm/import list/list_create [] :- :i32)
     ;; list.vs `list_rest(root) → new_root` — drop the head,
     ;; returning a freshly-allocated root block (a slab offset),
     ;; matching the reader contract that readers return slab offsets.
     ;; (vec/map have no offset-returning rest; runtime_rest is
     ;; list-only — see its note.)
     (wasm/import list/list_rest  [:i32] :- :i32)
     ;; vec.vs:vec_nth_off `(root index) → elt_off | NIL_off` — the
     ;; offset-returning vector read of the value-return ABI. It composes
     ;; the private vec_nth + vec_read_extcid_block_off resolver
     ;; internally and returns the element value block's slab offset, or
     ;; a freshly-stamped NIL value block on out-of-bounds. runtime_nth's
     ;; VEC arm is the thin runtime-convention wrapper over it.
     (wasm/import vec/vec_nth_off  [:i32 :i32] :- :i32)
     ;; list.vs:list_first_off `(root) → elt_off | NIL_off` — the
     ;; offset-returning list head read of the value-return ABI.
     ;; Resolves the root's head ExtCID (list_head_off) and returns the
     ;; head element value block's slab offset (the node's INLINE value
     ;; region), or a freshly-stamped NIL value block on an empty list.
     ;; runtime_first dispatches to it for the T_LIST arm.
     (wasm/import list/list_first_off [:i32] :- :i32)
     ;; Offset-returning map read + NIL minting for runtime_get.
     (wasm/import eve/eve_nil_cid [:i32] :- :none)
     (wasm/import hamt/hm_get_off  [:i32 :i32] :- :i32)
     ;; KEY-based presence (found flag); frees its own scratch.
     (wasm/import hamt/hm_contains_key_off [:i32 :i32] :- :i32)

     ;; ── NIL-discriminant import ──────────────────────────────────
     ;; eve.vs `eve_is_nil(block_off) → i32` — the NIL DISCRIMINANT
     ;; (read counterpart of eve_nil_cid): 1 iff `block_off`'s 16-byte
     ;; type-CID is the pinned NIL_VALUE_CID, via a single i64 load +
     ;; compare against NIL_VALUE_CID_LO (the same single-word-CID check
     ;; string_is_string uses). It tells hm_get_off's NIL miss block
     ;; apart from a real value block with no scratch / string staging
     ;; (Invariant A); runtime_assoc_in / runtime_update_in rely on it.
     (wasm/import eve/eve_is_nil [:i32] :- :i32)

     ;; ── COMPILE-MODE import (closure value-block) ────────────────
     ;; eve.vs `eve_closure_cid(out_cid_off) → void` — stamp the 16-byte
     ;; CLOSURE type-CID at out_cid_off, marking a 24-byte FN_CLOSURE
     ;; block. runtime_make_closure uses it the same way runtime_count
     ;; uses eve_int32_cid: a pinned-CID source for a result block with
     ;; no operand CID to mirror. Void return, writes into $data
     ;; (Invariant A).
     (wasm/import eve/eve_closure_cid [:i32] :- :none)

     ;; ── collection-WRITER imports ───────────────────────────────
     ;; The offset-taking kernel writers — the inverse of the
     ;; offset-returning readers. Each takes a value-block slab offset (and
     ;; key-block offset for the map), builds the kernel's ExtCID/byte form
     ;; internally, calls the public kernel writer, and returns the new
     ;; collection root's slab offset.
     ;;   vec_conj_off  (root, val)      → new_root  (vec.vs)
     ;;   list_conj_off (root, val)      → new_root  (list.vs)
     ;;   hm_assoc_off  (root, key, val) → new_root  (hamt.vs)
     (wasm/import vec/vec_conj_off   [:i32 :i32]      :- :i32)
     (wasm/import list/list_conj_off [:i32 :i32]      :- :i32)
     (wasm/import hamt/hm_assoc_off  [:i32 :i32 :i32] :- :i32)
     ;; hamt/hm_dissoc_off `(root key_off) → new_root` — value-return ABI
     ;; dissoc. Removes key_off's entry, returns the new map root (or the
     ;; input root unchanged on a miss).
     (wasm/import hamt/hm_dissoc_off [:i32 :i32] :- :i32)
     ;; hamt/hm_create `() → empty_root` — for assoc-in/update-in to
     ;; materialize an intermediate map when a path key is absent.
     (wasm/import hamt/hm_create [] :- :i32)
     ;; ── empty-vector constructor import ──
     ;; vec.vs `vec_create() → root` — allocs a fresh, empty VEC root
     ;; block (count/shift/tail_len = 0). runtime_map / runtime_filter
     ;; seed their result accumulator with it, then fold vec_conj_off
     ;; over the source. No args; returns the new root's slab offset
     ;; (or a negative alloc_block sentinel on failure).
     (wasm/import vec/vec_create     []               :- :i32)

     ;; ── sequence-op imports — keys/vals ──
     ;; hamt.vs `hm_keys(root) → vec_root` / `hm_vals(root) → vec_root`
     ;; walk the HAMT trie and collect each entry's key (resp. value)
     ;; block offset into a fresh vector (vec_create + vec_conj_off).
     ;; runtime_keys / runtime_vals are the thin T_MAP-dispatch wrappers.
     (wasm/import hamt/hm_keys [:i32] :- :i32)
     (wasm/import hamt/hm_vals [:i32] :- :i32)

     ;; ── string imports ───────────────────────────────────────────
     ;; string.vs — the kernel code hosting byte-level
     ;; STRING ops. The runtime uses this
     ;; surface: the STRING type predicate.
     ;;   string_is_string(block) → bool (string.vs — STRING_LEAF or
     ;;     STRING_ROPE via the first-i64 CID discriminant).
     (wasm/import string/string_is_string [:i32]      :- :i32)
     ;; subs: string_bytes_off `(block) → byte_off` + string_create
     ;; `(src_off len) → new_string` build a substring by copying a byte
     ;; range out of the source string into a fresh STRING_LEAF.
     (wasm/import string/string_bytes_off [:i32]      :- :i32)
     (wasm/import string/string_create    [:i32 :i32] :- :i32)
     ;; Cursor byte read: rope-aware `(block idx) → byte | -1`
     ;; (string.vs string_byte_at, an iterative left/right walk; -1 out-of-range IS the
     ;; cursor EOF sentinel). Auto-wires via the permissive `string: kx`
     ;; namespace (a long-standing kernel export), like canonical_span.
     (wasm/import string/string_byte_at   [:i32 :i32] :- :i32)
     ;; Platform tail: string_length for println, and the host-IO
     ;; crossing `host/out(ptr,len,nl)` — the host writes `len` bytes
     ;; at `ptr` to stdout, appending a newline iff nl=1. IO is one
     ;; of the operations that must leave wasm.
     ;;
     (wasm/import string/string_length    [:i32]      :- :i32)
     (wasm/import host/out [:i32 :i32 :i32] :- :none)
     ;; Host-closure trampoline: the import half of the host-fn →
     ;; FN_CLOSURE bridge. clo_host1/clo_host2 (the clofns entries at
     ;; indices 8/9) call back out with the fn_id their env block
     ;; carries plus the arg block offset(s); the host looks the fn up
     ;; in its registry, marshals the args to host values, runs the fn,
     ;; and returns a fresh value block's offset. apply1 is the
     ;; TClosure1 (unary) crossing; apply2 the TClosure2 (binary —
     ;; reduce's f, 2-arg swap! transforms) crossing.
     (wasm/import host/apply1 [:i32 :i32]      :- :i32)
     (wasm/import host/apply2 [:i32 :i32 :i32] :- :i32)
     ;; Keyword/symbol imports: the KEYWORD-CID string ops.
     ;;   string_to_keyword(str) → kw — build a KEYWORD block
     ;;     (STRING_LEAF shape + distinct CID + canonical leading byte)
     ;;     from a string's name.
     ;;   keyword_to_name(kw_or_str) → str — strip the canonical lead byte
     ;;     for a keyword/symbol; identity-copy for a plain string.
     ;;   string_is_keyword — first-i64 CID discriminant, the keyword?
     ;;     type-tag source.
     (wasm/import string/string_to_keyword [:i32] :- :i32)
     (wasm/import string/keyword_to_name   [:i32] :- :i32)
     (wasm/import string/string_is_keyword [:i32] :- :i32)
     ;; ── atom imports ─────────────────────────────────────────────
     ;; atom.vs — the seqlock-CAS swap primitive. An ATOM
     ;; block holds a 256-B ExtCID to its
     ;; current value in a seqlock-protected slot; the three primitives
     ;; below are the alloc / read / compare-and-swap surface the
     ;; atom ops route through (invariant
     ;; F's transactional swap).
     ;;   atom_alloc(initial_extcid_off) → atom_off    (atom.vs) —
     ;;     allocs an ATOM block (class 6), copies the 256-B ExtCID at
     ;;     initial_extcid_off into its current_extcid slot, version_seq
     ;;     = 0, epoch = 0. Returns the ATOM block's slab offset (or a
     ;;     negative alloc_block sentinel).
     ;;   atom_deref(atom_off, out_extcid_off) → ok?   (atom.vs) —
     ;;     seqlock read; copies the atom's current 256-B ExtCID to
     ;;     data[out_extcid_off..]. Returns 1 on a consistent snapshot,
     ;;     0 on bounded-retry timeout (out bytes undefined on 0).
     ;;   atom_cas(atom_off, expected_extcid_off, new_extcid_off) →
     ;;     committed?                                  (atom.vs) —
     ;;     256-byte compare-and-swap: commits the new ExtCID iff the
     ;;     atom's current 256 B byte-equal data[expected_extcid_off..].
     ;;     Returns 1 on commit, 0 on mismatch / lost WIP race.
     (wasm/import atom/atom_alloc [:i32]           :- :i32)
     (wasm/import atom/atom_deref [:i32 :i32]      :- :i32)
     (wasm/import atom/atom_cas   [:i32 :i32 :i32] :- :i32)

     ;; ============================================================
     ;; Arithmetic
     ;;
     ;; The arithmetic pattern, for fan-out (sub/mul/quot/rem/mod/min/max/abs
     ;; and the comparisons):
     ;;
     ;;   1. Read each operand's i32 payload from `data` at
     ;;      `(operand_off + 16)` (off 0..15 is the type-CID; the i32
     ;;      payload starts at off 16 — Invariant B).
     ;;   2. Compute the scalar result with the matching `wasm/` op
     ;;      (`wasm/+`, `wasm/-`, `wasm/*`, `wasm/div-s`, `wasm/rem-s`, …).
     ;;   3. `alloc_block` a fresh result block in the result type's
     ;;      size class (class 3 for INT32 / BOOL, class 3 for FLOAT64
     ;;      too). Propagate a negative
     ;;      `alloc_block` sentinel straight out.
     ;;   4. Write the result block's 16-byte type-CID at off 0. For an
     ;;      arithmetic op whose operands and result share a type, the
     ;;      cleanest Invariant-B-correct source is the operand's own
     ;;      type-CID: `(wasm/memory-copy result a_off 16 :memory data)`
     ;;      copies the INT32 CID that operand `a` already carries.
     ;;      (The canonical-derivation alternative is
     ;;      `eve_compute_primitive_type_cid(name="int32", …)` —
     ;;      in eve.vs — which recomputes the CID from canonical
     ;;      bytes; mirroring the operand avoids the SHA-256 and is
     ;;      byte-identical because operand `a` is itself an INT32
     ;;      block.)
     ;;   5. Write the payload at `(result + 16)`. For INT32 that's
     ;;      `(wasm/i32-store (wasm/+ result 16) value :memory data)`; for a
     ;;      comparison the result is a BOOL block whose CID comes from
     ;;      a pre-bootstrapped BOOL_TRUE / BOOL_FALSE singleton rather
     ;;      than the i32 operand (the "returns a BOOL block" variant —
     ;;      `runtime_lt/gt/le/ge/eq` copy the BOOL CID instead of the
     ;;      INT32 CID and write no payload, since BOOL blocks are
     ;;      16 B empty-payload).
     ;;   6. Return the result block offset.
     ;;
     ;; `runtime_add` is the template; every other arithmetic op is this
     ;; shape with a different step-2 op (and, for comparisons, the
     ;; BOOL-CID variant of steps 4-5).
     ;; ============================================================

     ;; runtime_add(a_off, b_off) → result_off
     ;;
     ;;   a_off / b_off : offsets of INT32 blocks in `data`
     ;;                   (`[int32_cid:16][i32 LE:4]`).
     ;;   result_off    : offset of a freshly-allocated INT32 block
     ;;                   holding `(a + b)`, or a negative `alloc_block`
     ;;                   sentinel on allocation failure.
     ;;
     ;; Invariant A: slab offsets in, slab offset out — no scratch.
     ;;
     ;; Body shape — the WAT-text-fixpoint convention every op follows.
     ;; A function whose body is a single value-producing `wasm/let` (one
     ;; whose body falls through to a value) forward-emits an UNLABELED
     ;; `(block (result i32) …)` wrapper (`emit :let`, transpile.vs);
     ;; the wat→vs reverse reconstructs the fn's `wasm/let` from its
     ;; leading `local.set`s (`split-leading-local-sets`, parse.vs) and
     ;; — because the reverse strips a trailing `(wasm/return X)` to a
     ;; bare value (parse.vs) — re-derives a value-let whose
     ;; re-emit relabels that wrapper, breaking the fixpoint.
     ;;
     ;; The fix: make the reconstructed `wasm/let` body VOID-typed so
     ;; `emit :let` takes the no-wrapper path (`void?` of a let whose
     ;; body is void, transpile.vs). Both exit paths return
     ;; explicitly with `(wasm/return …)`, and the function physically
     ;; ends in `(wasm/unreachable)` — a void op that is never reached
     ;; after the success return. Because the last body form is void,
     ;; the reverse's trailing-return strip does not fire, the
     ;; `(wasm/return result)` survives, and the let body's fall-through
     ;; type is void → no wrapper on re-emit → fixpoint holds.
     ;; Fan-out convention: every `runtime_*` op returns via
     ;; explicit `(wasm/return …)` and ends the body with `(wasm/unreachable)`.
     (wasm/defn runtime_add {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ a_off 16) :memory data)
               bv     :- :i32 (wasm/i32-load (wasm/+ b_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         ;; Propagate -1 (class oob) / -2 (alloc fail) unchanged.
         (wasm/when (wasm/< result 0) (wasm/return result))
         ;; Type-CID (16 B): mirror operand a's INT32 CID into off 0.
         (wasm/memory-copy result a_off 16 :memory data)
         ;; Payload (4 B i32 LE): the sum at off 16.
         (wasm/i32-store (wasm/+ result 16) (wasm/+ av bv) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ─────────────────────────────────────────────────────────────
     ;; Fan-out — binary arithmetic.
     ;;
     ;; Every op below is the runtime_add shape with step-2's `wasm/` op
     ;; swapped. The body's STATEMENT sequence is byte-identical to
     ;; runtime_add (let bindings → void sentinel `wasm/when` → void
     ;; memory-copy → void i32-store → `(wasm/return result)` →
     ;; `(wasm/unreachable)`); only the value expression handed to the
     ;; final `wasm/i32-store` differs. Because that expression is nested
     ;; inside a void `wasm/i32-store` statement it does not change the
     ;; let-body fall-through type, so the WAT-text fixpoint convention
     ;; documented on runtime_add holds unchanged.
     ;; ─────────────────────────────────────────────────────────────

     ;; runtime_sub(a, b) → INT32 block holding (a - b).
     (wasm/defn runtime_sub {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ a_off 16) :memory data)
               bv     :- :i32 (wasm/i32-load (wasm/+ b_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result a_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) (wasm/- av bv) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_mul(a, b) → INT32 block holding (a * b).
     (wasm/defn runtime_mul {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ a_off 16) :memory data)
               bv     :- :i32 (wasm/i32-load (wasm/+ b_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result a_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) (wasm/* av bv) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_mod(a, b) → INT32 block holding (mod a b), FLOORED
     ;; modulo (Clojure semantics). Floored mod differs from i32.rem_s
     ;; for mixed-sign operands: when the truncating remainder `r` is
     ;; nonzero and its sign differs from the divisor's, add the divisor
     ;; back so the result takes the DIVISOR's sign. Identity:
     ;;   mod(a,b) = r + (if (r != 0 && (r<0) != (b<0)) then b else 0)
     ;; where r = rem_s(a,b). The correction term is selected with a
     ;; value-expression `wasm/if` nested inside the (void) store statement,
     ;; so the round-trip-stable body shape is preserved. The sign-
     ;; disagreement test `((r ^ b) < 0)` is true exactly when r and b
     ;; have opposite signs.
     (wasm/defn runtime_mod {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ a_off 16) :memory data)
               bv     :- :i32 (wasm/i32-load (wasm/+ b_off 16) :memory data)
               r      :- :i32 (wasm/rem av bv)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result a_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16)
                      (wasm/+ r (wasm/if (wasm/if (wasm/not= r 0) (wasm/< (wasm/bit-xor r bv) 0) 0)
                                   bv 0))
                      :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ─────────────────────────────────────────────────────────────
     ;; Fan-out — unary arithmetic (one operand).
     ;; Same shape; the result type-CID still mirrors operand `a`'s
     ;; INT32 CID.
     ;; ─────────────────────────────────────────────────────────────

     ;; runtime_inc(a) → INT32 block holding (a + 1).
     (wasm/defn runtime_inc {:export true :return :i32} [a_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ a_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result a_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) (wasm/+ av 1) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ─────────────────────────────────────────────────────────────
     ;; Fan-out — bit ops (binary INT32).
     ;; Same shape; `wasm/bit-and` / `wasm/bit-or` / `wasm/bit-xor` map to
     ;; i32.and / i32.or / i32.xor, `wasm/shl` → i32.shl, `wasm/shr` →
     ;; i32.shr_s (arithmetic right shift, matching Clojure
     ;; `bit-shift-right`'s sign-propagating shift).
     ;; ─────────────────────────────────────────────────────────────

     ;; ─────────────────────────────────────────────────────────────
     ;; Comparisons → BOOL-block variant.
     ;;
     ;; runtime_lt returns a BOOL value block whose 16-byte
     ;; CID is the BOOL_TRUE or BOOL_FALSE singleton's CID.
     ;;
     ;; GROUNDING. There is no other clean kernel source for a BOOL
     ;; *value-block* CID:
     ;; `eve_compute_primitive_type_cid("bool")` yields the bool TYPE
     ;; CID (different content address than a value block, whose CID
     ;; hashes the value's canonical bytes), and eval.vs's
     ;; `serial_write_true/false` write the scratch-tag shape
     ;; Invariant B rejects. So eve.vs pins BOOL_TRUE_CID / BOOL_FALSE_CID
     ;; as constants and exports `eve_bool_cid(val, out_cid_off)` to
     ;; stamp the right 16-byte value-block CID. runtime.vs imports it
     ;; (see Imports) and never touches scratch or strings — Invariant
     ;; A holds. The pinned CIDs are obviously-bogus placeholders
     ;; (same status as META_TYPE_CID), not real SHA-256
     ;; digests from a value-CID canonicalisation pipeline.
     ;;
     ;; BOOL block shape (the eve type system's bootstrap built-ins):
     ;; BOOL_TRUE / BOOL_FALSE are singletons with EMPTY payload, so a
     ;; BOOL block is just its 16-byte type-CID at off 0 — no payload
     ;; byte. Each op:
     ;;   1. Read both operands' i32 payloads at (off + 16).
     ;;   2. alloc_block a fresh block (class 3 — its 32 B holds the
     ;;      16-byte BOOL block with room to spare; propagate a
     ;;      negative sentinel unchanged).
     ;;   3. Call `eve_bool_cid(predicate, result)` to stamp the
     ;;      BOOL_TRUE_CID / BOOL_FALSE_CID at off 0..15. The predicate
     ;;      is the i32 comparison result (`wasm/<`/`wasm/>`/`wasm/<=`/`wasm/>=`/
     ;;      `wasm/=`/`wasm/not=`, lowering to i32.lt_s/gt_s/le_s/ge_s/eq/ne).
     ;;   4. Return the result block offset.
     ;;
     ;; Round-trip-stable body shape: `eve_bool_cid` is a void (`:none`)
     ;; call, so the let body's fall-through type stays void — the same
     ;; VOID-tail convention runtime_add documents holds unchanged
     ;; (let bindings → void sentinel `wasm/when` → void `eve_bool_cid`
     ;; statement → `(wasm/return result)` → `(wasm/unreachable)`).
     ;; ─────────────────────────────────────────────────────────────

     ;; runtime_lt(a, b) → BOOL block: (a < b) via i32.lt_s.
     (wasm/defn runtime_lt {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ a_off 16) :memory data)
               bv     :- :i32 (wasm/i32-load (wasm/+ b_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/< av bv) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ─────────────────────────────────────────────────────────────
     ;; Reader sentinel ctors + discriminants.
     ;;
     ;; The reader's EOF (input exhausted) and SKIP (#_ discard) are
     ;; canonical singleton value-blocks (the BOOL/NIL precedent), NOT a
     ;; host Symbol / top-level def-value — so compiled reader functions
     ;; build them with no host object, and the bottom of the compile
     ;; tower has no keyword-collision hole. Exposed as core vocabulary (eof-sentinel /
     ;; skip-sentinel / eof-sentinel? / skip-sentinel?); reader.vs calls
     ;; them by core name. Same runtime_lt body shape: a single
     ;; value-`wasm/let`, void statements, explicit `(wasm/return …)`, trailing
     ;; `(wasm/unreachable)` (the WAT-text fixpoint convention).
     ;;
     ;;The sentinel CIDs are pinned HERE (not in eve.vs) — the sentinels
     ;; are reader-exclusive, so runtime.wasm self-contains them and a
     ;; SINGLE runtime.wasm rebuild carries the whole substrate (no eve /
     ;; kernel.wasm export co-dependency). Same in-file precedent as
     ;; RT_FLOAT64_TYPE_CID / RT_LONG_TYPE_CID below. Obviously-bogus
     ;; pinned patterns (unused nibble families) so any accidental
     ;; shipped-as-real value is visible at a glance; EOF ≠ SKIP as
     ;; content, so each gets its own LO/HI pair:
     ;;   0x5E5E5E5E5E5E5E5E == 6799976246779207262N   (EOF lo)
     ;;   0x5F5F5F5F5F5F5F5F == 6872316419617283935N   (EOF hi)
     ;;   0x5C5C5C5C5C5C5C5C == 6655295901103053916N   (SKIP lo)
     ;;   0x5D5D5D5D5D5D5D5D == 6727636073941130589N   (SKIP hi)
     ;;
     (wasm/global RT_EOF_SENTINEL_CID_LO  :- :i64 6799976246779207262N)
     (wasm/global RT_EOF_SENTINEL_CID_HI  :- :i64 6872316419617283935N)
     (wasm/global RT_SKIP_SENTINEL_CID_LO :- :i64 6655295901103053916N)
     (wasm/global RT_SKIP_SENTINEL_CID_HI :- :i64 6727636073941130589N)

     ;; PRODUCERS: alloc a fresh block and stamp the 16-byte sentinel CID
     ;; at off 0 inline (empty payload — the singleton is just its
     ;; type-CID; mirrors eve_nil_cid's two i64 stores). Class 3 (32 B)
     ;; for parity with the BOOL producers above (only the leading 16 B
     ;; are written; the tail is unread), so the alloc path is
     ;; byte-identical to the proven runtime_lt/eq fan-out.
     ;; runtime_eof_sentinel() → EOF value block | negative alloc sentinel.
     (wasm/defn runtime_eof_sentinel {:export true :return :i32} []
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/i64-store result (wasm/global-get RT_EOF_SENTINEL_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ result 8) (wasm/global-get RT_EOF_SENTINEL_CID_HI) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_skip_sentinel() → SKIP value block | negative alloc sentinel.
     (wasm/defn runtime_skip_sentinel {:export true :return :i32} []
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/i64-store result (wasm/global-get RT_SKIP_SENTINEL_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ result 8) (wasm/global-get RT_SKIP_SENTINEL_CID_HI) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; DISCRIMINANTS: return a BOOL value block (eve_bool_cid over the
     ;; single-word CID compare — a plain i64 load of the block's LOW CID
     ;; word at off 0 vs the pinned sentinel CID, mirroring eve_is_nil)
     ;; so the reader's `(eof-sentinel? form)` core call yields a
     ;; first-class boolean value, exactly like the runtime_lt/eq
     ;; comparisons. The LO word alone is a sufficient discriminant (no
     ;; shipped value-block CID shares the 0x5E / 0x5C prefix).
     ;; runtime_eof_sentinel_p(x) → BOOL block: (x is the EOF singleton).
     (wasm/defn runtime_eof_sentinel_p {:export true :return :i32} [x_off :- :i32]
       (wasm/let [lo     :- :i64 (wasm/i64-load x_off :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/= lo (wasm/global-get RT_EOF_SENTINEL_CID_LO)) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_skip_sentinel_p(x) → BOOL block: (x is the SKIP singleton).
     (wasm/defn runtime_skip_sentinel_p {:export true :return :i32} [x_off :- :i32]
       (wasm/let [lo     :- :i64 (wasm/i64-load x_off :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/= lo (wasm/global-get RT_SKIP_SENTINEL_CID_LO)) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ============================================================
     ;; Reader SPLICE marker (the #?@ reader-conditional splice).
     ;;
     ;; On the host heap the splice marker is a flag (`form._splice`) read
     ;; by splice-marker? / set by set-splice — it has no slab rep and no
     ;; total wasm discriminant (runtime_first traps on scalars; there is
     ;; no runtime_*_p list/coll predicate). The slab rep is a WRAPPER
     ;; value-block (the eof/skip-sentinel precedent above): a
     ;; fn-produced block whose CID marks it as a splice, carrying the
     ;; wrapped form OFFSET — so the discriminant is a TOTAL i64-load CID
     ;; compare (never traps on a scalar form), and the fn-only reader
     ;; cluster frames it. Layout (class 3, 32 B):
     ;;   off 0..15  SPLICE type-CID (pinned bogus pattern, adjacent to
     ;;              the SKIP 0x5C / EOF 0x5E sentinels — visible at a
     ;;              glance if ever shipped as a real value)
     ;;   off 16     form_off (i32) — the wrapped reader-form offset
     ;;
     ;; Exposed as core vocab splice-wrap / splice-marker? /
     ;; splice-unwrap; reader.vs calls them by core name
     ;; (target-agnostic — the host leg backs them with the host-heap
     ;; `_splice` marker where splice-unwrap is identity).
     ;;   0x5B5B5B5B5B5B5B5B == 6582955728264977243N  (SPLICE lo)
     ;;   0x5A5A5A5A5A5A5A5A == 6510615555426900570N  (SPLICE hi)
     (wasm/global RT_SPLICE_CID_LO :- :i64 6582955728264977243N)
     (wasm/global RT_SPLICE_CID_HI :- :i64 6510615555426900570N)

     ;; runtime_splice_wrap(form_off) → SPLICE wrapper block | neg alloc.
     ;; Stamp the 16-byte CID @0, store the wrapped form_off @16.
     (wasm/defn runtime_splice_wrap {:export true :return :i32} [form_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/i64-store result (wasm/global-get RT_SPLICE_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ result 8) (wasm/global-get RT_SPLICE_CID_HI) :memory data)
         (wasm/i32-store (wasm/+ result 16) form_off :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_splice_p(x_off) → BOOL block: TOTAL CID-load discriminant
     ;; (a single i64 load @0 vs the pinned SPLICE CID; never traps on a
     ;; scalar form — the eof/skip_sentinel_p precedent).
     (wasm/defn runtime_splice_p {:export true :return :i32} [x_off :- :i32]
       (wasm/let [lo     :- :i64 (wasm/i64-load x_off :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/= lo (wasm/global-get RT_SPLICE_CID_LO)) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_splice_unwrap(x_off) → the wrapped form offset (i32 @16).
     (wasm/defn runtime_splice_unwrap {:export true :return :i32} [x_off :- :i32]
       (wasm/return (wasm/i32-load (wasm/+ x_off 16) :memory data))
       (wasm/unreachable))

     ;; ============================================================
     ;; Reader cursor struct ctors + accessors.
     ;;
     ;; The reader's char cursor is a canonical slab STRUCT (the
     ;; sentinel precedent above): a fn-produced value-block, so compiled
     ;; reader functions build it with no host-side reader object. It is
     ;; updated in place (a sanctioned exception to rebuild-on-write)
     ;; rather than rebuilt for every character.
     ;; Layout (class 4, 64 B):
     ;;   off 0..15   CURSOR type-CID (pinned bogus pattern — the
     ;;               cursor is never CID-discriminated, so this is a
     ;;               placeholder, visible-at-a-glance like the sentinels)
     ;;   off 16      pos       (i32) — mutated IN PLACE by advance (the
     ;;   off 20      line      (i32)   sanctioned transient-exception
     ;;   off 24      col       (i32)   write; not an RCU rebuild)
     ;;   off 28      input_off (i32) — the input STRING block slab off
     ;;
     ;; Exposed as core vocab make-reader / make-reader-all /
     ;; cursor-peek / cursor-advance / cursor-at-end? / cursor-loc;
     ;; reader.vs calls them by core name (target-agnostic — the host
     ;; leg backs them with the host ReaderBase over the host-string
     ;; input, mandatory for >8 KB sources).
     ;;
     ;; The wasm-leg per-char read uses string_bytes_off + a raw byte
     ;; load (STRING_LEAF layout; the parity corpus is short LEAF
     ;; strings). CID pattern: 0x6C..×8 (lo) / 0x6D..×8 (hi).
     (wasm/global RT_CURSOR_CID_LO :- :i64 7812738666512280684N)
     (wasm/global RT_CURSOR_CID_HI :- :i64 7885078839350357357N)

     ;; runtime_make_reader(input_off) → CURSOR block | negative alloc.
     ;; Stamp the CID (two i64 stores, sentinel precedent), then the four
     ;; i32 fields: pos=0, line=1, col=1, input_off.
     (wasm/defn runtime_make_reader {:export true :return :i32} [input_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 4)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/i64-store result (wasm/global-get RT_CURSOR_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ result 8) (wasm/global-get RT_CURSOR_CID_HI) :memory data)
         (wasm/i32-store (wasm/+ result 16) 0 :memory data)
         (wasm/i32-store (wasm/+ result 20) 1 :memory data)
         (wasm/i32-store (wasm/+ result 24) 1 :memory data)
         (wasm/i32-store (wasm/+ result 28) input_off :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_make_reader_all(input_off) → CURSOR block. Same slab rep
     ;; as make-reader; the read-all reader-meta clear is host-leg-only
     ;; state (the host reader's _clearReaderMeta), so the wasm-leg cursor is
     ;; identical.
     (wasm/defn runtime_make_reader_all {:export true :return :i32} [input_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 4)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/i64-store result (wasm/global-get RT_CURSOR_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ result 8) (wasm/global-get RT_CURSOR_CID_HI) :memory data)
         (wasm/i32-store (wasm/+ result 16) 0 :memory data)
         (wasm/i32-store (wasm/+ result 20) 1 :memory data)
         (wasm/i32-store (wasm/+ result 24) 1 :memory data)
         (wasm/i32-store (wasm/+ result 28) input_off :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_cursor_at_end_p(cursor) → BOOL block: pos >= length(input).
     (wasm/defn runtime_cursor_at_end_p {:export true :return :i32} [cursor :- :i32]
       (wasm/let [pos    :- :i32 (wasm/i32-load (wasm/+ cursor 16) :memory data)
               input  :- :i32 (wasm/i32-load (wasm/+ cursor 28) :memory data)
               len    :- :i32 (string/string_length input)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/>= pos len) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_cursor_peek(cursor, peek_off) → 1-char STRING | NIL block.
     ;; In-bounds → a fresh 1-byte STRING_LEAF copied from the input's
     ;; byte region; out-of-bounds → a NIL value block (the null the host
     ;; leg returns). The `result` alloc serves the NIL arm.
     (wasm/defn runtime_cursor_peek {:export true :return :i32} [cursor :- :i32 peek_off :- :i32]
       (wasm/let [pos    :- :i32 (wasm/i32-load (wasm/+ cursor 16) :memory data)
               input  :- :i32 (wasm/i32-load (wasm/+ cursor 28) :memory data)
               i      :- :i32 (wasm/+ pos peek_off)
               len    :- :i32 (string/string_length input)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/when (wasm/< i len)
           (wasm/return (string/string_create (wasm/+ (string/string_bytes_off input) i) 1)))
         (eve/eve_nil_cid result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_cursor_advance(cursor) → 1-char STRING; MUTATES pos/line/
     ;; col IN PLACE (the transient-exception write). Newline (byte 10)
     ;; bumps line + resets col to 1; else col+1. pos always +1.
     (wasm/defn runtime_cursor_advance {:export true :return :i32} [cursor :- :i32]
       (wasm/let [pos      :- :i32 (wasm/i32-load (wasm/+ cursor 16) :memory data)
               line     :- :i32 (wasm/i32-load (wasm/+ cursor 20) :memory data)
               col      :- :i32 (wasm/i32-load (wasm/+ cursor 24) :memory data)
               input    :- :i32 (wasm/i32-load (wasm/+ cursor 28) :memory data)
               bytes    :- :i32 (string/string_bytes_off input)
               byte     :- :i32 (wasm/i32-load8-u (wasm/+ bytes pos) :memory data)
               ch       :- :i32 (string/string_create (wasm/+ bytes pos) 1)
               nl       :- :i32 (wasm/= byte 10)
               new_line :- :i32 (wasm/if nl (wasm/+ line 1) line)
               new_col  :- :i32 (wasm/if nl 1 (wasm/+ col 1))]
         (wasm/i32-store (wasm/+ cursor 16) (wasm/+ pos 1) :memory data)
         (wasm/i32-store (wasm/+ cursor 20) new_line :memory data)
         (wasm/i32-store (wasm/+ cursor 24) new_col :memory data)
         (wasm/return ch)
         (wasm/unreachable)))

     ;; runtime_cursor_loc(cursor) → 2-vec [line col] (INT32 blocks).
     ;; The {line col} pair the reader captures as the form's start loc.
     (wasm/defn runtime_cursor_loc {:export true :return :i32} [cursor :- :i32]
       (wasm/let [line :- :i32 (wasm/i32-load (wasm/+ cursor 20) :memory data)
               col  :- :i32 (wasm/i32-load (wasm/+ cursor 24) :memory data)
               lb   :- :i32 (alloc/alloc_block 3)
               cb   :- :i32 (alloc/alloc_block 3)
               v0   :- :i32 (vec/vec_create)]
         (wasm/when (wasm/< lb 0) (wasm/return lb))
         (wasm/when (wasm/< cb 0) (wasm/return cb))
         (eve/eve_int32_cid lb)
         (wasm/i32-store (wasm/+ lb 16) line :memory data)
         (eve/eve_int32_cid cb)
         (wasm/i32-store (wasm/+ cb 16) col :memory data)
         (wasm/return (vec/vec_conj_off (vec/vec_conj_off v0 lb) cb))
         (wasm/unreachable)))

     ;; ============================================================
     ;; ALLOC-FREE byte-wise cursor ops.
     ;;
     ;; The peek/advance ops above mint a fresh 1-char STRING_LEAF per
     ;; character. Measured: under a whole-corpus compile that
     ;; per-char alloc flood (never reclaimed inside a read) drove the
     ;; shared kernel slab toward its 1 GB Memory maximum and, with
     ;; the u.fN host hop per char, set a ~1.1 ms/byte read wall.
     ;; These two ops return the RAW byte as a bare i32 (-1 = at/after
     ;; end — string_byte_at's own out-of-range sentinel) and allocate
     ;; NOTHING. They ride the rope-aware string_byte_at walk, so a
     ;; >8 KB input marshaled as a rope of ≤8 KB STRING_LEAF chunks
     ;; reads correctly — the leaf-only
     ;; string_bytes_off ops above stay leaf-only.
     ;; The jit_wasm.vs cursor arms call these via the r.pb/r.ab
     ;; conditional imports; reader.vs consumes the bytes as raw i32
     ;; charcodes (native compares — no per-char host `=`, no boxing).

     ;; runtime_cursor_peek_byte(cursor, peek_off) → byte | -1. Pure read.
     (wasm/defn runtime_cursor_peek_byte {:export true :return :i32}
       [cursor :- :i32 peek_off :- :i32]
       (wasm/return
         (string/string_byte_at
           (wasm/i32-load (wasm/+ cursor 28) :memory data)
           (wasm/+ (wasm/i32-load (wasm/+ cursor 16) :memory data) peek_off)))
       (wasm/unreachable))

     ;; runtime_cursor_advance_byte(cursor) → byte | -1; MUTATES pos/
     ;; line/col IN PLACE (the sanctioned transient-exception write,
     ;; exactly runtime_cursor_advance's contract). At end: returns -1
     ;; WITHOUT mutating (total; callers guard or test the -1).
     (wasm/defn runtime_cursor_advance_byte {:export true :return :i32}
       [cursor :- :i32]
       (wasm/let [pos      :- :i32 (wasm/i32-load (wasm/+ cursor 16) :memory data)
               line     :- :i32 (wasm/i32-load (wasm/+ cursor 20) :memory data)
               col      :- :i32 (wasm/i32-load (wasm/+ cursor 24) :memory data)
               input    :- :i32 (wasm/i32-load (wasm/+ cursor 28) :memory data)
               byte     :- :i32 (string/string_byte_at input pos)
               nl       :- :i32 (wasm/= byte 10)
               new_line :- :i32 (wasm/if nl (wasm/+ line 1) line)
               new_col  :- :i32 (wasm/if nl 1 (wasm/+ col 1))]
         (wasm/when (wasm/< byte 0) (wasm/return -1))
         (wasm/i32-store (wasm/+ cursor 16) (wasm/+ pos 1) :memory data)
         (wasm/i32-store (wasm/+ cursor 20) new_line :memory data)
         (wasm/i32-store (wasm/+ cursor 24) new_col :memory data)
         (wasm/return byte)
         (wasm/unreachable)))

     ;; ============================================================
     ;; Collection readers
     ;;
     ;; The readers
     ;; take collection slab offsets and return slab offsets (a result
     ;; value block, or the element/value block).
     ;;
     ;; ── The reader dispatch pattern (the clean reader) ────────────────
     ;;
     ;; Unlike an INT32 operand (whose 16-byte type-CID sits at off
     ;; 0..15 with the i32 payload at off 16), a COLLECTION block uses
     ;; the kernel's ExtCID layout (eve.vs §"Block-level field offsets"):
     ;; a 256-B ExtCID header at off 0..255, then a 1-byte TYPE-TAG at
     ;; off 256, then the payload at off 257. A reader therefore does NOT
     ;; read off 0..15 as a CID — it reads the type tag via the kernel
     ;; export `read_block_type_tag(coll_off)` (the same surface the
     ;; transpile.vs poly-count bridge dispatches on) and branches on
     ;; the int tag literals (T_VEC=0x12 / T_MAP=0xED / T_LIST=0x13).
     ;;
     ;; ── Round-trip-stable body shape (the VOID-tail convention) ───
     ;;
     ;; Every reader op below keeps the exact VOID-tail convention
     ;; (let bindings → void `wasm/when` sentinel(s) → void statement(s) →
     ;; explicit `(wasm/return …)` → terminal `(wasm/unreachable)`). The
     ;; dispatch arms are SINGLE-statement `wasm/when`s — byte-identical in
     ;; shape to the arithmetic ops' `(wasm/when (wasm/< result 0) (wasm/return result))` — so
     ;; the WAT-text fixpoint documented on runtime_add holds: each arm
     ;; is `(if cond (then-single-stmt) nop)`, no value wrapper, and the
     ;; trailing `(wasm/return result)` survives the reverse's trailing-
     ;; return strip because the last body form is the void
     ;; `(wasm/unreachable)`.
     ;; ============================================================

     ;; runtime_count(coll_off) → INT32 block holding the collection's
     ;; element count.
     ;;
     ;;   coll_off : slab offset of a vec / map / list block.
     ;;   result   : a freshly-allocated INT32 block (class 3,
     ;;              `[int32_cid:16][i32 count:4]`), or a negative
     ;;              alloc_block sentinel on allocation failure.
     ;;
     ;; THE CLEAN READER. Read the type tag once, alloc the result
     ;; block once, stamp the INT32 type-CID via eve_int32_cid (no INT32
     ;; operand exists to mirror), then a single-stmt
     ;; `wasm/when` per tag stores the matching monomorphic kernel count's
     ;; i32 at off 16. Tags not matched leave the (zeroed) payload — the
     ;; three collection kinds the kernel ships counts for are exhaustive
     ;; here; a non-collection coll_off is a caller contract violation
     ;; (count is only routed here for collection type-ids).
     (wasm/defn runtime_count {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag    :- :i32 (eve/read_block_type_tag coll_off)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         ;; INT32 type-CID (16 B) at off 0 — pinned kernel source.
         (eve/eve_int32_cid result)
         ;; Tag-dispatch the monomorphic count into the i32 payload.
         (wasm/when (wasm/= tag 0x12)
           (wasm/i32-store (wasm/+ result 16) (vec/vec_count coll_off) :memory data))
         (wasm/when (wasm/= tag 0xED)
           (wasm/i32-store (wasm/+ result 16) (hamt/hm_count coll_off) :memory data))
         (wasm/when (wasm/= tag 0x13)
           (wasm/i32-store (wasm/+ result 16) (list/list_count coll_off) :memory data))
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_empty_p(coll_off) → BOOL block: (count == 0).
     ;;
     ;; CLEAN. `empty?` is `(= (count coll) 0)`: read the
     ;; tag, dispatch the matching monomorphic count into a local, alloc
     ;; a BOOL block, and stamp it via eve_bool_cid with the predicate
     ;; `(count == 0)` — reusing the very same kernel surfaces
     ;; runtime_count and the comparisons already prove. No new kernel
     ;; ABI. The count is accumulated into a `cnt` local by single-stmt
     ;; `wasm/set!` arms (same round-trip-stable single-stmt `wasm/when` shape);
     ;; `cnt` starts 0 so an unmatched tag reads as empty (count 0),
     ;; consistent with runtime_count's zeroed-payload default.
     (wasm/defn runtime_empty_p {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag    :- :i32 (eve/read_block_type_tag coll_off)
               cnt    :- :i32 0
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/when (wasm/= tag 0x12) (wasm/set! cnt (vec/vec_count coll_off)))
         (wasm/when (wasm/= tag 0xED) (wasm/set! cnt (hamt/hm_count coll_off)))
         (wasm/when (wasm/= tag 0x13) (wasm/set! cnt (list/list_count coll_off)))
         (eve/eve_bool_cid (wasm/= cnt 0) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_rest(coll_off) → new collection (root) slab offset.
     ;;
     ;; LIST: list.vs `list_rest(root) → new_root` already returns a
     ;; freshly-allocated root block offset — exactly the "readers return
     ;; slab offsets" contract — with no out-buffer, ExtCID-resolve, or
     ;; key-marshaling step. So the LIST arm is a clean pass-through: read
     ;; the tag, and when it's T_LIST return list_rest's new root directly.
     ;;
     ;;VEC: there is no offset-returning vec_rest kernel export under the
     ;; current ABI (vec exposes vec_nth(root,index,out_off) writing an
     ;; ExtCID). A direct vector `rest` would need either a new
     ;; `vec_rest(root) → new_root` kernel op (it allocates a new vector)
     ;; or a subvec view type — neither exists. So `rest` of a vector =
     ;; seq it (rt_vec_to_list, source order) then drop the head
     ;; (list_rest). `(rest [])` → `()` holds (list_rest of a ≤1-elt list
     ;; is the empty list).
     ;;
     ;; Any other tag traps (wasm/unreachable) rather than inventing a
     ;; wrong answer. MAP/SET/STRUCT rest is a KERNEL-GAP: no hm_rest /
     ;; ordered map-seq / set enumerator kernel export (a map has no
     ;; ordered "rest").
     (wasm/defn runtime_rest {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)]
         (wasm/when (wasm/= tag 0x13) (wasm/return (list/list_rest coll_off)))
         (wasm/when (wasm/= tag 0x12)
           (wasm/let [lst :- :i32 (rt_vec_to_list coll_off)]
             (wasm/when (wasm/< lst 0) (wasm/return lst))
             (wasm/return (list/list_rest lst))))
         (wasm/unreachable)))

     ;; ============================================================
     ;; runtime_nth (value-return ABI) —
     ;; THE resolve-to-offset indexed reader, over VEC and LIST.
     ;; ============================================================
     ;;
     ;;   runtime_nth(coll_off, i_off) → elt_off
     ;;
     ;;   coll_off : slab offset of a VEC or LIST block.
     ;;   i_off    : slab offset of an INT32 block holding the index
     ;;              (`[int32_cid:16][i32 LE:4]`); the i32 lives at
     ;;              (i_off + 16) — Invariant B.
     ;;   result   : the indexed element's value-block slab offset, or the
     ;;              NIL value block the per-kind reader yields out of bounds.
     ;;
     ;; The runtime-convention wrapper (offset in → offset out, Invariant
     ;; A, no scratch) over the kernel's offset-returning readers.
     ;; Two steps:
     ;;   1. Read the i32 index from the INT32 block at (i_off + 16) —
     ;;      the same payload read the arithmetic ops use for their operands.
     ;;   2. Dispatch on the type tag. A VEC calls vec/vec_nth_off(coll_off,
     ;;      idx) — the kernel export that composes vec_nth (stage the
     ;;      element ExtCID) + the private vec_read_extcid_block_off
     ;;      resolver (ExtCID → block offset), and stamps a NIL value block
     ;;      on a miss; its result returns directly (elt_off on a hit,
     ;;     NIL_off on out-of-bounds). A LIST calls rt_list_nth (below).
     ;;
     ;; The dispatch is the count-style fan-out (read_block_type_tag + a
     ;; branch per tag literal): each arm rides its own offset-returning
     ;; reader rather than one invented here. Any other tag traps (see the
     ;; note on the defn).
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention (value-let
     ;;bindings → single-stmt `wasm/when` arms, each a `(wasm/return …)`
     ;; → terminal `(wasm/unreachable)`), as in runtime_first, so the
     ;; WAT-text fixpoint holds.
     ;;
     ;; rt_list_nth — walk a T_LIST idx steps via list_rest, then read the
     ;; head (list_first_off). Mirrors rt_vec_to_list's loop idiom. Defined
     ;; before runtime_nth (backward ref). idx≤0 → head; idx≥count → the
     ;; NIL/empty head list_first_off yields at end.
     (wasm/defn- rt_list_nth {:return :i32} [lst :- :i32 idx :- :i32]
       (wasm/let [cur :- :i32 lst
               i   :- :i32 idx]
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/<= i 0))
             (wasm/set! cur (list/list_rest cur))
             (wasm/set! i (wasm/- i 1))
             (wasm/br step)))
         (wasm/return (list/list_first_off cur))
         (wasm/unreachable)))

     ;; Tag dispatch: VEC → vec_nth_off; LIST → rt_list_nth (a list_rest
     ;; walk + list_first_off). Other tags trap — KERNEL-GAP (no list_nth
     ;; kernel export; string nth is a STRING_LEAF read, which this op does
     ;; not do).
     (wasm/defn runtime_nth {:export true :return :i32} [coll_off :- :i32 i_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)
               idx :- :i32 (wasm/i32-load (wasm/+ i_off 16) :memory data)]
         (wasm/when (wasm/= tag 0x12) (wasm/return (vec/vec_nth_off coll_off idx)))
         (wasm/when (wasm/= tag 0x13) (wasm/return (rt_list_nth coll_off idx)))
         (wasm/unreachable)))

     ;; ============================================================
     ;; runtime_first (value-return ABI) —
     ;; THE polymorphic resolve-to-offset head reader.
     ;; ============================================================
     ;;
     ;;   runtime_first(coll_off) → elt_off | NIL_off
     ;;
     ;;   coll_off : slab offset of a VEC, LIST or MAP block.
     ;;   result   : the first element's value-block slab offset, or the
     ;;              NIL value block the per-kind reader yields on an empty
     ;;              collection.
     ;;
     ;; THE FAN-OUT: the count-style polymorphic dispatch
     ;; (read_block_type_tag + branch on the tag literals) over the
     ;; offset-returning readers each arm has — exactly what runtime_count
     ;; does, but returning the element offset the per-kind reader produces
     ;; instead of stamping a fresh INT32.
     ;;
     ;;   - T_VEC (0x12)  → vec/vec_nth_off(coll, 0) — first = index 0;
     ;;     reuses the vector reader (NIL on an empty vector, since index 0
     ;;     is then out of bounds).
     ;;   - T_LIST (0x13) → list/list_first_off(coll) — the list head
     ;;     reader (NIL on an empty list).
     ;;   - T_MAP (0xED)  → the first entry [k v] (int32-key-scoped; map
     ;;     order is unspecified in Clojure, so the hm_keys bitmap-slot
     ;;     order is a faithful "first"). hm_keys returns a VEC
     ;;     (hamt.vs hm_keys: vec_create+node_collect); empty map → NIL; else
     ;;    build a [k v] 2-vec via vec_create + vec_conj_off×2.
     ;;   - otherwise     → trap rather than invent a wrong answer. A SET
     ;;     is a KERNEL-GAP (no set enumerator).
     ;;
     ;; Round-trip-stable body shape: VOID-tail convention — single-stmt
     ;; `wasm/when` dispatch arms (each `(if cond (wasm/return …) nop)`, the
     ;; same shape runtime_rest uses) → terminal `(wasm/unreachable)`, so the
     ;; WAT-text fixpoint documented on runtime_add holds.
     (wasm/defn runtime_first {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)]
         (wasm/when (wasm/= tag 0x12) (wasm/return (vec/vec_nth_off coll_off 0)))
         (wasm/when (wasm/= tag 0x13) (wasm/return (list/list_first_off coll_off)))
         (wasm/when (wasm/= tag 0xED)
           (wasm/let [ks :- :i32 (hamt/hm_keys coll_off)]
             (wasm/when (wasm/= (vec/vec_count ks) 0) (wasm/return (rt_nil)))
             (wasm/let [k :- :i32 (vec/vec_nth_off ks 0)
                     v :- :i32 (hamt/hm_get_off coll_off k)
                     e :- :i32 (vec/vec_create)]
               (wasm/when (wasm/< e 0) (wasm/return e))
               (wasm/set! e (vec/vec_conj_off e k))
               (wasm/when (wasm/< e 0) (wasm/return e))
               (wasm/return (vec/vec_conj_off e v)))))
         (wasm/unreachable)))

     ;; ── runtime_get — offset-returning MAP reader ──
     ;; map_off/key_off → val_off | NIL_off. T_MAP → hamt/hm_get_off (which
     ;; key-marshals the INT32 key + resolves the value ExtCID → offset);
     ;; any other tag → a freshly-minted NIL value block. Void-tail.
     (wasm/defn runtime_get {:export true :return :i32} [map_off :- :i32 key_off :- :i32]
       (wasm/let [tag       :- :i32 (eve/read_block_type_tag map_off)
               nil_block :- :i32 0]
         (wasm/when (wasm/= tag 0xED)
           (wasm/return (hamt/hm_get_off map_off key_off)))
         (wasm/set! nil_block (alloc/alloc_block 2))
         (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
         (eve/eve_nil_cid nil_block)
         (wasm/return nil_block)
         (wasm/unreachable)))

     ;; ── runtime_find — `find` ──
     ;;
     ;;   runtime_find(map_off, key_off) → entry_vec_off | NIL_off
     ;;
     ;;   map_off : slab offset of a T_MAP root block.
     ;;   key_off : slab offset of the key value block (the canonical-key
     ;;             block the caller staged — the same block runtime_get /
     ;;             runtime_contains_p take).
     ;;   result  : on a HIT, a fresh 2-element T_VEC `[k v]` map-entry whose
     ;;             element 0 is the looked-up key block and element 1 the
     ;;             stored value block; on a MISS (or a non-map tag), a freshly
     ;;             minted NIL value block.
     ;;
     ;; THE MAP-ENTRY READER. `find` is `get` that yields the ENTRY (key + value
     ;; together) instead of the bare value, so the caller can tell a stored-nil
     ;; value from an absent key without a second probe. Mirrors runtime_get's
     ;; map-read but stages a 2-element vector:
     ;;   1. KEY-based presence via hm_contains_key_off (the `found` flag — the
     ;;      same authoritative present-nil-correct discriminant runtime_
     ;;      contains_p rides). A miss → NIL, so the host `find` returns nil.
     ;;   2. On a hit, resolve the value-block offset (hm_get_off, exactly as
     ;;      runtime_get) and build `[key_off val_off]` with vec_create +
     ;;      vec_conj_off — the same offset→ExtCID staging runtime_conj /
     ;;      runtime_into use, so the host reads element 1 back through the
     ;;      ordinary vec readers (runtime_count / runtime_nth + from-val).
     ;;
     ;; A non-map tag yields NIL (matching runtime_get's non-map arm rather than
     ;; trapping); the kernel-collections `find` wrapper (kncFind) guards
     ;; `-isKncMap` before calling, so a non-map never reaches here from it.
     ;;
     ;; VOID-tail convention (single-value let bindings → void sentinels →
     ;; explicit (wasm/return …) → terminal (wasm/unreachable)), so the WAT-text
     ;; fixpoint documented on runtime_add holds.
     (wasm/defn runtime_find {:export true :return :i32} [map_off :- :i32 key_off :- :i32]
       (wasm/let [tag       :- :i32 (eve/read_block_type_tag map_off)
               found     :- :i32 0
               val_off   :- :i32 0
               entry     :- :i32 0
               nil_block :- :i32 0]
         (wasm/when (wasm/= tag 0xED)
           (wasm/set! found (hamt/hm_contains_key_off map_off key_off))
           (wasm/when (wasm/zero? found)
             (wasm/set! nil_block (alloc/alloc_block 2))
             (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
             (eve/eve_nil_cid nil_block)
             (wasm/return nil_block))
           (wasm/set! val_off (hamt/hm_get_off map_off key_off))
           (wasm/set! entry (vec/vec_create))
           (wasm/when (wasm/< entry 0) (wasm/return entry))
           (wasm/set! entry (vec/vec_conj_off entry key_off))
           (wasm/when (wasm/< entry 0) (wasm/return entry))
           (wasm/set! entry (vec/vec_conj_off entry val_off))
           (wasm/return entry))
         ;; Non-map tag → NIL (mirror runtime_get's non-map arm).
         (wasm/set! nil_block (alloc/alloc_block 2))
         (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
         (eve/eve_nil_cid nil_block)
         (wasm/return nil_block)
         (wasm/unreachable)))

     ;; ============================================================
     ;; Collection WRITERS (value-return ABI)
     ;;
     ;; The inverse of the collection readers: take collection + value slab
     ;; offsets, return the NEW collection's slab offset. The offset→
     ;; ExtCID / byte-span marshaling lives in the kernel `*_off` writers
     ;; (vec_conj_off / list_conj_off / hm_assoc_off); these runtime ops are
     ;; the thin polymorphic dispatch over them — the EXACT count-style
     ;; read_block_type_tag + single-stmt `wasm/when` arm shape runtime_first /
     ;; runtime_get use, so the VOID-tail WAT-text fixpoint holds unchanged.
     ;; No scratch in runtime.vs itself (Invariant A): each arm tail-calls
     ;; the kernel writer, which does its own staging.
     ;; ============================================================

     ;; ── runtime_conj — polymorphic collection append ──
     ;;
     ;;   runtime_conj(coll_off, val_off) → new_coll_off
     ;;
     ;;   coll_off : slab offset of a VEC, LIST or MAP block.
     ;;   val_off  : slab offset of the value block to add (for a MAP, a
     ;;              [k v] 2-vector).
     ;;  result   : the new collection root (a slab offset).
     ;;
     ;; T_VEC (0x12)  → vec/vec_conj_off  (tail-append; the vec writer).
     ;; T_LIST (0x13) → list/list_conj_off (head-prepend; the list writer —
     ;;                 matching Clojure's `conj` on a list/seq, which adds
     ;;                 at the front).
     ;; T_MAP (0xED)  → `(conj m [k v])` = assoc: extract the k/v element
     ;;                 offsets with vec_nth_off and route to hm_assoc_off
     ;;                 (the runtime_assoc leg).
     ;; otherwise     → trap rather than invent a wrong answer (matching
     ;;                 runtime_first's posture). SET/STRUCT conj is a
     ;;                 KERNEL-GAP (no set writer / struct writer kernel
     ;;                 export).
     (wasm/defn runtime_conj {:export true :return :i32} [coll_off :- :i32 val_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)]
         (wasm/when (wasm/= tag 0x12) (wasm/return (vec/vec_conj_off coll_off val_off)))
         (wasm/when (wasm/= tag 0x13) (wasm/return (list/list_conj_off coll_off val_off)))
         (wasm/when (wasm/= tag 0xED)
           (wasm/return (hamt/hm_assoc_off coll_off
                       (vec/vec_nth_off val_off 0)
                       (vec/vec_nth_off val_off 1))))
         (wasm/unreachable)))

     ;; ── runtime_assoc — keyed map write ──
     ;;
     ;;   runtime_assoc(map_off, key_off, val_off) → new_map_off
     ;;
     ;;   map_off : slab offset of a T_MAP root block.
     ;;   key_off : slab offset of the INT32 key value block.
     ;;   val_off : slab offset of the value block to store.
     ;;   result  : the new map root (a slab offset).
     ;;
     ;; T_MAP (0xED) → hamt/hm_assoc_off (key-marshal the INT32 key + build
     ;;                the value ExtCID, exactly mirroring hm_get_off's reads
     ;;                so assoc-then-get round-trips). Any other tag → trap
     ;;                (vec/list `assoc` is index-keyed and not handled
     ;;                here; a non-collection map_off is a caller contract
     ;;                violation). Mirrors runtime_conj's trap posture.
     (wasm/defn runtime_assoc {:export true :return :i32}
         [map_off :- :i32 key_off :- :i32 val_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag map_off)]
         (wasm/when (wasm/= tag 0xED)
           (wasm/return (hamt/hm_assoc_off map_off key_off val_off)))
         (wasm/unreachable)))

     ;; ── runtime_dissoc — `dissoc` ──
     ;;
     ;;   runtime_dissoc(map_off, key_off) → new_map_off
     ;;
     ;; T_MAP (0xED) → hamt/hm_dissoc_off (key-marshal via the same
     ;; canonical-span hasher hm_get_off/hm_assoc_off use, so a key
     ;; written by assoc is removed here). A key miss returns the input
     ;; root unchanged. Non-map tag → trap, mirroring runtime_assoc.
     (wasm/defn runtime_dissoc {:export true :return :i32}
         [map_off :- :i32 key_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag map_off)]
         (wasm/when (wasm/= tag 0xED)
           (wasm/return (hamt/hm_dissoc_off map_off key_off)))
         (wasm/unreachable)))

     ;; ── runtime_keys / runtime_vals — `keys` / `vals` ──
     ;;
     ;;   runtime_keys(map_off) → vec_off
     ;;   runtime_vals(map_off) → vec_off
     ;;
     ;; T_MAP (0xED) → hamt/hm_keys (resp. hm_vals): walk the trie and
     ;; collect every entry's key (resp. value) value-block offset into a
     ;; fresh VEC. Result order is undefined (depth-first by bitmap slot) —
     ;; callers treat the result as a set. Non-map tag → trap, mirroring
     ;; runtime_dissoc / runtime_assoc.
     ;;
     ;; KEYS: hm_keys mints a STRING_LEAF image of each entry's
     ;; stored canonical key bytes (the knc layer decodes the key type
     ;; from it). vals is key-type agnostic.
     (wasm/defn runtime_keys {:export true :return :i32} [map_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag map_off)]
         (wasm/when (wasm/= tag 0xED)
           (wasm/return (hamt/hm_keys map_off)))
         (wasm/unreachable)))

     (wasm/defn runtime_vals {:export true :return :i32} [map_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag map_off)]
         (wasm/when (wasm/= tag 0xED)
           (wasm/return (hamt/hm_vals map_off)))
         (wasm/unreachable)))

     ;; ── runtime_assoc_in / runtime_update_in — nested path write ──
     ;;
     ;; (assoc-in m [k0 k1 …] v) / (update-in m [k0 k1 …] f). path_off is
     ;; a VEC of key value-blocks. A recursive helper walks the path: at
     ;; the last key it assoc's the value (assoc-in) or assoc's
     ;; (apply f (get coll k)) (update-in); at interior keys it recurses
     ;; into the child map, materializing an empty map (hm_create) when a
     ;; key is absent — matching Clojure's auto-vivify. Maps only
     ;; (each level is a T_MAP); the helpers are wasm/defn- (internal).
     (wasm/defn- runtime_assoc_in_h {:return :i32}
         [coll :- :i32 path :- :i32 idx :- :i32 val :- :i32]
       (wasm/let [n     :- :i32 (vec/vec_count path)
               k     :- :i32 (vec/vec_nth_off path idx)
               child :- :i32 0]
         (wasm/when (wasm/= idx (wasm/- n 1))
           (wasm/return (hamt/hm_assoc_off coll k val)))
         (wasm/set! child (hamt/hm_get_off coll k))
         (wasm/when (eve/eve_is_nil child) (wasm/set! child (hamt/hm_create)))
         (wasm/return (hamt/hm_assoc_off coll k
                     (runtime_assoc_in_h child path (wasm/+ idx 1) val)))
         (wasm/unreachable)))

     (wasm/defn runtime_assoc_in {:export true :return :i32}
         [coll :- :i32 path :- :i32 val :- :i32]
       (wasm/return (runtime_assoc_in_h coll path 0 val))
       (wasm/unreachable))

     (wasm/defn- runtime_update_in_h {:return :i32}
         [coll :- :i32 path :- :i32 idx :- :i32 f_off :- :i32]
       (wasm/let [n     :- :i32 (vec/vec_count path)
               k     :- :i32 (vec/vec_nth_off path idx)
               child :- :i32 0]
         (wasm/when (wasm/= idx (wasm/- n 1))
           (wasm/return (hamt/hm_assoc_off coll k
                       (runtime_apply f_off (hamt/hm_get_off coll k)))))
         (wasm/set! child (hamt/hm_get_off coll k))
         (wasm/when (eve/eve_is_nil child) (wasm/set! child (hamt/hm_create)))
         (wasm/return (hamt/hm_assoc_off coll k
                     (runtime_update_in_h child path (wasm/+ idx 1) f_off)))
         (wasm/unreachable)))

     (wasm/defn runtime_update_in {:export true :return :i32}
         [coll :- :i32 path :- :i32 f_off :- :i32]
       (wasm/return (runtime_update_in_h coll path 0 f_off))
       (wasm/unreachable))

     ;; ── runtime_update — `update` ──
     ;;
     ;;   runtime_update(map_off, key_off, f_closure_off) → new_map_off
     ;;
     ;; (update m k f) = (assoc m k (f (get m k))). Map-only:
     ;; read the current value via hm_get_off (a NIL block on a miss — so
     ;; `f` sees nil for an absent key, matching Clojure), apply the unary
     ;; closure to it (runtime_apply — forward ref, resolved by the
     ;; fn-sig pre-pass), and assoc the result back. Non-map tag → trap,
     ;; same posture as runtime_assoc.
     (wasm/defn runtime_update {:export true :return :i32}
         [map_off :- :i32 key_off :- :i32 f_closure_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag map_off)]
         (wasm/when (wasm/= tag 0xED)
           (wasm/let [cur :- :i32 (hamt/hm_get_off map_off key_off)
                   nv  :- :i32 (runtime_apply f_closure_off cur)]
             (wasm/return (hamt/hm_assoc_off map_off key_off nv))))
         (wasm/unreachable)))

     ;; ── runtime_into — `into` (vector ← vector) ──
     ;;
     ;;   runtime_into(to_off, from_off) → new_coll_off
     ;;
     ;; (into to from) conj's every element of `from` onto `to`. This op
     ;; covers the vector←vector shape (both T_VEC): walk `from` by index
     ;; (vec_count + vec_nth_off) and tail-append each onto an accumulator
     ;; that starts at `to` (vec_conj_off). Map/list sources need HAMT/seq
     ;; iteration and are not handled here;
     ;; a non-(vec,vec) shape traps rather than silently returning `to`.
     (wasm/defn runtime_into {:export true :return :i32}
         [to_off :- :i32 from_off :- :i32]
       (wasm/let [to_tag   :- :i32 (eve/read_block_type_tag to_off)
               from_tag :- :i32 (eve/read_block_type_tag from_off)
               n        :- :i32 0
               i        :- :i32 0
               acc      :- :i32 to_off]
         (wasm/when (wasm/= to_tag 0x12)
           (wasm/when (wasm/= from_tag 0x12)
             (wasm/set! n (vec/vec_count from_off))
             (wasm/block done
               (wasm/loop step
                 (wasm/br-if done (wasm/>= i n))
                 (wasm/set! acc (vec/vec_conj_off acc (vec/vec_nth_off from_off i)))
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br step)))
             (wasm/return acc)))
         (wasm/unreachable)))

     ;; ============================================================
     ;; runtime_contains_p + runtime_peek.
     ;;
     ;; The non-closure reader ops over the offset-returning readers.
     ;; contains? rides hm_contains_key_off (KEY-based presence, so a key
     ;; stored with a nil value is contains?-true — see the note in its
     ;; body). peek reads the top element: vec_nth_off(count-1) for a
     ;; VEC, list_first_off for a LIST. Both keep the VOID-tail WAT-text
     ;; fixpoint convention runtime_add documents.
     ;;
     ;; ============================================================

     ;; ── runtime_contains_p — `contains?` ──
     ;;
     ;;   runtime_contains_p(coll_off, key_off) → BOOL block.
     ;;
     ;;   coll_off : slab offset of a T_MAP root block.
     ;;   key_off  : slab offset of the INT32 key value block.
     ;;   result   : a freshly-allocated BOOL block — BOOL_TRUE iff the key
     ;;              is present, else BOOL_FALSE; or an alloc_block sentinel.
     ;;
     ;; KEY-BASED PRESENCE. For a T_MAP, hamt's hm_contains_key_off
     ;; returns hm_get's `found` flag: 1 if the key is in the map — even
     ;; when its stored VALUE is nil — else 0. So a present key with a
     ;; nil value is `contains?`-true and an absent key is false, exactly
     ;; Clojure's distinction. (Comparing hm_get_off's result against the
     ;; NIL block instead would conflate those two cases.) The BOOL is
     ;; stamped via eve_bool_cid with the found flag as predicate — the
     ;; comparison shape — so no scratch / string staging (Invariant A).
     ;;
     ;; T_VEC / index `contains?` (a vector membership-by-INDEX test) is
     ;; not handled: it needs a bounds check `(< idx (vec_count coll))` against
     ;; an INT32 index key, a different shape than the map key lookup.
     ;; Any non-map tag
     ;; here yields BOOL_FALSE (an absent membership), consistent with
     ;; contains? on an unsupported collection being "not contained".
     (wasm/defn runtime_contains_p {:export true :return :i32}
         [coll_off :- :i32 key_off :- :i32]
       (wasm/let [tag    :- :i32 (eve/read_block_type_tag coll_off)
               found  :- :i32 0
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         ;; KEY-based presence (the hm_get `found` flag), not value-based:
         ;; a key present with a stored nil value is `contains?`-true, and
         ;; hm_contains_key_off frees its own scratch, so no leaky host
         ;; full-key-scan disambiguation is needed.
         (wasm/when (wasm/= tag 0xED)
           (wasm/set! found (hamt/hm_contains_key_off coll_off key_off)))
         (eve/eve_bool_cid found result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── runtime_peek — `peek` ──
     ;;
     ;;   runtime_peek(coll_off) → elt_off | NIL_off
     ;;
     ;;   coll_off : slab offset of a VEC or LIST block.
     ;;   result   : the "top" element's value-block slab offset, or the NIL
     ;;              value block the per-kind reader yields when empty.
     ;;
     ;; peek = "top of the collection": for a VECTOR that's the LAST element
     ;; (vec_nth_off at count-1), for a LIST that's the HEAD (list_first_off,
     ;; = runtime_first's list arm). Polymorphic dispatch in the count-style
     ;; read_block_type_tag + single-stmt `wasm/when` shape (same as
     ;; runtime_first):
     ;;   - T_VEC (0x12)  → vec_nth_off(coll, (vec_count coll) - 1). On an
     ;;     EMPTY vector count is 0 so the index is -1 → out of bounds →
     ;;     vec_nth_off mints NIL (peek of empty = nil, Clojure semantics).
     ;;   - T_LIST (0x13) → list_first_off(coll) — the head (NIL on empty).
     ;;   - otherwise     → trap (no offset-returning "top" for a MAP under
     ;;     the current kernel ABI; matches runtime_first/runtime_conj's
     ;;     trap posture rather than inventing a wrong answer).
     ;; VOID-tail convention — single-stmt `wasm/when` arms → terminal
     ;; (wasm/unreachable), so the WAT-text fixpoint holds.
     (wasm/defn runtime_peek {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)]
         (wasm/when (wasm/= tag 0x12)
           (wasm/return (vec/vec_nth_off coll_off (wasm/- (vec/vec_count coll_off) 1))))
         (wasm/when (wasm/= tag 0x13) (wasm/return (list/list_first_off coll_off)))
         (wasm/unreachable)))

     ;; ============================================================
     ;; Sequence construction:
     ;; cons / seq / next / list. LIST-backed sequences.
     ;;
     ;; All four reuse existing list.vs exports — NO new kernel
     ;; ABI. The substrate is the persistent linked list (list.vs):
     ;; list_create() seeds an empty T_LIST root, list_conj_off head-
     ;; prepends a value block (= Clojure `cons`/list-`conj`), list_rest
     ;; drops the head, list_count/list_first_off read.
     ;;
     ;; SEQ-OF-VECTOR representation: a vector has no native seq view
     ;; under the current kernel ABI (no subvec / chunked-seq block), so
     ;; cons/seq/next over a VEC materialize a FRESHLY-BUILT LIST holding
     ;; the vector's elements in source order. The vec→list walk is the
     ;; shared private helper rt_vec_to_list: fold list_conj_off from the
     ;; TAIL backward (i = count-1 .. 0) so each head-prepend rebuilds
     ;; source order (prepending e_{n-1}, then e_{n-2}, … ends with e_0
     ;; at the head). This is eager (not lazy) — see the caveat below.
     ;;
     ;; NIL representation: a freshly-allocated class-2 (16-B) NIL value
     ;; block stamped via eve_nil_cid — byte-identical to runtime_get's
     ;; miss block (eve_is_nil reads true on it). seq/next return it for
     ;; the empty case.
     ;;
     ;; VOID-tail convention throughout (let bindings → void sentinels →
     ;; explicit (wasm/return …) → terminal (wasm/unreachable)).
     ;; ============================================================

     ;; rt_vec_to_list — build a fresh T_LIST holding vec_off's elements
     ;; in source order. Private helper shared by cons/seq/next's VEC
     ;; arms. Folds list_conj_off from the tail backward so the head ends
     ;; up as element 0. Propagates a negative alloc sentinel from
     ;; list_create straight out.
     (wasm/defn- rt_vec_to_list {:return :i32} [vec_off :- :i32]
       (wasm/let [cnt :- :i32 (vec/vec_count vec_off)
               i   :- :i32 0
               acc :- :i32 (list/list_create)]
         (wasm/when (wasm/< acc 0) (wasm/return acc))
         (wasm/set! i (wasm/- cnt 1))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/< i 0))
             (wasm/set! acc (list/list_conj_off acc (vec/vec_nth_off vec_off i)))
             (wasm/set! i (wasm/- i 1))
             (wasm/br step)))
         (wasm/return acc)
         (wasm/unreachable)))

     ;; rt_nil — mint a fresh NIL value block (class 2, 16 B), stamped via
     ;; eve_nil_cid. The empty-seq / no-next result.
     (wasm/defn- rt_nil {:return :i32} []
       (wasm/let [nil_block :- :i32 (alloc/alloc_block 2)]
         (wasm/when (wasm/< nil_block 0) (wasm/return nil_block))
         (eve/eve_nil_cid nil_block)
         (wasm/return nil_block)
         (wasm/unreachable)))

     ;; ── runtime_cons — `(cons x coll)` ──
     ;;
     ;;   runtime_cons(x_off, coll_off) → list_off
     ;;
     ;;   x_off    : slab offset of the value block to prepend.
     ;;   coll_off : slab offset of a VEC, LIST, or NIL/other block.
     ;;   result   : a T_LIST whose head is x, tail is coll's elements in
     ;;              order.
     ;;
     ;; - T_LIST (0x13): list_conj_off(coll, x) — head-prepend onto the
     ;;   existing list (persistent; coll is unchanged).
     ;; - T_VEC  (0x12): build a list of coll's elements in order
     ;;   (rt_vec_to_list), then head-prepend x.
     ;; - otherwise (NIL/empty/scalar): a single-element list (x). Matches
     ;;   Clojure `(cons x nil)` → `(x)`.
     (wasm/defn runtime_cons {:export true :return :i32} [x_off :- :i32 coll_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)
               base :- :i32 0]
         (wasm/when (wasm/= tag 0x13) (wasm/return (list/list_conj_off coll_off x_off)))
         (wasm/when (wasm/= tag 0x12)
           (wasm/set! base (rt_vec_to_list coll_off))
           (wasm/when (wasm/< base 0) (wasm/return base))
           (wasm/return (list/list_conj_off base x_off)))
         ;; NIL / empty / other → single-element list (x).
         (wasm/set! base (list/list_create))
         (wasm/when (wasm/< base 0) (wasm/return base))
         (wasm/return (list/list_conj_off base x_off))
         (wasm/unreachable)))

     ;; ── runtime_seq — `(seq coll)` ──
     ;;
     ;;   runtime_seq(coll_off) → seq_off | NIL_off
     ;;
     ;; - T_LIST (0x13): non-empty → the list itself; empty → NIL.
     ;; - T_VEC  (0x12): non-empty → a fresh list of its elements in order
     ;;   (rt_vec_to_list); empty → NIL.
     ;; - otherwise → NIL (seq of nil/non-seqable is nil here).
     ;;
     ;; Returns NIL (not an empty collection) on an empty input — Clojure
     ;; `(seq [])` → nil. Probe via eve_is_nil / count 0.
     ;; rt_map_to_entry_list — build a T_LIST of [k v] entry vectors for a map,
     ;; in hm_keys order. Mirrors rt_vec_to_list's reverse-fold (list_conj_off
     ;; prepends, so folding from the tail preserves key order). int32-key-scoped
     ;; (hm_get_off). Private helper for runtime_seq's MAP arm (gap 7).
     (wasm/defn- rt_map_to_entry_list {:return :i32} [map_off :- :i32]
       (wasm/let [ks  :- :i32 (hamt/hm_keys map_off)
               n   :- :i32 (vec/vec_count ks)
               i   :- :i32 0
               acc :- :i32 (list/list_create)]
         (wasm/when (wasm/< acc 0) (wasm/return acc))
         (wasm/set! i (wasm/- n 1))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/< i 0))
             (wasm/let [k :- :i32 (vec/vec_nth_off ks i)
                     v :- :i32 (hamt/hm_get_off map_off k)
                     e :- :i32 (vec/vec_create)]
               (wasm/set! e (vec/vec_conj_off e k))
               (wasm/set! e (vec/vec_conj_off e v))
               (wasm/set! acc (list/list_conj_off acc e)))
             (wasm/set! i (wasm/- i 1))
             (wasm/br step)))
         (wasm/return acc)
         (wasm/unreachable)))

     ;; MAP arm — `(seq m)` = a T_LIST of [k v] entry vectors (int32-key-scoped;
     ;; unspecified order per Clojure); empty map → NIL. Any other tag returns
     ;; NIL; there is no SET arm (KERNEL-GAP).
     (wasm/defn runtime_seq {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)]
         (wasm/when (wasm/= tag 0x13)
           (wasm/when (wasm/= (list/list_count coll_off) 0) (wasm/return (rt_nil)))
           (wasm/return coll_off))
         (wasm/when (wasm/= tag 0x12)
           (wasm/when (wasm/= (vec/vec_count coll_off) 0) (wasm/return (rt_nil)))
           (wasm/return (rt_vec_to_list coll_off)))
         (wasm/when (wasm/= tag 0xED)
           (wasm/when (wasm/= (hamt/hm_count coll_off) 0) (wasm/return (rt_nil)))
           (wasm/return (rt_map_to_entry_list coll_off)))
         (wasm/return (rt_nil))
         (wasm/unreachable)))

     ;; ── runtime_next — `(next coll)` ──
     ;;
     ;;   runtime_next(coll_off) → seq_off | NIL_off
     ;;
     ;; `next` = `(seq (rest coll))`: like rest, but NIL when the rest is
     ;; empty (original count ≤ 1). Normalize the input to a LIST seq
     ;; (T_VEC → rt_vec_to_list; T_LIST → itself), then: count ≤ 1 → NIL;
     ;; else list_rest of the seq. The list_rest result is itself a seq
     ;; (a T_LIST); when the original count is exactly 2 the rest is a
     ;; 1-element list, which is correct (next of `(1 2)` → `(2)`).
     (wasm/defn runtime_next {:export true :return :i32} [coll_off :- :i32]
       (wasm/let [tag :- :i32 (eve/read_block_type_tag coll_off)
               lst :- :i32 0]
         (wasm/when (wasm/= tag 0x13) (wasm/set! lst coll_off))
         (wasm/when (wasm/= tag 0x12) (wasm/set! lst (rt_vec_to_list coll_off)))
         ;; Non vec/list (NIL/scalar) → no next.
         (wasm/when (wasm/zero? lst) (wasm/return (rt_nil)))
         (wasm/when (wasm/< lst 0) (wasm/return lst))
         (wasm/when (wasm/<= (list/list_count lst) 1) (wasm/return (rt_nil)))
         (wasm/return (list/list_rest lst))
         (wasm/unreachable)))

     ;; ============================================================
     ;; Strings — the STRING runtime ops over string.wasm (string.vs).
     ;;
     ;; These ops are LEAF-focused: a ROPE's payload is split across child
     ;; ExtCIDs, so rope-aware reads go through string_byte_at instead
     ;; (runtime_str_flat, the byte-wise cursor ops).
     ;;
     ;;   - emitted code lowers `(str a b …)` in a uni/wic frame to r.scf
     ;;     (runtime_str_flat, below).
     ;;
     ;;   - KEYWORD/SYMBOL blocks are "same as STRING_LEAF" with a canonical
     ;;     leading byte — byte-shaped like a leaf — so a faithful keyword?
     ;;     predicate needs a distinct type-CID (or a tagged-leaf
     ;;     discriminator), not a one-line check over the bytes. string.vs
     ;;     mints distinct KEYWORD_CID / SYMBOL_CID, and runtime_keyword_p
     ;;     (below) discriminates on it through string_is_keyword.
     ;;
     ;;   - runtime_count has NO STRING arm: it dispatches on the off-256
     ;;     collection type-tag (read_block_type_tag), but STRING blocks are
     ;;     primitive-style 16-byte-CID blocks with NO off-256 tag, so a
     ;;     STRING arm would force dual-dispatch (CID + tag) into the clean
     ;;     collection reader. `string_length` is already the kernel-level
     ;;     count of a string; exposing it as a runtime op (or folding it
     ;;     into a polymorphic count keyed on string_is_string) is a
     ;;     separate, deliberate change — not bolted onto runtime_count.
     ;;
     ;; The ops below keep the VOID-tail WAT-text fixpoint convention
     ;; runtime_add documents (explicit `(wasm/return …)` then terminal
     ;; `(wasm/unreachable)`).
     ;;
     ;; ============================================================

     ;; ── runtime_str_flat (the strConcat3 rope→leaf boundary; ROPE-TOTAL) ──
     ;;
     ;;   runtime_str_flat(a_off, b_off) → new STRING_LEAF off | negative alloc sentinel
     ;;
     ;;   a_off / b_off : slab offsets of STRING blocks — a STRING_LEAF
     ;;                   (contiguous payload at string_bytes_off, length at
     ;;                   STRING_LEN_OFF) OR a STRING_ROPE (total length at
     ;;                   STRING_LEN_OFF too; payload split across leaf
     ;;                   children reached through the left/right ExtCID slots).
     ;;   result        : a fresh STRING_LEAF holding a's bytes followed by
     ;;                   b's bytes (== JS ''+a+b at the byte level; UTF-8
     ;;                   concatenation is byte concatenation), or
     ;;                     -1 / alloc negatives propagated from string_create
     ;;                         (oversize / OOM).
     ;;                   THERE IS NO -2. A ROPE operand is flattened INTO the
     ;;                   result: its bytes are read in order through
     ;;                   string_byte_at (the kernel's tree walk), a LEAF's
     ;;                   through its contiguous payload. Total over every
     ;;                   STRING block; every payload byte of the result is
     ;;                   written (rule 12: no zeroing reliance).
     ;;
     ;; WHY ROPE-TOTAL (measured): answering -2 for a rope operand and relying on
     ;; "the caller falls back to a rope path" fails, because the
     ;; caller that matters is EMITTED code: jit_wasm.vs w5-emit-strfn-concat
     ;; lowers every `(str a b …)` in a uni/wic frame to a bare r.scf call and
     ;; takes the result AS the string. With a -2 answer,
     ;; vs.analyzer/ctor-class-name's `(str sNs "/" name)` met a rope symbol name
     ;; while analyzing jit_wasm.vs hostless, the -2 became `nm`, and
     ;; `(.endsWith nm ".")` walled (the h.c1 arm's string guard declines -2 to a
     ;; host leg that does not exist). A sentinel every emitted caller must
     ;; handle and none does is a contract defect at the producer, so the
     ;; producer produces the leaf.
     ;;
     ;; WHY A LEAF AT ALL: a string_concat output is a STRING_ROPE,
     ;; which leaf-only consumers (vs.kernel-collections from-val — first-i32
     ;; discriminant == typekey-string 0x9b9c9d32 only, a rope's 0xbdbdbea9
     ;; hits the unknown-type throw — and the analyzer's downstream reads)
     ;; cannot decode. Leaf-in ⇒ leaf-out, and rope-in ⇒ leaf-out too, so a
     ;; flat-concat chain stays inside the leaf domain whatever it is fed.
     ;;
     ;; ROPE TEST: first-i32 type discriminant, the same single-word check
     ;; string_is_rope / runtime_type_key / from-val use (STRING_ROPE_CID_LO's
     ;; low word = -1111638359). Leaf-shaped KEYWORD/SYMBOL blocks take the
     ;; contiguous path (their payload is contiguous, same layout) —
     ;; trusted-caller posture, exactly string_length / runtime_subs.
     ;;
     ;; COST: the rope path is one string_byte_at per byte — a tree descent per
     ;; byte, O(n · depth). The operands that reach it are names and paths; a
     ;; leaf-walking string_flatten in string.vs (it does not exist) would be the
     ;; upgrade if a measured caller needs it.
     ;;
     ;; ALLOC: string_create(0, la+lb) — the exact-size-leaf + full-overwrite
     ;; precedent of runtime_json_str_escape (rule 12: every
     ;; payload byte is overwritten by the copy loops; no zeroing reliance).
     ;; Pure reads over `data` + string_byte_at (already imported) + one
     ;; string_create leaf alloc — no new import, hostless-instantiable.
     ;; VOID-tail convention (explicit wasm/return + terminal wasm/unreachable) so the
     ;; WAT-text fixpoint holds.
     (wasm/defn runtime_str_flat {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [la  :- :i32 0
               lb  :- :i32 0
               ab  :- :i32 0
               bb  :- :i32 0
               out :- :i32 0
               ob  :- :i32 0
               i   :- :i32 0]
         (wasm/set! la (string/string_length a_off))
         (wasm/set! lb (string/string_length b_off))
         (wasm/set! out (string/string_create 0 (wasm/+ la lb)))
         (wasm/when (wasm/< out 0) (wasm/return out))
         (wasm/set! ob (string/string_bytes_off out))
         ;; a's bytes → out[0..la): a ROPE through the kernel's tree walk, a LEAF from its payload
         (wasm/if (wasm/= (wasm/i32-load a_off :memory data) -1111638359)
           (wasm/block a_rope_done
             (wasm/loop a_rope_step
               (wasm/br-if a_rope_done (wasm/>= i la))
               (wasm/i32-store8 (wasm/+ ob i) (string/string_byte_at a_off i) :memory data)
               (wasm/set! i (wasm/+ i 1))
               (wasm/br a_rope_step)))
           (wasm/do
             (wasm/set! ab (string/string_bytes_off a_off))
             (wasm/block a_done
               (wasm/loop a_step
                 (wasm/br-if a_done (wasm/>= i la))
                 (wasm/i32-store8 (wasm/+ ob i)
                               (wasm/i32-load8-u (wasm/+ ab i) :memory data)
                               :memory data)
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br a_step)))))
         ;; b's bytes → out[la..la+lb), the same two paths
         (wasm/set! i 0)
         (wasm/if (wasm/= (wasm/i32-load b_off :memory data) -1111638359)
           (wasm/block b_rope_done
             (wasm/loop b_rope_step
               (wasm/br-if b_rope_done (wasm/>= i lb))
               (wasm/i32-store8 (wasm/+ ob (wasm/+ la i)) (string/string_byte_at b_off i) :memory data)
               (wasm/set! i (wasm/+ i 1))
               (wasm/br b_rope_step)))
           (wasm/do
             (wasm/set! bb (string/string_bytes_off b_off))
             (wasm/block b_done
               (wasm/loop b_step
                 (wasm/br-if b_done (wasm/>= i lb))
                 (wasm/i32-store8 (wasm/+ ob (wasm/+ la i))
                               (wasm/i32-load8-u (wasm/+ bb i) :memory data)
                               :memory data)
                 (wasm/set! i (wasm/+ i 1))
                 (wasm/br b_step)))))
         (wasm/return out)
         (wasm/unreachable)))

     ;; ── runtime_subs — `subs` (3-arg) ──
     ;;
     ;;   runtime_subs(str_off, start_off, end_off) → new_string_off
     ;;
     ;; (subs s start end): copy the code units [start:end] of s into a
     ;; fresh STRING_LEAF. start_off / end_off are INT32 value blocks
     ;; (payload at off+16) holding UTF-16 code-unit indices; rt_u16_to_byte
     ;; maps them to byte offsets (see the note on the defn). The host
     ;; dispatcher supplies `end` = (count s) for the 2-arg `(subs s start)`.
     ;; ── rt_u16_to_byte — UTF-16 code-unit index → UTF-8 byte offset ──
     ;; Map a UTF-16 code-unit index to the byte offset (within a leaf's
     ;; contiguous UTF-8 payload) where that code unit begins. Walks the
     ;; UTF-8: each scalar advances the byte cursor by its sequence length
     ;; (1/2/3/4, read from the lead byte) and the code-unit cursor by 1
     ;; (lead < 0xF0 → a BMP scalar, one UTF-16 unit) or 2 (lead ≥ 0xF0 → an
     ;; astral scalar, a surrogate PAIR = two units). This is the byte↔code-
     ;; unit bijection JS string indexing uses; runtime_subs maps its indices
     ;; through it, so it matches JS per-code-unit on ALL input, not just
     ;; all-ASCII input. Clamps: target ≤ 0 → 0; target ≥ code-unit-length →
     ;; len (byte end). A target landing strictly INSIDE a surrogate pair
     ;; resolves to the byte offset just past the astral scalar (the
     ;; enclosing code-point boundary) — UTF-8 cannot carry a lone surrogate,
     ;; so mid-pair indices round to the boundary. Pure reads over `data`; no
     ;; import; the runtime_subs / string-scan contiguous-payload precedent.
     (wasm/defn- rt_u16_to_byte {:return :i32} [bytes :- :i32 len :- :i32 target :- :i32]
       (wasm/let [bi   :- :i32 0
               u    :- :i32 0
               lead :- :i32 0]
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= u target))
             (wasm/br-if done (wasm/>= bi len))
             (wasm/set! lead (wasm/i32-load8-u (wasm/+ bytes bi) :memory data))
             (wasm/if (wasm/< lead 0x80) (wasm/set! bi (wasm/+ bi 1))
               (wasm/if (wasm/< lead 0xE0) (wasm/set! bi (wasm/+ bi 2))
                 (wasm/if (wasm/< lead 0xF0) (wasm/set! bi (wasm/+ bi 3))
                   (wasm/set! bi (wasm/+ bi 4)))))
             (wasm/if (wasm/< lead 0xF0) (wasm/set! u (wasm/+ u 1)) (wasm/set! u (wasm/+ u 2)))
             (wasm/br step)))
         (wasm/return bi)
         (wasm/unreachable)))

     ;; runtime_subs(str, start, end) — CODE-UNIT indexed. start/end are
     ;; UTF-16 code-unit indices with JS `s.substring(start,end)` semantics:
     ;; each is clamped to [0, code-unit-length] (rt_u16_to_byte clamps: a
     ;; negative target stops immediately at byte 0; a past-end target runs to
     ;; the byte end), and if start>end the two swap. Both map to byte offsets
     ;; via rt_u16_to_byte, then the payload is sliced. For ASCII this equals
     ;; byte indexing (1 char = 1 unit = 1 byte); for non-ASCII it also
     ;; matches JS. Leaf-shaped input by construction (toStr mints a
     ;; STRING_LEAF), the string_bytes_off contiguous-payload domain.
     (wasm/defn runtime_subs {:export true :return :i32}
         [str_off :- :i32 start_off :- :i32 end_off :- :i32]
       (wasm/let [bytes :- :i32 (string/string_bytes_off str_off)
               len   :- :i32 (string/string_length str_off)
               sb0   :- :i32 (rt_u16_to_byte bytes len
                               (wasm/i32-load (wasm/+ start_off 16) :memory data))
               eb0   :- :i32 (rt_u16_to_byte bytes len
                               (wasm/i32-load (wasm/+ end_off 16) :memory data))
               sb    :- :i32 (wasm/if (wasm/< sb0 eb0) sb0 eb0)
               eb    :- :i32 (wasm/if (wasm/< sb0 eb0) eb0 sb0)]
         (wasm/return (string/string_create (wasm/+ bytes sb) (wasm/- eb sb)))
         (wasm/unreachable)))

     ;; ── runtime_sym_name / runtime_sym_ns — symbol marker split ──
     ;;
     ;;   runtime_sym_name(str_off) → STRING_LEAF block | NIL block
     ;;   runtime_sym_ns  (str_off) → STRING_LEAF block | NIL block
     ;;
     ;; The reader encodes a SYMBOL as a marker STRING_LEAF
     ;; "\x01<ns>\x00<name>" (SYM_PREFIX 0x01 / SYM_NS_SEP 0x00, the
     ;; reader's sym() / symName() / symNs() encoding). These split it the
     ;; way symName/symNs define — name = bytes after the 0x00 (or after
     ;; the lead 0x01 if there is none); ns = bytes between 0x01 and 0x00, or
     ;; NIL. Non-STRING / un-marked / empty input → NIL (the `typeof !==
     ;; 'string' || s[0] !== SYM_PREFIX → null` guard). Byte-indexed; the
     ;; 0x01 lead and 0x00 separator are single bytes (< 0x80) so the byte
     ;; split equals the JS code-unit split for ALL inputs (the slice
     ;; boundaries align in both unit systems). Pure reads over `data` +
     ;; string_create leaf alloc — no new import, hostless-instantiable, the
     ;; runtime_subs / string-scan precedent. The 0x00 scan uses the proven
     ;; block-done / loop-step shape (rt_byte_index_of). These ground the
     ;; symName/symNs leaves natively (as reader-symbol? is), so
     ;; no host defs are needed for them.
     (wasm/defn runtime_sym_name {:export true :return :i32} [str_off :- :i32]
       (wasm/let [b   :- :i32 (string/string_bytes_off str_off)
               len :- :i32 (string/string_length str_off)
               sep :- :i32 -1
               i   :- :i32 1]
         (wasm/when (wasm/not (string/string_is_string str_off)) (wasm/return (rt_nil)))
         (wasm/when (wasm/< len 2) (wasm/return (rt_nil)))
         (wasm/when (wasm/not (wasm/= (wasm/i32-load8-u b :memory data) 1)) (wasm/return (rt_nil)))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i len))
             (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ b i) :memory data) 0)
               (wasm/set! sep i)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/< sep 0)
           (wasm/return (string/string_create (wasm/+ b 1) (wasm/- len 1))))
         (wasm/return (string/string_create (wasm/+ b (wasm/+ sep 1)) (wasm/- len (wasm/+ sep 1))))
         (wasm/unreachable)))

     (wasm/defn runtime_sym_ns {:export true :return :i32} [str_off :- :i32]
       (wasm/let [b   :- :i32 (string/string_bytes_off str_off)
               len :- :i32 (string/string_length str_off)
               sep :- :i32 -1
               i   :- :i32 1]
         (wasm/when (wasm/not (string/string_is_string str_off)) (wasm/return (rt_nil)))
         (wasm/when (wasm/< len 2) (wasm/return (rt_nil)))
         (wasm/when (wasm/not (wasm/= (wasm/i32-load8-u b :memory data) 1)) (wasm/return (rt_nil)))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i len))
             (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ b i) :memory data) 0)
               (wasm/set! sep i)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/< sep 0) (wasm/return (rt_nil)))
         (wasm/return (string/string_create (wasm/+ b 1) (wasm/- sep 1)))
         (wasm/unreachable)))

     ;; ── runtime_kw_name / runtime_kw_ns (keyword marshal read) ─────────────
     ;;
     ;;   runtime_kw_name(off) → STRING_LEAF block | NIL block
     ;;   runtime_kw_ns  (off) → STRING_LEAF block | NIL block
     ;;
     ;; The KEYWORD-marshal substrate for the slab keyword representation. A
     ;; keyword ({_type:'keyword',name,ns}) is encoded by vs.kernel-collections
     ;; `_keywordCreate` as a flat KEYWORD slab block: raw i32 type-key
     ;; typekey-keyword 0x6b657977 @+0, byte-length @+16, bytes @+24 —
     ;; byte-layout IDENTICAL to a STRING_LEAF (so string_length/string_bytes_off/
     ;; string_create read/write it directly), with the type-key @+0 the sole
     ;; discriminant. Content bytes: bare → just name; namespaced → ns '\x00' name
     ;; (no leading marker — unlike the SYMBOL's 0x01). These split it the way
     ;; vs.kernel-collections `_fromKeyword` does — name = bytes after the 0x00
     ;; (or the whole payload when there is none); ns = bytes before the 0x00,
     ;; or NIL. Non-KEYWORD / handle input → NIL (the type-key @+0 guard,
     ;; mirroring runtime_sym_name's string_is_string + lead-byte guard).
     ;; Byte-indexed; the 0x00 separator is a single byte (< 0x80) so the byte
     ;; split equals the UTF-16 code-unit split for ALL inputs. Pure reads over
     ;; `data` + string_create leaf alloc — no new import, hostless-instantiable,
     ;; the runtime_sym_name / runtime_subs precedent. This is the name/namespace
     ;; read the keyword arms of name/namespace/=/pr-str/intern need on the slab.
     (wasm/defn runtime_kw_name {:export true :return :i32} [off :- :i32]
       (wasm/let [b   :- :i32 (string/string_bytes_off off)
               len :- :i32 (string/string_length off)
               sep :- :i32 -1
               i   :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load off :memory data) 0x6b657977) (wasm/return (rt_nil)))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i len))
             (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ b i) :memory data) 0)
               (wasm/set! sep i)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/< sep 0)
           (wasm/return (string/string_create b len)))
         (wasm/return (string/string_create (wasm/+ b (wasm/+ sep 1)) (wasm/- len (wasm/+ sep 1))))
         (wasm/unreachable)))

     (wasm/defn runtime_kw_ns {:export true :return :i32} [off :- :i32]
       (wasm/let [b   :- :i32 (string/string_bytes_off off)
               len :- :i32 (string/string_length off)
               sep :- :i32 -1
               i   :- :i32 0]
         (wasm/when (wasm/not= (wasm/i32-load off :memory data) 0x6b657977) (wasm/return (rt_nil)))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i len))
             (wasm/when (wasm/= (wasm/i32-load8-u (wasm/+ b i) :memory data) 0)
               (wasm/set! sep i)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/< sep 0) (wasm/return (rt_nil)))
         (wasm/return (string/string_create b sep))
         (wasm/unreachable)))

     ;; ── runtime_unintern (intern reverse registry) ───────────────────────
     ;;
     ;;   runtime_unintern(id_off) → STRING block | NIL block
     ;;
     ;;   id_off : an INT32 value block (the symbol intern id; payload @+16).
     ;;   result : the STRING block holding the symbol NAME for that id, or a
     ;;            fresh NIL block when the id is unknown / out of range.
     ;;
     ;; Grounds the unintern / jit-unintern host leaves: the reverse lookup
     ;; is a NATIVE on-slab read — no host `unintern()` call.
     ;; The reverse table is a slab-resident TWO-LEVEL PAGE TABLE whose TOP-table
     ;; ABSOLUTE offset lives at a fixed slab-header slot (abs 256, in alloc.vs's
     ;; reserved 64-KB header band; eve_constants.vs INTERN_REV_DIR_HDR_OFF).
     ;; Two levels (vs a flat array) keep EVERY block ≤ class 14 (10240 B) — a flat
     ;; id-indexed array crosses into the class-15 coalescing allocator past ~2560
     ;; ids, which the host alloc path doesn't serve; the page table also never
     ;; reallocs (stable pointers — better cross-thread, CLAUDE.md rule 11/12):
     ;;     TOP   : 2048 i32 slots (8192 B) — slot p = page-block off for ids
     ;;             [p*1024 .. p*1024+1023], or 0 (page not yet allocated)
     ;;     PAGE  : 1024 i32 slots (4096 B) — slot (id&1023) = the symbol-name
     ;;             STRING block off for `id`, or 0 (absent)
     ;;   id → pidx = id>>10 (top slot), slot = id&1023 (page slot). Covers ids
     ;;   0 .. 2_097_151 (2048*1024); a higher id → rt_nil (graceful, value-safe).
     ;; Writer: the host intern layer (lazy page alloc + current-table flush +
     ;; per-id write), not this module.
     ;; The header slot holds 0 until the top table is first allocated → rt_nil;
     ;; the call site `(or (vs-lookup-string id) (vs-unintern id) "")` then falls
     ;; through, value-identical to `unintern(id) || null`. Pure i32 reads over
     ;; `data` (the shared kernel SAB) — Invariant A holds (no scratch, slab in /
     ;; slab-offset out), NO kernel import, hostless-readable. (wasm/+ 256 0) is the
     ;; abs header-slot address as a (wasm/+ …) expr (the alloc.vs set_cur_page shape).
     (wasm/defn runtime_unintern {:export true :return :i32} [id_off :- :i32]
       (wasm/let [id   :- :i32 (wasm/i32-load (wasm/+ id_off 16) :memory data)
               top  :- :i32 (wasm/i32-load (wasm/+ 256 0) :memory data)
               pidx :- :i32 0
               page :- :i32 0
               off  :- :i32 0]
         (wasm/when (wasm/= top 0) (wasm/return (rt_nil)))
         (wasm/when (wasm/< id 0) (wasm/return (rt_nil)))
         (wasm/set! pidx (wasm/shr-u id 10))
         (wasm/when (wasm/>= pidx 2048) (wasm/return (rt_nil)))
         (wasm/set! page (wasm/i32-load (wasm/+ top (wasm/* pidx 4)) :memory data))
         (wasm/when (wasm/= page 0) (wasm/return (rt_nil)))
         (wasm/set! off (wasm/i32-load (wasm/+ page (wasm/* (wasm/bit-and id 1023) 4)) :memory data))
         (wasm/when (wasm/= off 0) (wasm/return (rt_nil)))
         (wasm/return off)
         (wasm/unreachable)))

     ;; ── runtime_keyword — `keyword` ──
     ;;
     ;;   runtime_keyword(str_off) → kw_off
     ;;
     ;;   str_off : slab offset of a STRING_LEAF holding the keyword name.
     ;;   result  : a fresh KEYWORD block (STRING_LEAF shape, KEYWORD_CID,
     ;;             canonical leading ":" + name bytes), or the propagated
     ;;             kernel negative sentinel.
     ;;
     ;; Pure delegation to string_to_keyword (which allocs the block,
     ;; stamps the CID + length, writes the lead byte, copies the name).
     ;; Tail-call shape: single `(wasm/return …)` then `(wasm/unreachable)`,
     ;; so the WAT-text fixpoint holds.
     (wasm/defn runtime_keyword {:export true :return :i32} [str_off :- :i32]
       (wasm/return (string/string_to_keyword str_off))
       (wasm/unreachable))

     ;; ── runtime_name — `name` ──
     ;;
     ;;   runtime_name(x_off) → str_off
     ;;
     ;;   x_off  : slab offset of a KEYWORD, SYMBOL, or STRING_LEAF block.
     ;;   result : a fresh STRING_LEAF holding the name — the canonical
     ;;            leading byte stripped for a keyword/symbol, the whole
     ;;            payload for a plain string (Clojure `(name "foo")` →
     ;;            "foo"). Delegates to the kernel keyword_to_name, which
     ;;            does the CID dispatch + leaf build.
     (wasm/defn runtime_name {:export true :return :i32} [x_off :- :i32]
       (wasm/return (string/keyword_to_name x_off))
       (wasm/unreachable))

     ;; ── runtime_keyword_p — `keyword?` ──
     ;;
     ;; string.vs ships distinct KEYWORD_CID / SYMBOL_CID,
     ;; so the predicate is the comparison "returns a BOOL block"
     ;; variant — alloc a class-3 block, stamp it via eve_bool_cid with
     ;; the kernel discriminant string_is_keyword.
     ;; VOID-tail convention (void sentinel `wasm/when` → void eve_bool_cid →
     ;; `(wasm/return result)` → `(wasm/unreachable)`).
     (wasm/defn runtime_keyword_p {:export true :return :i32} [x_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (string/string_is_keyword x_off) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ============================================================
     ;; String-scan primitives
     ;;
     ;; The index-of / char-scan / substring-search family: index-of /
     ;; last-index-of / starts-with / ends-with / includes / split /
     ;; namespace. These live HERE (runtime.vs, the fast runtime-only
     ;; build) rather than string.vs (the slower full kernel build):
     ;; string.vs already exports the complete byte surface they need
     ;; — string_bytes_off / string_length / string_create — so the
     ;; scans are pure reads over `data` plus leaf allocation, exactly
     ;; runtime_subs's precedent. No new kernel import, no new host
     ;; import (FULL-WASM directive: hostless-instantiable).
     ;;
     ;;CONTIGUOUS-BYTES DOMAIN: string_bytes_off is only meaningful
     ;; for leaf-SHAPED blocks (STRING_LEAF / KEYWORD / SYMBOL — a
     ;; ROPE's payload is split across child ExtCIDs). Every routed
     ;; call sites' input arrives via the host marshaler's toStr /
     ;; to-val, which ALWAYS mints a fresh STRING_LEAF, so the routed
     ;; domain is leaf-only by construction (same trusted-caller
     ;; posture as string_length / runtime_subs).
     ;;
     ;;PARITY FENCE: the scans index and compare BYTES; host string ops
     ;; index UTF-16 code units. The two agree exactly on all-ASCII
     ;; input, so the host wrappers route ONLY all-ASCII strings here —
     ;; everything else falls back to the host leg. Flag-on therefore
     ;; equals flag-off on the routed domain. (runtime_subs needs no
     ;; such fence: it maps code-unit indices to bytes through
     ;; rt_u16_to_byte.)
     ;;
     ;; REGEX SEAM (Pike-VM regex engine — NOT here): the regex engine
     ;; is a STANDALONE module (regex_module.vs → regex.wasm, the
     ;; field_bn254_module.vs precedent) with its own re_compile /
     ;; re_exec exports; it consumes the same string_bytes_off /
     ;; string_length byte surface these scans use. `split`-on-regex
     ;; and the re-* ops route there. A regex arm in the host wrapper sits
     ;; next to the literal arm; nothing in this section depends on the
     ;; engine.
     ;;
     ;; All bodies keep the VOID-tail WAT-text fixpoint convention
     ;; (explicit `(wasm/return …)` then terminal `(wasm/unreachable)`), and
     ;; the proven loop shape (`wasm/block done` / `wasm/loop step` with a
     ;; leading `wasm/br-if done` and a trailing `(wasm/br step)`).
     ;; ============================================================

     ;; rt_bytes_eq — 1 iff the `len` bytes at a_off equal those at
     ;; b_off. len 0 → 1 (empty prefix matches anywhere). The byte
     ;; comparator under every scan below (runtime_some's early-exit
     ;; loop shape).
     (wasm/defn- rt_bytes_eq {:return :i32}
         [a_off :- :i32 b_off :- :i32 len :- :i32]
       (wasm/let [i :- :i32 0
               r :- :i32 1]
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i len))
             (wasm/when (wasm/not (wasm/= (wasm/i32-load8-u (wasm/+ a_off i) :memory data)
                                 (wasm/i32-load8-u (wasm/+ b_off i) :memory data)))
               (wasm/set! r 0)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/return r)
         (wasm/unreachable)))

     ;; rt_byte_index_of — first byte index >= `from` where the
     ;; `ndl_len` bytes at ndl_b occur inside the `hay_len` bytes at
     ;; hay_b, or -1. RAW i32 in/out (a private scan, not a runtime
     ;; export). Empty needle: JS-indexOf parity — min(from, hay_len).
     ;; Naive O(n·m) scan; smarter search machinery belongs to the
     ;; regex engine (regex_module.vs).
     (wasm/defn- rt_byte_index_of {:return :i32}
         [hay_b :- :i32 hay_len :- :i32 ndl_b :- :i32 ndl_len :- :i32
          from :- :i32]
       (wasm/let [last_start :- :i32 (wasm/- hay_len ndl_len)
               i :- :i32 from
               r :- :i32 -1]
         (wasm/when (wasm/= ndl_len 0)
           (wasm/when (wasm/> i hay_len) (wasm/set! i hay_len))
           (wasm/return i))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/> i last_start))
             (wasm/when (rt_bytes_eq (wasm/+ hay_b i) ndl_b ndl_len)
               (wasm/set! r i)
               (wasm/br done))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/return r)
         (wasm/unreachable)))

     ;; ── runtime_starts_with_p — `(clojure.string/starts-with? s p)` ──
     ;; BOOL block: BOOL_TRUE iff s's first p_len bytes equal p's. The
     ;; comparison-op "returns a BOOL block" shape (runtime_lt).
     (wasm/defn runtime_starts_with_p {:export true :return :i32}
         [s_off :- :i32 prefix_off :- :i32]
       (wasm/let [s_len  :- :i32 (string/string_length s_off)
               p_len  :- :i32 (string/string_length prefix_off)
               ok     :- :i32 0
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/when (wasm/<= p_len s_len)
           (wasm/set! ok (rt_bytes_eq (string/string_bytes_off s_off)
                                   (string/string_bytes_off prefix_off)
                                   p_len)))
         (eve/eve_bool_cid ok result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── runtime_ends_with_p — `(clojure.string/ends-with? s x)` ──
     ;; BOOL block: BOOL_TRUE iff s's last x_len bytes equal x's. A
     ;; suffix byte-compare needs no scan: one rt_bytes_eq at the
     ;; tail offset.
     (wasm/defn runtime_ends_with_p {:export true :return :i32}
         [s_off :- :i32 suffix_off :- :i32]
       (wasm/let [s_len  :- :i32 (string/string_length s_off)
               x_len  :- :i32 (string/string_length suffix_off)
               ok     :- :i32 0
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/when (wasm/<= x_len s_len)
           (wasm/set! ok (rt_bytes_eq (wasm/+ (string/string_bytes_off s_off)
                                        (wasm/- s_len x_len))
                                   (string/string_bytes_off suffix_off)
                                   x_len)))
         (eve/eve_bool_cid ok result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── runtime_includes_p — `(clojure.string/includes? s sub)` ──
     ;; BOOL block over the index-of scan: BOOL_TRUE iff sub occurs
     ;; anywhere in s (scan from 0, found = idx >= 0).
     (wasm/defn runtime_includes_p {:export true :return :i32}
         [s_off :- :i32 sub_off :- :i32]
       (wasm/let [idx :- :i32 (rt_byte_index_of
                             (string/string_bytes_off s_off)
                             (string/string_length s_off)
                             (string/string_bytes_off sub_off)
                             (string/string_length sub_off)
                             0)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/>= idx 0) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── runtime_json_str_escape — JSON.stringify of a STRING ──
     ;;
     ;;   runtime_json_str_escape(str_off) → new STRING_LEAF off
     ;;
     ;; == JS `JSON.stringify(s)` for a STRING s: surround with double-quotes and
     ;; escape `"` `\` and the C0 controls (`\b \t \n \f \r`, else `\u00XX`); every
     ;; other byte (incl. UTF-8 continuation bytes ≥ 0x80) passes through verbatim —
     ;; exactly JS's default (non-ASCII is NOT \u-escaped). Grounds json-stringify /
     ;; jit-json-stringify, whose self-hosted callers all pass STRINGS (JS-literal
     ;; escaping + the source-map string). Byte-indexed; the escaped forms are all
     ;; single bytes (< 0x80) so the byte walk equals JS's code-unit walk for ALL
     ;; inputs. Two passes (count, then write): pass-1 sizes the output so
     ;; string_create allocates EXACTLY the live length (rule 12: every output byte
     ;; is then overwritten — no zeroing reliance, the string_create(0,n)+full-write
     ;; precedent). Pure reads over `data` + one string_create
     ;; leaf alloc — no new import, hostless-instantiable.
     (wasm/defn runtime_json_str_escape {:export true :return :i32} [str_off :- :i32]
       (wasm/let [mb    :- :i32 (string/string_bytes_off str_off)
               ml    :- :i32 (string/string_length str_off)
               total :- :i32 2                      ;; the two surrounding quotes
               i     :- :i32 0
               b     :- :i32 0
               out   :- :i32 0
               ob    :- :i32 0
               o     :- :i32 0
               hi    :- :i32 0
               lo    :- :i32 0]
         ;; ── pass 1: size the output ──
         (wasm/block c_done
           (wasm/loop c_step
             (wasm/br-if c_done (wasm/>= i ml))
             (wasm/set! b (wasm/i32-load8-u (wasm/+ mb i) :memory data))
             (wasm/if (wasm/or (wasm/= b 34) (wasm/= b 92))
               (wasm/set! total (wasm/+ total 2))                 ;; \" or \\
               (wasm/if (wasm/or (wasm/or (wasm/= b 8) (wasm/= b 9))
                           (wasm/or (wasm/= b 10) (wasm/or (wasm/= b 12) (wasm/= b 13))))
                 (wasm/set! total (wasm/+ total 2))               ;; \b \t \n \f \r
                 (wasm/if (wasm/< b 32)
                   (wasm/set! total (wasm/+ total 6))             ;; \u00XX
                   (wasm/set! total (wasm/+ total 1)))))          ;; verbatim
             (wasm/set! i (wasm/+ i 1))
             (wasm/br c_step)))
         ;; ── allocate the exact-size leaf ──
         (wasm/set! out (string/string_create 0 total))
         (wasm/when (wasm/< out 0) (wasm/return out))
         (wasm/set! ob (string/string_bytes_off out))
         ;; ── pass 2: write (opening quote, escaped bytes, closing quote) ──
         (wasm/i32-store8 ob 34 :memory data)
         (wasm/set! o 1)
         (wasm/set! i 0)
         (wasm/block w_done
           (wasm/loop w_step
             (wasm/br-if w_done (wasm/>= i ml))
             (wasm/set! b (wasm/i32-load8-u (wasm/+ mb i) :memory data))
             (wasm/if (wasm/or (wasm/= b 34) (wasm/= b 92))
               (wasm/do                                         ;; \" or \\ → backslash + the char
                 (wasm/i32-store8 (wasm/+ ob o) 92 :memory data)
                 (wasm/i32-store8 (wasm/+ ob (wasm/+ o 1)) b :memory data)
                 (wasm/set! o (wasm/+ o 2)))
               (wasm/if (wasm/or (wasm/or (wasm/= b 8) (wasm/= b 9))
                           (wasm/or (wasm/= b 10) (wasm/or (wasm/= b 12) (wasm/= b 13))))
                 (wasm/do                                       ;; named C0 escape: backslash + letter
                   (wasm/i32-store8 (wasm/+ ob o) 92 :memory data)
                   (wasm/i32-store8 (wasm/+ ob (wasm/+ o 1))
                     (wasm/if (wasm/= b 8) 98                      ;; \b
                       (wasm/if (wasm/= b 9) 116                   ;; \t
                         (wasm/if (wasm/= b 10) 110                ;; \n
                           (wasm/if (wasm/= b 12) 102 114))))      ;; \f : \r
                     :memory data)
                   (wasm/set! o (wasm/+ o 2)))
                 (wasm/if (wasm/< b 32)
                   (wasm/do                                     ;; \u00XX (b < 0x20, hi nibble 0/1)
                     (wasm/i32-store8 (wasm/+ ob o) 92 :memory data)
                     (wasm/i32-store8 (wasm/+ ob (wasm/+ o 1)) 117 :memory data)   ;; u
                     (wasm/i32-store8 (wasm/+ ob (wasm/+ o 2)) 48 :memory data)    ;; 0
                     (wasm/i32-store8 (wasm/+ ob (wasm/+ o 3)) 48 :memory data)    ;; 0
                     (wasm/set! hi (wasm/shr-u b 4))
                     (wasm/set! lo (wasm/bit-and b 15))
                     (wasm/i32-store8 (wasm/+ ob (wasm/+ o 4))
                       (wasm/+ 48 (wasm/+ hi (wasm/bit-and (wasm/shr (wasm/- 9 hi) 31) 39))) :memory data)
                     (wasm/i32-store8 (wasm/+ ob (wasm/+ o 5))
                       (wasm/+ 48 (wasm/+ lo (wasm/bit-and (wasm/shr (wasm/- 9 lo) 31) 39))) :memory data)
                     (wasm/set! o (wasm/+ o 6)))
                   (wasm/do                                     ;; verbatim byte
                     (wasm/i32-store8 (wasm/+ ob o) b :memory data)
                     (wasm/set! o (wasm/+ o 1))))))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br w_step)))
         (wasm/i32-store8 (wasm/+ ob o) 34 :memory data)           ;; closing quote
         (wasm/return out)
         (wasm/unreachable)))

     ;; ── runtime_munge_method — `munge-method` ──
     ;;
     ;;   runtime_munge_method(s_off) → STRING_LEAF block
     ;;
     ;; Grounds runtime['munge-method'] (_mungeMethodRaw):
     ;; name.replace(/-/g,'_').replace(/\?$/,'_QMARK_')
     ;;                          .replace(/!$/,'_BANG_'). i.e. EVERY '-'(45) → '_'(95),
     ;; and a SINGLE TRAILING '?'(63) → "_QMARK_" (1→7) XOR trailing '!'(33) →
     ;; "_BANG_" (1→6). The '-'→'_' pass cannot mint a new trailing '?'/'!', so
     ;; examining the ORIGINAL last byte is equivalent to the JS regexes' order.
     ;; Pure char-class rewrite over the contiguous leaf bytes — no host coercion
     ;; (toStr / jsonStringify are separate). ASCII/identifier
     ;; domain (the C1/C2 contiguous-leaf fence; to-val mints a fresh STRING_LEAF,
     ;; same trusted-caller posture as runtime_subs / the string-scans).
     ;;
     ;; Build: size the output for out_len via string_create, then OVERWRITE its
     ;; ENTIRE payload (core with '-'→'_', then the suffix). string_create's
     ;; initial memory-copy of out_len bytes from in_b can read up to 6 bytes past
     ;; the source payload when a suffix expands the string — those bytes are
     ;; within the slab (size-class slack / an adjacent block, never past memory)
     ;; and are UNCONDITIONALLY overwritten below, so the copied tail never
     ;; surfaces. VOID-tail WAT-text fixpoint convention (explicit (wasm/return …)
     ;; then terminal (wasm/unreachable)), as runtime_subs.
     (wasm/defn runtime_munge_method {:export true :return :i32} [s_off :- :i32]
       (wasm/let [in_b     :- :i32 (string/string_bytes_off s_off)
               in_len   :- :i32 (string/string_length s_off)
               last     :- :i32 0
               q?       :- :i32 0
               b?       :- :i32 0
               core_len :- :i32 in_len
               suf_len  :- :i32 0
               out_len  :- :i32 in_len
               out      :- :i32 0
               ob       :- :i32 0
               i        :- :i32 0]
         (wasm/when (wasm/> in_len 0)
           (wasm/set! last (wasm/i32-load8-u (wasm/+ in_b (wasm/- in_len 1)) :memory data))
           (wasm/set! q? (wasm/= last 63))                ;; trailing '?'
           (wasm/set! b? (wasm/= last 33)))               ;; trailing '!'
         (wasm/when (wasm/or q? b?) (wasm/set! core_len (wasm/- in_len 1)))
         (wasm/when q? (wasm/set! suf_len 7))
         (wasm/when b? (wasm/set! suf_len 6))
         (wasm/set! out_len (wasm/+ core_len suf_len))
         (wasm/set! out (string/string_create in_b out_len))
         (wasm/when (wasm/< out 0) (wasm/return out))
         (wasm/set! ob (string/string_bytes_off out))
         ;; core: '-'(45) → '_'(95), every other byte verbatim.
         (wasm/block dcore
           (wasm/loop score
             (wasm/br-if dcore (wasm/>= i core_len))
             (wasm/i32-store8 (wasm/+ ob i)
                           (wasm/let [c :- :i32 (wasm/i32-load8-u (wasm/+ in_b i) :memory data)]
                             (wasm/if (wasm/= c 45) 95 c))
                           :memory data)
             (wasm/set! i (wasm/+ i 1))
             (wasm/br score)))
         ;; suffix expansion. "_QMARK_" = 95 81 77 65 82 75 95 ; "_BANG_" = 95 66 65 78 71 95
         (wasm/when q?
           (wasm/i32-store8 (wasm/+ ob core_len) 95 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 1)) 81 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 2)) 77 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 3)) 65 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 4)) 82 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 5)) 75 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 6)) 95 :memory data))
         (wasm/when b?
           (wasm/i32-store8 (wasm/+ ob core_len) 95 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 1)) 66 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 2)) 65 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 3)) 78 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 4)) 71 :memory data)
           (wasm/i32-store8 (wasm/+ ob (wasm/+ core_len 5)) 95 :memory data))
         (wasm/return out)
         (wasm/unreachable)))

     ;; ============================================================
     ;; Atoms
     ;;
     ;; runtime_atom / runtime_deref / runtime_reset_BANG / runtime_swap_BANG,
     ;; plus volatiles, the aux meta slot and the value-level CAS.
     ;;
     ;; ── The impedance bridge (offset-tier ↔ ExtCID-tier) ──────────
     ;;
     ;; Every runtime op trades in VALUE-BLOCK SLAB OFFSETS (Invariant A:
     ;; offsets in, offset out). atom.vs, by contrast, stores a 64-B
     ;; slot (EXTCID_CORE) in the atom's seqlock-protected current slot (it
     ;; never sees a bare offset). So the atom ops bridge the two tiers
     ;; exactly the way the `*_off` kernel writers / readers do:
     ;;
     ;;   offset → slot (mint): alloc a 64-B staging block and let eve.vs
     ;;     slot_store_root write the slot whole (page CID, INNER_OFFSET =
     ;;     the value-block offset, VERSION 3, FLAGS, the content image) —
     ;;     the kernel's one slot writer, the same slot shape the kernel's
     ;;     offset-returning readers resolve. Hand that slot to atom_alloc /
     ;;     atom_cas.
     ;;   slot → offset (resolve): atom_deref copies the atom's 64-B
     ;;     slot into a staging block; the value-block offset is the i32
     ;;     at slot+16 (the INNER-OFFSET field — exactly what
     ;;     vec_read_extcid_block_off in vec.vs reads).
     ;;
     ;; The 64-B staging slots are claimed from the slab via
     ;; alloc_block 4 (class 4 = 64 B = EXTCID_CORE) — NO env/scratch
     ;; (Invariant A holds).
     ;;
     ;; ── Round-trip-stable body shape (the VOID-tail convention) ───
     ;;
     ;; Each op keeps the VOID-tail convention: bindings → void
     ;; sentinel/statement forms → explicit `(wasm/return …)` →
     ;; terminal `(wasm/unreachable)`. Because the LAST body form is the
     ;; void `(wasm/unreachable)`, the reverse's trailing-`(wasm/return)`
     ;; strip (parse.vs) never fires, so every explicit
     ;; `(wasm/return …)` survives and the WAT-text fixpoint holds — even
     ;; for runtime_reset_BANG's internal CAS retry loop (its returns
     ;; live inside the loop; the body still ends in `(wasm/unreachable)`).
     ;; ============================================================

     ;; Bounded CAS-retry cap for runtime_reset_BANG — mirrors atom.vs's
     ;; ATOM_CAS_RETRY_CAP / helpers.vs's SWAP_RETRY_CAP (64). Callers
     ;; that exhaust it back off; reset! returns the new value offset
     ;; regardless (the commit either landed or contention was
     ;; pathological — see the op's note).
     (wasm/global RT_RESET_RETRY_CAP 64)

     ;; ── runtime_atom — `atom` ──
     ;;
     ;;   runtime_atom(init_val_off) → atom_off
     ;;
     ;;   init_val_off : slab offset of the initial value block (any eve
     ;;                  block — the op is value-agnostic, it only
     ;;                  references the block by inner-offset).
     ;;   result       : the new ATOM block's slab offset, or a negative
     ;;                  alloc_block sentinel on allocation failure.
     ;;
     ;; Mint the 64-B slot for init_val_off in a staging block (eve.vs
     ;; slot_store_root_deferred, Landing C / W2c Arm 1: a var root is written
     ;; pending — atom_alloc copies the pending slot into the fresh atom, and
     ;; the seal is paid only at first compare / seal-fold / publish, resolved
     ;; in atom.vs atom_cas_x), then atom_alloc
     ;; copies that slot into the fresh atom's current slot
     ;; (version_seq = 0, epoch = 0). Return the atom offset.
     (wasm/defn runtime_atom {:export true :return :i32} [init_val_off :- :i32]
       (wasm/let [slot :- :i32 (alloc/alloc_block 4)
               a    :- :i32 0]
         (wasm/when (wasm/< slot 0) (wasm/return slot))
         (eve/slot_store_root_deferred slot init_val_off)   ;; the whole 64-B slot (page CID, INNER_OFFSET, VERSION 3, FLAGS), SHA band pending — resolved at first compare (atom.vs atom_cas_x)
         (wasm/set! a (atom/atom_alloc slot))
         (wasm/when (wasm/< a 0) (wasm/return a))
         ;; Full-init the block (rule 12 — alloc_block hands back
         ;; STALE bytes): the ATOM type-CID at +0..15 (the stamp atom.vs's
         ;; atom_alloc leaves zero) is what makes runtime_atom_p sound, and the two aux slots are
         ;; written 0 (= no meta map) rather than trusted.
         (rt_atom_cid a)
         (wasm/i32-store (wasm/+ a (wasm/global-get RT_ATOM_AUX0_OFF)) 0 :memory data)
         (wasm/i32-store (wasm/+ a (wasm/global-get RT_ATOM_AUX1_OFF)) 0 :memory data)
         (wasm/return a)
         (wasm/unreachable)))

     ;; ── runtime_deref — `deref` / `@` ──
     ;;
     ;;   runtime_deref(atom_off) → val_off
     ;;
     ;;   atom_off : slab offset of an ATOM block.
     ;;   result   : the current value block's slab offset (the
     ;;              INNER-OFFSET field of the atom's current ExtCID), or
     ;;              a negative alloc_block sentinel on staging-slot OOM.
     ;;
     ;; atom_deref does the seqlock read into a 64-B staging slot; the
     ;; value-block offset is the i32 at slot+16 (the ExtCID→offset
     ;; resolve, vec_read_extcid_block_off shape). atom_deref's ok?/0
     ;; return is the bounded-retry-timeout signal: it re-loops inside
     ;; (atom.vs ATOM_DEREF_RETRY_CAP, 2^30 tries since the L04 pinned-read
     ;; race -- it was 64, which a writer inside its 256-B copy exhausted) and
     ;; answers 0, with the slot UNWRITTEN, only for a writer wedged holding
     ;; the WIP bit. A 0 TRAPS here (L04 deref-answer, 2026-10-16): slot+16 is
     ;; then the stale +16 of a recycled, never-zeroed block -- an older
     ;; version's pointer, possibly reclaimed -- and this row answered it as
     ;; the atom's value. The fault is named by its place (this function is
     ;; frame 0 of the backtrace), as runtime_box_i32's is: this layer cannot
     ;; write a line (program_runtime.vs deref_wedged does, for its own
     ;; readers). The staging slot is not zeroed (rule 12). The ok? is
     ;; captured into the `ok` local (a void `wasm/set!`, not a bare value-
     ;; producing call) so the let body's fall-through stays anchored on
     ;; the trailing `(wasm/return …)` / `(wasm/unreachable)` — the VOID-tail
     ;; WAT-text fixpoint convention (a bare `(atom_deref …)` statement
     ;; would leave its i32 result as the body's fall-through type and
     ;; force a spurious `(block (result i32) …)` wrapper).
     (wasm/defn runtime_deref {:export true :return :i32} [atom_off :- :i32]
       (wasm/let [slot :- :i32 (alloc/alloc_block 4)
               ok   :- :i32 0]
         (wasm/when (wasm/< slot 0) (wasm/return slot))
         (wasm/set! ok (atom/atom_deref atom_off slot))
         (wasm/when (wasm/zero? ok) (wasm/unreachable))
         (wasm/return (wasm/i32-load (wasm/+ slot 16) :memory data))
         (wasm/unreachable)))

     ;; ── runtime_reset_BANG — `reset!` ──
     ;;
     ;;   runtime_reset_BANG(atom_off, new_val_off) → new_val_off
     ;;
     ;;   atom_off    : slab offset of an ATOM block.
     ;;   new_val_off : slab offset of the value block to install.
     ;;   result      : new_val_off (reset! returns the value it set —
     ;;                 Clojure semantics), or a negative alloc_block
     ;;                 sentinel on staging-slot OOM.
     ;;
     ;; Invariant-F commit-or-abort protocol (the bounded CAS retry the
     ;; kernel uses — atom.vs §"atom_cas", helpers.vs swap_and_retry):
     ;;   loop (bounded by RT_RESET_RETRY_CAP):
     ;;     1. expected ← atom_deref(atom) — the CURRENT 64-B slot.
     ;;     2. atom_cas(atom, expected, new) — commits iff current still
     ;;        byte-equals expected (no writer landed under us).
     ;;     3. on commit → return new_val_off. on a lost race → re-deref
     ;;        (refresh expected) and retry. This is the full re-read-on-
     ;;        abort protocol, NOT swap_and_retry's fixed-expected loop:
     ;;        reset! is unconditional (it ignores the current value), so
     ;;        a stale expected must be refreshed each attempt or a
     ;;        concurrent writer would livelock the CAS.
     ;; Two staging slots (expected + new), both class-4 (Invariant A —
     ;; no scratch). The `new` slot is minted once (its INNER-OFFSET
     ;; is stable); only `expected` is re-deref'd per attempt.
     (wasm/defn runtime_reset_BANG {:export true :return :i32}
         [atom_off :- :i32 new_val_off :- :i32]
       (wasm/let [expected :- :i32 (alloc/alloc_block 4)
               new_slot :- :i32 0
               tries    :- :i32 0]
         (wasm/when (wasm/< expected 0) (wasm/return expected))
         (wasm/set! new_slot (alloc/alloc_block 4))
         (wasm/when (wasm/< new_slot 0) (wasm/return new_slot))
         ;; Mint the new value's slot once.
         (eve/slot_store_root new_slot new_val_off)   ;; the whole 64-B slot (page CID, INNER_OFFSET, VERSION 3, FLAGS, content image), never deferred (an atom CAS compares slots)
         ;; Bounded re-deref-then-CAS retry loop (invariant F).
         (wasm/block done
           (wasm/loop attempt
             (wasm/br-if done (wasm/>=u tries (wasm/global-get RT_RESET_RETRY_CAP)))
             (wasm/set! tries (wasm/+ tries 1))
             ;; Refresh the expected snapshot, then CAS to new.
             (atom/atom_deref atom_off expected)
             (wasm/when (atom/atom_cas atom_off expected new_slot)
               (wasm/return new_val_off))
             (wasm/br attempt)))
         ;; Retry cap exhausted (pathological contention) — reset!'s
         ;; contract still returns the value it was asked to set.
         (wasm/return new_val_off)
         (wasm/unreachable)))

     ;; ── runtime_swap_BANG — `swap!` ──
     ;;
     ;;   runtime_swap_BANG(atom_off, f_closure_off) → new_val_off
     ;;
     ;;   atom_off      : slab offset of an ATOM block.
     ;;   f_closure_off : slab offset of an FN_CLOSURE block (the unary
     ;;                   transform `(fn [old] → new)`; built via
     ;;                   runtime_make_closure, invoked via runtime_apply).
     ;;   result        : the new value block's slab offset (swap! returns
     ;;                   the value it swapped in — Clojure semantics), or a
     ;;                   negative alloc_block sentinel on staging-slot OOM.
     ;;
     ;; `swap!` APPLIES A USER FUNCTION to the atom's current value:
     ;;   (swap! a f) ≡ a bounded retry of
     ;;     old ← deref a; new ← (f old); CAS a old→new.
     ;; This is runtime_reset_BANG's commit-or-abort protocol WITH the
     ;; transform step in the loop — the transform is the call_indirect
     ;; primitive runtime_apply (see the COMPILE-MODE
     ;; call_indirect loop below).
     ;;
     ;; Invariant-F transactional-swap protocol (the bounded CAS retry):
     ;;   loop (bounded by RT_RESET_RETRY_CAP):
     ;;     1. expected ← atom_deref(atom) — the CURRENT 64-B slot. Its
     ;;        INNER-OFFSET (expected+16) is the current value block.
     ;;     2. new ← runtime_apply(f, current) — the transform. Unlike
     ;;        reset! (which installs a precomputed value), swap! RECOMPUTES
     ;;        `new` each attempt because the transform depends on the
     ;;        current value: a lost race means `current` is stale, so the
     ;;        re-derefed value must be re-fed through f.
     ;;     3. Mint a fresh slot over `new` in new_slot, then
     ;;        atom_cas(atom, expected, new_slot) — commits iff current
     ;;        still byte-equals expected (no writer landed under us).
     ;;     4. on commit → return new (the value swapped in). on a lost race
     ;;        → re-deref (refresh expected) and recompute from step 1.
     ;; Two staging slots (expected + new_slot), both class-6 (Invariant A —
     ;; no scratch). Both are re-minted per attempt: expected via
     ;; atom_deref, new_slot's INNER-OFFSET via the freshly-applied `new`.
     (wasm/defn runtime_swap_BANG {:export true :return :i32}
         [atom_off :- :i32 f_closure_off :- :i32]
       (wasm/let [expected :- :i32 (alloc/alloc_block 4)
               new_slot :- :i32 0
               current  :- :i32 0
               new_val  :- :i32 0
               tries    :- :i32 0]
         (wasm/when (wasm/< expected 0) (wasm/return expected))
         (wasm/set! new_slot (alloc/alloc_block 4))
         (wasm/when (wasm/< new_slot 0) (wasm/return new_slot))
         ;; Bounded re-deref → apply → CAS retry loop (invariant F).
         (wasm/block done
           (wasm/loop attempt
             (wasm/br-if done (wasm/>=u tries (wasm/global-get RT_RESET_RETRY_CAP)))
             (wasm/set! tries (wasm/+ tries 1))
             ;; 1. Refresh the expected snapshot; resolve current value. A 0 answer left `expected` unwritten (a writer wedged
             ;; holding WIP past atom_deref's cap): its +16 is a stale pointer that f would be applied to -- trap, as runtime_deref does
             (wasm/when (wasm/zero? (atom/atom_deref atom_off expected)) (wasm/unreachable))
             (wasm/set! current (wasm/i32-load (wasm/+ expected 16) :memory data))
             ;; 2. Compute new ← (f current) via the call_indirect primitive.
             (wasm/set! new_val (runtime_apply f_closure_off current))
             (wasm/when (wasm/< new_val 0) (wasm/return new_val))
             ;; 3. Mint the new value's slot into new_slot.
             (eve/slot_store_root new_slot new_val)   ;; the whole 64-B slot (page CID, INNER_OFFSET, VERSION 3, FLAGS, content image), never deferred (an atom CAS compares slots)
             ;; 4. CAS expected→new_slot. On commit, return the swapped value.
             (wasm/when (atom/atom_cas atom_off expected new_slot)
               (wasm/return new_val))
             (wasm/br attempt)))
         ;; Retry cap exhausted (pathological contention) — return the last
         ;; computed value (swap!'s contract returns the value swapped in;
         ;; under contention the commit either landed on a prior attempt or
         ;; the caller backs off, mirroring runtime_reset_BANG's posture).
         (wasm/return new_val)
         (wasm/unreachable)))

     ;; ── The ATOM / VOLATILE identity, the aux
     ;; meta slot, and the value-level CAS. Kernel stratum; this is
     ;; the only atom implementation. Consumers: core.vs's
     ;; atom / deref / reset! / swap! / volatile! / vreset! / vswap! /
     ;; add-watch / remove-watch, reached as (js/kr.<export> …) — values in,
     ;; values out.
     ;;
     ;; RT_ATOM_TYPE_CID / RT_VOLATILE_TYPE_CID — the 16-byte type-CIDs
     ;; stamped at +0..15 of the class-6 ATOM block (atom.vs `type_cid` slot;
     ;; atom_alloc leaves it zero and its header marks the stamp as a TODO). Same
     ;; DELIBERATELY-BOGUS placeholder convention as RT_REDUCED (0xD5…): the
     ;; low i64 is the discriminant (rt_is_reduced's single-word convention —
     ;; no shipped CID shares either prefix). Rule 12: alloc_block hands the
     ;; block back with STALE bytes, so the stamp is what makes the
     ;; predicates sound — never a "type_cid is zero" test.
     (wasm/global RT_ATOM_TYPE_CID_LO     :- :i64 -2965947086361143594N)  ;; 0xD6D6D6D6D6D6D6D6
     (wasm/global RT_ATOM_TYPE_CID_HI     :- :i64 -2965947086361143593N)  ;; 0xD6D6D6D6D6D6D6D7
     (wasm/global RT_VOLATILE_TYPE_CID_LO :- :i64 -2893606913523066921N)  ;; 0xD7D7D7D7D7D7D7D7
     (wasm/global RT_VOLATILE_TYPE_CID_HI :- :i64 -2893606913523066920N)  ;; 0xD7D7D7D7D7D7D7D8
     ;; The two aux i32 words of the ATOM block (atom.vs ATOM_AUX0_OFF /
     ;; ATOM_AUX1_OFF): class 5 hands 128 B, the kernel atom uses 96 (atom.vs
     ;; ATOM_BLOCK_SIZE; the 64-B slot spans +24..+87, so neither atom_deref's
     ;; copy nor atom_cas's overwrite touches them). word 0 (+88) = the meta map
     ;; root (a kernel hash-map: "watches" {key fn} · "validator" fn · "meta" m;
     ;; 0 = none); word 1 (+92) = written 0 at mint; the program runtime (program-runtime.wat)
     ;; keeps the atom's ESCAPE MARK there — the last
     ;; version handed to user code, which a retire keeps (retire.vs WHAT
     ;; ESCAPED).
     (wasm/global RT_ATOM_AUX0_OFF 88)    ;; atom.vs ATOM_AUX0_OFF (this module is built apart: kept equal by hand)
     (wasm/global RT_ATOM_AUX1_OFF 92)    ;; atom.vs ATOM_AUX1_OFF

     (wasm/defn- rt_atom_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off (wasm/global-get RT_ATOM_TYPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8) (wasm/global-get RT_ATOM_TYPE_CID_HI) :memory data))
     (wasm/defn- rt_volatile_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off (wasm/global-get RT_VOLATILE_TYPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8) (wasm/global-get RT_VOLATILE_TYPE_CID_HI) :memory data))

     ;; runtime_volatile(init_val_off) → VOLATILE block off | <0 alloc sentinel.
     ;; runtime_atom's twin under the VOLATILE cid: the same seqlocked block,
     ;; single-writer by contract (vreset!/vswap! are unconditional resets —
     ;; no CAS, no watches). Minted separately so `deref-volatile` keeps its
     ;; identity-on-non-volatile contract without a `_volatile` field probe.
     (wasm/defn runtime_volatile {:export true :return :i32} [init_val_off :- :i32]
       (wasm/let [slot :- :i32 (alloc/alloc_block 4)
               a    :- :i32 0]
         (wasm/when (wasm/< slot 0) (wasm/return slot))
         (eve/slot_store_root_deferred slot init_val_off)   ;; runtime_atom's pending mint (Landing C, W2c Arm 1): a volatile's root is a var root
         (wasm/set! a (atom/atom_alloc slot))
         (wasm/when (wasm/< a 0) (wasm/return a))
         (rt_volatile_cid a)
         (wasm/i32-store (wasm/+ a (wasm/global-get RT_ATOM_AUX0_OFF)) 0 :memory data)
         (wasm/i32-store (wasm/+ a (wasm/global-get RT_ATOM_AUX1_OFF)) 0 :memory data)
         (wasm/return a)
         (wasm/unreachable)))

     ;; runtime_atom_p / runtime_volatile_p (x_off) → RAW i32 0/1 — the
     ;; low-i64 CID discriminant at +0. A raw sub-64K scalar reads a slab-
     ;; header word, a foreign block its own CID — neither matches → 0.
     (wasm/defn runtime_atom_p {:export true :return :i32} [x_off :- :i32]
       (wasm/return (wasm/= (wasm/i64-load x_off :memory data) (wasm/global-get RT_ATOM_TYPE_CID_LO)))
       (wasm/unreachable))
     (wasm/defn runtime_volatile_p {:export true :return :i32} [x_off :- :i32]
       (wasm/return (wasm/= (wasm/i64-load x_off :memory data) (wasm/global-get RT_VOLATILE_TYPE_CID_LO)))
       (wasm/unreachable))

     ;; runtime_atom_meta_get and runtime_atom_meta_set are DELETED (Act 8 V10, D8-3 Q5 / D8-7 Q6): +88 is now
     ;; the atom's set-once META ATOM handle (program_runtime.vs amatom), so a plain load of it answers a handle,
     ;; not a map. The program path reads the meta through kameta (ground.json:94) and writes it through
     ;; kamset/kamcas; the shipped pair's TRIP! stubs for both names are left to the cut.

     ;; runtime_cas_BANG(atom_off, expected_val_off, new_val_off) → RAW 0/1 —
     ;; `compare-and-set!` at the VALUE level: commits iff the atom's current
     ;; slot carries expected_val_off's IMAGE. The expected slot is re-minted from
     ;; expected_val_off exactly as runtime_atom / runtime_reset_BANG mint
     ;; theirs (eve.vs slot_store_root, never deferred), and atom_cas (atom.vs)
     ;; compares only the 32-B digest band, bytes 32..63 (_slot_image's image) —
     ;; NOT the INNER_OFFSET. So the compare is by CONTENT where the value images
     ;; by content (_slot_image tiers 1-3b: a sealed block's SHA, a scalar, a
     ;; string — an equal-but-distinct expected value matches) and by IDENTITY
     ;; only where it images by its offset (tier 4: a frame, a regex, a fn, an
     ;; atom). (A linked program runs js/kr.runtime_cas_BANG as
     ;; program_runtime.vs kcas, its u.f3 row, over the same atom_cas.) Two
     ;; class-4 staging slots, forgotten (Invariant A — the
     ;; runtime_reset_BANG posture). ONE attempt: the retry (re-deref,
     ;; re-apply the transform) is the caller's loop (core.vs swap!).
     (wasm/defn runtime_cas_BANG {:export true :return :i32}
         [atom_off :- :i32 expected_val_off :- :i32 new_val_off :- :i32]
       (wasm/let [expected :- :i32 (alloc/alloc_block 4)
               new_slot :- :i32 0]
         (wasm/when (wasm/< expected 0) (wasm/return 0))
         (wasm/set! new_slot (alloc/alloc_block 4))
         (wasm/when (wasm/< new_slot 0) (wasm/return 0))
         ;; L14 F1: the expected slot is minted as runtime_atom / runtime_swap_BANG mint the installed one, so atom_cas's
         ;; 64-byte compare can match
         (eve/slot_store_root expected expected_val_off)   ;; the whole 64-B slot (page CID, INNER_OFFSET, VERSION 3, FLAGS, content image), never deferred (an atom CAS compares slots)
         (eve/slot_store_root new_slot new_val_off)   ;; the whole 64-B slot (page CID, INNER_OFFSET, VERSION 3, FLAGS, content image), never deferred (an atom CAS compares slots)
         (wasm/return (atom/atom_cas atom_off expected new_slot))
         (wasm/unreachable)))

     ;; ════════════════════════════════════════════════════════════
     ;; COMPILE-MODE — the call_indirect loop.
     ;;
     ;; This is the keystone for map/filter/reduce, swap!/vswap!
     ;; and protocols: a way for a compiled runtime_* op to
     ;; INVOKE a user-supplied VS function on a value, at native speed.
     ;; The design picks call_indirect via a funcref table over a
     ;; metacircular eval_ir dispatch (~35× tax).
     ;;
     ;; The four moving parts:
     ;;   1. TClosure1 — the uniform unary closure-call signature
     ;;      `(arg_off, env_off) → result_off`. Unary covers map/filter;
     ;;      TClosure2 (reduce, 2-arg swap!) is the same shape + one more
     ;;      :i32 param.
     ;;   2. clo_inc / clo_double — two test "callable" fns matching
     ;;      TClosure1 (the shape a compiled user fn takes). Each
     ;;      reads its arg's INT32 payload, allocs a fresh INT32 result,
     ;;      ignores env. Two of them prove INDEX DISPATCH (not just a
     ;;      single hard-wired call).
     ;;   3. clofns table + elem — the shared funcref table. A compiled
     ;;      user fn gets appended here at a stable index; the closure
     ;;      block carries that index. (The test callables, combinators
     ;;      and host trampolines occupy indices 0..9 — see THE PATTERN
     ;;      note at the bottom.)
     ;;   4. runtime_make_closure + runtime_apply — build a closure
     ;;      value-block over a table index + env, then dispatch through
     ;;      it via call_indirect.
     ;; ════════════════════════════════════════════════════════════

     ;; ── (1) Uniform unary closure-call signature ─────────────────
     ;; TClosure1 = (arg_off:i32, env_off:i32) → result_off:i32. Every
     ;; callable in the `clofns` table conforms to this, so call_indirect
     ;; can dispatch by index without knowing the concrete fn. env_off is
     ;; the captured-environment value block offset (0 = no captures).
     (wasm/type TClosure1 [:i32 :i32] :- :i32)

     ;; ── (2) Test callables matching TClosure1 ────────────────────
     ;; clo_inc(arg_off, env_off) → INT32 block holding arg+1. Mirrors
     ;; runtime_inc's eve-block discipline: load the arg's i32 payload at
     ;; off 16, alloc a class-3 INT32 block, mirror the arg's 16-byte
     ;; INT32 CID into off 0, store arg+1 at off 16. env_off is ignored
     ;; (no captures) but is part of the uniform signature.
     (wasm/defn- clo_inc {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ arg_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result arg_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) (wasm/+ av 1) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; clo_double(arg_off, env_off) → INT32 block holding arg*2. Same
     ;; shape as clo_inc with the payload expression swapped — the second
     ;; callable exists to prove the table-index dispatch (clo_inc=0,
     ;; clo_double=1) actually selects a DIFFERENT fn.
     (wasm/defn- clo_double {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ arg_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result arg_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) (wasm/* av 2) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; clo_gt1(arg_off, env_off) → BOOL block: (arg > 1). A
     ;; BOOL-RETURNING callable (the shape runtime_filter's predicate
     ;; takes), as opposed to clo_inc/clo_double which return INT32.
     ;; Loads the arg's i32 payload at off 16, allocs a class-3 block,
     ;; stamps it via eve_bool_cid with the predicate (arg > 1) — exactly
     ;; how runtime_lt builds its BOOL result. Exists so the demo can
     ;; prove runtime_filter actually KEEPS on a truthy predicate.
     (wasm/defn- clo_gt1 {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ arg_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/> av 1) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── (2b) closure-composition callables ──
     ;; clo_comp2 / clo_complement are GENERIC combinators: unlike
     ;; clo_inc/clo_double they read CAPTURED closures from their env
     ;; block and re-dispatch through runtime_apply. A single funcref
     ;; entry per combinator serves EVERY (comp f g) / (complement p) —
     ;; the per-instance f/g/pred live in the env block, not the code.
     ;;
     ;; clo_comp2(arg_off, env_off) → result_off. env layout (class-3
     ;; capture record, NOT a typed value — no CID):
     ;;   off 0..3 : f closure_off (i32 LE)
     ;;   off 4..7 : g closure_off (i32 LE)
     ;; Computes (f (g arg)) — Clojure `(comp f g)`: g applied first,
     ;; then f. Forward-references runtime_apply (resolved at module
     ;; scope, same as runtime_map's use of it above its definition).
     (wasm/defn- clo_comp2 {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [f :- :i32 (wasm/i32-load env_off :memory data)
               g :- :i32 (wasm/i32-load (wasm/+ env_off 4) :memory data)]
         (wasm/return (runtime_apply f (runtime_apply g arg_off)))
         (wasm/unreachable)))

     ;; clo_complement(arg_off, env_off) → BOOL block. env layout:
     ;;   off 0..3 : pred closure_off (i32 LE)
     ;; Applies pred to arg, then returns the NEGATED BOOL. Truthiness
     ;; of the pred's BOOL block = its low 32-bit CID word equals
     ;; BOOL_TRUE's 0xABABABAB (-1414812757), the same discriminant
     ;; runtime_filter / runtime_every_p use. `notp` is 1 when pred was
     ;; falsey, 0 when truthy; eve_bool_cid stamps the opposite BOOL.
     (wasm/defn- clo_complement {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [pred   :- :i32 (wasm/i32-load env_off :memory data)
               b      :- :i32 (runtime_apply pred arg_off)
               result :- :i32 (alloc/alloc_block 3)
               notp   :- :i32 1]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/when (wasm/= (wasm/i32-load b :memory data) -1414812757)
           (wasm/set! notp 0))
         (eve/eve_bool_cid notp result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── (2c) closure callables (juxt/partial) ─
     ;; clo_juxt2(arg_off, env_off) → VEC block [f(arg) g(arg)]. env
     ;; layout (class-3 capture record, no CID):
     ;;   off 0..3 : f closure_off (i32 LE)
     ;;   off 4..7 : g closure_off (i32 LE)
     ;; Builds a fresh 2-element vector: vec_create then conj f(arg),
     ;; then conj g(arg). Forward-refs runtime_apply (module scope).
     (wasm/defn- clo_juxt2 {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [f   :- :i32 (wasm/i32-load env_off :memory data)
               g   :- :i32 (wasm/i32-load (wasm/+ env_off 4) :memory data)
               acc :- :i32 (vec/vec_create)]
         (wasm/when (wasm/< acc 0) (wasm/return acc))
         (wasm/set! acc (vec/vec_conj_off acc (runtime_apply f arg_off)))
         (wasm/set! acc (vec/vec_conj_off acc (runtime_apply g arg_off)))
         (wasm/return acc)
         (wasm/unreachable)))

     ;; clo_partial(arg_off, env_off) → result_off. env layout:
     ;;   off 0..3 : f BINARY closure_off (i32 LE — a TClosure2 callable)
     ;;   off 4..7 : fixed arg_off        (i32 LE — captured value block)
     ;; Calls the binary f with the captured arg PREPENDED: (f fixed arg).
     ;; Forward-refs runtime_apply2 (module scope). SCOPED to a 2-arg fn
     ;; fixing exactly one arg → resulting closure is unary.
     (wasm/defn- clo_partial {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/let [f     :- :i32 (wasm/i32-load env_off :memory data)
               fixed :- :i32 (wasm/i32-load (wasm/+ env_off 4) :memory data)]
         (wasm/return (runtime_apply2 f fixed arg_off))
         (wasm/unreachable)))

     ;; ── (2d) Host-closure callables ───────────
     ;; clo_host1 / clo_host2 are the table-resident half of the host-fn
     ;; bridge: a host function registered behind the host/apply*
     ;; imports becomes a first-class FN_CLOSURE here — callable via
     ;; runtime_apply, composable through comp/complement/juxt, usable
     ;; as map/filter's fn or swap!'s transform. env layout (class-3
     ;; capture record, no CID — the clo_comp2 pattern):
     ;;   off 0..3 : fn_id (i32 LE — the host registry key)
     ;; One funcref entry serves EVERY host fn; the per-instance fn_id
     ;; lives in the env block, never in code. The host returns the
     ;; result block's offset (it allocs via the shared kernel slab).
     ;; THREAD-SAFETY (CLAUDE.md §11): the fn registry is main-thread
     ;; host module state; host closures must not be applied from a
     ;; worker-pool instance (the wasm-runtime handle is wired on the
     ;; main thread only — a worker-side apply would see an empty
     ;; registry and throw, never silently misroute).
     (wasm/defn- clo_host1 {:return :i32} [arg_off :- :i32 env_off :- :i32]
       (wasm/return (host/apply1 (wasm/i32-load env_off :memory data) arg_off))
       (wasm/unreachable))

     ;; clo_host2 — the TClosure2 (binary) shape: (acc, arg, env).
     (wasm/defn- clo_host2 {:return :i32}
         [acc_off :- :i32 arg_off :- :i32 env_off :- :i32]
       (wasm/return (host/apply2 (wasm/i32-load env_off :memory data)
                              acc_off arg_off))
       (wasm/unreachable))

     ;; ── (3) Funcref table + elem ─────────────────────────────────
     ;; The shared dispatch table. Index 0 → clo_inc, index 1 →
     ;; clo_double, index 2 → clo_gt1 (a BOOL-returning predicate for
     ;; filter). Real compiled user fns extend this table (THE PATTERN
     ;; note at the bottom); the closure block's table_index selects one.
     ;; One funcref table holds BOTH unary (TClosure1) and binary
     ;; (TClosure2) callables — call_indirect picks the signature per
     ;; call site, so mixed-arity entries share one table. A second
     ;; table can't be used: `wasm/elem` emits `(elem (i32.const 0) …)`
     ;; with no table index, so every elem targets table 0 — a second
     ;; table would stay empty (null-function trap on dispatch).
     ;; Index 3 (clo_add) is the binary reduce callable. Index 4
     ;; (clo_comp2) + index 5 (clo_complement) are the generic
     ;; closure-composition combinators.
     ;; Index 6 (clo_juxt2) + index 7 (clo_partial) are the
     ;; closure combinators (some is a DIRECT op, not a table callable).
     ;; Index 8 (clo_host1, unary) + index 9 (clo_host2, binary) are
     ;; the host-closure trampoline callables.
     (wasm/table clofns 10 :funcref)
     (wasm/elem clofns [clo_inc clo_double clo_gt1 clo_add clo_comp2 clo_complement
                     clo_juxt2 clo_partial clo_host1 clo_host2])

     ;; ── (4a) runtime_make_closure ────────────────────────────────
     ;; runtime_make_closure(table_index, env_off) → closure_off
     ;;
     ;; Build a 24-byte FN_CLOSURE value block:
     ;;   off  0..15 : CLOSURE_CID   (eve_closure_cid stamps it)
     ;;   off 16..19 : table_index   (i32 LE — funcref index in clofns)
     ;;   off 20..23 : env_off       (i32 LE — captured-env block, 0=none)
     ;; A class-3 (32 B) block fits the 24-byte layout (smallest class
     ;; that holds it, same class INT32 uses). No scratch (Invariant A).
     (wasm/defn runtime_make_closure {:export true :return :i32}
         [table_index :- :i32 env_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         ;; Stamp the CLOSURE type-CID at off 0 (Invariant B).
         (eve/eve_closure_cid result)
         ;; table_index at off 16, env_off at off 20.
         (wasm/i32-store (wasm/+ result 16) table_index :memory data)
         (wasm/i32-store (wasm/+ result 20) env_off     :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── (4b) runtime_apply — the call_indirect dispatch ──────────
     ;; runtime_apply(closure_off, arg_off) → result_off
     ;;
     ;; Read the closure block's table_index (closure+16) and env_off
     ;; (closure+20), then call_indirect into the clofns table at that
     ;; index with the TClosure1 signature (arg_off, env_off). The
     ;; callable allocs + returns the result block; runtime_apply hands
     ;; it straight back. This is the single "invoke one fn on one value"
     ;; primitive every higher-order op (map/filter/reduce) is built on — see THE
     ;; PATTERN note below.
     (wasm/defn runtime_apply {:export true :return :i32}
         [closure_off :- :i32 arg_off :- :i32]
       (wasm/let [idx     :- :i32 (wasm/i32-load (wasm/+ closure_off 16) :memory data)
               env_off :- :i32 (wasm/i32-load (wasm/+ closure_off 20) :memory data)]
         (wasm/return (wasm/call-indirect clofns TClosure1 idx arg_off env_off))
         (wasm/unreachable)))

     ;; ── runtime_comp — `(comp f g)` ─────────────────────────
     ;; runtime_comp(f_closure_off, g_closure_off) → closure_off
     ;;
     ;; Build a NEW closure that, when applied to x, computes (f (g x)).
     ;; Capture record (class-3 block, off 0 = f, off 4 = g — two i32s,
     ;; NOT a typed value so no CID stamp; the two closure offsets fit
     ;; well within the 32-byte block) is handed as the env to a
     ;; runtime_make_closure over clo_comp2 (table index 4). The result
     ;; is a first-class FN_CLOSURE: callable via runtime_apply,
     ;; storable, composable again.
     (wasm/defn runtime_comp {:export true :return :i32}
         [f_closure_off :- :i32 g_closure_off :- :i32]
       (wasm/let [env :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< env 0) (wasm/return env))
         (wasm/i32-store env             f_closure_off :memory data)
         (wasm/i32-store (wasm/+ env 4)     g_closure_off :memory data)
         (wasm/return (runtime_make_closure 4 env))
         (wasm/unreachable)))

     ;; ── runtime_complement — `(complement pred)` ────────────
     ;; runtime_complement(pred_closure_off) → closure_off
     ;;
     ;; Build a NEW closure that, when applied to x, returns the negated
     ;; truthiness of (pred x) as a BOOL block. Capture record (class-3
     ;; block, off 0 = pred) is the env to a runtime_make_closure over
     ;; clo_complement (table index 5).
     (wasm/defn runtime_complement {:export true :return :i32}
         [pred_closure_off :- :i32]
       (wasm/let [env :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< env 0) (wasm/return env))
         (wasm/i32-store env pred_closure_off :memory data)
         (wasm/return (runtime_make_closure 5 env))
         (wasm/unreachable)))

     ;; ── runtime_juxt — `(juxt f g)` ────────────────────────
     ;; runtime_juxt(f_closure_off, g_closure_off) → closure_off
     ;;
     ;; Build a NEW unary closure that, applied to x, yields the VECTOR
     ;; [f(x) g(x)]. Capture record (class-3 block, off 0 = f, off 4 = g)
     ;; is the env to runtime_make_closure over clo_juxt2 (table idx 6).
     (wasm/defn runtime_juxt {:export true :return :i32}
         [f_closure_off :- :i32 g_closure_off :- :i32]
       (wasm/let [env :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< env 0) (wasm/return env))
         (wasm/i32-store env         f_closure_off :memory data)
         (wasm/i32-store (wasm/+ env 4) g_closure_off :memory data)
         (wasm/return (runtime_make_closure 6 env))
         (wasm/unreachable)))

     ;; ── runtime_partial — `(partial f x)` ──────────────────
     ;; runtime_partial(f2_closure_off, fixed_arg_off) → closure_off
     ;;
     ;; Build a NEW UNARY closure that calls the BINARY f with the
     ;; captured arg prepended: applied to y it computes (f fixed y).
     ;; Capture record (class-3 block, off 0 = f, off 4 = fixed) is the
     ;; env to runtime_make_closure over clo_partial (table idx 7).
     ;; SCOPED: partial of a 2-arg fn fixing exactly 1 arg.
     (wasm/defn runtime_partial {:export true :return :i32}
         [f2_closure_off :- :i32 fixed_arg_off :- :i32]
       (wasm/let [env :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< env 0) (wasm/return env))
         (wasm/i32-store env         f2_closure_off :memory data)
         (wasm/i32-store (wasm/+ env 4) fixed_arg_off  :memory data)
         (wasm/return (runtime_make_closure 7 env))
         (wasm/unreachable)))

     ;; ── THE PATTERN — wiring real user fns + building map/filter ─
     ;;
     ;; Wiring a compiled user fn into the table:
     ;;   1. The per-defn compiler emits
     ;;      each runtime-reachable user fn as a wasm func conforming to
     ;;      TClosure1 — `(arg_off, env_off) → result_off` — exactly like
     ;;      clo_inc/clo_double here. Captures are read from env_off; a
     ;;      no-capture fn ignores it.
     ;;   2. It appends the fn symbol to the `clofns` wasm/elem vector and
     ;;      bumps the wasm/table size, assigning the fn a stable index.
     ;;   3. At the call site that produces the fn VALUE (e.g. `(fn …)` /
     ;;      a defn referenced as a value), it emits
     ;;      `(runtime_make_closure <that-index> <env-block-or-0>)`.
     ;;
     ;; Building map/filter/reduce on runtime_apply:
     ;;   runtime_map(f_closure, coll) →
     ;;     alloc an empty result coll; for each element e in coll:
     ;;       v ← runtime_apply(f_closure, e)        ;; the one primitive
     ;;       result ← runtime_conj(result, v)
     ;;     return result.
     ;;   runtime_filter(pred_closure, coll) → same loop, but
     ;;       (when (truthy? (runtime_apply pred_closure e))
     ;;          conj e) — the predicate returns a BOOL block.
     ;;   runtime_reduce(f_closure2, init, coll) → uses TClosure2
     ;;       `(acc_off, arg_off, env_off) → result_off` (one more :i32
     ;;       param, in the same clofns table — call_indirect picks the
     ;;       signature per call site); acc ← runtime_apply2(f, acc, e) folded over
     ;;       coll. The unary loop above is the map/filter shape verbatim;
     ;;       only the per-element invocation primitive changes.
     ;; The dispatch SHELLS are identical whether the invocation is
     ;; call_indirect (here) or the eval_ir stopgap — only this one
     ;; primitive (runtime_apply) differs: swap the call site, keep the
     ;; loops.

     ;; ════════════════════════════════════════════════════════════
     ;; Higher-order ops. map / filter / reduce
     ;; built directly on runtime_apply (unary) and runtime_apply2
     ;; (binary). Vector input + vector output — the
     ;; map/filter loops seed a fresh vec_create accumulator and fold
     ;; vec_conj_off; reduce folds runtime_apply2 over an arbitrary
     ;; init. The element-read uses vec_nth_off(coll, i) and the count
     ;; bound uses vec_count(coll) — the raw kernel reader/count, NOT
     ;; the runtime_count/runtime_nth value-block wrappers (those mint
     ;; INT32 blocks; here we want raw i32s for the loop counter).
     ;; Every op keeps the VOID-tail convention: a (wasm/return …)
     ;; followed by a terminal (wasm/unreachable).
     ;; ════════════════════════════════════════════════════════════

     ;; ── runtime_map ─────────────────────────────────────────
     ;; runtime_map(f_closure_off, coll_off) → new_vec_off
     ;;
     ;; (map f coll) for a vector coll: alloc an empty result vector,
     ;; then for i in 0..count-1 apply f to element i and conj the
     ;; result. `result` and `i` are loop-carried locals updated by
     ;; wasm/set! inside the wasm/loop; the wasm/block/wasm/br-if pair is the same
     ;; bounded-loop shape vec.vs's trie walks use (vec.vs:179-193).
     (wasm/defn runtime_map {:export true :return :i32}
         [f_closure_off :- :i32 coll_off :- :i32]
       (wasm/let [n      :- :i32 (vec/vec_count coll_off)
               result :- :i32 (vec/vec_create)
               i      :- :i32 0]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i n))
             (wasm/let [e :- :i32 (vec/vec_nth_off coll_off i)
                     v :- :i32 (runtime_apply f_closure_off e)]
               (wasm/set! result (vec/vec_conj_off result v))
               (wasm/set! i (wasm/+ i 1)))
             (wasm/br step)))
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── runtime_filter ──────────────────────────────────────
     ;; runtime_filter(pred_closure_off, coll_off) → new_vec_off
     ;;
     ;; (filter pred coll) for a vector coll: same loop as map, but the
     ;; element e is conj'd only when (pred e) is TRUTHY. pred returns a
     ;; BOOL value block whose 16-byte type-CID at off 0 is BOOL_TRUE_CID
     ;; when true; we discriminate on the low i64 word the same way
     ;; eve_is_nil discriminates NIL (single-word-CID compare). The
     ;; BOOL_TRUE_CID_LO literal mirrors eve.vs's global
     ;; (-6076574518398440533); inlined here since runtime.vs imports
     ;; kernel fns, not kernel globals.
     (wasm/defn runtime_filter {:export true :return :i32}
         [pred_closure_off :- :i32 coll_off :- :i32]
       (wasm/let [n      :- :i32 (vec/vec_count coll_off)
               result :- :i32 (vec/vec_create)
               i      :- :i32 0]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i n))
             (wasm/let [e   :- :i32 (vec/vec_nth_off coll_off i)
                     b   :- :i32 (runtime_apply pred_closure_off e)
                     ;; Truth-check the predicate's BOOL block: its low
                     ;; 32-bit CID word is 0xABABABAB (-1414812757) for
                     ;; BOOL_TRUE vs 0x88888888 for BOOL_FALSE. Compare the
                     ;; i32 word (a plain literal) rather than the full i64
                     ;; CID — the emitter can't place an i64/BigInt literal
                     ;; as a `wasm/=` operand (the BigInt-global registration
                     ;; gap that also blocks the kernel build).
                     lo  :- :i32 (wasm/i32-load b :memory data)]
               (wasm/when (wasm/= lo -1414812757)
                 (wasm/set! result (vec/vec_conj_off result e)))
               (wasm/set! i (wasm/+ i 1)))
             (wasm/br step)))
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── (binary) TClosure2 + clo_add + clofns2 ───────────────────
     ;; TClosure2 = (acc_off:i32, arg_off:i32, env_off:i32) → result_off.
     ;; The reduce sibling of TClosure1: one more :i32 param for the
     ;; accumulator. A second funcref table (clofns2) holds the binary
     ;; callables; runtime_apply2 dispatches into it.
     (wasm/type TClosure2 [:i32 :i32 :i32] :- :i32)

     ;; clo_add(acc_off, arg_off, env_off) → INT32 block holding
     ;; acc+arg. Loads both i32 payloads at off 16, allocs a class-3
     ;; INT32 block, mirrors acc's 16-byte INT32 CID into off 0 (acc is
     ;; itself an INT32 block — same CID source clo_inc uses), stores
     ;; acc+arg at off 16. env_off ignored (no captures).
     (wasm/defn- clo_add {:return :i32} [acc_off :- :i32 arg_off :- :i32 env_off :- :i32]
       (wasm/let [av     :- :i32 (wasm/i32-load (wasm/+ acc_off 16) :memory data)
               bv     :- :i32 (wasm/i32-load (wasm/+ arg_off 16) :memory data)
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result acc_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) (wasm/+ av bv) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_make_closure2(table_index, env_off) → closure_off.
     ;; Identical block shape to runtime_make_closure (the FN_CLOSURE
     ;; block carries a table index + env_off); the index names a slot in
     ;; the shared `clofns` table (clo_add is index 3). The arity is
     ;; recovered at the call site (runtime_apply2 vs runtime_apply).
     (wasm/defn runtime_make_closure2 {:export true :return :i32}
         [table_index :- :i32 env_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_closure_cid result)
         (wasm/i32-store (wasm/+ result 16) table_index :memory data)
         (wasm/i32-store (wasm/+ result 20) env_off     :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_apply2(closure_off, acc_off, arg_off) → result_off.
     ;; The binary call_indirect dispatch: read the closure's table
     ;; index (closure+16) and env (closure+20), then call_indirect into
     ;; clofns2 with the TClosure2 signature (acc_off, arg_off, env_off).
     (wasm/defn runtime_apply2 {:export true :return :i32}
         [closure_off :- :i32 acc_off :- :i32 arg_off :- :i32]
       (wasm/let [idx     :- :i32 (wasm/i32-load (wasm/+ closure_off 16) :memory data)
               env_off :- :i32 (wasm/i32-load (wasm/+ closure_off 20) :memory data)]
         (wasm/return (wasm/call-indirect clofns TClosure2 idx acc_off arg_off env_off))
         (wasm/unreachable)))

     ;; ── runtime_reduce ──────────────────────────────────────
     ;; runtime_reduce(f2_closure_off, init_off, coll_off) → result_off
     ;;
     ;; (reduce f init coll) for a vector coll: acc starts at init; for
     ;; each element e fold acc ← (f acc e) via runtime_apply2. Returns
     ;; the final acc. Empty coll returns init unchanged (the loop body
     ;; never runs).
     ;;
     ;; REDUCED sentinel: the KERNEL loop honors the REDUCED
     ;; value block (RT_REDUCED_TYPE_CID — see the RT-BATCH-PREP region
     ;; at the end of `body`). A REDUCED (f acc e) RESULT short-circuits
     ;; the fold and returns the wrapped value — matching the host leg's
     ;; `_isReduced(acc)` check after each f call. DELIBERATELY NO
     ;; pre-loop init check (measured by execution): the host leg does
     ;; NOT unwrap a reduced
     ;; INIT — `(reduce f (reduced 42) coll)` passes the wrapper object
     ;; to f — so a kernel pre-unwrap would be a divergence.
     ;; A boxed REDUCED init instead rides the apply2 marshal
     ;; round-trip: the trampoline's from-val decodes it back to the host
     ;; {_reduced,_value} wrapper, f receives it exactly as on the host
     ;; leg. This applies to the KERNEL loop only — the host
     ;; reduce loops keep their {_reduced,_value} objects; the two reps
     ;; coexist, which avoids mixing int and offset representations of
     ;; the same reduced value.
     ;; rt_is_reduced is a FORWARD fn ref (the
     ;; ctx pass collects all fn sigs before any body emits — the
     ;; runtime_apply/runtime_apply2 forward-call precedent in this file).
     (wasm/defn runtime_reduce {:export true :return :i32}
         [f2_closure_off :- :i32 init_off :- :i32 coll_off :- :i32]
       (wasm/let [n   :- :i32 (vec/vec_count coll_off)
               acc :- :i32 init_off
               i   :- :i32 0]
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i n))
             (wasm/let [e :- :i32 (vec/vec_nth_off coll_off i)]
               (wasm/set! acc (runtime_apply2 f2_closure_off acc e))
               (wasm/when (rt_is_reduced acc)
                 (wasm/return (wasm/i32-load (wasm/+ acc 16) :memory data)))
               (wasm/set! i (wasm/+ i 1)))
             (wasm/br step)))
         (wasm/return acc)
         (wasm/unreachable)))

     ;; ── runtime_take — `(take n vec)` ──
     ;; First min(n, count) elements into a fresh vector. n_off is an
     ;; INT32 value block (payload at off+16).
     (wasm/defn runtime_take {:export true :return :i32}
         [n_off :- :i32 vec_off :- :i32]
       (wasm/let [n   :- :i32 (wasm/i32-load (wasm/+ n_off 16) :memory data)
               cnt :- :i32 (vec/vec_count vec_off)
               lim :- :i32 0
               i   :- :i32 0
               acc :- :i32 (vec/vec_create)]
         (wasm/set! lim cnt)
         (wasm/when (wasm/< n cnt) (wasm/set! lim n))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i lim))
             (wasm/set! acc (vec/vec_conj_off acc (vec/vec_nth_off vec_off i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/return acc)
         (wasm/unreachable)))

     ;; ── runtime_drop — `(drop n vec)` ──
     ;; All elements from index n onward into a fresh vector (empty when
     ;; n ≥ count, since i starts at n and the guard fires immediately).
     (wasm/defn runtime_drop {:export true :return :i32}
         [n_off :- :i32 vec_off :- :i32]
       (wasm/let [n   :- :i32 (wasm/i32-load (wasm/+ n_off 16) :memory data)
               cnt :- :i32 (vec/vec_count vec_off)
               i   :- :i32 0
               acc :- :i32 (vec/vec_create)]
         (wasm/set! i n)
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i cnt))
             (wasm/set! acc (vec/vec_conj_off acc (vec/vec_nth_off vec_off i)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/return acc)
         (wasm/unreachable)))

     ;; ── runtime_every_p — `(every? pred vec)` ──
     ;; BOOL block: BOOL_TRUE iff (pred e) is truthy for every element.
     ;; Truthiness = the predicate's BOOL block low CID word equals
     ;; BOOL_TRUE's (0xABABABAB / -1414812757), same discriminant filter
     ;; uses. Any non-true flips the accumulator to 0 (no short-circuit —
     ;; correctness over the extra applies, matching runtime_filter's
     ;; straight-line loop).
     (wasm/defn runtime_every_p {:export true :return :i32}
         [pred_off :- :i32 vec_off :- :i32]
       (wasm/let [cnt    :- :i32 (vec/vec_count vec_off)
               i      :- :i32 0
               allt   :- :i32 1
               result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i cnt))
             (wasm/let [b :- :i32 (runtime_apply pred_off (vec/vec_nth_off vec_off i))]
               (wasm/when (wasm/not (wasm/= (wasm/i32-load b :memory data) -1414812757))
                 (wasm/set! allt 0)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (eve/eve_bool_cid allt result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── runtime_some — `(some pred vec)` ───────────────────
     ;; runtime_some(pred_closure_off, vec_off) → result_off
     ;;
     ;; Loop over the vector; apply pred to each element; on the FIRST
     ;; element whose (pred e) is TRUTHY, return THE ELEMENT e. (Clojure's
     ;; `some` returns (pred x)'s value; here we return the element e —
     ;; a known difference.) Truthiness = the predicate's BOOL block low
     ;; CID word equals BOOL_TRUE's 0xABABABAB (-1414812757), the same
     ;; discriminant runtime_filter / runtime_every_p use. If NO element
     ;; is truthy, return a freshly-minted NIL value block (alloc_block 2
     ;; + eve_nil_cid — the same NIL stamp runtime_get uses on a miss).
     ;; Direct op (no closure built); forward-refs runtime_apply.
     (wasm/defn runtime_some {:export true :return :i32}
         [pred_closure_off :- :i32 vec_off :- :i32]
       (wasm/let [n   :- :i32 (vec/vec_count vec_off)
               i   :- :i32 0
               res :- :i32 0]
         (wasm/block done
           (wasm/loop step
             (wasm/br-if done (wasm/>= i n))
             (wasm/let [e :- :i32 (vec/vec_nth_off vec_off i)
                     b :- :i32 (runtime_apply pred_closure_off e)]
               (wasm/when (wasm/= (wasm/i32-load b :memory data) -1414812757)
                 (wasm/set! res e)
                 (wasm/br done)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br step)))
         (wasm/when (wasm/not (wasm/= res 0)) (wasm/return res))
         ;; none truthy → mint a NIL value block.
         (wasm/set! res (alloc/alloc_block 2))
         (wasm/when (wasm/< res 0) (wasm/return res))
         (eve/eve_nil_cid res)
         (wasm/return res)
         (wasm/unreachable)))

     ;; ════════════════════════════════════════════════════════════
     ;; Protocols / multimethods
     ;;
     ;; A method table is a plain HAMT (runtime_method_table = hm_create):
     ;; keys are dispatch values (multimethod) or type keys (protocol),
     ;; values are impl CLOSURES (any block — hm stores it as an ExtCID and
     ;; hm_get_off resolves it back). `extend` assoc's a closure in; the
     ;; dispatch ops look up the closure for the computed key and
     ;; runtime_apply it. No new kernel export, no clofns slot — built
     ;; entirely on the shipped HAMT + closure machinery.
     ;;
     ;; Two dispatch flavours:
     ;;   - runtime_multi_dispatch     — identity dispatch (key = the arg
     ;;     value itself): (defmulti f identity) + (defmethod f v impl).
     ;;   - runtime_protocol_dispatch  — dispatch on the arg's TYPE via
     ;;     runtime_type_key: (defprotocol P (m [this])) + (extend-type T).
     ;; A missing method leaves hm_get_off → NIL and runtime_apply traps
     ;; (Clojure throws "no method"); there is no :default fallback.
     ;; ════════════════════════════════════════════════════════════

     (wasm/defn runtime_method_table {:export true :return :i32} []
       (wasm/return (hamt/hm_create))
       (wasm/unreachable))

     (wasm/defn runtime_method_extend {:export true :return :i32}
         [table_off :- :i32 key_off :- :i32 impl_off :- :i32]
       (wasm/return (hamt/hm_assoc_off table_off key_off impl_off))
       (wasm/unreachable))

     ;; runtime_type_key(x) → INT32 block holding the first i32 of x's
     ;; 16-byte type-CID (off 0). A uniform per-type discriminant: every
     ;; block carries its type-CID at off 0 (invariant B), so two values
     ;; of the same type share this key while different types differ.
     (wasm/defn runtime_type_key {:export true :return :i32} [x_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_int32_cid result)
         (wasm/i32-store (wasm/+ result 16)
                      (wasm/i32-load x_off :memory data) :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; Identity-dispatch multimethod: dispatch on the arg value itself.
     (wasm/defn runtime_multi_dispatch {:export true :return :i32}
         [table_off :- :i32 arg_off :- :i32]
       (wasm/return (runtime_apply (hamt/hm_get_off table_off arg_off) arg_off))
       (wasm/unreachable))

     ;; Protocol dispatch: key = type_key(arg); apply the type's impl.
     (wasm/defn runtime_protocol_dispatch {:export true :return :i32}
         [table_off :- :i32 arg_off :- :i32]
       (wasm/let [key :- :i32 (runtime_type_key arg_off)]
         (wasm/return (runtime_apply (hamt/hm_get_off table_off key) arg_off))
         (wasm/unreachable)))

     ;; ── println / print — the host-IO boundary ──
     ;;
     ;; The runtime computes everything in-wasm and crosses to the host
     ;; only to flush bytes: `host/out(string_bytes, string_length, nl)`.
     ;; println appends a newline (nl=1); print does not (nl=0). Both
     ;; return NIL (the side effect is the output), matching Clojure.
     (wasm/defn runtime_println {:export true :return :i32} [str_off :- :i32]
       (host/out (string/string_bytes_off str_off)
                 (string/string_length str_off) 1)
       (wasm/return (rt_nil))
       (wasm/unreachable))

     ;; ════════════════════════════════════════════════════════════
     ;; Scalar / predicate ops.
     ;;
     ;; The FLOAT64 value-block ABI (box/unbox below) is the f64 VALUE
     ;; surface: the host's `callF`-family marshaler boxes f64 operands
     ;; with runtime_box_f64 and unboxes results with runtime_unbox_f64
     ;; (the `/`, `==`-float, NaN?, infinite? legs). The int-leg
     ;; predicates (pos? neg? zero? even? odd?) and the bit-op compositions
     ;; ride the callPred1 / call / callPred marshalers.
     ;;
     ;; VOID-tail convention (runtime_add): every i32-returning export ends
     ;; `(wasm/return …) (wasm/unreachable)`. The lone f64-returning export
     ;; (runtime_unbox_f64) is a single load expression — the serial_read_f64
     ;; shape (serial.vs): no let, no fall-through wrapper to stabilise.
     ;; ════════════════════════════════════════════════════════════

     ;; ── FLOAT64 value-block ABI ──
     ;; A FLOAT64 block is 24 B: [float64_cid:16][f64 LE:8] at off 16, size
     ;; class 3 (32 B) — the same class INT32/BOOL use (alloc.vs class 3,
     ;; "boxed primitive (16 B hdr + i32/f64/char payload)"; Invariant B header).
     ;; Mirrors INT32 (runtime_add payload + eve_int32_cid stamp).
     ;;
     ;; CID: eve.vs pins INT32/BOOL/NIL/CLOSURE type-CIDs as DELIBERATELY-
     ;; BOGUS placeholder patterns (0xD1D1…/0xAAAA…/…) — none of them is a
     ;; real digest from a value-CID canonicalisation pipeline. eve.vs has no
     ;; eve_float64_cid, so runtime.vs pins its
     ;; OWN FLOAT64 placeholder here in the same convention, distinct from
     ;; every existing pattern (0xF6F6…/0xF4F4…); eve.vs redeclares it for
     ;; slot_store. Nothing needs a REAL content-
     ;; addressed CID here — the callF marshaler round-trips purely through
     ;; the f64 payload; the placeholder satisfies Invariant B's self-
     ;; describing-block shape and stays distinct from INT32 so the
     ;; float?/number? predicates can discriminate.
     (wasm/global RT_FLOAT64_TYPE_CID_LO :- :i64 -651061555542690058N)   ;; 0xF6F6F6F6F6F6F6F6
     (wasm/global RT_FLOAT64_TYPE_CID_HI :- :i64 -795741901218843404N)   ;; 0xF4F4F4F4F4F4F4F4

     ;; rt_f64_cid(out_cid_off) → void — stamp the FLOAT64 type-CID (two
     ;; i64 halves). The f64 analogue of eve_int32_cid (eve.vs); writes
     ;; straight to out_cid_off in $data, no scratch (Invariant A).
     (wasm/defn- rt_f64_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off (wasm/global-get RT_FLOAT64_TYPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8) (wasm/global-get RT_FLOAT64_TYPE_CID_HI) :memory data))

     ;; runtime_box_f64(val) → FLOAT64 block off. NEVER a sentinel: when alloc_block cannot serve the block (the slab is out of
     ;; memory) the body TRAPS (`unreachable`) here, with this function as frame 0 of the backtrace — the callers (the compiled
     ;; pair, the JIT collection modules, 200+ program-runtime rows) treat the answer as a value handle and dereferenced the
     ;; raw -1/-2 at a later load ("memory fault at wasm address 0xfffffffe"; oob-sentinel report, 2026-10-15). This layer
     ;; (runtime.wasm, layer 2: kernel exports and host.* only) cannot write the out-of-memory line — that is program-runtime's
     ;; $slab_full, layer 3 — so the fault is named by its place, not its text.
     ;; The in-wasm `to-int` analogue (to-int allocs class 3, stamps
     ;; eve_int32_cid, writes the i32 payload). Exported so the host's
     ;; `toF64` marshaler boxes a host number with a single wasm call. Alloc
     ;; shape = runtime_add (class 3).
     (wasm/defn runtime_box_f64 {:export true :return :i32} [val :- :f64]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/unreachable))
         (rt_f64_cid result)
         (wasm/f64-store (wasm/+ result 16) val :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_unbox_f64(block_off) → f64 — read the f64 payload at +16.
     ;; The `from-int` analogue. Single-expression f64-return
     ;; body (serial_read_f64 shape, serial.vs) — no VOID-tail.
     (wasm/defn runtime_unbox_f64 {:export true :return :f64} [block_off :- :i32]
       (wasm/f64-load (wasm/+ block_off 16) :memory data))

     ;; runtime_box_i32(val) → INT32 block off. NEVER a sentinel: on an alloc_block failure the body TRAPS (`unreachable`) here,
     ;; as runtime_box_f64 above does and for the same reason (frame 0 of the backtrace is this function, not a later load of -1/-2).
     ;; The in-wasm `to-int` analogue (alloc class 3, stamp
     ;; eve_int32_cid, write the i32 payload). The i32 sibling of
     ;; runtime_box_f64 above — exported so a JIT collection module
     ;; (emit-wat-vector/map/set) boxes an UNBOXED i32 element into
     ;; its slab block with ONE wasm call before vec_conj_off / hm_assoc_off
     ;; (box at the boundary). CID + store mirror runtime_count's
     ;; INT32 result block (eve_int32_cid + i32-store @ +16); alloc shape =
     ;; runtime_box_f64 (class 3).
     (wasm/defn runtime_box_i32 {:export true :return :i32} [val :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/unreachable))
         (eve/eve_int32_cid result)
         (wasm/i32-store (wasm/+ result 16) val :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_unbox_i32(block_off) → i32 — read the i32 payload at +16.
     ;; The `from-int` analogue (knc from-int). Lets the wasmtime
     ;; acceptance leg value-check a boxed-i32 element without the host knc
     ;; decode (a pure-wasm read), and rounds out the box/unbox i32 pair.
     (wasm/defn runtime_unbox_i32 {:export true :return :i32} [block_off :- :i32]
       (wasm/i32-load (wasm/+ block_off 16) :memory data))

     ;; ── LONG (i64) value block + typed i64 ops (U1-D S1) ──
     ;; The proper Clojure integer is a 64-bit long. INT32 blocks stay the
     ;; small-int fast path; a LONG block holds an i64 payload at +16 for
     ;; integers outside i32 range (and is the promotion target below bignum).
     ;; Placeholder type-CID (0xF5.. / 0xF3.. — self-describing, distinct from
     ;; INT32 and the 0xF6../0xF4.. FLOAT64 placeholder), not a real
     ;; content-addressed CID. Shape mirrors runtime_box_f64.
     (wasm/global RT_LONG_TYPE_CID_LO :- :i64 -723401728380766731N)   ;; 0xF5F5F5F5F5F5F5F5
     (wasm/global RT_LONG_TYPE_CID_HI :- :i64 -868082074056920077N)   ;; 0xF3F3F3F3F3F3F3F3

     (wasm/defn- rt_long_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off (wasm/global-get RT_LONG_TYPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8) (wasm/global-get RT_LONG_TYPE_CID_HI) :memory data))

     ;; runtime_box_i64(val) → LONG block off | <0 alloc sentinel. The i64
     ;; analogue of runtime_box_f64; the host's toI64 marshaler passes a
     ;; JS BigInt (the JS↔wasm i64 boundary) for the >i32 long band.
     (wasm/defn runtime_box_i64 {:export true :return :i32} [val :- :i64]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (rt_long_cid result)
         (wasm/i64-store (wasm/+ result 16) val :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ── polymorphic numeric dispatch (U1-D S1) ──────────────────────────
     ;; The whole non-promoting numeric tower IN WASM: runtime_n{add,sub,mul}
     ;; and runtime_n{lt,gt,le,ge,eq} read operand type-tags, apply Clojure
     ;; contagion (int⊕double→double), do exact i64 integer arithmetic with
     ;; overflow→throw (non-promoting Clojure semantics), and RAISE on
     ;; non-numeric. The thin host marshaler only boxes each arg by typeof and
     ;; unboxes the result — no numeric logic on the host. Sentinels (negative, so
     ;; distinct from a valid block offset): -3 = non-numeric operand,
     ;; -4 = integer overflow; box-alloc failure propagates its own <0.
     ;; INT32 CID mirrored from eve.vs INT32_TYPE_CID (a pinned placeholder) so the tag
     ;; read needs no cross-module global.
     (wasm/global RT_INT32_CID_LO :- :i64 -3399988123389603631N)

     ;; tag: 0=int32 1=long 2=float64 3=bignum 4=ratio 5=bigdec -1=non-numeric.
     (wasm/defn- rt_num_tag {:return :i32} [off]
       (wasm/let [lo :- :i64 (wasm/i64-load off :memory data)]
         (wasm/if (wasm/= lo (wasm/global-get RT_INT32_CID_LO)) 0
           (wasm/if (wasm/= lo (wasm/global-get RT_LONG_TYPE_CID_LO)) 1
             (wasm/if (wasm/= lo (wasm/global-get RT_FLOAT64_TYPE_CID_LO)) 2
               (wasm/if (wasm/= lo (wasm/global-get RT_BIGNUM_CID_LO)) 3
                 (wasm/if (wasm/= lo (wasm/global-get RT_RATIO_CID_LO)) 4
                   (wasm/if (wasm/= lo (wasm/global-get RT_BIGDECIMAL_CID_LO)) 5
                     -1))))))))

     ;; read any numeric block as f64 (int32/long widened, float64 loaded,
     ;; bignum lossy-converted, ratio = num/den as f64 for float contagion).
     (wasm/defn- rt_as_f64 {:return :f64} [off]
       (wasm/let [tag :- :i32 (rt_num_tag off)]
         (wasm/if (wasm/= tag 0)
           (wasm/f64-convert-i32 (wasm/i32-load (wasm/+ off 16) :memory data))
           (wasm/if (wasm/= tag 1)
             (wasm/f64-convert-i64 (wasm/i64-load (wasm/+ off 16) :memory data))
             (wasm/if (wasm/= tag 3)
               (bn_to_f64 off)
               (wasm/if (wasm/= tag 4)
                 (wasm/div (bn_to_f64 (ratio_num off)) (bn_to_f64 (ratio_den off)))
                 (wasm/if (wasm/= tag 5)
                   (wasm/div (bn_to_f64 (bd_unscaled off)) (f64_tenpow (bd_scale off)))
                   (wasm/f64-load (wasm/+ off 16) :memory data))))))))

     ;; read an int-ish block (int32 signed-extended, or long) as i64.
     (wasm/defn- rt_as_i64 {:return :i64} [off]
       (wasm/if (wasm/= (rt_num_tag off) 0)
         (wasm/i64-extend-i32-s (wasm/i32-load (wasm/+ off 16) :memory data))
         (wasm/i64-load (wasm/+ off 16) :memory data)))

     ;; checked i64 add/sub/mul → boxed LONG | -4 overflow. add/sub overflow
     ;; via the sign-bit test ((a^r)&(b^r)<0 for add; (a^b)&(a^r)<0 for sub);
     ;; mul via the division round-trip (r/a==b when no overflow, a≠0).
     (wasm/defn- rt_iadd_checked {:return :i32} [ai :- :i64 bi :- :i64]
       (wasm/let [r :- :i64 (wasm/+ ai bi)]
         (wasm/if (wasm/< (wasm/bit-and (wasm/bit-xor ai r) (wasm/bit-xor bi r)) 0N)
           -4
           (runtime_box_i64 r))))

     (wasm/defn- rt_isub_checked {:return :i32} [ai :- :i64 bi :- :i64]
       (wasm/let [r :- :i64 (wasm/- ai bi)]
         (wasm/if (wasm/< (wasm/bit-and (wasm/bit-xor ai bi) (wasm/bit-xor ai r)) 0N)
           -4
           (runtime_box_i64 r))))

     (wasm/defn- rt_imul_checked {:return :i32} [ai :- :i64 bi :- :i64]
       (wasm/let [r :- :i64 (wasm/* ai bi)]
         (wasm/if (wasm/= ai 0N)
           (runtime_box_i64 r)
           (wasm/if (wasm/= (wasm/div r ai) bi)
             (runtime_box_i64 r)
             -4))))

     (wasm/defn runtime_nadd {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [k :- :i32 (rt_pair_kind (rt_num_tag a_off) (rt_num_tag b_off))]
         (wasm/if (wasm/= k -1) -3
           (wasm/if (wasm/= k 1) (runtime_box_f64 (wasm/+ (rt_as_f64 a_off) (rt_as_f64 b_off)))
             (wasm/if (wasm/= k 5) (bd_add (rt_as_bigdec a_off) (rt_as_bigdec b_off))
               (wasm/if (wasm/= k 3) (ratio_add a_off b_off)
                 (wasm/if (wasm/= k 2) (bn_add (rt_as_bignum a_off) (rt_as_bignum b_off))
                   (rt_iadd_checked (rt_as_i64 a_off) (rt_as_i64 b_off)))))))))

     (wasm/defn runtime_nsub {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [k :- :i32 (rt_pair_kind (rt_num_tag a_off) (rt_num_tag b_off))]
         (wasm/if (wasm/= k -1) -3
           (wasm/if (wasm/= k 1) (runtime_box_f64 (wasm/- (rt_as_f64 a_off) (rt_as_f64 b_off)))
             (wasm/if (wasm/= k 5) (bd_sub (rt_as_bigdec a_off) (rt_as_bigdec b_off))
               (wasm/if (wasm/= k 3) (ratio_sub a_off b_off)
                 (wasm/if (wasm/= k 2) (bn_sub (rt_as_bignum a_off) (rt_as_bignum b_off))
                   (rt_isub_checked (rt_as_i64 a_off) (rt_as_i64 b_off)))))))))

     (wasm/defn runtime_nmul {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [k :- :i32 (rt_pair_kind (rt_num_tag a_off) (rt_num_tag b_off))]
         (wasm/if (wasm/= k -1) -3
           (wasm/if (wasm/= k 1) (runtime_box_f64 (wasm/* (rt_as_f64 a_off) (rt_as_f64 b_off)))
             (wasm/if (wasm/= k 5) (bd_mul (rt_as_bigdec a_off) (rt_as_bigdec b_off))
               (wasm/if (wasm/= k 3) (ratio_mul a_off b_off)
                 (wasm/if (wasm/= k 2) (bn_mul (rt_as_bignum a_off) (rt_as_bignum b_off))
                   (rt_imul_checked (rt_as_i64 a_off) (rt_as_i64 b_off)))))))))



     ;; polymorphic comparators → BOOL block | -3 non-numeric. Mixed/float
     ;; compare as f64; int-int compare as i64 (exact beyond f64's 2^53).
     (wasm/defn- rt_ncmp_bool {:return :i32} [pred :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid pred result)
         (wasm/return result)
         (wasm/unreachable)))

     (wasm/defn runtime_nlt {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [k :- :i32 (rt_pair_kind (rt_num_tag a_off) (rt_num_tag b_off))]
         (wasm/if (wasm/= k -1) -3
           (wasm/if (wasm/= k 1) (rt_ncmp_bool (wasm/< (rt_as_f64 a_off) (rt_as_f64 b_off)))
             (wasm/if (wasm/= k 5) (rt_ncmp_bool (wasm/< (bd_cmp (rt_as_bigdec a_off) (rt_as_bigdec b_off)) 0))
               (wasm/if (wasm/= k 3) (rt_ncmp_bool (wasm/< (ratio_cmp a_off b_off) 0))
                 (wasm/if (wasm/= k 2) (rt_ncmp_bool (wasm/< (bn_cmp (rt_as_bignum a_off) (rt_as_bignum b_off)) 0))
                   (rt_ncmp_bool (wasm/< (rt_as_i64 a_off) (rt_as_i64 b_off))))))))))

     (wasm/defn runtime_ngt {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [k :- :i32 (rt_pair_kind (rt_num_tag a_off) (rt_num_tag b_off))]
         (wasm/if (wasm/= k -1) -3
           (wasm/if (wasm/= k 1) (rt_ncmp_bool (wasm/> (rt_as_f64 a_off) (rt_as_f64 b_off)))
             (wasm/if (wasm/= k 5) (rt_ncmp_bool (wasm/> (bd_cmp (rt_as_bigdec a_off) (rt_as_bigdec b_off)) 0))
               (wasm/if (wasm/= k 3) (rt_ncmp_bool (wasm/> (ratio_cmp a_off b_off) 0))
                 (wasm/if (wasm/= k 2) (rt_ncmp_bool (wasm/> (bn_cmp (rt_as_bignum a_off) (rt_as_bignum b_off)) 0))
                   (rt_ncmp_bool (wasm/> (rt_as_i64 a_off) (rt_as_i64 b_off))))))))))

     ;; ── BIGNUM: arbitrary-precision integers in WASM ───────────
     ;; Rep: a class-14 block (10240 B). [0..16) CID; [16..20) sign i32
     ;; (-1/0/+1, 0 iff zero); [20..24) nlimbs i32; [24..) little-endian i32
     ;; magnitude limbs (up to (10240-24)/4 = 2554 limbs ≈ 2^81728). No
     ;; division (the corpus needs none); to-decimal uses limb divmod-by-1e9.
     ;; CID placeholder mirrors the FLOAT64 pattern (nothing reads it besides
     ;; rt_num_tag's low-half compare); distinct from INT32/LONG/FLOAT64.
     (wasm/global RT_BIGNUM_CID_LO :- :i64 -506097522914230529N)  ;; 0xF8F9FAFBFCFDFEFF placeholder
     (wasm/global BN_LIMB_OFF :- :i32 24)
     (wasm/global BN_MAX_LIMBS :- :i32 2554)

     (wasm/defn- bn_sign {:return :i32} [off] (wasm/i32-load (wasm/+ off 16) :memory data))
     (wasm/defn- bn_nlimbs {:return :i32} [off] (wasm/i32-load (wasm/+ off 20) :memory data))
     (wasm/defn- bn_set_sign {:return :none} [off v] (wasm/i32-store (wasm/+ off 16) v :memory data))
     (wasm/defn- bn_set_nlimbs {:return :none} [off v] (wasm/i32-store (wasm/+ off 20) v :memory data))
     (wasm/defn- bn_limb {:return :i32} [off i]
       (wasm/i32-load (wasm/+ (wasm/+ off (wasm/global-get BN_LIMB_OFF)) (wasm/* i 4)) :memory data))
     (wasm/defn- bn_set_limb {:return :none} [off i v]
       (wasm/i32-store (wasm/+ (wasm/+ off (wasm/global-get BN_LIMB_OFF)) (wasm/* i 4)) v :memory data))

     ;; alloc + stamp a fresh bignum block (sign 0, nlimbs 0). <0 on alloc fail.
     (wasm/defn- bn_alloc {:return :i32} []
       (wasm/let [off :- :i32 (alloc/alloc_block 14)]
         (wasm/when (wasm/< off 0) (wasm/return off))
         (wasm/i64-store off (wasm/global-get RT_BIGNUM_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ off 8) (wasm/global-get RT_BIGNUM_CID_LO) :memory data)
         (bn_set_sign off 0)
         (bn_set_nlimbs off 0)
         (wasm/return off)
         (wasm/unreachable)))

     ;; drop leading zero limbs; if magnitude is zero, force sign 0.
     (wasm/defn- bn_normalize {:return :none} [off]
       (wasm/let [n :- :i32 (bn_nlimbs off)]
         (wasm/block done
           (wasm/loop trim
             (wasm/br-if done (wasm/<= n 0))
             (wasm/br-if done (wasm/not= (bn_limb off (wasm/- n 1)) 0))
             (wasm/set! n (wasm/- n 1))
             (wasm/br trim)))
         (bn_set_nlimbs off n)
         (wasm/when (wasm/= n 0) (bn_set_sign off 0))))

     ;; bignum from an i64 (used for long-overflow promotion + int operands).
     (wasm/defn- bn_from_i64 {:return :i32} [v :- :i64]
       (wasm/let [off :- :i32 (bn_alloc)
               mag :- :i64 0]
         (wasm/when (wasm/< off 0) (wasm/return off))
         (wasm/when (wasm/= v 0N) (wasm/return off))
         (wasm/set! mag (wasm/if (wasm/< v 0N) (wasm/- 0N v) v))
         (bn_set_sign off (wasm/if (wasm/< v 0N) -1 1))
         (bn_set_limb off 0 (wasm/i32-wrap-i64 mag))
         (bn_set_limb off 1 (wasm/i32-wrap-i64 (wasm/shr-u mag 32N)))
         (bn_set_nlimbs off 2)
         (bn_normalize off)
         (wasm/return off)
         (wasm/unreachable)))

     ;; compare magnitudes (ignore sign): -1 / 0 / 1.
     (wasm/defn- bn_cmp_mag {:return :i32} [a b]
       (wasm/let [na :- :i32 (bn_nlimbs a) nb :- :i32 (bn_nlimbs b) i :- :i32 0]
         (wasm/when (wasm/> na nb) (wasm/return 1))
         (wasm/when (wasm/< na nb) (wasm/return -1))
         (wasm/set! i (wasm/- na 1))
         (wasm/block done
           (wasm/loop scan
             (wasm/br-if done (wasm/< i 0))
             (wasm/when (wasm/>u (bn_limb a i) (bn_limb b i)) (wasm/return 1))
             (wasm/when (wasm/<u (bn_limb a i) (bn_limb b i)) (wasm/return -1))
             (wasm/set! i (wasm/- i 1))
             (wasm/br scan)))
         (wasm/return 0)
         (wasm/unreachable)))

     ;; signed compare of two bignums: -1 / 0 / 1.
     (wasm/defn- bn_cmp {:return :i32} [a b]
       (wasm/let [sa :- :i32 (bn_sign a) sb :- :i32 (bn_sign b)]
         (wasm/when (wasm/< sa sb) (wasm/return -1))
         (wasm/when (wasm/> sa sb) (wasm/return 1))
         (wasm/when (wasm/= sa 0) (wasm/return 0))
         ;; same nonzero sign → magnitude compare, flipped for negatives
         (wasm/return (wasm/* sa (bn_cmp_mag a b)))
         (wasm/unreachable)))

     ;; dst = |a| + |b| (ignore signs). Carry via i64 accumulation. Writes the
     ;; carry-out limb unconditionally then normalizes (trims a zero limb).
     (wasm/defn- bn_add_mag {:return :i32} [a b]
       (wasm/let [na :- :i32 (bn_nlimbs a) nb :- :i32 (bn_nlimbs b)
               n :- :i32 0 i :- :i32 0 carry :- :i64 0 sum :- :i64 0
               dst :- :i32 (bn_alloc)]
         (wasm/when (wasm/< dst 0) (wasm/return dst))
         (wasm/set! n (wasm/if (wasm/>= na nb) na nb))
         (wasm/block done
           (wasm/loop addl
             (wasm/br-if done (wasm/>= i n))
             (wasm/set! sum (wasm/+ (wasm/+ (wasm/if (wasm/< i na) (wasm/i64-extend-i32-u (bn_limb a i)) 0N)
                                   (wasm/if (wasm/< i nb) (wasm/i64-extend-i32-u (bn_limb b i)) 0N))
                              carry))
             (bn_set_limb dst i (wasm/i32-wrap-i64 sum))
             (wasm/set! carry (wasm/shr-u sum 32N))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br addl)))
         (bn_set_limb dst n (wasm/i32-wrap-i64 carry))
         (bn_set_nlimbs dst (wasm/+ n 1))
         (bn_normalize dst)
         (wasm/return dst)
         (wasm/unreachable)))

     ;; dst = |a| - |b|, REQUIRES |a| >= |b|. Borrow via i64 (negative → +2^32).
     (wasm/defn- bn_sub_mag {:return :i32} [a b]
       (wasm/let [na :- :i32 (bn_nlimbs a) nb :- :i32 (bn_nlimbs b)
               i :- :i32 0 borrow :- :i64 0 d :- :i64 0
               dst :- :i32 (bn_alloc)]
         (wasm/when (wasm/< dst 0) (wasm/return dst))
         (wasm/block done
           (wasm/loop subl
             (wasm/br-if done (wasm/>= i na))
             (wasm/set! d (wasm/- (wasm/- (wasm/i64-extend-i32-u (bn_limb a i))
                                 (wasm/if (wasm/< i nb) (wasm/i64-extend-i32-u (bn_limb b i)) 0N))
                            borrow))
             (bn_set_limb dst i (wasm/i32-wrap-i64 d))
             (wasm/set! borrow (wasm/i64-extend-i32-u (wasm/< d 0N)))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br subl)))
         (bn_set_nlimbs dst na)
         (bn_normalize dst)
         (wasm/return dst)
         (wasm/unreachable)))

     ;; set dst's sign (when dst is a real block) and return it — one value.
     (wasm/defn- bn_signed {:return :i32} [dst sign]
       (wasm/when (wasm/>= dst 0) (bn_set_sign dst sign))
       (wasm/return dst)
       (wasm/unreachable))

     ;; signed add. sa/sb 0 → return the other operand (immutable, alias ok).
     ;; Single-body wasm/when + wasm/if-value + bn_signed only (the proven idiom;
     ;; no wasm/do / wasm/nop-branch, which fail emit).
     (wasm/defn- bn_add {:return :i32} [a b]
       (wasm/let [sa :- :i32 (bn_sign a) sb :- :i32 (bn_sign b) c :- :i32 0]
         (wasm/when (wasm/= sa 0) (wasm/return b))
         (wasm/when (wasm/= sb 0) (wasm/return a))
         (wasm/when (wasm/= sa sb) (wasm/return (bn_signed (bn_add_mag a b) sa)))
         ;; opposite signs → subtract smaller magnitude from larger
         (wasm/set! c (bn_cmp_mag a b))
         (wasm/when (wasm/= c 0) (wasm/return (bn_alloc)))   ;; equal magnitudes cancel → zero
         (wasm/when (wasm/> c 0) (wasm/return (bn_signed (bn_sub_mag a b) sa)))
         (wasm/return (bn_signed (bn_sub_mag b a) sb))
         (wasm/unreachable)))

     ;; signed subtract = a + (-b): flip b's sign into a temp view via add.
     (wasm/defn- bn_sub {:return :i32} [a b]
       (wasm/let [sb :- :i32 (bn_sign b) neg :- :i32 0 r :- :i32 0]
         (wasm/when (wasm/= sb 0) (wasm/return a))
         (bn_set_sign b (wasm/* sb -1))   ;; temporarily negate b
         (wasm/set! r (bn_add a b))
         (bn_set_sign b sb)            ;; restore
         (wasm/return r)
         (wasm/unreachable)))

     ;; signed multiply, schoolbook. dst limbs MUST be zeroed first (alloc
     ;; returns stale bytes — rule 12: the builder inits every field).
     (wasm/defn- bn_mul {:return :i32} [a b]
       (wasm/let [na :- :i32 (bn_nlimbs a) nb :- :i32 (bn_nlimbs b)
               sa :- :i32 (bn_sign a) sb :- :i32 (bn_sign b)
               nt :- :i32 0 i :- :i32 0 j :- :i32 0 k :- :i32 0
               carry :- :i64 0 p :- :i64 0 dst :- :i32 (bn_alloc)]
         (wasm/when (wasm/< dst 0) (wasm/return dst))
         (wasm/when (wasm/or (wasm/= sa 0) (wasm/= sb 0)) (wasm/return dst))   ;; zero product
         (wasm/set! nt (wasm/+ na nb))
         ;; zero dst limbs [0..nt)
         (wasm/block zd (wasm/loop zl (wasm/br-if zd (wasm/>= k nt)) (bn_set_limb dst k 0) (wasm/set! k (wasm/+ k 1)) (wasm/br zl)))
         (wasm/block iouter
           (wasm/loop iloop
             (wasm/br-if iouter (wasm/>= i na))
             (wasm/set! carry 0N)
             (wasm/set! j 0)
             (wasm/block jinner
               (wasm/loop jloop
                 (wasm/br-if jinner (wasm/>= j nb))
                 (wasm/set! p (wasm/+ (wasm/+ (wasm/* (wasm/i64-extend-i32-u (bn_limb a i))
                                          (wasm/i64-extend-i32-u (bn_limb b j)))
                                     (wasm/i64-extend-i32-u (bn_limb dst (wasm/+ i j))))
                                carry))
                 (bn_set_limb dst (wasm/+ i j) (wasm/i32-wrap-i64 p))
                 (wasm/set! carry (wasm/shr-u p 32N))
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br jloop)))
             (bn_set_limb dst (wasm/+ i nb) (wasm/i32-wrap-i64 carry))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br iloop)))
         (bn_set_nlimbs dst nt)
         (bn_set_sign dst (wasm/* sa sb))
         (bn_normalize dst)
         (wasm/return dst)
         (wasm/unreachable)))

     ;; ── bignum division + gcd (RB0) ─────────────────────────────────────
     ;; bn_divmod_mag(a, b, q_out): magnitude long division |a| ÷ |b|, b ≠ 0.
     ;; Builds the quotient magnitude into the caller's q_out (zeroed + sized
     ;; here) and RETURNS a fresh remainder block r with 0 ≤ |r| < |b| (sign +1
     ;; when nonzero). Binary (bit-by-bit) long division — correctness-first,
     ;; reusing bn_cmp_mag. r and q_out are blocks we own; mutated in place
     ;; (rule 12: the builder overwrites every field, never a memset-on-reuse).
     ;; Multi-statement conditionals use wasm/block+wasm/br-if skip (the proven emit
     ;; idiom; multi-body wasm/when / wasm/do do not emit).
     (wasm/defn- bn_divmod_mag {:return :i32} [a b q_out]
       (wasm/let [na :- :i32 (bn_nlimbs a) nb :- :i32 (bn_nlimbs b)
               r  :- :i32 (bn_alloc)
               i  :- :i32 0 j :- :i32 0
               nr :- :i32 0 carry :- :i32 0 nv :- :i32 0
               borrow :- :i64 0 d :- :i64 0 qi :- :i32 0]
         (wasm/when (wasm/< r 0) (wasm/return r))
         ;; zero + size q_out to na limbs (alloc hands back stale bytes)
         (wasm/block zq (wasm/loop zql (wasm/br-if zq (wasm/>= j na)) (bn_set_limb q_out j 0) (wasm/set! j (wasm/+ j 1)) (wasm/br zql)))
         (bn_set_nlimbs q_out na)
         (bn_set_sign q_out 0)
         (wasm/set! i (wasm/- (wasm/* na 32) 1))
         (wasm/block outer
           (wasm/loop bits
             (wasm/br-if outer (wasm/< i 0))
             ;; r = (r << 1) | bit_i(a)
             (wasm/set! carry (wasm/and (wasm/shr-u (bn_limb a (wasm/shr-u i 5)) (wasm/and i 31)) 1))
             (wasm/set! j 0)
             (wasm/block shend
               (wasm/loop shl
                 (wasm/br-if shend (wasm/>= j nr))
                 (wasm/set! nv (wasm/or (wasm/shl (bn_limb r j) 1) carry))
                 (wasm/set! carry (wasm/shr-u (bn_limb r j) 31))
                 (bn_set_limb r j nv)
                 (wasm/set! j (wasm/+ j 1))
                 (wasm/br shl)))
             (wasm/block nocarry
               (wasm/br-if nocarry (wasm/= carry 0))
               (bn_set_limb r nr carry)
               (wasm/set! nr (wasm/+ nr 1)))
             (bn_set_nlimbs r nr)
             (bn_set_sign r 1)
             (bn_normalize r)
             (wasm/set! nr (bn_nlimbs r))
             ;; if |r| >= |b|: r -= b (in place) and set bit i of the quotient
             (wasm/block skip
               (wasm/br-if skip (wasm/< (bn_cmp_mag r b) 0))
               (wasm/set! borrow 0N)
               (wasm/set! j 0)
               (wasm/block subend
                 (wasm/loop subl
                   (wasm/br-if subend (wasm/>= j nr))
                   (wasm/set! d (wasm/- (wasm/- (wasm/i64-extend-i32-u (bn_limb r j))
                                       (wasm/if (wasm/< j nb) (wasm/i64-extend-i32-u (bn_limb b j)) 0N))
                                  borrow))
                   (bn_set_limb r j (wasm/i32-wrap-i64 d))
                   (wasm/set! borrow (wasm/i64-extend-i32-u (wasm/< d 0N)))
                   (wasm/set! j (wasm/+ j 1))
                   (wasm/br subl)))
               (bn_set_nlimbs r nr)
               (bn_set_sign r 1)
               (bn_normalize r)
               (wasm/set! nr (bn_nlimbs r))
               (wasm/set! qi (wasm/shr-u i 5))
               (bn_set_limb q_out qi (wasm/or (bn_limb q_out qi) (wasm/shl 1 (wasm/and i 31)))))
             (wasm/set! i (wasm/- i 1))
             (wasm/br bits)))
         (bn_normalize q_out)
         (wasm/when (wasm/> (bn_nlimbs q_out) 0) (bn_set_sign q_out 1))
         (wasm/return r)
         (wasm/unreachable)))

     ;; gcd of magnitudes (Euclid). Returns a bignum whose MAGNITUDE is
     ;; gcd(|a|,|b|); sign is unspecified (callers use the magnitude). Inputs
     ;; are never mutated. Zero test via nlimbs (remainder blocks carry sign +1
     ;; when nonzero, 0 when zero — the loop exits on a zero-magnitude y).
     (wasm/defn- bn_gcd {:return :i32} [a b]
       (wasm/let [x :- :i32 a y :- :i32 b q :- :i32 0 r :- :i32 0]
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/= (bn_nlimbs y) 0))
             (wasm/set! q (bn_alloc))
             (wasm/when (wasm/< q 0) (wasm/return q))
             (wasm/set! r (bn_divmod_mag x y q))
             (wasm/when (wasm/< r 0) (wasm/return r))
             (wasm/set! x y)
             (wasm/set! y r)
             (wasm/br lp)))
         (wasm/return x)
         (wasm/unreachable)))

     ;; magnitude quotient |a|÷|b| (b≠0), sign +1 when nonzero.
     (wasm/defn- bn_div_mag {:return :i32} [a b]
       (wasm/let [q :- :i32 (bn_alloc) r :- :i32 0]
         (wasm/when (wasm/< q 0) (wasm/return q))
         (wasm/set! r (bn_divmod_mag a b q))
         (wasm/when (wasm/< r 0) (wasm/return r))
         (wasm/return q)
         (wasm/unreachable)))


     ;; bignum → f64 (lossy; for float contagion bignum⊕double→double).
     (wasm/defn- bn_to_f64 {:return :f64} [off]
       (wasm/let [n :- :i32 (bn_nlimbs off) i :- :i32 0 acc :- :f64 0.0 scale :- :f64 1.0]
         (wasm/block done
           (wasm/loop l
             (wasm/br-if done (wasm/>= i n))
             (wasm/set! acc (wasm/+ acc (wasm/* (wasm/f64-convert-i64 (wasm/i64-extend-i32-u (bn_limb off i))) scale)))
             (wasm/set! scale (wasm/* scale 4294967296.0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br l)))
         (wasm/* acc (wasm/f64-convert-i32 (bn_sign off)))))

     ;; promote any int-ish/bignum block to a bignum block (bignum → itself).
     (wasm/defn- rt_as_bignum {:return :i32} [off]
       (wasm/if (wasm/= (rt_num_tag off) 3) off (bn_from_i64 (rt_as_i64 off))))

     ;; operand-pair kind: -1 non-numeric, 1 float, 5 bigdec, 3 ratio, 2 bignum,
     ;; 0 int/long. Precedence float > bigdec > ratio > bignum > int (Clojure:
     ;; double contaminates all → double; bigdec drags int/bignum → bigdec).
     ;; ratio⊕bigdec goes to the host arm (-1): exact conversion can be
     ;; non-terminating and needs a MathContext — rare, out of scope here.
     (wasm/defn- rt_pair_kind {:return :i32} [ta tb]
       (wasm/if (wasm/or (wasm/< ta 0) (wasm/< tb 0)) -1
         (wasm/if (wasm/or (wasm/and (wasm/= ta 4) (wasm/= tb 5)) (wasm/and (wasm/= ta 5) (wasm/= tb 4))) -1
           (wasm/if (wasm/or (wasm/= ta 2) (wasm/= tb 2)) 1
             (wasm/if (wasm/or (wasm/= ta 5) (wasm/= tb 5)) 5
               (wasm/if (wasm/or (wasm/= ta 4) (wasm/= tb 4)) 3
                 (wasm/if (wasm/or (wasm/= ta 3) (wasm/= tb 3)) 2
                   0)))))))


     ;; ── RATIO: exact rationals in WASM ────────────────────────
     ;; Rep: a class-3 block. [0..16) CID (RT_RATIO_CID_LO); [16..20) num_off
     ;; i32 → a bignum block (carries the sign); [20..24) den_off i32 → a
     ;; bignum block (always +, magnitude > 1). den==1 collapses to the integer
     ;; (never a 1-denominator ratio), num==0 → integer 0. Reduced by gcd at
     ;; construction. Non-numeric sentinel -3 on a zero denominator.
     (wasm/global RT_RATIO_CID_LO :- :i64 -361700864190383366N)  ;; 0xFAFA…FA, distinct

     (wasm/defn- ratio_num {:return :i32} [off] (wasm/i32-load (wasm/+ off 16) :memory data))
     (wasm/defn- ratio_den {:return :i32} [off] (wasm/i32-load (wasm/+ off 20) :memory data))

     ;; magnitude == 1 ? (a normalized bignum: nlimbs 1, limb0 1)
     (wasm/defn- bn_is_one {:return :i32} [off]
       (wasm/if (wasm/= (bn_nlimbs off) 1) (wasm/= (bn_limb off 0) 1) 0))

     ;; collapse a bignum to the NATURAL numeric type: int32 when it fits ±2^31,
     ;; long (i64) when it fits ±(2^63−1), else the bignum unchanged. So an
     ;; exact integer result of ratio reduction / division reads back as a JS
     ;; number/small-long (Clojure: (/ 6 3) → 2, not 2N), not a BigInt.
     (wasm/defn- bn_to_num {:return :i32} [off]
       (wasm/let [n :- :i32 (bn_nlimbs off) s :- :i32 (bn_sign off)
               hi :- :i64 0 mag :- :i64 0 v :- :i64 0]
         (wasm/when (wasm/= s 0) (wasm/return (runtime_box_i32 0)))
         (wasm/when (wasm/> n 2) (wasm/return off))
         (wasm/when (wasm/= n 2) (wasm/set! hi (wasm/i64-extend-i32-u (bn_limb off 1))))
         (wasm/set! mag (wasm/or (wasm/i64-extend-i32-u (bn_limb off 0)) (wasm/shl hi 32N)))
         (wasm/when (wasm/< mag 0N) (wasm/return off))          ;; magnitude ≥ 2^63 → keep bignum
         (wasm/set! v (wasm/if (wasm/< s 0) (wasm/- 0N mag) mag))
         (wasm/if (wasm/and (wasm/>= v -2147483648N) (wasm/<= v 2147483647N))
           (runtime_box_i32 (wasm/i32-wrap-i64 v))
           (runtime_box_i64 v))))

     ;; reduce num_bn/den_bn to lowest terms → a RATIO block, or the collapsed
     ;; integer bignum when the denominator reduces to 1 (incl. num==0 → 0).
     ;; num_bn/den_bn are bignum blocks (any sign); den_bn must be nonzero.
     ;; bn_div_mag / bn_gcd work on magnitudes; the sign is applied to the
     ;; reduced numerator (den is forced +).
     (wasm/defn- ratio_reduce {:return :i32} [num_bn den_bn]
       (wasm/let [sn :- :i32 (bn_sign num_bn) sd :- :i32 (bn_sign den_bn)
               g :- :i32 0 nn :- :i32 0 dd :- :i32 0 rat :- :i32 0]
         (wasm/when (wasm/= sd 0) (wasm/return -3))            ;; /0 → non-numeric sentinel
         (wasm/set! g (bn_gcd num_bn den_bn))
         (wasm/when (wasm/< g 0) (wasm/return g))
         (wasm/set! nn (bn_div_mag num_bn g))
         (wasm/when (wasm/< nn 0) (wasm/return nn))
         (wasm/set! dd (bn_div_mag den_bn g))
         (wasm/when (wasm/< dd 0) (wasm/return dd))
         (bn_set_sign nn (wasm/* sn sd))                 ;; combined sign (0 when num 0)
         (bn_set_sign dd 1)
         (wasm/when (bn_is_one dd) (wasm/return (bn_to_num nn)))  ;; den 1 → natural integer
         (wasm/set! rat (alloc/alloc_block 3))
         (wasm/when (wasm/< rat 0) (wasm/return rat))
         (wasm/i64-store rat (wasm/global-get RT_RATIO_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ rat 8) (wasm/global-get RT_RATIO_CID_LO) :memory data)
         (wasm/i32-store (wasm/+ rat 16) nn :memory data)
         (wasm/i32-store (wasm/+ rat 20) dd :memory data)
         (wasm/return rat)
         (wasm/unreachable)))

     ;; ── RB2 ratio arithmetic + contagion ────────────────────────────────
     ;; A non-ratio operand reads as n/1 (numerator = itself as bignum, den 1).
     (wasm/defn- bn_one {:return :i32} [] (bn_from_i64 1N))
     (wasm/defn- rt_rnum {:return :i32} [off]
       (wasm/if (wasm/= (rt_num_tag off) 4) (ratio_num off) (rt_as_bignum off)))
     (wasm/defn- rt_rden {:return :i32} [off]
       (wasm/if (wasm/= (rt_num_tag off) 4) (ratio_den off) (bn_one)))
     ;; a/b + c/d = (a·d + c·b)/(b·d); a/b − c/d = (a·d − c·b)/(b·d);
     ;; a/b · c/d = (a·c)/(b·d). Denominators are +, so b·d is +; ratio_reduce
     ;; moves the sign to the numerator and collapses den==1 to an integer.
     (wasm/defn- ratio_add {:return :i32} [a b]
       (ratio_reduce (bn_add (bn_mul (rt_rnum a) (rt_rden b)) (bn_mul (rt_rnum b) (rt_rden a)))
                     (bn_mul (rt_rden a) (rt_rden b))))
     (wasm/defn- ratio_sub {:return :i32} [a b]
       (ratio_reduce (bn_sub (bn_mul (rt_rnum a) (rt_rden b)) (bn_mul (rt_rnum b) (rt_rden a)))
                     (bn_mul (rt_rden a) (rt_rden b))))
     (wasm/defn- ratio_mul {:return :i32} [a b]
       (ratio_reduce (bn_mul (rt_rnum a) (rt_rnum b)) (bn_mul (rt_rden a) (rt_rden b))))
     ;; signed compare a/b ? c/d → sign(a·d − c·b) (dens +): -1/0/1.
     (wasm/defn- ratio_cmp {:return :i32} [a b]
       (bn_cmp (bn_mul (rt_rnum a) (rt_rden b)) (bn_mul (rt_rnum b) (rt_rden a))))


     ;; ── BIGDECIMAL: arbitrary-precision decimals in WASM ───────
     ;; Rep: a class-3 block. [0..16) CID (RT_BIGDECIMAL_CID_LO); [16..20)
     ;; scale i32 (≥0); [20..24) unscaled_off i32 → a bignum block (carries the
     ;; sign). Value = unscaled × 10^(−scale). Scale is significant (Clojure
     ;; keeps trailing zeros: 1.50M scale 2 ≠ 1.5M scale 1 by scale, = by value).
     (wasm/global RT_BIGDECIMAL_CID_LO :- :i64 -289360691352306693N)  ;; 0xFBFB…FB, distinct

     (wasm/defn- bd_scale {:return :i32} [off] (wasm/i32-load (wasm/+ off 16) :memory data))
     (wasm/defn- bd_unscaled {:return :i32} [off] (wasm/i32-load (wasm/+ off 20) :memory data))
     (wasm/defn- bd_make {:return :i32} [unscaled_off scale]
       (wasm/let [off :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< off 0) (wasm/return off))
         (wasm/i64-store off (wasm/global-get RT_BIGDECIMAL_CID_LO) :memory data)
         (wasm/i64-store (wasm/+ off 8) (wasm/global-get RT_BIGDECIMAL_CID_LO) :memory data)
         (wasm/i32-store (wasm/+ off 16) scale :memory data)
         (wasm/i32-store (wasm/+ off 20) unscaled_off :memory data)
         (wasm/return off)
         (wasm/unreachable)))

     ;; 10^k helpers: as a bignum (scale alignment) and as f64 (contagion).
     (wasm/defn- bn_ten {:return :i32} [] (bn_from_i64 10N))
     (wasm/defn- bn_tenpow {:return :i32} [k]
       (wasm/let [r :- :i32 (bn_from_i64 1N) ten :- :i32 (bn_ten) i :- :i32 0]
         (wasm/when (wasm/< r 0) (wasm/return r))
         (wasm/block done (wasm/loop lp (wasm/br-if done (wasm/>= i k)) (wasm/set! r (bn_mul r ten)) (wasm/set! i (wasm/+ i 1)) (wasm/br lp)))
         (wasm/return r)
         (wasm/unreachable)))
     (wasm/defn- bn_mul_pow10 {:return :i32} [a k]
       (wasm/if (wasm/= k 0) a (bn_mul a (bn_tenpow k))))
     (wasm/defn- f64_tenpow {:return :f64} [k]
       (wasm/let [r :- :f64 1.0 i :- :i32 0]
         (wasm/block done (wasm/loop lp (wasm/br-if done (wasm/>= i k)) (wasm/set! r (wasm/* r 10.0)) (wasm/set! i (wasm/+ i 1)) (wasm/br lp)))
         r))

     ;; promote int/long/bignum → bigdec (scale 0); bigdec → itself. (A ratio
     ;; never reaches here — rt_pair_kind defers ratio⊕bigdec to the host arm.)
     (wasm/defn- rt_as_bigdec {:return :i32} [off]
       (wasm/if (wasm/= (rt_num_tag off) 5) off (bd_make (rt_as_bignum off) 0)))

     ;; add/sub align to the larger scale (multiply the shallower unscaled by
     ;; 10^Δscale); mul adds scales; cmp cross-multiplies by the other's 10^scale.
     (wasm/defn- bd_add {:return :i32} [a b]
       (wasm/let [sa :- :i32 (bd_scale a) sb :- :i32 (bd_scale b) s :- :i32 0]
         (wasm/set! s (wasm/if (wasm/>= sa sb) sa sb))
         (bd_make (bn_add (bn_mul_pow10 (bd_unscaled a) (wasm/- s sa))
                          (bn_mul_pow10 (bd_unscaled b) (wasm/- s sb))) s)))
     (wasm/defn- bd_sub {:return :i32} [a b]
       (wasm/let [sa :- :i32 (bd_scale a) sb :- :i32 (bd_scale b) s :- :i32 0]
         (wasm/set! s (wasm/if (wasm/>= sa sb) sa sb))
         (bd_make (bn_sub (bn_mul_pow10 (bd_unscaled a) (wasm/- s sa))
                          (bn_mul_pow10 (bd_unscaled b) (wasm/- s sb))) s)))
     (wasm/defn- bd_mul {:return :i32} [a b]
       (bd_make (bn_mul (bd_unscaled a) (bd_unscaled b)) (wasm/+ (bd_scale a) (bd_scale b))))
     (wasm/defn- bd_cmp {:return :i32} [a b]
       (bn_cmp (bn_mul (bd_unscaled a) (bn_tenpow (bd_scale b)))
               (bn_mul (bd_unscaled b) (bn_tenpow (bd_scale a)))))


     ;; ── Async atomics (promises) — DELETED (Act 8 U4: runtime_promise/runtime_deliver for V18, D8-9; then, per D8-10 Q7,
     ;; runtime_realized_p, runtime_promise_deref, runtime_promise_state_addr, runtime_promise_await and the PROMISE_*
     ;; globals). Nothing could mint the PROMISE block they read once runtime_promise went, and no core.vs / host /
     ;; ground.json / vocab / .names row and no shipped module names any of them (rule 13: dead code is deleted). The
     ;; corpus promise is core.vs prog-h-promise-* over its own ephemeral atom (Act 1 Y2 ef512c4be0).

     ;; ════════════════════════════════════════════════════════════
     ;; Eager collection & HOF long tail.
     ;;
     ;; (Its three families — runtime_second, the runtime_not_every_p /
     ;; runtime_not_any_p negated scans, and the runtime_meta_* side-table —
     ;; were deleted as dead in Act 8 U7, D8-12; what follows is the rest.)
     ;;
     ;; VOID-tail convention throughout (explicit (wasm/return …) + a
     ;; terminal (wasm/unreachable), the Fan-out shape).
     ;; ════════════════════════════════════════════════════════════

     ;; ════════════════════════════════════════════════════════════
     ;; Lazy-seq pipeline: scalar-domain ops over the lazy carrier.
     ;;
     ;; SCALAR-DOMAIN wiring over the lazy carrier (lazy.vs). The 20
     ;; seq-tail producers (map/filter/range/…) are handled on the host;
     ;; what is routed here is
     ;; predicates that collapse to a scalar, and the EAGER chunk family
     ;; (built via explicit lazy_chunk_* exports, NOT eval_ir —
     ;; per lazy.vs, "a chunk is EAGER … needs no realize-once CAS").
     ;;
     ;; OFFSET-AS-INT32-VALUE-BLOCK bridge: a carrier block lives at a
     ;; slab offset; the handle's marshalers move it as an INT32
     ;; value block — to-int(off) in (payload @ +16), from-int(result)
     ;; out — so these take/return the offset via +16, the same shape as
     ;; runtime_add, through the callPred1 / call1 marshalers.
     ;; VOID-tail convention (runtime_add).
     ;; ════════════════════════════════════════════════════════════

     ;; ════════════════════════════════════════════════════════════
     ;; WASM-emission runtime-op exports: truth_ / _valEq / invoke /
     ;;   _wrapFn as kernel ops, so the JIT's emitted wasm reaches them
     ;;   without a host import.
     ;;
     ;; The `$.*` ops the WASM emitter reaches (runtime_truth_ and
     ;; runtime_invoke were deleted as dead in Act 8 U7, D8-12). Each is
     ;; ADDITIVE and reuses existing machinery — no
     ;; new import, no second equality, no new closure allocator:
     ;;   • runtime_val_eq  — universal value-equality → BOOL block
     ;;     (runtime_lt convention). REPLAYS eval.vs's IR_OP_VALUE_EQ
     ;;     — the kernel's ONE structural equality — over
     ;;     read_block_type_tag (imported); it does not author a second.
     ;;   • runtime_wrap_fn — closure-block allocation
     ;;     (`[CID][table-index][captured…]`). Same 24-B FN_CLOSURE layout
     ;;     runtime_make_closure mints / runtime_apply reads, but stamps the
     ;;     caller's PER-FN content CID for §11 cross-thread fn identity.
     ;;
     ;; The host marshalers map $._valEq / $._wrapFn onto these exports.
     ;; ════════════════════════════════════════════════════════════

     ;; runtime_val_eq(a_off, b_off) → BOOL block. Universal value-equality
     ;; matching $._valEq (→ _equals): identity, nil, then the kernel's
     ;; `=` (eve.vs eve_val_eq, MD-1 C4 — the ONE kernel equality, which
     ;; eval.vs IR_OP_VALUE_EQ answers too):
     ;;   1. same block-off → true (JS `a === b`).
     ;;   2. nil (JS `a==null||b==null → a==b`): both nil → true, exactly
     ;;      one nil → false.
     ;;   3. eve_val_eq: the seals where they decide (eve_seal_eq — a set
     ;;      against a map false before any SHA; the seal-equality bits
     ;;      step aside for NaN / ±0.0 and identity-imaged values), else the
     ;;      structural walk, across representations. Before MD-1 a type-tag
     ;;      mismatch @256 answered false here and the SHA alone decided the
     ;;      rest (H5: a vector against a list false, a set against the map
     ;;      with its entries true).
     ;; DOMAIN (= VALUE_EQ's): ExtCID-header values (collections / instances
     ;; / sealed values); a scalar is compared by its image (eve_val_eq).
     ;; Numeric `=` lowers to inline opcodes so it never reaches here; the
     ;; marshaler's domain guard screens non-ExtCID scalars to the host leg.
     (wasm/defn runtime_val_eq {:export true :return :i32} [a_off :- :i32 b_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)
               a_nil  :- :i32 0
               b_nil  :- :i32 0]
         (wasm/when (wasm/< result 0) (wasm/return result))
         ;; (1) identity.
         (wasm/when (wasm/= a_off b_off)
           (eve/eve_bool_cid 1 result)
           (wasm/return result))
         ;; (2) nil: a nil → equal iff b nil; b nil (a not) → false.
         (wasm/set! a_nil (eve/eve_is_nil a_off))
         (wasm/set! b_nil (eve/eve_is_nil b_off))
         (wasm/when a_nil
           (eve/eve_bool_cid b_nil result)
           (wasm/return result))
         (wasm/when b_nil
           (eve/eve_bool_cid 0 result)
           (wasm/return result))
         ;; (3) the kernel's `=`.
         (eve/eve_bool_cid (eve/eve_val_eq a_off b_off) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_wrap_fn(cid_off, table_index, env_off) → closure_off.
     ;; Closure-block allocation `[CID:16][table-index:4]
     ;; [captured…]`. The captures are referenced through env_off (the
     ;; closureVec / capture-record slab offset; 0 = none) — the SAME 24-B
     ;; FN_CLOSURE layout runtime_make_closure mints and runtime_apply reads
     ;; (table_index@16, env@20), so a wrap_fn closure dispatches through
     ;; runtime_apply UNCHANGED. The one difference vs runtime_make_closure:
     ;; the off-0 CID is the caller's PER-FN content CID (16 B copied from
     ;; cid_off), not the generic CLOSURE_CID — it carries the fn identity
     ;; $._wrapFn(cid,…) stamps for §11 cross-thread reconstruction.
     ;; The host marshaler maps $._wrapFn → this; closure
     ;; recognition for per-fn-CID closures is not done here.
     (wasm/defn runtime_wrap_fn {:export true :return :i32}
         [cid_off :- :i32 table_index :- :i32 env_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (wasm/memory-copy result cid_off 16 :memory data)
         (wasm/i32-store (wasm/+ result 16) table_index :memory data)
         (wasm/i32-store (wasm/+ result 20) env_off     :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ════════════════════════════════════════════════════════════
     ;; The BOX-KEY ABI: in-wasm minting of the canonical map/set KEY
     ;;   leaves knc uses, for JIT-emitted collection modules.
     ;;
     ;; WHY. A JIT-emitted map/set module (jit_wasm.vs REGION collections) builds
     ;; HAMT entries in-module via hm_assoc_off. Its keys must BYTE-MATCH
     ;; the keys knc mints, because the canonical-span hasher hm_assoc_off
     ;; / hm_get_off use compares keys by their STRING_LEAF bytes. The
     ;; key-ABI requirement (see jit_wasm.vs REGION collections):
     ;; a bare INT32 value block NEVER content-matches knc's `to-key`
     ;; (vs.kernel-collections), which canonicalizes EVERY key to a
     ;; STRING_LEAF of [type-tag][payload]:
     ;;     number → [0x00][f64 LE 8B]   (ALL numbers as f64; an integer
     ;;                                   key round-trips identically)
     ;;     string → [0x01][utf8 name…]  (VS keywords are ':'-prefixed
     ;;                                   strings → ride the string arm)
     ;; box_key mints that EXACT STRING_LEAF via the SAME constructor knc
     ;; uses (string/string_create), over the SAME canonical bytes — so a
     ;; HAMT built in-module is found by a knc decode (knc-keys/knc-get →
     ;; to-key) and vice-versa.
     ;;
     ;; runtime_box_key_i32(val) → STRING_LEAF [0x00][f64 LE of val] | <0.
     ;; The in-wasm analogue of to-key(ctx,<integer>): widen the i32 to f64
     ;; (wasm/f64-convert-i32 = f64.convert_i32_s — matches DataView.setFloat64
     ;; on an integer, as to-key does), tag 0x00, then
     ;; string_create the 9 canonical bytes. The f64 is written at an
     ;; 8-aligned scratch+8 (scratch is ≥16-aligned) with the tag at
     ;; scratch+7, so the 9 contiguous bytes scratch+7..+15 are exactly
     ;; [0x00][f64 LE] — no unaligned f64.store. string_create COPIES, so
     ;; the class-3 scratch is dead after (to-key frees its temp; a JIT
     ;; map's keys are few and the block reclaims with the slab).
     (wasm/defn runtime_box_key_i32 {:export true :return :i32} [val :- :i32]
       (wasm/let [scratch :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< scratch 0) (wasm/return scratch))
         (wasm/f64-store  (wasm/+ scratch 8) (wasm/f64-convert-i32 val) :memory data)
         (wasm/i32-store8 (wasm/+ scratch 7) 0 :memory data)
         (wasm/return (string/string_create (wasm/+ scratch 7) 9))
         (wasm/unreachable)))

     ;; runtime_box_key_str(leaf) → STRING_LEAF [0x01][utf8 of leaf] | <0.
     ;; The in-wasm analogue of to-key(ctx,<string|keyword>): read the source
     ;; STRING_LEAF's payload (string_bytes_off + string_length), prepend
     ;; the 0x01 tag, string_create. `leaf` is an interned string/keyword
     ;; value block (the slab-resident value rep; the emitter interns
     ;; the literal at compile time). Capped at the class-4 raw scratch
     ;; (64 B): a key whose name exceeds 62 B returns the -1 sentinel so the
     ;; caller falls back to the host arm (to-key's >64 B `slab.allocate` arm
     ;; is not mirrored here — keyword/string KEYS are short in practice).
     (wasm/defn runtime_box_key_str {:export true :return :i32} [leaf :- :i32]
       (wasm/let [n       :- :i32 (string/string_length leaf)
               scratch :- :i32 (alloc/alloc_block 4)]
         (wasm/when (wasm/< scratch 0) (wasm/return scratch))
         (wasm/when (wasm/> n 62) (wasm/return -1))
         (wasm/i32-store8 scratch 1 :memory data)
         (wasm/memory-copy (wasm/+ scratch 1) (string/string_bytes_off leaf) n :memory data)
         (wasm/return (string/string_create scratch (wasm/+ n 1)))
         (wasm/unreachable)))

     ;; ════════════════════════════════════════════════════════════
     ;; Runtime batch: take-nth · ctor family (vec/list/frequencies/
     ;;   zipmap) · REDUCED sentinel · comparator.
     ;;
     ;; Host consumers check `typeof W.runtime_* === 'function'`
     ;; and fall to the host leg when an export is absent, so a
     ;; runtime.wasm built without this region still runs; the committed
     ;; runtime.wasm carries these exports.
     ;;
     ;; ════════════════════════════════════════════════════════════


     ;; ── REDUCED sentinel value block ─────────────────────────────
     ;; A THIRD Reduced rep, coexisting with the others: the host
     ;; runtime keeps its {_reduced:true,_value} objects; reduced_native
     ;; keeps its 'rdcd'@+24 rep; THIS block is what crosses the kernel
     ;; reduce loop. Layout: [RT_REDUCED_TYPE_CID:16][wrapped_value_off
     ;; :i32 @+16] — class 3 (32 B), the CLOSURE-block inline-offset
     ;; precedent. CID low-word @+0 = 0xD5D5D5D5 (-707406379) — the
     ;; host collection layer's TYPEKEY_REDUCED raw-@+0 discriminant;
     ;; unique against every shipped CID_LO low word (probed: INT32
     ;; 0xd0d0d0d1 · STRING_LEAF 0x9b9c9d32 · BOOL 0xABABABAB/0x88888888
     ;; · NIL 0xEAEAEAEA · VEC 0x55555555 · MAP 0x99999999 · LIST
     ;; 0x11111111 · FLOAT64 0xF6F6F6F6 · CLOSURE 0x0c10c10c · the FORM
     ;; ASCII keys). Same DELIBERATELY-BOGUS placeholder convention as
     ;; RT_FLOAT64 (no value-CID canonicalisation pipeline exists).
     (wasm/global RT_REDUCED_TYPE_CID_LO :- :i64 -3038287259199220267N)  ;; 0xD5D5D5D5D5D5D5D5
     (wasm/global RT_REDUCED_TYPE_CID_HI :- :i64 -3182967604875373613N)  ;; 0xD3D3D3D3D3D3D3D3

     ;; rt_reduced_cid(out_cid_off) → void — stamp the 16-byte REDUCED
     ;; type-CID (the rt_f64_cid shape: two i64 stores, Invariant A).
     (wasm/defn- rt_reduced_cid {:return :none} [out_cid_off]
       (wasm/i64-store out_cid_off (wasm/global-get RT_REDUCED_TYPE_CID_LO) :memory data)
       (wasm/i64-store (wasm/+ out_cid_off 8) (wasm/global-get RT_REDUCED_TYPE_CID_HI) :memory data))

     ;; rt_is_reduced(x_off) → RAW i32 0/1 — the low-i64 CID discriminant
     ;; (the eve_is_nil single-word convention; no shipped CID shares the
     ;; 64-bit prefix). Called by runtime_reduce (forward ref, see there).
     (wasm/defn- rt_is_reduced {:return :i32} [x_off :- :i32]
       (wasm/let [lo :- :i64 (wasm/i64-load x_off :memory data)]
         (wasm/return (wasm/= lo (wasm/global-get RT_REDUCED_TYPE_CID_LO)))
         (wasm/unreachable)))

     ;; runtime_box_reduced(val_off) → REDUCED block off | <0 alloc
     ;; sentinel. The to-val marshal target for a host {_reduced} wrapper
     ;; (the to-val REDUCED arm — which degrades to the
     ;; historical throw→host fence while this export is absent). Alloc
     ;; shape = runtime_box_i32 (class 3, sentinel propagated unchanged).
     (wasm/defn runtime_box_reduced {:export true :return :i32} [val_off :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (rt_reduced_cid result)
         (wasm/i32-store (wasm/+ result 16) val_off :memory data)
         (wasm/return result)
         (wasm/unreachable)))

     ;; ════════════════════════════════════════════════════════════
     ;; Slab-form discriminants — the .vs sources of these runtime.wasm
     ;; exports. (The six transient-vec ops and their thread-id setter this
     ;; section once carried — a copy of vec_transient.vs `body` for the
     ;; retired host leg, with its own +269 owner stamp — are deleted:
     ;; nothing imported them, and Act 5 Phase 1 retired the stamp; the
     ;; kernel's vec_transient.vs ops are the one implementation.)
     ;;
     ;;   • runtime_is_slab_form — four-layer validity check (below).
     ;;
     ;;     Same local set, same check order, same constants;
     ;;     signed/unsigned variants as written (wasm/div-u · wasm/rem-u
     ;;     unsigned; the bounds compares signed).
     ;; ZERO new imports — every fn here is pure over env/memory.
     ;; ════════════════════════════════════════════════════════════

     ;; ── runtime_is_slab_form — the form-read discriminant ───────
     ;;   runtime_is_slab_form(cand) → RAW i32 1|0. "Is this i32 a real
     ;; slab FORM block?" — 1 iff cand passes ALL FOUR layers:
     ;;   L1 sign/range (a JS HANDLE crosses as a NEGATIVE i32; anything
     ;;      below the 64 KB slab header or within 24 B of the memory
     ;;      end is out),
     ;;   L2 region PAGE_MAGIC ('PAGE' LE @ page_base — 1 MB regions
     ;;      from the 64 KB header),
     ;;   L3 block alignment ((cand - page_base - data_off@+40) divides
     ;;      block_size@+24, block_size > 0, cand at/after data start),
     ;;   L4 FORM type-key @+0 ∈ {'list' 'vec ' 'map ' 'set '} (ASCII
     ;;      LE words).
     ;; 0 on every handle and every type-key lookalike. Slab geometry
     ;; constants = alloc.vs globals (HEADER 65536 · REGION 1048576 ·
     ;; PHV2_BLOCK_SIZE @+24 · PHV2_DATA_OFF @+40).
     (wasm/defn runtime_is_slab_form {:export true :return :i32}
         [cand :- :i32]
       (wasm/let [page_base  :- :i32 0
               data_off   :- :i32 0
               block_size :- :i32 0
               rel        :- :i32 0
               tk         :- :i32 0
               mem_bytes  :- :i32 0]
         (wasm/when (wasm/< cand 65536) (wasm/return 0))
         (wasm/set! mem_bytes (wasm/* (wasm/memory-size) 65536))
         ;; UNSIGNED: at the 2 GiB maximum (32768 pages) mem_bytes wraps to 0x80000000, which a signed >= reads as
         ;; INT_MIN, so every cand compared past the memory's end and no form was a slab form. MEASURED (lane D4,
         ;; 2026-11-22): the mesh grows memory to its maximum for the doorbell page (term/hosts/c/mesh.c), and a
         ;; REPL-mode program's (vs.repl.embed/start!) parse-ns-form answered nil, trapping in nsc-add-def!; this
         ;; compare as i32.ge_u, patched into the same modules, ran them right on the mesh and at a 2 GiB memory.
         (wasm/when (wasm/>=u (wasm/+ cand 24) mem_bytes) (wasm/return 0))
         (wasm/set! page_base
           (wasm/+ 65536
                (wasm/* (wasm/div-u (wasm/- cand 65536) 1048576) 1048576)))
         (wasm/when (wasm/not= (wasm/i32-load page_base :memory data) 1346455365)
           (wasm/return 0))
         (wasm/set! data_off   (wasm/i32-load (wasm/+ page_base 40) :memory data))
         (wasm/set! block_size (wasm/i32-load (wasm/+ page_base 24) :memory data))
         (wasm/when (wasm/<= block_size 0) (wasm/return 0))
         (wasm/when (wasm/< cand (wasm/+ page_base data_off)) (wasm/return 0))
         (wasm/set! rel (wasm/- (wasm/- cand page_base) data_off))
         (wasm/when (wasm/not= (wasm/rem-u rel block_size) 0) (wasm/return 0))
         (wasm/set! tk (wasm/i32-load cand :memory data))
         (wasm/return
           (wasm/bit-or
             (wasm/bit-or (wasm/= tk 0x6c697374)    ;; 'list'
                       (wasm/= tk 0x76656320))   ;; 'vec '
             (wasm/bit-or (wasm/= tk 0x6d617020)    ;; 'map '
                       (wasm/= tk 0x73657420)))) ;; 'set '
         (wasm/unreachable)))

     ;; ════════════════════════════════════════════════════════════
     ;; Eq/bool arms — the .vs source of three exports used by
     ;; emitted code.
     ;;
     ;;   • runtime_str_eq_p — STRING_LEAF content equality → RAW i32
     ;;     0/1. The vs1 eq-typekey arm (jit_wasm.vs w5-emit-eq-typekey,
     ;;     r.qe import) calls it ONLY after checking BOTH operands'
     ;;     @+0 CID word == STRING_LEAF (0x9b9c9d32), so raw leaf loads
     ;;     (len @+16, payload @+24 — string.vs layout) are total over
     ;;     the admitted domain; ropes/other reps never reach it.
     ;;   • runtime_box_bool / runtime_box_nil — the canonical
     ;;     pinned-CID BOOL/NIL producers io.r.bb / io.r.bn bind to,
     ;;     avoiding a per-call wasm→host→wasm to-val
     ;;     crossing (r.bb was measured as a hot import).
     ;;     Alloc shape is BYTE-IDENTICAL to vs.kernel-collections/to-val's null/bool paths
     ;;     — class-3 alloc + eve CID
     ;;     stamp, per call. A fixed-offset singleton was REJECTED: a
     ;;     boxed bool that enters an eve-atom tree is subject to the
     ;;     retire-diff reclaim (rule 12 — eve forgets memory), and a
     ;;     cached freed offset would alias whatever builder reuses the
     ;;     block. Per-call alloc is the reclaim-model-safe rep; the
     ;;     CIDs (false 0x88888888×2 / true 0xABABABAB… / nil
     ;;     0xEAEAEAEA×2) are the pinned execution-verified values.
     ;; ════════════════════════════════════════════════════════════

     ;; runtime_str_eq_p(a, b) → RAW i32 0/1 (STRING_LEAF content eq).
     (wasm/defn runtime_str_eq_p {:export true :return :i32}
         [a_off :- :i32 b_off :- :i32]
       (wasm/let [len :- :i32 0
               i   :- :i32 0]
         (wasm/when (wasm/= a_off b_off) (wasm/return 1))
         (wasm/set! len (wasm/i32-load (wasm/+ a_off 16) :memory data))
         (wasm/when (wasm/not= len (wasm/i32-load (wasm/+ b_off 16) :memory data))
           (wasm/return 0))
         (wasm/block done
           (wasm/loop lp
             (wasm/br-if done (wasm/>=u i len))
             (wasm/when (wasm/not= (wasm/i32-load8-u (wasm/+ (wasm/+ a_off 24) i) :memory data)
                             (wasm/i32-load8-u (wasm/+ (wasm/+ b_off 24) i) :memory data))
               (wasm/return 0))
             (wasm/set! i (wasm/+ i 1))
             (wasm/br lp)))
         (wasm/return 1)
         (wasm/unreachable)))

     ;; runtime_box_bool(v) → BOOL block (pinned CID; to-val's alloc shape).
     (wasm/defn runtime_box_bool {:export true :return :i32} [v :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_bool_cid (wasm/not= v 0) result)
         (wasm/return result)
         (wasm/unreachable)))

     ;; runtime_box_nil(_) → NIL block. (i32)→i32 matches the r.bn import
     ;; functype (the box site's raw 0 arrives as the ignored arg).
     (wasm/defn runtime_box_nil {:export true :return :i32} [ignored :- :i32]
       (wasm/let [result :- :i32 (alloc/alloc_block 3)]
         (wasm/when (wasm/< result 0) (wasm/return result))
         (eve/eve_nil_cid result)
         (wasm/return result)
         (wasm/unreachable)))
  ])
