package membench;

/**
 * The shared analytic workload for both Java sources (JMH and JFR).
 *
 * One op allocates one hundred byte[10_000] chunks retained in a holder
 * array (small chunks, not a few big ones, so the JFR sampler sees a
 * smooth allocation stream rather than a burst):
 *   100 x (10,000 payload + 16 header)  = 1,001,600
 *   holder byte[100][] (16 + 100 x 4)   =       416
 *   predicted total per op              = 1,002,016 bytes
 *
 * Headers: 8-byte mark word + 4-byte class pointer + 4-byte array length;
 * compressed references (4 bytes) apply at the 512 MB heap used throughout.
 */
public final class KnownAlloc {
    public static final int CHUNKS = 100;
    public static final int CHUNK_BYTES = 10_000;
    public static final long PREDICTED_PER_OP = 1_002_016L;

    private KnownAlloc() {}

    public static byte[][] op() {
        byte[][] holder = new byte[CHUNKS][];
        for (int i = 0; i < CHUNKS; i++) {
            holder[i] = new byte[CHUNK_BYTES];
            holder[i][0] = (byte) i;
        }
        return holder;
    }
}
