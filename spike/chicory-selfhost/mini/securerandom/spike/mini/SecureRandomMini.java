package spike.mini;

// Native-runner miniature (STATUS.md, native runner): java.security.SecureRandom.nextBytes on TeaVM's C backend.
// The runner reaches it through WASI random_get. Before the classlib patch it never returns on C: TSecureRandom's
// C branch calls super.nextBytes -> nextInt -> TRandom.next, which TSecureRandom overrides to call nextBytes
// (TeaVM's own TODO there: "Implement proper randomness source in C backend").
public final class SecureRandomMini {
    public static void main(String[] a) {
        byte[] b = new byte[64];
        new java.security.SecureRandom().nextBytes(b);
        int nonzero = 0;
        for (byte x : b) {
            if (x != 0) {
                nonzero++;
            }
        }
        System.out.println("securerandom 64 bytes, nonzero " + nonzero);
    }
}
