import java.nio.charset.StandardCharsets;

/** Per-instance request scratch for an eve.region open. The 64 bytes
 *  are fully overwritten before the name is copied in. The array is
 *  not published and is not the shared region buffer. */
public final class ThreadUnsafeRegionReq {
    private static final int[] bytes = new int[64];

    private ThreadUnsafeRegionReq() {}

    public static long open(String name, int reserve) {
        for (int i = 0; i < bytes.length; i++) bytes[i] = 0;
        byte[] u = name.getBytes(StandardCharsets.UTF_8);
        int n = u.length > 63 ? 63 : u.length;
        for (int i = 0; i < n; i++) bytes[i] = u[i] & 0xff;
        EveRegion.nameReset();
        for (int i = 0; i < n; i++) EveRegion.nameByte(bytes[i]);
        return EveRegion.open(reserve);
    }

    public static int state(String name) {
        for (int i = 0; i < bytes.length; i++) bytes[i] = 0;
        byte[] u = name.getBytes(StandardCharsets.UTF_8);
        int n = u.length > 63 ? 63 : u.length;
        for (int i = 0; i < n; i++) bytes[i] = u[i] & 0xff;
        EveRegion.nameReset();
        for (int i = 0; i < n; i++) EveRegion.nameByte(bytes[i]);
        return EveRegion.state();
    }
}
