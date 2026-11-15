/* 1brc same-input reference — Track 3. Variant: rules-faithful.
 * Written for this row (the bench had C/Rust/Node references but
 * no Java one). The straightforward single-threaded program:
 * read the file, split lines, aggregate integer tenths per
 * station, print the bench's format — {name=min/mean/max, ...}
 * sorted by whole entry string, then stations=N. The mean is
 * round-half-away-from-zero over integer tenths, matching
 * cref.c.
 */
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

public class Brc {

    static class Stats {
        int min, max, count;
        long sum;
        Stats(int t) { min = t; max = t; count = 1; sum = t; }
    }

    static long roundDiv(long a, long b) {
        boolean neg = a < 0;
        long aa = neg ? -a : a;
        long q = (aa + b / 2) / b;
        return neg ? -q : q;
    }

    static String fmtTenths(long v) {
        long a = v < 0 ? -v : v;
        return (v < 0 ? "-" : "") + (a / 10) + "." + (a % 10);
    }

    /* Parse "-99.9" / "9.9" to integer tenths without floating
     * point. */
    static int parseTenths(String s, int from, int to) {
        int i = from;
        boolean neg = false;
        if (s.charAt(i) == '-') { neg = true; i++; }
        int v = 0;
        while (s.charAt(i) != '.') {
            v = v * 10 + (s.charAt(i) - '0');
            i++;
        }
        v = v * 10 + (s.charAt(i + 1) - '0');
        return neg ? -v : v;
    }

    public static void main(String[] args) throws Exception {
        String text = Files.readString(Path.of(args[0]));
        Map<String, Stats> m = new HashMap<>();
        int start = 0;
        int n = text.length();
        while (start < n) {
            int nl = text.indexOf('\n', start);
            int end = nl < 0 ? n : nl;
            if (end > start) {
                int sep = text.indexOf(';', start);
                String name = text.substring(start, sep);
                int temp = parseTenths(text, sep + 1, end);
                Stats s = m.get(name);
                if (s == null) {
                    m.put(name, new Stats(temp));
                } else {
                    if (temp < s.min) s.min = temp;
                    if (temp > s.max) s.max = temp;
                    s.count++;
                    s.sum += temp;
                }
            }
            if (nl < 0) break;
            start = nl + 1;
        }
        List<String> entries = new ArrayList<>();
        for (Map.Entry<String, Stats> e : m.entrySet()) {
            Stats s = e.getValue();
            entries.add(e.getKey() + "=" + fmtTenths(s.min) + "/"
                    + fmtTenths(roundDiv(s.sum, s.count)) + "/" + fmtTenths(s.max));
        }
        Collections.sort(entries);
        System.out.println("{" + String.join(", ", entries) + "}");
        System.out.println("stations=" + m.size());
    }
}
