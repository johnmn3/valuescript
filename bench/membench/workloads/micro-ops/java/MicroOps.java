/* VS micro-op suite — Java anchor (Track 3). Variant:
 * rules-faithful. The cross-language anchor subset of
 * ../PREDICTIONS.md: the same op loops, printing a result
 * checksum so the work cannot be optimized away. Bytes/op
 * measurement is the pilot's job via the Lane B JMH/JFR
 * adapters; this program is the portable anchor source.
 */
import java.util.HashMap;
import java.util.Map;

public class MicroOps {
    public static void main(String[] args) {
        int reps = args.length > 0 ? Integer.parseInt(args[0]) : 200000;
        long acc = 0;

        // integer add, cache range
        for (int i = 0; i < reps; i++) {
            Integer v = (i % 100) + 1;
            acc += v;
        }
        // integer add, large results (boxing)
        for (int i = 0; i < reps; i++) {
            Long v = (long) i + 100000L;
            acc += v;
        }
        // double add
        for (int i = 0; i < reps; i++) {
            Double v = i + 1.5;
            acc += (long) (v * 2);
        }
        // short string concat
        for (int i = 0; i < reps; i++) {
            String s = "a" + i;
            acc += s.length();
        }
        // small map assoc
        Map<String, Integer> m = new HashMap<>();
        m.put("id", 1); m.put("kind", 2); m.put("tag", 3); m.put("parent", 6);
        for (int i = 0; i < reps; i++) {
            Map<String, Integer> m2 = new HashMap<>(m);
            m2.put("parent", i);
            acc += m2.size();
        }

        System.out.println("checksum " + acc);
    }
}
