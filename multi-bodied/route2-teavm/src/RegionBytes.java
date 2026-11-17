/** Direct byte-array access. Clojure aset on a deftype local reflects,
 *  and the TeaVM reflector has no 3-arg aset. */
public final class RegionBytes {
    private RegionBytes() {}

    public static void put(byte[] a, int i, int b) {
        a[i] = (byte) b;
    }

    public static int get(byte[] a, int i) {
        return a[i] & 255;
    }

    /** Narrow a bit pattern. Clojure's (int) throws past Integer/MAX_VALUE. */
    public static int bits(long v) {
        return (int) v;
    }
}
