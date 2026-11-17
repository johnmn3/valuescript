import java.nio.charset.StandardCharsets;
import org.teavm.interop.Import;

/** The host's /body.edn, pulled byte by byte. TeaVM's virtual filesystem
 *  does not see the host's files, and TSystem.getenv returns null. */
public final class BodyCfg {
    private BodyCfg() {}

    @Import(module = "eve.body", name = "len")
    public static native int len();

    @Import(module = "eve.body", name = "byte_at")
    public static native int byteAt(int i);

    public static String text() {
        int n = len();
        byte[] b = new byte[n];
        for (int i = 0; i < n; i++) b[i] = (byte) byteAt(i);
        return new String(b, StandardCharsets.UTF_8);
    }
}
