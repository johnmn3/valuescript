# Java adapter — JMH + JFR, cross-validated (exact when they agree)

**Quality: `exact (cross-validated)`** — and `none` if the two sources ever
disagree outside tolerance; this adapter refuses to be trusted on one
witness.

- **Source (a) JMH `-prof gc`** (`JmhKnownAlloc.java`): `gc.alloc.rate.norm`
  = bytes allocated per op, read through the JVM's per-thread allocation
  accounting. Known weakness (plan §3.4): the GC profiler can miss
  allocations from threads that start and die between its snapshots
  (CODETOOLS-7903484, fix status unconfirmed). Hence source (b).
- **Source (b) JFR** (`JfrKnownAlloc.java` + `JfrSum.java`): the same op in
  a plain standalone program under a flight recording; bytes/op = the sum
  of the unsampled TLAB refill events (see Conformance for why the
  `ObjectAllocationSample` weight-sum was evaluated and rejected),
  parsed with the `jdk.jfr` consumer API.

## Conformance

Both sources run the identical analytic op (`KnownAlloc`): one hundred
`byte[10_000]` in a holder array = **1,002,016 bytes/op** predicted
(payloads + 16-byte array headers at compressed references).
**Tolerance ±5%: each witness against the prediction, and the two
against each other.**

Source (b), JFR, is the **TLAB event stream**: the sum of
`jdk.ObjectAllocationInNewTLAB` `tlabSize` plus
`jdk.ObjectAllocationOutsideTLAB` `allocationSize` over an in-process
windowed `profile` recording. Those events are unsampled (one per TLAB
refill), so the sum tracks total allocation within the space left in
the final TLAB plus what was consumed from the TLAB held at window
start — about two TLABs of slack. The obvious JFR figure,
`ObjectAllocationSample` weights, was **evaluated and rejected**:
against the exact per-thread counter it measured **+5.2%, +12.5% and
-39.2%** on this workload across three runs (its weights neither
accumulate reliably at burst rates nor respect the recording window —
the first sample can dump pre-window history, and the recording's own
event-class instrumentation burst lands in the window unless a
throwaway recording absorbs it first, which `JfrKnownAlloc` does). The
sample sum is still printed and carried in the record as evidence.
The JFR program also prints the main thread's exact allocated-bytes
delta over the same loop as a labelled diagnostic (never a verdict
input), so a disagreement shows which side the exact counter supports.
JMH runs in-process (`-f 0`): this box's transparent proxy hijacks TCP
to the hostname's loopback address (127.0.1.1) that JMH's fork link
requires — the fork died reading a stream header of `muse`, the proxy's
banner — while 127.0.0.1 itself is exempt and JMH resolves the host
name. The GC profiler's figure is per-thread, so in-process mode does
not pollute it.

Also recorded: an **Epsilon check** — the standalone workload completes
under `-XX:+UseEpsilonGC` at `-Xmx512m`, confirming the no-collection GC
is available on this JDK for the report's LBO baseline work.

Environment note: this box's JDK 21 (`~/opt/jdk-21.0.7+6-jre`) is a JRE —
it runs everything (including the JFR consumer API) but has no compiler.
Sources are compiled with the JDK 25 `javac` at `--release 21`; the
measured runtime is JDK 21 throughout. All JVMs capped at `-Xmx512m`.
Two build/measurement facts banked for whoever builds Java here next:
the JMH annotation processor must be named with an explicit
`-processorpath` (classpath discovery silently skips it under this
javac, and JMH then dies on a missing `META-INF/BenchmarkList`); and the
JFR recording is windowed from inside the program (started after
warm-up) — the first, whole-process recording was one of the three
rejected sample-witness runs (+5.2%).

The JMH jars in `lib/` are stock Maven Central artifacts (JMH 1.37,
jopt-simple 5.0.4, commons-math3 3.6.1), fetched once for offline builds.

Run: `./run-conformance.sh` (writes `evidence/conformance-java.txt`).
