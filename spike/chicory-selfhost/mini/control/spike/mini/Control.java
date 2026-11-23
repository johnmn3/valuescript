package spike.mini;

// Step-1 control (STATUS.md): the JDK facilities Chicory's core uses that the
// step-1 census did NOT flag, in a plain Java entry, through the same sister
// pipeline. Severe 0 and a correct run under the sister's Node path show the
// Java-entry composition of the pipeline (SPEC D6) is sound.
public final class Control {
    private static final Object LOCK = new Object();

    public static void main(String[] a) throws Exception {
        java.security.MessageDigest md = java.security.MessageDigest.getInstance("SHA-256");
        byte[] d = md.digest(new byte[] {1, 2, 3});
        java.nio.ByteBuffer b = java.nio.ByteBuffer.allocate(16).order(java.nio.ByteOrder.LITTLE_ENDIAN);
        b.putInt(0, 0x01020304);
        java.util.concurrent.ConcurrentHashMap<Integer, Integer> m = new java.util.concurrent.ConcurrentHashMap<>();
        m.put(1, b.get(0) & 0xff);
        int v;
        synchronized (LOCK) {
            v = m.get(1);
        }
        System.out.println("control sha256[0]=" + (d[0] & 0xff) + " le-byte0=" + v
                + " interrupted=" + Thread.currentThread().isInterrupted());
    }
}
