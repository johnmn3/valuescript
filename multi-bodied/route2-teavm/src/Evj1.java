import org.teavm.interop.Import;

/** Host file for an EVJ1 journal. The path is pushed with name_reset/name_byte,
 *  the same scratch shape as eve.region. The bytes on that file are Eve's
 *  existing EVJ1 records; this class does not define a format. */
public final class Evj1 {
    private Evj1() {}

    @Import(module = "eve.journal", name = "name_reset")
    public static native void nameReset();

    @Import(module = "eve.journal", name = "name_byte")
    public static native void nameByte(int b);

    @Import(module = "eve.journal", name = "open")
    public static native int open();

    @Import(module = "eve.journal", name = "size")
    public static native long size(int fd);

    @Import(module = "eve.journal", name = "read_at")
    public static native int readAt(int fd, int pos);

    @Import(module = "eve.journal", name = "write_at")
    public static native void writeAt(int fd, int pos, int b);

    @Import(module = "eve.journal", name = "truncate")
    public static native void truncate(int fd);

    @Import(module = "eve.journal", name = "force")
    public static native void force(int fd);

    @Import(module = "eve.journal", name = "close")
    public static native void close(int fd);

    @Import(module = "eve.journal", name = "lock")
    public static native void lock(int fd);

    @Import(module = "eve.journal", name = "unlock")
    public static native void unlock(int fd);
}
