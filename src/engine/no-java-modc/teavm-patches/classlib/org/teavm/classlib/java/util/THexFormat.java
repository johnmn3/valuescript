package org.teavm.classlib.java.util;

// no-java-newprog: TeaVM 0.14.1's classlib has no java.util.HexFormat; ModC uses HexFormat.of().formatHex
// (ModC.java:460). The JDK contract for that pair: lowercase hex digits, no delimiter, prefix or suffix.
public final class THexFormat {
    private static final THexFormat LOWER = new THexFormat();
    private static final char[] DIGITS = "0123456789abcdef".toCharArray();

    private THexFormat() {
    }

    public static THexFormat of() {
        return LOWER;
    }

    public String formatHex(byte[] bytes) {
        return formatHex(bytes, 0, bytes.length);
    }

    public String formatHex(byte[] bytes, int from, int to) {
        char[] out = new char[(to - from) * 2];
        for (int i = from; i < to; i++) {
            int v = bytes[i] & 0xff;
            out[(i - from) * 2] = DIGITS[v >>> 4];
            out[(i - from) * 2 + 1] = DIGITS[v & 15];
        }
        return new String(out);
    }
}
