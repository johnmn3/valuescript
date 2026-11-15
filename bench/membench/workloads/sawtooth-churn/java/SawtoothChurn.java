/* sawtooth-churn — Lane C Track 3 port. Variant: rules-faithful
 * (to the parameter card in ../README.md, also published in the lane
 * STATUS 2026-10-25).
 *
 * One shared xorshift32 stream; draw order per object: size, payload,
 * keep (k mod 16 < 3). Each round's kept objects (int[]) form the
 * retained structure (an ArrayList); the previous round's is dropped
 * whole (unreferenced) after the new one is built and checksummed.
 * Default GC settings, untuned — this column exists to expose the
 * JVM's behaviour under exactly this shape, so nothing is adjusted.
 *
 * All stream arithmetic is on the raw 32 bits: the state is an int,
 * shifts that must be logical use >>>, and mod operations read the
 * bits as unsigned via (x & 0xFFFFFFFFL) where the value can reach
 * 2^32-1.
 */
import java.util.ArrayList;

public class SawtoothChurn {

    static int rngState;

    static int nextU32() {
        rngState ^= rngState << 13;
        rngState ^= rngState >>> 17;
        rngState ^= rngState << 5;
        return rngState;
    }

    public static void main(String[] args) {
        long rounds = (args.length > 0) ? Long.parseLong(args[0]) : 24;
        long burst = (args.length > 1) ? Long.parseLong(args[1]) : 200000;
        rngState = 0x9E3779B9;

        ArrayList<int[]> prev = null;

        for (long r = 0; r < rounds; r++) {
            ArrayList<int[]> retained = new ArrayList<>();
            long totalWords = 0;
            for (long i = 0; i < burst; i++) {
                int u = nextU32();
                long uu = u & 0xFFFFFFFFL;
                long c = uu % 100;
                int words;
                if (c < 70)      words = 2 + (int) ((uu >>> 8) % 3);
                else if (c < 95) words = 8 + (int) ((uu >>> 8) % 24);
                else             words = 64 + (int) ((uu >>> 8) % 64);
                int[] payload = new int[words];
                for (int j = 0; j < words; j++) payload[j] = nextU32();
                int k = nextU32();
                if ((k & 15) < 3) {           /* k mod 16 < 3 */
                    retained.add(payload);
                    totalWords += words;
                }
            }
            int h = 0x811C9DC5;               /* 2166136261 as raw bits */
            for (int[] obj : retained) {
                for (int w : obj) {
                    h ^= w;
                    h *= 16777619;            /* wraps mod 2^32, as specced */
                }
            }
            System.out.printf("round %d retained %d words %d checksum %08x\n",
                              r, retained.size(), totalWords, h);
            prev = retained; /* previous round's structure drops here, whole */
        }
        System.out.printf("done rounds=%d objects=%d\n", rounds, rounds * burst);
    }
}
