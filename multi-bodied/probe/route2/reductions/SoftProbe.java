import java.lang.ref.*;
public class SoftProbe {
    public static void main(String[] a) throws Exception {
        SoftReference<Object> s = new SoftReference<>(new int[1000]);
        WeakReference<Object> w = new WeakReference<>(new int[1000]);
        System.out.println("before gc: soft=" + (s.get() != null) + " weak=" + (w.get() != null));
        System.gc(); Thread.sleep(200); System.gc();
        System.out.println("after  gc: soft=" + (s.get() != null) + " weak=" + (w.get() != null));
    }
}
