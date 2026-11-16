# ADDENDUM — V1/V2 marriage violations RESOLVED (Lane I, 2026-11-13)

Appended beside VENDORING-SPEC.md; the spec's original text is
unchanged. §2.1's two violations no longer exist: both fixes now
live in johnmn3/cohost.cljc main, their upstream home, so a
re-vendor from main carries them instead of deleting them.

## V1 — boot.cljc eduction fix: LANDED upstream

- Commit: johnmn3/cohost.cljc main **c3054287** (parent 9b1ffe06).
- Content: `install-eduction-reduce!` defn + its two call sites
  (boot!, snap-end!), carried byte-exact from the vendor copies:
  the banked file differs from the pre-bank main file by exactly
  the vendor-vs-pin delta, **+1,040 B**, three insertions, nothing
  else. Read-back verified byte-identical (blob b64e1923).
- Verified absent at the pre-bank tip firsthand (grep count 0 at
  main 9b1ffe06); main's intervening divergence from the pin
  (symbol spellings, clj-arm eval marker, squint arm) does not
  touch any of the three sites — anchors matched exactly once each.
- Proof (JVM seat miniature, mini-boot.clj; tree = main tip fetched
  via API, before/after arms): stock core.clj boots identically in
  both arms (same report keys); the CollReduce impl registered for
  clojure.lang.IReduceInit is stock's fn before and
  `cohost.boot$install_eduction_reduce_BANG_...` after — boot!'s
  call site fires and installs the fix; eduction reduces through
  the booted core return 9 / 25 / 0 in both arms. Boundary: the
  ClassCastException itself is a function of cohost's AOT class
  load order and does not reproduce under the JVM seat's load
  order; the miniature proves load + install + correct behavior,
  and the mechanism rests on the fix's docstring and its presence
  across five TeaVM vendor copies.

## V2 — atom.cljc no-factory refusal: LANDED upstream

- Commit: johnmn3/cohost.cljc main **51684c42** (parent c3054287).
- Content: make-atom's `:mem` branch binds the factory's
  `:make-atom` entry first and throws
  `{:cohost.atom/error :no-factory :kind :mem}` when none is
  installed — exactly c2's vendor delta, **+961 B**, which equals
  the c2-vendor-vs-pin whole-file delta (the vendor copy carries
  nothing else). Read-back verified byte-identical (blob dabee65c).
- Verified absent at the pre-bank tip firsthand; main's
  intervening divergence (clje volatile shim, handle-swap!/
  handle-reset!) does not touch the site — the pin block matched
  main exactly once.
- Proof (JVM seat miniature, mini-atom.clj, both arms, JVM host
  adapter installed): BEFORE — no factory → NullPointerException
  ("Cannot invoke clojure.lang.IFn.invoke(Object)"), the opaque
  trap; AFTER — no factory → ex-info
  `{:cohost.atom/error :no-factory, :kind :mem}`; BOTH arms — with
  a factory installed, make-atom/deref/swap behave identically
  (42 → swap inc → 43).

## Consequence for the re-vendor (§5 step 0)

Spec §5 step 0 ("upstream first: V1, V2") is DISCHARGED. The
cohost side of every vendor copy can now be a pure copy of
cohost.cljc main at the re-vendor pin with no residual delta;
per §2.2, any residual vendor-vs-pin delta found at verify time
is a new violation and stops the run. The vendor copies still
carry V1 (five branches) and V2 (c2) locally until each branch
re-vendors — now a convergence, not a rescue.

Provenance: pins — cohost.cljc main 9b1ffe06 (pre-bank) →
c3054287 (V1) → 51684c42 (V2); vendor sources lane-m/teavm-c1
vendor boot.cljc and lane-m/teavm-c2 vendor atom.cljc via Lane
H's staged copies (lane-h/boot-vendor.cljc, atom-c2vendor.cljc).
Lane record: ~/workspace/teavm-coord/sister-impl/lane-i.md.
