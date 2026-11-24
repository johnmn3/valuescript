# sawtooth-churn — Track 3, budget-sweep subset (plan Amendment 3)

Rounds of churn against a sawtooth live set: each round allocates a
large burst of short-lived objects in varied sizes, builds a retained
structure keeping a pseudo-random slice, then drops the previous
round's retained slice whole. Designed as the generational
collector's worst case (objects live long enough to be promoted,
then die) — the class of program that behaves pathologically on the
JVM. The pathology must come from the runtime, never from port
divergence, so every port follows one parameter card exactly.

## Parameter card (binding; published in the lane STATUS 2026-10-25 before any port was written)

- **PRNG:** xorshift32 — `s ^= s<<13; s ^= s>>17; s ^= s<<5` (mod
  2^32), output = new state. **Seed 0x9E3779B9.** XOR/shift only, so
  every language's integer model agrees bit for bit.
- **Rounds:** 24. **Burst:** 200,000 objects/round. (argv-overridable
  for correctness runs; the measured cell is the default card.)
- **Per object, draws in this exact order:**
  1. `u` — size: `c = u mod 100`; c<70 → `words = 2 + ((u>>8) mod 3)`;
     70≤c<95 → `words = 8 + ((u>>8) mod 24)`; c≥95 →
     `words = 64 + ((u>>8) mod 64)` (max payload 508 B — mixed
     small/medium, collector-general, no humongous class).
  2. `words` payload words, each the next draw.
  3. `k` — keep iff `(k mod 16) < 3` (≈18.75% retention expected).
- **Round flow:** kept objects, in creation order, form the new
  retained structure; only then is the previous round's dropped whole.
- **Checksum per round** over the new retained structure, in order:
  FNV-1a over 32-bit words — `h = 2166136261`; per word
  `h = (h XOR w) * 16777619 mod 2^32`.
- **Output:** `round <r> retained <count> words <total> checksum <8 lowercase hex>`
  per round, then `done rounds=<R> objects=<R*burst>`.

## Ports and variant labels

| column          | file                         | variant        | representation                                                        |
| --------------- | ---------------------------- | -------------- | --------------------------------------------------------------------- |
| C               | `c/sawtooth-churn.c`         | rules-faithful | malloc'd word arrays, pointer array                                   |
| Rust            | `rust/sawtooth-churn.rs`     | rules-faithful | `Vec<u32>` in a `Vec`                                                 |
| Go              | `go/sawtooth-churn.go`       | rules-faithful | `[]uint32` in a slice, default GC                                     |
| Java            | `java/SawtoothChurn.java`    | rules-faithful | `int[]` in an `ArrayList`, **default GC untuned**                     |
| Node            | `node/sawtooth-churn.js`     | rules-faithful | plain Arrays                                                          |
| Clojure/JVM     | `clojure/sawtooth_churn.clj` | idiomatic      | persistent vectors of vectors, dropped by rebinding (per Amendment 3) |
| VS (both hosts) | `vs/sawtooth-churn.vs`       | idiomatic      | persistent vectors of vectors                                         |

## Verification (sha256 of stdout; hatch box, correctness runs only)

| parameters              | result                                                                                                                 |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| 6 rounds × 20,000       | C, Rust, Go, Java, Node, Clojure identical: `69b058e8b07f3d70f668745e4d3d14a480acc0400cbdb50fa720be1fbbfecab3`         |
| 24 × 200,000 (the card) | C, Rust, Go, Java, Node identical: `b64a14b9a8f37f964976c65ea35675048495f53c4f3658ff2d39bd1d360825aa`; Clojure pending |
| VS, 6 × 2,000           | both hosts identical to C at same size: `ae7e455d519f7ae67539ce0724f8fe6ae61d479ffd68987ae6f4ac0af2c790a2`             |

**VS at the card (disposition, also in the lane STATUS):** the port
is verified correct — full-output equality at 6×2,000 on both hosts,
and at 6×20,000 its round 0 line matches the reference before the
program dies in round 1 with the runtime's own error: _"out of
memory: no memory left in the slab, building a vector. A compiled
program frees only what an atom's write replaces."_ On current main,
dropped burst objects and dropped retained slices are never reclaimed
inside a compiled program, so the slab fills at a few percent of the
card. This is precisely Amendment 3's survival question; the pilot
measures the VS column at the card and records where it dies. The
port stays the idiomatic program — no atom-swap reshaping is
substituted, because the column's purpose is to price the natural
program (and a retained-slice atom would not save the 81% of
allocations that are burst garbage anyway).
