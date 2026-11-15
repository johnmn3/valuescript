/* kostya-base64 — Track 2 port of vs/bench/kostya/base64.js.
 * Variant: rules-faithful (see ../README.md). Codec: the JDK's
 * java.util.Base64.
 */
import java.util.Base64;

public class KostyaBase64 {

    static byte[] xorshiftBytes(int size) {
        byte[] buf = new byte[size];
        int s = 0x9E3779B9;
        for (int i = 0; i < size; i++) {
            s ^= s << 13;
            s ^= s >>> 17;
            s ^= s << 5;
            buf[i] = (byte) (s & 0xFF);
        }
        return buf;
    }

    static long fnv1a(byte[] p) {
        long h = -3750763034362895579L; // 14695981039346656037 as signed
        for (byte b : p) {
            h ^= (b & 0xFFL);
            h *= 1099511628211L;
        }
        return h;
    }

    public static void main(String[] args) {
        int size = args.length > 0 ? Integer.parseInt(args[0]) : 131072;
        int reps = args.length > 1 ? Integer.parseInt(args[1]) : 8192;
        byte[] buf = xorshiftBytes(size);

        Base64.Encoder encoder = Base64.getEncoder();
        Base64.Decoder decoder = Base64.getDecoder();
        long sEncoded = 0, sDecoded = 0;
        String enc = null;
        byte[] dec = null;
        for (int r = 0; r < reps; r++) {
            enc = encoder.encodeToString(buf);
            sEncoded += enc.length();
            dec = decoder.decode(enc);
            sDecoded += dec.length;
        }

        System.out.printf("sums %d %d%n", sEncoded, sDecoded);
        System.out.printf("encoded %d %016x%n", enc.length(), fnv1a(enc.getBytes(java.nio.charset.StandardCharsets.US_ASCII)));
        System.out.printf("decoded %d %016x%n", dec.length, fnv1a(dec));
        System.out.printf("input %016x%n", fnv1a(buf));
        System.out.printf("head %.64s%n", enc);
        System.out.printf("tail %s%n", enc.substring(Math.max(0, enc.length() - 16)));
    }
}
