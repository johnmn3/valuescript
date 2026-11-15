package membench;

import java.nio.file.Path;
import jdk.jfr.consumer.RecordedEvent;
import jdk.jfr.consumer.RecordingFile;

/**
 * Sums a JFR recording's allocation evidence with the jdk.jfr consumer
 * API (in the JDK/JRE — no external parser). Primary figure (the JFR
 * witness): the sum of jdk.ObjectAllocationInNewTLAB `tlabSize` plus
 * jdk.ObjectAllocationOutsideTLAB `allocationSize` — every TLAB refill
 * is an unsampled event, so the sum tracks total allocation within a
 * few TLABs of slack (window edges plus other threads' refills in the
 * window; measured +1.07% against the exact counter on the conformance
 * workload). The ObjectAllocationSample
 * weight sum is printed as SAMPLE_* for the record only: measured
 * against the exact per-thread counter it came out +5.2%, +12.5% and
 * -39.2% on this workload across three runs, so it is rejected as a
 * witness (see the lane report).
 */
public final class JfrSum {

    public static void main(String[] args) throws Exception {
        long sampleEvents = 0, sampleWeight = 0;
        long inTlabEvents = 0, inTlabTlabSum = 0, inTlabAllocSum = 0;
        long outTlabEvents = 0, outTlabSize = 0;
        try (RecordingFile rf = new RecordingFile(Path.of(args[0]))) {
            while (rf.hasMoreEvents()) {
                RecordedEvent e = rf.readEvent();
                String t = e.getEventType().getName();
                if (t.equals("jdk.ObjectAllocationSample")) {
                    sampleEvents++;
                    sampleWeight += e.getLong("weight");
                } else if (t.equals("jdk.ObjectAllocationInNewTLAB")) {
                    inTlabEvents++;
                    inTlabTlabSum += e.getLong("tlabSize");
                    inTlabAllocSum += e.getLong("allocationSize");
                } else if (t.equals("jdk.ObjectAllocationOutsideTLAB")) {
                    outTlabEvents++;
                    outTlabSize += e.getLong("allocationSize");
                }
            }
        }
        System.out.println("SAMPLE_EVENTS=" + sampleEvents
                + " SAMPLE_WEIGHT_SUM=" + sampleWeight
                + " INTLAB_EVENTS=" + inTlabEvents
                + " INTLAB_TLAB_SUM=" + inTlabTlabSum
                + " INTLAB_ALLOC_SUM=" + inTlabAllocSum
                + " OUTTLAB_EVENTS=" + outTlabEvents
                + " OUTTLAB_ALLOC_SUM=" + outTlabSize
                + " JFR_TLAB_TOTAL=" + (inTlabTlabSum + outTlabSize));
    }
}
