/** Pins SHA-256 vectors. The 600 little-endian bytes are 58 02 00 00, not e8 02 00 00. */
public class Sha256Vectors {
    public static void main(String[] args) {
        check("empty", new byte[0],
                "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855");
        check("zeros4", new byte[] { 0, 0, 0, 0 },
                "df3f619804a92fdb4057192dc43dd748ea778adc52bc498ce80524c014b81119");
        check("600le", new byte[] { 0x58, 0x02, 0x00, 0x00 },
                "1b274b83023d332228c5945d9d200a096ff3c73825f520db6fbc45a569538265");
        check("abc", "abc".getBytes(),
                "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        check("448", "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".getBytes(),
                "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1");
        System.out.println("SHA256-VECTORS OK");
    }

    private static void check(String name, byte[] msg, String expect) {
        String got = Sha256.hex(Sha256.digest(msg));
        if (!got.equals(expect)) {
            System.out.println("SHA256-FAIL " + name + " " + got);
            throw new RuntimeException(name);
        }
        System.out.println("SHA256-OK " + name);
    }
}
