# Atoms -- red-first tests

Implements the L07 plan section 2 (constraints C1-C16): one file per constraint, 15 files
(C4's file is here too: it is red on the committed builder, see its header; C16 has two). Run from `vs/`:

```
VS_TEST_DIR=test/xfail/atoms bin/vs test
```

| file                                      | constraint                                                                                                                                                                                                                                                      | gap     |
| ----------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------- |
| `l07_c1_swap_cas_retry_test.vs`           | `swap!` on every entry is a CAS with retry (the deterministic lost-update shape; the forcing shape is below)                                                                                                                                                    | ATOM-01 |
| `l07_c2_swap_every_attempt_loses_test.vs` | a swap whose every attempt loses applies f 1,001 times and throws                                                                                                                                                                                               | ATOM-01 |
| `l07_c3_lost_candidate_kept_test.vs`      | a lost attempt's candidate is kept (RE-6), the retry wins                                                                                                                                                                                                       | ATOM-01 |
| `l07_c4_swap_win_allocation_test.vs`      | a swap win allocates no block a reset! of the same value does not                                                                                                                                                                                               | ATOM-01 |
| `l07_c7_compare_and_set_test.vs`          | `compare-and-set!` is one CAS                                                                                                                                                                                                                                   | ATOM-01 |
| `l07_c8_vals_rows_test.vs`                | `reset-vals!` answers the version it replaced                                                                                                                                                                                                                   | ATOM-01 |
| `l07_c9_validator_every_attempt_test.vs`  | the validator sees every attempt's candidate; a rejection leaves the atom unchanged                                                                                                                                                                             | ATOM-01 |
| `l07_c10_epoch_per_won_cas_test.vs`       | a won CAS advances the retire epoch once, a lost attempt not at all                                                                                                                                                                                             | ATOM-01 |
| `l07_c11_watch_kinds_test.vs`             | every watch kind fires with four real args; `apply` serves a multimethod, a bound-fn, a juxt                                                                                                                                                                    | ATOM-02 |
| `l07_c12_non_callable_watch_test.vs`      | a non-callable watch throws after the write                                                                                                                                                                                                                     | ATOM-02 |
| `l07_c13_set_validator_test.vs`           | `set-validator!` refuses a validator the current value fails                                                                                                                                                                                                    | ATOM-04 |
| `l07_c14_realized_test.vs`                | `realized?` refuses an atom                                                                                                                                                                                                                                     | ATOM-09 |
| `l07_c15_watch_order_test.vs`             | watches fire in insertion order                                                                                                                                                                                                                                 | ATOM-05 |
| `l07_c16_one_atom_protocol_test.vs`       | one atom protocol (the builder's own `vs.core` swap!/add-watch are the rows'; `atom` opts-first refused)                                                                                                                                                        | ATOM-06 |
| `l07_c1_stmt_swap_known_fn_test.vs`       | a statement `swap!` of a known fn with operands (conj assoc dissoc update) stores the value, not a slab offset (post-swap-stmt; the producer is `vs.jit-wasm/call-external`, see `jit-backend/README.md`; `post_swap_probe_sw2.vs` / `sw3.vs` are L09's probes) | ATOM-01 |
| `l07_c16_volatile_family_test.vs`         | the builder's `vs.core` volatile family is the kernel VOLATILE block                                                                                                                                                                                            | ATOM-06 |
| `net_graft_skeleton_test.vs`              | the network atom's skeletons (WIRE.md §4): every one well formed, every store block hashing to its key, a winner's skeleton grafted onto a reader's adopted tree read with no GET; red: a by-content fault no block tier serves (its header) | CHAT-PEER-1B |

The forcing shape (`vs/test/atoms/README.md`, removed with the eval-leg runner): the swap fn performs a _winning_
`(reset! a 999)` between the read of `old` and the CAS.

C5 and C6 (concurrent `swap!` convergence, the own-flag under a resetting worker) are the mesh leg: the program
`vs/wasm-threads/tests/progs/l07_atom_contention.vs` and the entry `l07-atom-swap-contention-converges` in
`vs/wasm-threads/tests/run.py`. C17 (the eval-leg residue deleted) is a gate block, not a test. C18 (ATOM-07, a second
process reads an atom by its ExtCID) waits on L14 C6 and C11.

These tests assert the VSv1/Clojure contract; they move to `vs/test/vs/` when green on the landed builder (L16/L17).

## Graduation (2026-10-16, graduation sweep, landed builder 9706ad34)

`VS_TEST_DIR=test/xfail/atoms bin/vs test` → files=17 pass=16 fail=1
walled=0. Sixteen files graduated flat to `vs/test/vs/`: all `l07_c*`
except C11, plus L09's two `post_swap_probe_sw2/sw3.vs` (their
subject, `l07_c1_stmt_swap_known_fn_test.vs`, graduated in pass
item 13 and already lives there).

`l07_c11_watch_kinds_test.vs` STAYS, still red at exactly the
recorded verdict: FAIL (6 passed, 3 failed) — the same 6/3 the
unification report recorded on the pristine tip; nothing since
overturned it, and this run confirms it on the landed builder.
