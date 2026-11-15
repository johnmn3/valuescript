/* fasta — Benchmarks Game task, from the published spec.
 * Lane C Track 1 port. Variant: rules-faithful. Must match the C
 * reference (../c/fasta.c) byte for byte at the same n: LCG draws
 * are IEEE doubles, cumulative tables built by successive addition
 * in table order.
 */
import java.io.BufferedOutputStream;

public class Fasta {

    static final String ALU =
        "GGCCGGGCGCGGTGGCTCACGCCTGTAATCCCAGCACTTTGG" +
        "GAGGCCGAGGCGGGCGGATCACCTGAGGTCAGGAGTTCGAGA" +
        "CCAGCCTGGCCAACATGGTGAAACCCCGTCTCTACTAAAAAT" +
        "ACAAAAATTAGCCGGGCGTGGTGGCGCGCGCCTGTAATCCCA" +
        "GCTACTCGGGAGGCTGAGGCAGGAGAATCGCTTGAACCCGGG" +
        "AGGCGGAGGTTGCAGTGAGCCGAGATCGCGCCACTGCACTCC" +
        "AGCCTGGGCGACAGAGCGAGACTCCGTCTCAAAAA";

    static int last = 42;

    static double genRandom() {
        last = (last * 3877 + 29573) % 139968;
        return (double) last / 139968.0;
    }

    static final class Prob {
        final byte c;
        double p;
        Prob(char c, double p) { this.c = (byte) c; this.p = p; }
    }

    static void cumulative(Prob[] t) {
        double sum = 0.0;
        for (Prob e : t) { sum += e.p; e.p = sum; }
    }

    static byte pick(Prob[] t, double r) {
        for (Prob e : t) if (r < e.p) return e.c;
        return t[t.length - 1].c;
    }

    public static void main(String[] args) throws Exception {
        int n = (args.length > 0) ? Integer.parseInt(args[0]) : 1000;
        Prob[] iub = {
            new Prob('a', 0.27), new Prob('c', 0.12), new Prob('g', 0.12),
            new Prob('t', 0.27), new Prob('B', 0.02), new Prob('D', 0.02),
            new Prob('H', 0.02), new Prob('K', 0.02), new Prob('M', 0.02),
            new Prob('N', 0.02), new Prob('R', 0.02), new Prob('S', 0.02),
            new Prob('V', 0.02), new Prob('W', 0.02), new Prob('Y', 0.02)
        };
        Prob[] homo = {
            new Prob('a', 0.3029549426680), new Prob('c', 0.1979883004921),
            new Prob('g', 0.1975473066391), new Prob('t', 0.3015094502008)
        };
        cumulative(iub);
        cumulative(homo);

        BufferedOutputStream out = new BufferedOutputStream(System.out);
        byte[] line = new byte[61];

        out.write(">ONE Homo sapiens alu\n".getBytes());
        {
            int count = 2 * n;
            int pos = 0;
            while (count > 0) {
                int take = Math.min(count, 60);
                for (int i = 0; i < take; i++) {
                    line[i] = (byte) ALU.charAt(pos);
                    pos = (pos + 1) % ALU.length();
                }
                line[take] = '\n';
                out.write(line, 0, take + 1);
                count -= take;
            }
        }
        out.write(">TWO IUB ambiguity codes\n".getBytes());
        writeRandom(out, iub, 3 * n, line);
        out.write(">THREE Homo sapiens frequency\n".getBytes());
        writeRandom(out, homo, 5 * n, line);
        out.flush();
    }

    static void writeRandom(BufferedOutputStream out, Prob[] t, int count,
                            byte[] line) throws Exception {
        while (count > 0) {
            int take = Math.min(count, 60);
            for (int i = 0; i < take; i++) line[i] = pick(t, genRandom());
            line[take] = '\n';
            out.write(line, 0, take + 1);
            count -= take;
        }
    }
}
