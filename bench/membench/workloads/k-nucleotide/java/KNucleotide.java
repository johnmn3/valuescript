/* k-nucleotide — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. Must match the C
 * reference byte for byte (sort: count desc, ties frame asc).
 */
import java.util.ArrayList;
import java.util.HashMap;

public class KNucleotide {

    static String extractThree(String input) {
        StringBuilder sb = new StringBuilder();
        boolean inThree = false;
        for (String line : input.split("\n")) {
            if (line.startsWith(">")) {
                inThree = line.startsWith(">THREE");
            } else if (inThree) {
                sb.append(line.toUpperCase());
            }
        }
        return sb.toString();
    }

    static void printTable(String seq, int k) {
        HashMap<String, Integer> counts = new HashMap<>();
        for (int i = 0; i + k <= seq.length(); i++) {
            counts.merge(seq.substring(i, i + k), 1, Integer::sum);
        }
        double total = seq.length() - k + 1;
        ArrayList<java.util.Map.Entry<String, Integer>> entries =
            new ArrayList<>(counts.entrySet());
        entries.sort((a, b) -> {
            int byCount = Integer.compare(b.getValue(), a.getValue());
            return byCount != 0 ? byCount : a.getKey().compareTo(b.getKey());
        });
        for (var e : entries) {
            System.out.printf("%s %d %.3f%n", e.getKey(), e.getValue(),
                              e.getValue() / total * 100.0);
        }
        System.out.println();
    }

    static long countFrame(String seq, String frame) {
        long n = 0;
        for (int i = 0; i + frame.length() <= seq.length(); i++) {
            if (seq.startsWith(frame, i)) n++;
        }
        return n;
    }

    public static void main(String[] args) throws Exception {
        String input = new String(System.in.readAllBytes());
        String seq = extractThree(input);
        printTable(seq, 1);
        printTable(seq, 2);
        for (String frame : new String[]{"GGT", "GGTA", "GGTATT",
                                         "GGTATTTTAATT", "GGTATTTTAATTTATAGT"}) {
            System.out.printf("%d\t%s%n", countFrame(seq, frame), frame);
        }
    }
}
