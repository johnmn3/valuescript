import org.teavm.interop.Import;

/** Host process surface for the :teavm seat: the eve.process import
 *  group. The path is pushed with name_reset/name_byte, the same
 *  scratch shape as eve.region and eve.journal. The files are the
 *  HOST's files (the fs the eve.journal imports serve), not the body's
 *  in-memory filesystem: create_exclusive is one O_CREAT|O_EXCL step
 *  against every other process on the host, which no in-body file can
 *  be. Entropy is the host's OS entropy, filled into a host-side
 *  scratch the body reads byte-wise. stdin_byte blocks on the host's
 *  fd 0. */
public final class EveProcess {
    private EveProcess() {}

    @Import(module = "eve.process", name = "name_reset")
    public static native void nameReset();

    @Import(module = "eve.process", name = "name_byte")
    public static native void nameByte(int b);

    /** 1 when the pushed path exists on the host, else 0. */
    @Import(module = "eve.process", name = "file_exists")
    public static native int fileExists();

    /** 1 created, 0 already existed, -1 the host could not create it. */
    @Import(module = "eve.process", name = "file_create_exclusive")
    public static native int fileCreateExclusive();

    /** 1 when the pushed directory exists afterwards, -1 on host error. */
    @Import(module = "eve.process", name = "file_mkdirs")
    public static native int fileMkdirs();

    /** Fill the host scratch with n bytes of OS entropy. */
    @Import(module = "eve.process", name = "entropy_fill")
    public static native void entropyFill(int n);

    @Import(module = "eve.process", name = "entropy_byte_at")
    public static native int entropyByteAt(int i);

    /** The next byte of the host's standard input, or -1 at its end. Blocks. */
    @Import(module = "eve.process", name = "stdin_byte")
    public static native int stdinByte();
}
