# PROPOSED — the README's Dependencies row for Eve (not applied; `README.md:50-57` is unchanged)

Today (`README.md:52-56`):

> ValueScript develops against two sibling repositories, consumed as git deps at public release pins:
>
> | [SeniorCareMarket/eve](https://github.com/SeniorCareMarket/eve) | Eve — the slab, STM and host substrate VS builds on. Pin: `4a921298168080c2af9f57fcfcdee2db570dec4c` |

What is true of the tree (lane M `eve-pin`, NOTES §6.1): the launcher resolves no git dependency for Eve — it reads a
directory, `VS_EVE_ROOT` or the one beside the VS tree (`scripts/vs-wasm-leg` `eve_vs_roots`); and the operator's
direction of Nov 15 2026 names another source: "VS must vendor in off the latest version of the eve release branch
0.9.3.2 in the atom.broker repo".

Proposed wording, once a manifest is adopted (the commit is whichever the release seat lands; `67fbb79b` is the one
this lane measured):

> ValueScript compiles Eve's own sources: the Eve tree named by `eve-pin.edn`, read from `VS_EVE_ROOT` or from the
> directory beside this one. `scripts/check-eve-pin` says whether the tree in place is the pinned one.
>
> | [johnmn3/atom.broker, branch `release/eve-0.9.3.2`](https://github.com/johnmn3/atom.broker/tree/release/eve-0.9.3.2) | Eve — the slab, STM, flat and host substrate VS builds on and compiles from. Pin: the commit in `eve-pin.edn` (`67fbb79bfd1fff421aa3410d9eba2731fe4b06b0` when this was measured) |
