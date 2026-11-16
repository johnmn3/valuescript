# Parity addendum — Lane M/M2/M3/M4 (debugging family close-out: P40, P41)

Companion to VS-CLJ-PARITY-SPEC.md, filed beside Lane N's addendum.
All other debugging-family rows were closed by Lane M (P42 landed
e9bb36c2; P24 landed 85c92fbe with P37 satisfied at pin; P36 landed
916013c1; P39 satisfied at pin by measurement — see lane-m.md).
This addendum closes the family's last two rows, P40 (socket REPL)
and P41 (prepl), which were sequenced behind Lane R's stock-tree
family 3 (clojure.main + clojure.core.server vendoring). Proofs by
Lanes M2 (battery design + first legs), M3 (instrumented re-probes),
M4 (collection, discriminator arms, judgment).

## Pins and provenance

- :lg evidence at cohost.cljc main **f9e593fb** (family 3 tip;
  staged tarball tree, blob census by construction).
- Battery B + the literal-TCP discriminator arms at **51cdadab**
  (family 4 tip; re-staged before Battery B launched, per the
  coordinator's note). Family 4's scope verified from its commit
  file lists (machinery: boot.cljc + shim.cljc; files: pprint x8 +
  spec/test/alpha + docs) — it does not touch the two files these
  rows judge: clojure/core/server.clj is blob **8f7013fd**
  (12,695 B) and clojure/main.clj blob **89baed7f** (26,322 B),
  byte-identical to the stock 1.12.0 jar extracts, verified in
  BOTH pins' tarballs.
- Seats and tool versions on the actual PATHs: :lg = the tree's
  let-go host harness (Lane R's shapes). JVM seat = jolt's JVM
  path on J (bin/cohost :jvm, clojure OFF PATH, champaca bundle):
  attribution printed :java-version 25.0.4.1, :vm-name champaca,
  :clojure-version 1.12.0. Stock control = real Clojure 1.12.0
  (java -cp route over the .m2 jars on J). J's load at Battery
  B's gate: 2.16/10.07/62.08, passed check 1; hatch legs ran
  behind the load1 < 8 gate, solo.

## Cross-cutting measurements (both rows)

1. **Lib reports at the pin (:lg):** clojure.core.server loads
   23 forms / 0 skipped / 0 errors; clojure.main 39 forms / 0 / 0 —
   Lane R's landed numbers reproduced exactly. (An earlier
   "(absent)" reading was a harness artifact: print-lib-report
   only describes libs already required; the require-first shape
   is the correct one.)
2. **Var binding, and a reconciled contradiction.** Lane M's
   staged finding "prepl's var is UNBOUND although start-server
   binds" and Lane R's "prepl var bound on both seats" are both
   probe-relative. On :lg, `(resolve 'clojure.core.server/prepl)`
   via boot/eval-str reads false — in Lane M2's harness AND in
   Lane R's own landed-state logs (serverreport8.log) — because
   the booted namespace is cohost.core.server and that probe
   spelling does not traverse the require mapping. Through the
   compiled library path (libs that require clojure.core.server
   and call its vars) the vars answer on both seats — the round
   trips below are that measurement. Binding verdict: BOUND for
   programs; the eval-str resolve spelling is not a binding test
   on this host.
3. **The stock property route is absent from the launcher —
   measured on both seat classes.** Stock starts socket servers
   from -Dclojure.server.* system properties via clojure.main.
   Grep of cohost's cli.cljc, boot.cljc and bin/cohost finds no
   clojure.server handling at all, and Battery B leg 5 attempted
   the spelling on the JVM seat: the property reached the
   process (:PROP-VALUE printed) but no server started
   (PROPERTY-ROUTE-REFUSED: ConnectionRefusedError). The
   launcher divergence is therefore measured, not inferred.
   start-server is the route (used by every proof below).
   Disposition: named divergence, owner = family 5 (cohost main
   PREP layer, where launcher property handling belongs).
4. **The registry-read spelling is a probe-artifact family, not
   a product surface.** Reading the server registry via
   `(resolve 'clojure.core.server/servers)` reads blind on :lg
   (item 2's mechanism) and throws ClassCastException on the JVM
   seat (Battery B leg 3, at user/server-names in the probe).
   The alias read `@@server/servers` does not compile in the
   booted core on :lg (boot's lib report on m3serve:
   "Can't resolve server/servers in this context" — an
   alias VALUE-var reference; function-position alias calls
   compile fine, per m3prepl's clean 3/0 load). No probe
   spelling reads the registry on either seat. The registry itself answers
   through the stock operations — start, accept, stop, and
   post-stop connection refusal are all measured below; no
   product divergence is recorded for the registry.
5. **:lg harness-context sensitivity (measured, controls both
   ways).** Probe libs in the scratch root load only when the
   harness wrapper script sits in the lane directory that owns
   the scratch root and is invoked from the staged tree
   (../lg_serve.lg). The identical wrapper invoked from another
   directory fails every require — m2 control libs included —
   with "unable to load namespace" and lib-report (absent).
   All :lg verdicts below were collected with lane-m2-homed
   wrappers. (This, not a scenario failure, is what killed
   Lane M3's first serve leg; its output channel in that launch
   context also lost the leg's tail, which is why the verdict
   had to be re-collected rather than read.)
6. **Lane M2's :M2SERVE nil is a stable probe artifact.**
   Re-running M2's unmodified serve wrapper (2026-11-14
   15:51 UTC) reproduced :M2SERVE nil exactly: the run's
   registry read (item 4's spelling) throws inside the future
   and eval-str surfaces nil. It is superseded by the
   lib-report naming (item 4) and the eval-str serve
   measurement below, and is not a serve verdict in either
   direction.

## P40 — socket REPL

Stock surface: start-server {:port :accept} (or the property
route, item 3); clojure.core.server/repl is the accept fn.

- :lg (native): start-server itself works — :SERVER-STARTED
  true in the eval-str serve scenario (Lane R's idiom, fresh
  f9e593fb tree) — but the thread-per-connection accept then
  PANICS the host process: "panic: reflect: call of
  reflect.Value.FieldByName on ptr Value" in let-go's
  Keyword.Invoke / Boxed.ValueAt as the connection's session
  starts (serve3, 2026-11-14). This is Lane R's family-3
  named boundary re-measured verbatim (their rt7
  discriminator is the same panic): records conveyed through
  the layer's thread bindings arrive ptr-boxed. The
  compiled-lib serve probes never reached the scenario —
  m2serve's registry read throws in-future (its stable nil,
  item 6) and m3serve's alias value-var read does not
  compile (item 4) — both superseded by this measurement.
  The working :lg shapes are the in-process ones (direct
  prepl over a socket pair, P41 below); start-server's
  thread-per-connection accept is not viable on :lg at
  this pin.
- JVM seat via jolt's JVM path (J, pin 51cdadab): attribution
  as above. Literal-TCP leg (external server process, external
  python client): :EXT-READY; the repl accept answered over a
  real socket — REPL-BYTES "user=> 3\n" for (+ 1 2); after the
  server was killed, POST-STOP-REFUSED: ConnectionRefusedError.
  Start, accept, and stop are all proven on this seat. The
  in-core serve half of leg 3 was blocked by item 4's probe
  spelling (ClassCastException in the probe's registry read,
  after its prepl half passed); the lifecycle it meant to
  re-measure is the one the literal-TCP leg proves.
- Lane R's landed family-3 evidence at f9e593fb stands
  alongside: server start/accept/stop green on :lg with the
  stock repl accept fn, and the stream-level prepl round-trip
  (rt2/rt15) PASS.

Verdict: FAITHFUL on the JVM seat — the start-server
lifecycle is proven over literal TCP (start, repl accept
round-trip, stop + post-stop refusal) under champaca
attribution. DIVERGENT on :lg in one named way: the
thread-per-connection accept path panics the host process
(above) — a let-go thread-conveyance seam, not a defect of
the vendored server.clj, which is byte-identical to stock
and serves the JVM seat. Plus the launcher-level
divergence shared with P41: the -Dclojure.server.*
property route is absent (item 3; family 5 owns it). The
spec row's (c) rider (a vs-side launch spelling on the
vs-nrepl host pattern) is unaffected by these measurements.

## P41 — prepl

Stock surface: clojure.core.server/prepl + io-prepl; one :ret
per eval; :out/:err/:tap tags for the bound streams.

- Stock control (real Clojure 1.12.0, J): CASE1
  {:tag :ret, :val 3, :ns "user", :ms 1, :form "(+ 1 2)"};
  CASE2 {:tag :out, :val ":m2-out-marker"} tap line, then the
  case's :ret {:val 7}; CASE3 the :ret plus {:tag :err,
  :val ":m2-err-marker"} tap line; CASE4 the exception :ret;
  :PREPL-RETURN :prepl-returned. (The harness client splits
  long lines across reads; the fragments above are its chunk
  boundaries, and the content is what is judged. The control
  could not run on hatch: real-TCP loopback there is
  middlebox-intercepted, which is also why Lane M's literal
  round-trips were denied there.)
- JVM seat in-core (champaca, pin 51cdadab): MATCHES THE
  ORACLE ON EVERY CASE — :case1 ret 3; :case2 :out tap;
  :case3 ret 7 + :err tap; :case4 the exception fragment;
  :prepl-return :prepl-returned. Only :ms differs (155/69 vs
  1). The prepl value/tap discipline on this seat is
  stock-faithful.
- JVM seat, literal TCP through start-server: Battery B leg 4
  first read as a failure (empty line, client broken pipe) —
  CONVICTED AS A PROBE DEFECT by discriminator arms on J:
  (A) real Clojure 1.12.0 with :accept 'clojure.core.server/prepl
  reproduces the failure byte-for-byte (empty line; server log
  "ArityException: Wrong number of args (0) passed to:
  clojure.core.server/prepl" at accept_connection) — prepl is
  not a start-server accept fn; io-prepl is. (B) stock with
  :accept io-prepl answers {:tag :ret, :val "42", :ns "user",
  :ms 3, :form "(+ 40 2)"}. (C) cohost (bin/cohost :jvm,
  51cdadab) with :accept io-prepl answers {:tag :ret,
  :val "42", :ns "user", :ms 36, :form "(+ 40 2)"} — identical
  to stock modulo :ms. PASS.
- :lg (native): Lane R's simple shape (single :ret) PASS at
  the family-3 landing (rt2/rt15: {:tag :ret, :val 3,
  :ms 4} + :prepl-returned over the in-process socket pair).
  Lane M2's EXTENDED multi-case shape stalled: the case-2
  :out marker leaked to host stdout instead of reaching the
  client as a tap line and the run's future did not return in
  120 s (:M2PREPL :user/timeout). Lane M3's instrumented
  re-probe (per-read 30 s timeouts, per-case prints) names
  the stall line exactly: m3prepl (loaded 3 forms /
  0 errors) printed :M3-PAIRED; CASE1 the exact oracle line
  {:tag :ret, :val 3, :ns "user", :ms 1, :form "(+ 1 2)"};
  CASE2-A the :ret 7 line — but the :out tap line never
  arrived (:m3-out-marker printed on HOST STDOUT instead)
  and CASE2-B's tap read timed out at 30 s; CASE3-A a
  BYTE-GARBLED ret line (:val 8 correct, the echoed :form
  text corrupted by interleaved writes), :m3-err-marker
  likewise on host stdout, CASE3-B's tap read timed out;
  CASE4 (exception) NO :ret within 30 s; then :repl/quit
  -> :M3-PREPL-RETURN :prepl-returned. Locus: on :lg,
  prepl's :out/:err tap routing is not delivered —
  eval-time *out*/*err* writes escape to the host stdout
  rather than the tap writer; plain-:ret delivery is
  exact; the exception :ret is not delivered at all. M2's
  stall is this, reconciled: its untimed reads waited for
  tap lines that never come.

Verdict: FAITHFUL on the JVM seat — in-core prepl is
oracle-equal on every case, and through start-server over
literal TCP it matches stock once the stock accept
spelling (io-prepl) is used; Battery B leg 4's contrary
first read was a probe defect, convicted on stock itself.
DIVERGENT on :lg in one named way: direct in-process
prepl delivers :ret values exactly and terminates
cleanly, but :out/:err taps are never delivered (they
leak to host stdout), one :ret line arrived
byte-garbled, and the exception :ret was not delivered
(the :lg tap/writer seam, below). Tooling that speaks
prepl gets full fidelity on the JVM seat today; on :lg
it gets returns without taps.

## Named boundaries carried (not papered over)

- -Dclojure.server.* property route: absent from cohost's
  launcher, measured on both seat classes (item 3). Family 5
  owns it.
- :lg thread-per-connection accept path: the host process
  panics — "reflect: call of reflect.Value.FieldByName on
  ptr Value" (let-go vm Keyword.Invoke over a ptr-boxed
  record conveyed through the layer's thread bindings) —
  re-measured verbatim at f9e593fb (serve3, 2026-11-14);
  Lane R's family-3 boundary (rt7) is the same
  discriminator. Owner: the :lg host layer / cohost
  thread conveyance, not the vendored tree. Disposition
  item for the coordinator; no fix in this lane.
- :lg extended prepl: :out/:err tap messages are not
  delivered to the client (eval-time stream writes leak
  to host stdout; one :ret line byte-garbled by
  interleaved writes; the exception :ret undelivered in
  30 s). :ret values for plain evals are exact and
  :repl/quit terminates prepl cleanly. Same seam family
  as the accept panic (host writers / print machinery on
  :lg). Disposition item for the coordinator; no fix in
  this lane.
- Hatch literal TCP: platform other_tcp DENY incl. loopback —
  every literal round-trip in this addendum was run on J.
- Probe-artifact family (items 4–6): the resolve-spelling
  registry read, the :lg harness-context sensitivity, and
  M2's stable nil — recorded so no future lane re-derives
  them as product defects.
