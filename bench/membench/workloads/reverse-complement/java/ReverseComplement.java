/* reverse-complement — Benchmarks Game task, from the published
 * spec. Lane C Track 1 port. Variant: rules-faithful. Must match
 * the C reference (../c/reverse-complement.c) byte for byte on the
 * same input.
 */
import java.io.BufferedOutputStream;
import java.util.ArrayList;

public class ReverseComplement {

    static final byte[] COMP = new byte[256];

    static {
        for (int i = 0; i < 256; i++) COMP[i] = (byte) i;
        String pairs = "AT BV CG DH HD KM MK NN RY SS TA UA VB WW YR";
        for (String p : pairs.split(" ")) {
            char from = p.charAt(0), to = p.charAt(1);
            COMP[from] = (byte) to;
            COMP[Character.toLowerCase(from)] = (byte) to;
        }
    }

    public static void main(String[] args) throws Exception {
        byte[] input = System.in.readAllBytes();
        BufferedOutputStream out = new BufferedOutputStream(System.out);

        byte[] header = null;
        ArrayList<Byte> seq = new ArrayList<>();
        int start = 0;
        for (int i = 0; i <= input.length; i++) {
            if (i == input.length || input[i] == '\n') {
                int len = i - start;
                if (len > 0 && input[start] == '>') {
                    flush(out, header, seq);
                    header = new byte[len];
                    System.arraycopy(input, start, header, 0, len);
                    seq = new ArrayList<>();
                } else {
                    for (int j = start; j < start + len; j++) seq.add(input[j]);
                }
                start = i + 1;
            }
        }
        flush(out, header, seq);
        out.flush();
    }

    static void flush(BufferedOutputStream out, byte[] header,
                      ArrayList<Byte> seq) throws Exception {
        if (header == null) return;
        out.write(header);
        out.write('\n');
        int i = seq.size();
        while (i > 0) {
            int take = Math.min(i, 60);
            for (int j = 0; j < take; j++) out.write(COMP[seq.get(i - 1 - j) & 0xFF]);
            out.write('\n');
            i -= take;
        }
    }
}
