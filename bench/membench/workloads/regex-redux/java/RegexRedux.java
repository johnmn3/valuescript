/* regex-redux — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. Must match the C
 * reference byte for byte.
 */
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

public class RegexRedux {

    static final String[] PATTERNS = {
        "agggtaaa|tttaccct",
        "[cgt]gggtaaa|tttaccc[acg]",
        "a[act]ggtaaa|tttacc[agt]t",
        "ag[act]gtaaa|tttac[agt]ct",
        "agg[act]taaa|ttta[agt]cct",
        "aggg[acg]aaa|ttt[cgt]ccct",
        "agggt[cgt]aa|tt[acg]accct",
        "agggta[cgt]a|t[acg]taccct",
        "agggtaa[cgt]|[acg]ttaccct"
    };

    static final Map<Character, String> IUB = Map.ofEntries(
        Map.entry('B', "(C|G|T)"), Map.entry('b', "(C|G|T)"),
        Map.entry('D', "(A|G|T)"), Map.entry('d', "(A|G|T)"),
        Map.entry('H', "(A|C|T)"), Map.entry('h', "(A|C|T)"),
        Map.entry('K', "(G|T)"), Map.entry('k', "(G|T)"),
        Map.entry('M', "(A|C)"), Map.entry('m', "(A|C)"),
        Map.entry('N', "(A|C|G|T)"), Map.entry('n', "(A|C|G|T)"),
        Map.entry('R', "(A|G)"), Map.entry('r', "(A|G)"),
        Map.entry('S', "(C|G)"), Map.entry('s', "(C|G)"),
        Map.entry('U', "(T)"), Map.entry('u', "(T)"),
        Map.entry('V', "(A|C|G)"), Map.entry('v', "(A|C|G)"),
        Map.entry('W', "(A|T)"), Map.entry('w', "(A|T)"),
        Map.entry('Y', "(C|T)"), Map.entry('y', "(C|T)")
    );

    public static void main(String[] args) throws Exception {
        byte[] input = System.in.readAllBytes();
        StringBuilder seq = new StringBuilder();
        boolean inDesc = false;
        for (byte b : input) {
            char c = (char) b;
            if (c == '\n') inDesc = false;
            else if (c == '>') inDesc = true;
            else if (!inDesc) seq.append(c);
        }
        String s = seq.toString();

        for (String pat : PATTERNS) {
            Matcher m = Pattern.compile(pat).matcher(s);
            int n = 0;
            while (m.find()) n++;
            System.out.println(pat + " " + n);
        }

        long replacedLen = 0;
        for (int i = 0; i < s.length(); i++) {
            String rep = IUB.get(s.charAt(i));
            replacedLen += rep != null ? rep.length() : 1;
        }
        System.out.println();
        System.out.println(input.length);
        System.out.println(s.length());
        System.out.println(replacedLen);
    }
}
