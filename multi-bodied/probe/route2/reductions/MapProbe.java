import java.io.RandomAccessFile;
import java.lang.invoke.*;
import java.nio.*;
import java.nio.channels.FileChannel;
import java.nio.file.*;
import java.util.zip.CRC32;

// Mirrors eve/adapters/region/jvm-varhandle/src/eve/region.clj: FileChannel.map(READ_WRITE),
// byteBufferViewVarHandle(int[]/long[], LITTLE_ENDIAN), VarHandle.toMethodHandle(AccessMode),
// asSpreader/asType, volatile get/set, compareAndExchange, getAndAdd, getAndSet; CRC32; a thread.
public class MapProbe {
    static MethodHandle spread(MethodHandle mh, int n) {
        return mh.asSpreader(Object[].class, n).asType(MethodType.methodType(Object.class, Object[].class));
    }
    static void step(String s) { System.out.println("STEP " + s); System.out.flush(); }
    public static void main(String[] a) throws Throwable {
        String p = a[0];
        try (RandomAccessFile raf = new RandomAccessFile(p, "rw")) { if (raf.length() < 4096) raf.setLength(4096); }
        step("file-sized");
        MappedByteBuffer mbb;
        try (FileChannel fc = FileChannel.open(Paths.get(p), StandardOpenOption.READ, StandardOpenOption.WRITE)) {
            mbb = fc.map(FileChannel.MapMode.READ_WRITE, 0, 4096);
        }
        step("mapped direct=" + mbb.isDirect());
        VarHandle i32 = MethodHandles.byteBufferViewVarHandle(int[].class, ByteOrder.LITTLE_ENDIAN);
        VarHandle i64 = MethodHandles.byteBufferViewVarHandle(long[].class, ByteOrder.LITTLE_ENDIAN);
        step("varhandles");
        MethodHandle get = spread(i32.toMethodHandle(VarHandle.AccessMode.GET_VOLATILE), 2);
        MethodHandle set = spread(i32.toMethodHandle(VarHandle.AccessMode.SET_VOLATILE), 3);
        MethodHandle cas = spread(i32.toMethodHandle(VarHandle.AccessMode.COMPARE_AND_EXCHANGE), 4);
        MethodHandle add = spread(i32.toMethodHandle(VarHandle.AccessMode.GET_AND_ADD), 3);
        MethodHandle xchg = spread(i32.toMethodHandle(VarHandle.AccessMode.GET_AND_SET), 3);
        MethodHandle get64 = spread(i64.toMethodHandle(VarHandle.AccessMode.GET_VOLATILE), 2);
        MethodHandle cas64 = spread(i64.toMethodHandle(VarHandle.AccessMode.COMPARE_AND_EXCHANGE), 4);
        step("methodhandles");
        Object before = get.invoke(new Object[]{mbb, 8});
        step("get before=" + before);
        set.invoke(new Object[]{mbb, 8, 41});
        step("set");
        Object w = cas.invoke(new Object[]{mbb, 8, 41, 42});
        step("cas witness=" + w + " now=" + get.invoke(new Object[]{mbb, 8}));
        step("add prev=" + add.invoke(new Object[]{mbb, 8, 1}) + " xchg prev=" + xchg.invoke(new Object[]{mbb, 8, 7}));
        Object w64 = cas64.invoke(new Object[]{mbb, 16, get64.invoke(new Object[]{mbb, 16}), 0x1122334455667788L});
        step("cas64 witness=" + w64 + " now=" + Long.toHexString((Long) get64.invoke(new Object[]{mbb, 16})));
        Thread t = new Thread(() -> { try { for (int i = 0; i < 1000; i++) add.invoke(new Object[]{mbb, 24, 1}); } catch (Throwable e) { throw new RuntimeException(e); } });
        t.start(); for (int i = 0; i < 1000; i++) add.invoke(new Object[]{mbb, 24, 1}); t.join();
        step("threads counter=" + get.invoke(new Object[]{mbb, 24}));
        CRC32 c = new CRC32(); c.update("hello".getBytes()); step("crc32=" + Long.toHexString(c.getValue()));
        mbb.force();
        byte[] raw = Files.readAllBytes(Paths.get(p));
        step("file bytes[8..12]=" + raw[8] + "," + raw[9] + " [16]=" + Integer.toHexString(raw[16] & 255));
        // heap view (eve's heap regions use the same handles over a heap byte[])
        ByteBuffer heap = ByteBuffer.wrap(new byte[64]);
        try { step("heap cas witness=" + cas.invoke(new Object[]{heap, 8, 0, 5})); }
        catch (Throwable e) { step("heap cas threw " + e); }
        System.out.println("PROBE DONE");
    }
}
