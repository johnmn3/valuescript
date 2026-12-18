import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import org.teavm.interop.Address;
import org.teavm.interop.Function;
import org.teavm.interop.Import;
import org.teavm.interop.c.Include;
import org.teavm.runtime.EventQueue;
import org.teavm.runtime.Fiber;

/**
 * The sister's seat (src/engine/sister-c/seat): the Java calls a VS program makes outside cohost's shims, answered by
 * real Java classes compiled into this module (TeaVM 0.14.1's C target on VS's native engine).
 *
 * THE SEAT IS INSIDE THE VS PROCESS (John, 2026-12-18: "Teavm was not supposed to be a seperate process outside of
 * VS." · "The teavm process is supposed to be embedded in the vs process."). The native host loads this module beside
 * the program, in its own process, and calls it (src/engine/aot/vs-bridge-java.h, the bridge's `java` family):
 * `_start` brings Java's runtime up and returns (main, below, gives C seatAnswer's address and does nothing else);
 * then a request is three calls of the module's exports — vs_seat_alloc(n) answers where the request's n bytes go,
 * vs_seat_answer(n) serves them (through seatAnswer's address: TeaVM's C target names no export, so C calls the
 * method through org.teavm.interop.Function) and answers the answer's byte count, vs_seat_out() where those bytes are
 * (c/vsbridge.h holds both buffers, outside Java's heap, whose collector moves objects). No socket, no port, no second process. A request is
 * served on a fiber of its own and the event queue is turned until it has answered, so a served class that parks
 * (a monitor, a sleep, a thread it joins) is carried as under a Java main.
 *
 * The protocol is a line a message, fields separated by tabs. Requests:
 *   N <class> <arg>…            construct
 *   S <class> <member> <arg>…   call a static method
 *   G <class> <field>           read a static field
 *   M <handle> <member> <arg>…  call an instance method (a field when no method answers and there are no args)
 *   R <handle>                  release a handle
 * Answers: `= <value>`, or `! <exception class> <message>`. A value is `_` (null), `T` / `F`, `l<long>`, `d<double>`,
 * `s<string>` (tab, newline, return and backslash escaped as \t \n \r \\), or a handle: `h<id>` in a request,
 * `h<id>:<class>` in an answer. Java's int, short, byte and long answer as l, float and double as d, char and String as
 * s; every other object is a handle into this seat's table, kept until released.
 *
 * Which classes the seat serves is the build's choice: SeatDispatch is generated from a class list on the JVM, by
 * reflection (driver/sister/GenSeat), since TeaVM's AOT output has no reflection to dispatch with at run time.
 */
public final class SisterSeat {
    public static final Object VOID = new Object();
    static final Map<Long, Object> handles = new HashMap<>();
    static long next = 1;

    /** seatAnswer's type, as C calls it: int32_t (int32_t). */
    public abstract static class AnswerFn extends Function {
        public abstract int answer(int n);
    }

    /** Java's runtime is up when main returns; the host's calls come after it, through seatAnswer's address. */
    public static void main(String[] args) {
        register(Function.get(AnswerFn.class, SisterSeat.class, "seatAnswer"));
    }

    @Import(name = "vs_seat_register")
    @Include(value = "vsbridge.h", isSystem = false)
    private static native void register(AnswerFn f);

    @Import(name = "vs_seat_req")
    @Include(value = "vsbridge.h", isSystem = false)
    private static native void request(Address into, int n);

    @Import(name = "vs_seat_put")
    @Include(value = "vsbridge.h", isSystem = false)
    private static native void put(Address from, int n);

    private static String served;

    /** The host's call (vs_seat_answer, c/vsbridge.h): the request's n bytes are in the C request buffer; the answer's
     *  byte count, its bytes in the C answer buffer. */
    public static int seatAnswer(int n) {
        byte[] b = new byte[n];
        request(Address.ofData(b), n);
        String req = new String(b, StandardCharsets.UTF_8);
        served = null;
        EventQueue.reopen();                                  // main's end stopped the queue (Fiber.start)
        Fiber.start(() -> served = answer(req), true);        // a daemon fiber: its end stops nothing
        while (served == null && EventQueue.turn()) {
            // a served class parked the fiber: the queue's events resume it
        }
        String a = served != null ? served
                : "!\tjava.lang.IllegalStateException\t" + escape("seat: the call is parked and nothing queued can resume it");
        byte[] o = a.getBytes(StandardCharsets.UTF_8);
        put(Address.ofData(o), o.length);
        return o.length;
    }

    static String answer(String req) {
        try {
            List<String> f = split(req);
            String op = f.get(0);
            Object r;
            switch (op) {
                case "N":
                    r = SeatDispatch.construct(f.get(1), args(f, 2));
                    break;
                case "S":
                    r = SeatDispatch.invokeStatic(f.get(1), f.get(2), args(f, 3));
                    break;
                case "G":
                    r = SeatDispatch.getStatic(f.get(1), f.get(2));
                    break;
                case "M": {
                    Object o = handle(f.get(1));
                    r = SeatDispatch.invoke(o, f.get(2), args(f, 3));
                    break;
                }
                case "R":
                    handles.remove(Long.parseLong(f.get(1).substring(1)));
                    r = VOID;
                    break;
                default:
                    throw new IllegalArgumentException("seat: unknown request " + op);
            }
            return "=\t" + encode(r);
        } catch (Throwable t) {
            return "!\t" + t.getClass().getName() + "\t" + escape(String.valueOf(t.getMessage()));
        }
    }

    static List<String> split(String s) {
        List<String> f = new ArrayList<>();
        int from = 0;
        while (true) {
            int i = s.indexOf('\t', from);
            if (i < 0) {
                f.add(s.substring(from));
                return f;
            }
            f.add(s.substring(from, i));
            from = i + 1;
        }
    }

    static Object[] args(List<String> f, int from) {
        Object[] a = new Object[Math.max(0, f.size() - from)];
        for (int i = 0; i < a.length; i++) {
            a[i] = decode(f.get(from + i));
        }
        return a;
    }

    static Object handle(String tok) {
        long id = Long.parseLong(tok.substring(1));
        if (!handles.containsKey(id)) {
            throw new IllegalStateException("seat: no handle " + id + " (released?)");
        }
        return handles.get(id);
    }

    static Object decode(String t) {
        if (t.equals("_")) {
            return null;
        }
        char k = t.charAt(0);
        switch (k) {
            case 'T':
                return Boolean.TRUE;
            case 'F':
                return Boolean.FALSE;
            case 'l':
                return Long.parseLong(t.substring(1));
            case 'd':
                return Double.parseDouble(t.substring(1));
            case 's':
                return unescape(t.substring(1));
            case 'h':
                return handle(t);
            default:
                throw new IllegalArgumentException("seat: bad value token " + t);
        }
    }

    static String encode(Object v) {
        if (v == VOID || v == null) {
            return "_";
        }
        if (v instanceof Boolean) {
            return ((Boolean) v) ? "T" : "F";
        }
        if (v instanceof Long || v instanceof Integer || v instanceof Short || v instanceof Byte) {
            return "l" + ((Number) v).longValue();
        }
        if (v instanceof Double || v instanceof Float) {
            return "d" + ((Number) v).doubleValue();
        }
        if (v instanceof String || v instanceof Character) {
            return "s" + escape(v.toString());
        }
        long id = next++;
        handles.put(id, v);
        return "h" + id + ":" + SeatDispatch.served(v);
    }

    static String escape(String s) {
        StringBuilder b = new StringBuilder(s.length());
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '\\': b.append("\\\\"); break;
                case '\t': b.append("\\t"); break;
                case '\n': b.append("\\n"); break;
                case '\r': b.append("\\r"); break;
                default: b.append(c);
            }
        }
        return b.toString();
    }

    static String unescape(String s) {
        StringBuilder b = new StringBuilder(s.length());
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\\' && i + 1 < s.length()) {
                char d = s.charAt(++i);
                b.append(d == 't' ? '\t' : d == 'n' ? '\n' : d == 'r' ? '\r' : d);
            } else {
                b.append(c);
            }
        }
        return b.toString();
    }

    // the generated dispatch's helpers

    public static boolean isChar(Object x) {
        return x instanceof Character || x instanceof String && ((String) x).length() == 1;
    }

    public static char toChar(Object x) {
        return x instanceof Character ? (Character) x : ((String) x).charAt(0);
    }

    public static Object box(Object x) {
        return x;
    }

    public static RuntimeException noMatch(String what, Object[] a) {
        StringBuilder b = new StringBuilder("seat: no overload of " + what + " takes (");
        for (int i = 0; i < a.length; i++) {
            b.append(i > 0 ? ", " : "").append(a[i] == null ? "null" : a[i].getClass().getName());
        }
        return new IllegalArgumentException(b.append(")").toString());
    }

    public static RuntimeException notServed(String what) {
        return new UnsupportedOperationException("seat: " + what + " is not served by this seat (its class list)");
    }
}
