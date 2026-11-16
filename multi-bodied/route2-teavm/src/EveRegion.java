import org.teavm.interop.Import;

/** Stage A eve.region import group. Offsets are absolute bytes in the
 *  Route 2 buffer. The name for open/state is pushed with name_reset
 *  and name_byte into the instance's ThreadUnsafe scratch first. */
public final class EveRegion {
    private EveRegion() {}

    @Import(module = "eve.region", name = "name_reset")
    public static native void nameReset();

    @Import(module = "eve.region", name = "name_byte")
    public static native void nameByte(int b);

    @Import(module = "eve.region", name = "open")
    public static native long open(int reserve);

    @Import(module = "eve.region", name = "open_length")
    public static native long openLength();

    @Import(module = "eve.region", name = "state")
    public static native int state();

    @Import(module = "eve.region", name = "force")
    public static native long force();

    @Import(module = "eve.region", name = "i32_load")
    public static native int i32Load(long off);

    @Import(module = "eve.region", name = "i32_store")
    public static native void i32Store(long off, int v);

    @Import(module = "eve.region", name = "i32_cas")
    public static native int i32Cas(long off, int expect, int repl);

    @Import(module = "eve.region", name = "i32_add")
    public static native int i32Add(long off, int v);

    @Import(module = "eve.region", name = "i32_exchange")
    public static native int i32Exchange(long off, int v);

    @Import(module = "eve.region", name = "i64_load")
    public static native long i64Load(long off);

    @Import(module = "eve.region", name = "i64_store")
    public static native void i64Store(long off, long v);

    @Import(module = "eve.region", name = "i64_cas")
    public static native long i64Cas(long off, long expect, long repl);

    @Import(module = "eve.region", name = "i64_add")
    public static native long i64Add(long off, long v);

    @Import(module = "eve.region", name = "i32_wait")
    public static native int i32Wait(long off, int expect, int timeoutMs);

    @Import(module = "eve.region", name = "i32_notify")
    public static native int i32Notify(long off, int count);
}
