import java.nio.charset.StandardCharsets;

/** EVJ1 byte-path probe (BASE bucket base-compare, step B). Exercises the
 *  eve.journal host imports directly: positional writes, a positional
 *  REWRITE of already-written bytes, size, read-back.
 *
 *  Correct positional semantics: SIZE=64 BAD=0 SUM=2656.
 *  Append-forced semantics (an 'a+' fd on POSIX): the four rewrite
 *  bytes land at the end instead: SIZE=68 BAD=4. The two hosts are
 *  told apart by these three numbers alone. */
public class JournalProbe {
    public static void main(String[] args) {
        String path = args.length > 0 ? args[0] : "journal-probe.journal";
        Evj1.nameReset();
        for (byte b : path.getBytes(StandardCharsets.UTF_8)) Evj1.nameByte(b & 0xff);
        int fd = Evj1.open();
        System.out.println("JPROBE FD=" + fd);
        if (fd < 0) return;
        Evj1.truncate(fd);
        for (int i = 0; i < 64; i++) Evj1.writeAt(fd, i, i);
        for (int i = 4; i < 8; i++) Evj1.writeAt(fd, i, 0xA0 + i);
        Evj1.force(fd);
        long size = Evj1.size(fd);
        System.out.println("JPROBE SIZE=" + size);
        long sum = 0;
        int bad = 0;
        for (int i = 0; i < 64; i++) {
            int b = Evj1.readAt(fd, i);
            int want = (i >= 4 && i < 8) ? 0xA0 + i : i;
            if (b != want) bad++;
            sum += b;
        }
        System.out.println("JPROBE BAD=" + bad + " SUM=" + sum);
        Evj1.close(fd);
    }
}
