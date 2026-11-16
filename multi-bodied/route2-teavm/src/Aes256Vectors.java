/** Pins AES-256 vectors: FIPS-197 C.3 (one block, read through the
 *  CTR keystream over zero data) and SP 800-38A F.5.5 (CTR, two
 *  blocks — the second block pins the big-endian counter increment). */
public class Aes256Vectors {
    public static void main(String[] args) {
        byte[] key1 = new byte[32];
        for (int i = 0; i < 32; i++) key1[i] = (byte) i;
        byte[] iv1 = unhex("00112233445566778899aabbccddeeff");
        check("fips197-c3",
                Aes256.ctr(key1, iv1, new byte[16]),
                "8ea2b7ca516745bfeafc49904b496089");
        check("fips197-c3-block",
                Aes256.encryptBlock(key1, iv1),
                "8ea2b7ca516745bfeafc49904b496089");
        byte[] key2 = unhex("603deb1015ca71be2b73aef0857d77811f352c073b6108d72d9810a30914dff4");
        byte[] iv2 = unhex("f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff");
        byte[] pt = unhex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51");
        check("sp800-38a-f5.5", Aes256.ctr(key2, iv2, pt),
                "601ec313775789a5b7a7f504bbf3d228f443e3ca4d62b59aca84e990cacaf5c5");
        byte[] back = Aes256.ctr(key2, iv2, Aes256.ctr(key2, iv2, pt));
        for (int i = 0; i < pt.length; i++) {
            if (back[i] != pt[i]) {
                System.out.println("AES256-FAIL roundtrip");
                throw new RuntimeException("roundtrip");
            }
        }
        System.out.println("AES256-OK roundtrip");
        byte[] five = Aes256.ctr(key2, iv2, new byte[] { 1, 2, 3, 4, 5 });
        if (five.length != 5) {
            System.out.println("AES256-FAIL partial-length");
            throw new RuntimeException("partial");
        }
        System.out.println("AES256-OK partial-length");
        System.out.println("AES256-VECTORS OK");
    }

    private static void check(String name, byte[] got, String expectHex) {
        String g = hex(got);
        if (!g.equals(expectHex)) {
            System.out.println("AES256-FAIL " + name + " " + g);
            throw new RuntimeException(name);
        }
        System.out.println("AES256-OK " + name);
    }

    private static String hex(byte[] d) {
        char[] hex = "0123456789abcdef".toCharArray();
        char[] o = new char[d.length * 2];
        for (int i = 0; i < d.length; i++) {
            o[i * 2] = hex[(d[i] >>> 4) & 0xf];
            o[i * 2 + 1] = hex[d[i] & 0xf];
        }
        return new String(o);
    }

    private static byte[] unhex(String s) {
        byte[] out = new byte[s.length() / 2];
        for (int i = 0; i < out.length; i++) {
            out[i] = (byte) Integer.parseInt(s.substring(2 * i, 2 * i + 2), 16);
        }
        return out;
    }
}
