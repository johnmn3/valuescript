package spike.mini;

// Step-1 miniature (STATUS.md): the two JDK facilities the runner build's
// census named, and nothing else of Chicory. Expected through the sister's
// pipeline: severe 2 — java.lang.invoke.VarHandle, java.security.DigestInputStream.
//
// Each gap sits in its own method on its own branch: TeaVM turns a reference
// to a missing class into a throw, so anything after it in the same block is
// dead and never analysed (the first version of this file, both in one
// straight-line main, reported VarHandle only — STATUS.md step 1).
public final class Gaps {
    public static void main(String[] a) throws Exception {
        if (a.length > 0) {
            fence();
        } else {
            digest();
        }
    }

    static void fence() {
        java.lang.invoke.VarHandle.fullFence();
        System.out.println("gaps fence");
    }

    static void digest() throws Exception {
        java.security.MessageDigest md = java.security.MessageDigest.getInstance("SHA-256");
        java.io.InputStream in = new java.security.DigestInputStream(
                new java.io.ByteArrayInputStream(new byte[] {1, 2, 3}), md);
        while (in.read() >= 0) { }
        System.out.println("gaps " + (md.digest()[0] & 0xff));
    }
}
