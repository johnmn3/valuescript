// vs/test/alloc/test-c2-owner-zero.mjs — ALLOC-C2 live-path-stamps-owner-zero.
//
// A page claimed by the live path is stamped with the claiming
// thread's allocator id, never 0 (VSv1: page.owner = threadId,
// thread_alloc.js:130-158; plan of record:
// docs/test-plans/allocator-test-plan.md §ALLOC-C2 — "owner reflects
// the claiming thread once thread identity exists").
//
// Allocator identity exists in every real instance before the first
// allocation: boot.vs _start calls alloc_set_current_thread_id(1) for
// main ("L03 C2: main id at _start"), and the threading hosts pass
// host id + 1 per worker instance (toolchain/wasm-threads/mesh.mjs). This
// harness instantiates kernel.wasm raw (no boot runs), so it performs
// boot's step itself, exactly as the tree's kernel-direct harnesses
// do. (An earlier version of this test never established identity, so
// the instance took the id-less shared path — whose owner-0 NO-QUEUE
// mint is the designed C1 posture for identity-less instances — and
// read the resulting 0 as a live-path defect. Corrected 2026-10-16,
// fix wave D.)
import { openSlab, check, finish, pageBase, readOwner, regionCtr, u32 } from './common.mjs';

const slab = openSlab();
const ex = slab.ex;
ex.alloc_set_current_thread_id(1); // boot's step: main's allocator id
const c0 = regionCtr(slab);
let guard = 0;
while (regionCtr(slab) === c0 && guard++ < 1000000) ex.alloc_block(4);
check('setup: the live path claimed a fresh region', regionCtr(slab) > c0,
  `REGION_CTR=${regionCtr(slab)}`);
// The first claimed region's base page is the class-4 page the live
// path minted for the allocation (inside alloc_block_owned the data
// page is minted before the directory blocks that claim later
// regions). PHV2_CLASS_IDX is at header offset 20 (common.mjs layout).
const page = pageBase(0);
const cls = u32(slab)[page / 4 + 20 / 4];
check('setup: region 0 base page is the fresh class-4 page', cls === 4,
  `class=${cls}`);
const o = readOwner(slab, page);
check('C2: fresh live-path page is owned by the claiming thread (id 1)', o === 1,
  `read_page_owner=${o} (0 would mean the live path stamps owner=0 "shared")`);

finish('ALLOC-C2 live-path-stamps-owner-zero');
