/**
 * bench/_tier_opts.js — shared helper so every bench can flip tier modes
 * from the same env knob.
 *
 * Usage:
 *   import { tierOpts, tierLabel } from './_tier_opts.js';
 *   await V.init({ ...tierOpts(), encrypt: false });
 *   console.log(tierLabel());
 *
 * Supported values of VS_TIER (case-insensitive):
 *   "flat"    — SabPagePool baseline (default; no tier change)
 *   "heap"    — HeapLRUPool alone (isolates LRU bookkeeping cost)
 *   "tiered"  — HeapLRU(L1) + SabLRU(L2 base) + write-through bridge
 */
export function tierMode() {
  const m = (process.env.VS_TIER || 'flat').toLowerCase();
  if (m === 'flat' || m === 'heap' || m === 'tiered') return m;
  return 'flat';
}

export function tierOpts() {
  const m = tierMode();
  if (m === 'tiered') return { useTieredPool: true };
  if (m === 'heap')   return { useHeapLru: true };
  return {};
}

export function tierLabel() {
  return `[tier] VS_TIER=${tierMode()}`;
}
