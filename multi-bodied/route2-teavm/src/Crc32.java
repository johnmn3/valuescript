/** CRC-32 (ISO-HDLC), the checksum EVJ1 records already carry. */
public final class Crc32 {
    private static final int[] T = new int[256];
    static {
        for (int i = 0; i < 256; i++) {
            int c = i;
            for (int k = 0; k < 8; k++) c = ((c & 1) != 0) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
            T[i] = c;
        }
    }

    private Crc32() {}

    public static int of(byte[] b, int off, int len) {
        int c = 0xffffffff;
        for (int i = 0; i < len; i++) c = T[(c ^ b[off + i]) & 0xff] ^ (c >>> 8);
        return c ^ 0xffffffff;
    }
}
