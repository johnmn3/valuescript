package membench;

import java.nio.file.Path;
import jdk.jfr.Configuration;
import jdk.jfr.Recording;

/**
 * Java source (b): a plain standalone program performing the same op as
 * the JMH benchmark. When a recording path is given as arg 2, the flight
 * recording is started from inside the program AFTER warm-up and stopped
 * right after the counted loop, so JVM startup and warm-up allocations
 * never enter the measured window (a whole-process -XX:StartFlightRecording
 * run measured +5.2% high for exactly that reason). Rolling retention
 * (only the last holder is kept) keeps live heap ~1 MB while total
 * allocation is ops x 1,000,216 bytes — the same shape also runs under
 * Epsilon (no collection, no recording) for the availability check.
 */
public final class JfrKnownAlloc {

    static byte[][] sink;

    // The JFR witness is the TLAB event stream, NOT ObjectAllocationSample:
    // across three runs the sample weight-sum measured +5.2%, +12.5% and
    // -39.2% against the exact per-thread counter on this workload — its
    // weights neither accumulate reliably at burst rates nor stay inside
    // the recording window (the first sample dumps pre-window history).
    // TLAB refill events are unsampled: every refill reports the new
    // TLAB's size, so the sum tracks total allocation within ~2 TLABs.
    static void enableAllocEvents(Recording r) {
        r.enable("jdk.ObjectAllocationInNewTLAB");
        r.enable("jdk.ObjectAllocationOutsideTLAB");
        r.enable("jdk.ObjectAllocationSample"); // kept for the record; rejected as a witness
    }

    public static void main(String[] args) throws Exception {
        int ops = args.length > 0 ? Integer.parseInt(args[0]) : 300;
        String recPath = args.length > 1 ? args[1] : null;
        for (int i = 0; i < 20; i++) {
            sink = KnownAlloc.op(); // warm-up, outside the recording window
        }
        Recording rec = null;
        if (recPath != null) {
            // Absorb JFR's one-time event-class instrumentation (a burst
            // of ASM allocations on this thread) into a throwaway
            // recording, so none of it lands in the measured window.
            Recording warm = new Recording(Configuration.getConfiguration("profile"));
            enableAllocEvents(warm);
            warm.start();
            warm.stop();
            warm.close();
            rec = new Recording(Configuration.getConfiguration("profile"));
            enableAllocEvents(rec);
            rec.start();
        }
        // Diagnostic only (NOT one of the cross-check witnesses): the
        // main thread's exact allocated-bytes delta over the same loop,
        // from the same management accounting JMH's profiler uses. If
        // the JFR sample sum and the prediction ever disagree, this line
        // shows which side the exact counter supports.
        com.sun.management.ThreadMXBean mx =
            (com.sun.management.ThreadMXBean) java.lang.management.ManagementFactory.getThreadMXBean();
        long tid = Thread.currentThread().threadId();
        long allocBefore = mx.getThreadAllocatedBytes(tid);
        long t0 = System.nanoTime();
        for (int i = 0; i < ops; i++) {
            sink = KnownAlloc.op();
        }
        long ms = (System.nanoTime() - t0) / 1_000_000;
        long allocDelta = mx.getThreadAllocatedBytes(tid) - allocBefore;
        if (rec != null) {
            rec.stop();
            rec.dump(Path.of(recPath));
            rec.close();
        }
        System.out.println("OPS=" + ops
                + " PREDICTED_PER_OP=" + KnownAlloc.PREDICTED_PER_OP
                + " PREDICTED_TOTAL=" + (ops * KnownAlloc.PREDICTED_PER_OP)
                + " WALL_MS=" + ms
                + " THREAD_ALLOC_DELTA=" + allocDelta
                + " SINK0=" + sink[0][0]);
    }
}
