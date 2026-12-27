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
 *   K = <value> | K ! <id> <class> <message> | K ?   the program's answer to a callback: a value, what it threw, no such method
 * Answers: `= <value> <write>…`, `! <class> <message> <handle or _> <superclasses, comma-separated>`, `^ <id>` (what a
 * callback threw came out again: the program's own object), or `? <object> <method> <n> <arg>…`, a callback: Java called a
 * VS function (its method is empty) or an object's method; the program answers with K and is answered again.
 * A <write> is `W <argument's index> <array>`: an array argument whose elements the call changed.
 *
 * A value is one field, or a head and its elements:
 *   _ T F l<long> d<double> s<string> c<char> n<integer> N<decimal>   (tab, newline, return, backslash escaped)
 *   B<base64>          a byte[]
 *   a<kind><n> …       an array of n values: Z C S I J F D, or L (objects)
 *   v<n> … e<n> … m<n> …   a list, a set, a map (n keys and values);  y <key> <value>   a map entry
 *   k<name>            a keyword;  D<ms> a java.util.Date;  U<uuid>;  P<path> a java.io.File;  C<name> a class
 *   h<id>              an object of the seat's (`h<id>:<its class>` in an answer), kept until released: the same object, the
 *                      same id
 *   f<id> o<id>        a VS function, any other VS value: the program's own table holds it, Java holds a VsRef
 *
 * Which classes the seat serves is the build's choice: SeatDispatch is generated from a class list on the JVM, by
 * reflection (driver/sister/GenSeat), since TeaVM's AOT output has no reflection to dispatch with at run time.
 */
public final class SisterSeat {
    public static final Object VOID = new Object();
    static final Map<Long, Object> handles = new HashMap<>();
    static final java.util.IdentityHashMap<Object, Long> ids = new java.util.IdentityHashMap<>();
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

    /** A request being answered: its answer, once it has one. */
    static final class Call {
        String answer;
    }

    /** A callback: what Java asked of the program, and the program's answer. */
    static final class Back {
        final String ask;
        List<String> reply;

        Back(String ask) {
            this.ask = ask;
        }
    }

    // the requests in hand, the innermost last: a callback's own calls of the seat answer before the call it is for
    private static final ArrayList<Call> calls = new ArrayList<>();
    private static final ArrayList<Back> asked = new ArrayList<>();      // given to the program, innermost last
    private static final java.util.ArrayDeque<Back> waiting = new java.util.ArrayDeque<>();

    /** The host's call (vs_seat_answer, c/vsbridge.h): the request's n bytes are in the C request buffer; the answer's
     *  byte count, its bytes in the C answer buffer. */
    public static int seatAnswer(int n) {
        byte[] b = new byte[n];
        request(Address.ofData(b), n);
        byte[] o = exchange(new String(b, StandardCharsets.UTF_8)).getBytes(StandardCharsets.UTF_8);
        put(Address.ofData(o), o.length);
        return o.length;
    }

    /** One message of the program's and what it is answered: a call runs on a fiber until it has answered or a callback
     *  waits for the program. */
    static String exchange(String req) {
        EventQueue.reopen();                                  // main's end stopped the queue (Fiber.start)
        if (req.startsWith("K\t")) {
            Back k = asked.remove(asked.size() - 1);
            synchronized (k) {
                k.reply = split(req);
                k.notifyAll();
            }
        } else {
            Call c = new Call();
            calls.add(c);
            Fiber.start(() -> c.answer = answer(req), true);  // a daemon fiber: its end stops nothing
        }
        Call c = calls.get(calls.size() - 1);
        while (c.answer == null && waiting.isEmpty() && EventQueue.turn()) {
            // a served class parked the fiber: the queue's events resume it
        }
        if (c.answer == null && !waiting.isEmpty()) {
            Back k = waiting.poll();
            asked.add(k);
            return k.ask;
        }
        calls.remove(calls.size() - 1);
        return c.answer != null ? c.answer
                : "!\tjava.lang.IllegalStateException\ts" + escape("seat: the call is parked and nothing queued can resume it")
                        + "\t_\t";
    }

    static String answer(String req) {
        try {
            return done(split(req));
        } catch (VsThrown t) {
            return "^\t" + t.id;
        } catch (Throwable t) {
            Throwable c = t;
            while (c != null) {                               // a wrapper around what a callback threw
                if (c instanceof VsThrown) {
                    return "^\t" + ((VsThrown) c).id;
                }
                c = t instanceof java.util.concurrent.ExecutionException ? c.getCause() : null;
            }
            StringBuilder s = new StringBuilder();
            for (Class<?> k = t.getClass().getSuperclass(); k != null; k = k.getSuperclass()) {
                s.append(s.length() > 0 ? "," : "").append(k.getName());
            }
            String m = t.getMessage();
            return "!\t" + t.getClass().getName() + "\t" + (m == null ? "_" : "s" + escape(m)) + "\t" + "h" + idOf(t) + "\t" + s;
        }
    }

    // apart from answer's try: TeaVM's C sets a jump buffer again after every call that can park a fiber, 254 of them with
    // this body inside the try. MEASURED before (2026-12-25): answer was 2.9 MB of a 9.9 MB seat
    static String done(List<String> f) throws Throwable {
        Object[] a = null;
        Object[] was = null;
        String op = f.get(0);
        Object r;
        switch (op) {
            case "N":
                a = args(f, 2);
                was = arrays(a);
                r = SeatDispatch.construct(f.get(1), a);
                break;
            case "S":
                a = args(f, 3);
                was = arrays(a);
                r = SeatDispatch.invokeStatic(f.get(1), f.get(2), a);
                break;
            case "G":
                r = SeatDispatch.getStatic(f.get(1), f.get(2));
                break;
            case "M": {
                Object o = handle(f.get(1));
                a = args(f, 3);
                was = arrays(a);
                r = SeatDispatch.invoke(o, f.get(2), a);
                break;
            }
            case "Q":                                     // the types a handle's class is known by
                r = new Elements(SeatDispatch.served(handle(f.get(1))));
                break;
            case "I":
                r = items(handle(f.get(1)));
                break;
            case "T": {                                   // the next of an iterator's, CHUNK at most
                Object o = handle(f.get(1));
                ArrayList<Object> xs = new ArrayList<>();
                while (xs.size() < CHUNK && ((java.util.Iterator<?>) o).hasNext()) {
                    xs.add(((java.util.Iterator<?>) o).next());
                }
                r = new Elements(xs);
                break;
            }
            case "R": {
                Object o = handles.remove(Long.parseLong(f.get(1).substring(1)));
                if (o != null) {
                    ids.remove(o);
                }
                r = VOID;
                break;
            }
            default:
                throw new IllegalArgumentException("seat: unknown request " + op);
        }
        StringBuilder b = new StringBuilder("=\t");
        encode(r, b);
        writes(a, was, b);
        return b.toString();
    }

    static final int CHUNK = 32;

    /** What Clojure's seq reads of an object: a map's entries, a collection's elements, any other Iterable's iterator (it
     *  may have no end), or null: it is none. */
    static Object items(Object o) {
        if (o instanceof Map) {
            ArrayList<Object> xs = new ArrayList<>();
            for (Map.Entry<?, ?> e : ((Map<?, ?>) o).entrySet()) {
                xs.add(new Entry(e.getKey(), e.getValue()));
            }
            return new Elements(xs);
        }
        if (o instanceof java.util.Collection) {
            return new Elements(new ArrayList<Object>((java.util.Collection<?>) o));
        }
        return o instanceof Iterable ? new Items(((Iterable<?>) o).iterator()) : null;
    }

    /** A list of the seat's own answer: a VS vector, though the program serves java.util.ArrayList. */
    static final class Elements {
        final ArrayList<Object> xs;

        Elements(ArrayList<Object> xs) {
            this.xs = xs;
        }
    }

    /** A VS map entry in Java, as Clojure's is there: a list of two and a Map.Entry. */
    static final class Entry extends java.util.AbstractList<Object> implements Map.Entry<Object, Object> {
        final Object key;
        final Object value;

        Entry(Object key, Object value) {
            this.key = key;
            this.value = value;
        }

        @Override
        public Object get(int i) {
            if (i < 0 || i > 1) {
                throw new IndexOutOfBoundsException();
            }
            return i == 0 ? key : value;
        }

        @Override
        public int size() {
            return 2;
        }

        @Override
        public Object getKey() {
            return key;
        }

        @Override
        public Object getValue() {
            return value;
        }

        @Override
        public Object setValue(Object v) {
            throw new UnsupportedOperationException();
        }
    }

    /** An iterator the seat made for `I`: an object of the seat's own, whatever class the library's is. */
    static final class Items implements java.util.Iterator<Object> {
        final java.util.Iterator<?> it;

        Items(java.util.Iterator<?> it) {
            this.it = it;
        }

        @Override
        public boolean hasNext() {
            return it.hasNext();
        }

        @Override
        public Object next() {
            return it.next();
        }
    }

    // the array arguments' elements before a call, and the ones it changed after

    static Object[] arrays(Object[] a) {
        Object[] was = null;
        for (int i = 0; i < a.length; i++) {
            if (isArray(a[i])) {
                if (was == null) {
                    was = new Object[a.length];
                }
                was[i] = copyOf(a[i]);
            }
        }
        return was;
    }

    static void writes(Object[] a, Object[] was, StringBuilder b) {
        for (int i = 0; was != null && i < a.length; i++) {
            if (was[i] != null && !sameElements(a[i], was[i])) {
                b.append("\tW\t").append(i).append('\t');
                encode(a[i], b);
            }
        }
    }

    static boolean isArray(Object x) {
        return x instanceof byte[] || x instanceof Object[] || x instanceof int[] || x instanceof long[] || x instanceof char[]
                || x instanceof double[] || x instanceof float[] || x instanceof short[] || x instanceof boolean[];
    }

    static Object copyOf(Object x) {
        if (x instanceof byte[]) return ((byte[]) x).clone();
        if (x instanceof Object[]) return ((Object[]) x).clone();
        if (x instanceof int[]) return ((int[]) x).clone();
        if (x instanceof long[]) return ((long[]) x).clone();
        if (x instanceof char[]) return ((char[]) x).clone();
        if (x instanceof double[]) return ((double[]) x).clone();
        if (x instanceof float[]) return ((float[]) x).clone();
        if (x instanceof short[]) return ((short[]) x).clone();
        return ((boolean[]) x).clone();
    }

    static boolean sameElements(Object x, Object y) {
        if (x instanceof byte[]) return java.util.Arrays.equals((byte[]) x, (byte[]) y);
        if (x instanceof Object[]) {
            Object[] p = (Object[]) x;
            Object[] q = (Object[]) y;
            for (int i = 0; i < p.length; i++) {
                if (p[i] != q[i]) return false;
            }
            return true;
        }
        if (x instanceof int[]) return java.util.Arrays.equals((int[]) x, (int[]) y);
        if (x instanceof long[]) return java.util.Arrays.equals((long[]) x, (long[]) y);
        if (x instanceof char[]) return java.util.Arrays.equals((char[]) x, (char[]) y);
        if (x instanceof double[]) return java.util.Arrays.equals((double[]) x, (double[]) y);
        if (x instanceof float[]) return java.util.Arrays.equals((float[]) x, (float[]) y);
        if (x instanceof short[]) return java.util.Arrays.equals((short[]) x, (short[]) y);
        return java.util.Arrays.equals((boolean[]) x, (boolean[]) y);
    }

    // callbacks

    /** What a callback threw, an object of the program's own table. */
    public static final class VsThrown extends RuntimeException {
        final long id;
        final String name;

        VsThrown(long id, String name, String message) {
            super(message);
            this.id = id;
            this.name = name;
        }
    }

    /** A VS value Java holds: a function, or any object that does not cross by value. */
    public static class VsRef {
        final long id;
        final boolean fn;

        VsRef(long id, boolean fn) {
            this.id = id;
            this.fn = fn;
        }

        @Override
        public boolean equals(Object o) {
            VsRef r = ref(o);
            return r != null && (r.id == id || Boolean.TRUE.equals(ask(this, "equals", new Object[] {r})));
        }

        @Override
        public int hashCode() {
            Object h = ask(this, "hashCode", new Object[0]);
            return h instanceof Long ? (int) ((Long) h).longValue() : (int) id;
        }

        @Override
        public String toString() {
            return String.valueOf(ask(this, "toString", new Object[0]));
        }
    }

    /** A generated implementation of an interface over a VS value (SeatProxies). */
    public interface Proxy {
        VsRef seatRef();
    }

    static VsRef ref(Object o) {
        return o instanceof VsRef ? (VsRef) o : o instanceof Proxy ? ((Proxy) o).seatRef() : null;
    }

    public static final Object NO_METHOD = new Object();

    /** Calls the program: `method` of the VS value (empty: the function itself), on the fiber the program's call runs on. */
    public static Object ask(VsRef o, String method, Object[] a) {
        StringBuilder b = new StringBuilder("?\t").append(o.fn ? 'f' : 'o').append(o.id).append('\t').append(escape(method))
                .append('\t').append(a.length);
        for (Object x : a) {
            b.append('\t');
            encode(x, b);
        }
        Back k = new Back(b.toString());
        synchronized (k) {
            waiting.add(k);
            while (k.reply == null) {
                try {
                    k.wait();
                } catch (InterruptedException e) {
                    Thread.currentThread().interrupt();
                }
            }
        }
        List<String> r = k.reply;
        String how = r.get(1);
        if (how.equals("=")) {
            return decode(new Fields(r, 2));
        }
        if (how.equals("!")) {
            throw new VsThrown(Long.parseLong(r.get(2)), unescape(r.get(3)), unescape(r.get(4)));
        }
        return NO_METHOD;
    }

    public static RuntimeException noAnswer(String type, String method, Object x) {
        return x == NO_METHOD ? new UnsupportedOperationException("the VS object has no method " + method + " (" + type + ")")
                : new ClassCastException("the VS answer to " + type + "." + method + " is "
                        + (x == null ? "null" : "a " + x.getClass().getName()) + ", not its type");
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

    /** A message's fields, read in order. */
    static final class Fields {
        final List<String> f;
        int at;

        Fields(List<String> f, int at) {
            this.f = f;
            this.at = at;
        }

        String next() {
            return f.get(at++);
        }
    }

    static Object[] args(List<String> f, int from) {
        Fields in = new Fields(f, from);
        List<Object> a = new ArrayList<>();
        while (in.at < f.size()) {
            a.add(decode(in));
        }
        return a.toArray();
    }

    static Object handle(String tok) {
        long id = Long.parseLong(tok.substring(1));
        if (!handles.containsKey(id)) {
            throw new IllegalStateException("seat: no handle " + id + " (released?)");
        }
        return handles.get(id);
    }

    static long idOf(Object v) {
        Long id = ids.get(v);
        if (id == null) {
            id = next++;
            handles.put(id, v);
            ids.put(v, id);
        }
        return id;
    }

    static Object decode(Fields in) {
        String t = in.next();
        char k = t.charAt(0);
        String v = t.substring(1);
        switch (k) {
            case '_':
                return null;
            case 'T':
                return Boolean.TRUE;
            case 'F':
                return Boolean.FALSE;
            case 'l':
                return Long.parseLong(v);
            case 'd':
                return Double.parseDouble(v);
            case 's':
                return unescape(v);
            case 'c':
                return unescape(v).charAt(0);
            case 'n':
                return new java.math.BigInteger(v);
            case 'N':
                return new java.math.BigDecimal(v);
            case 'B':
                return java.util.Base64.getDecoder().decode(v);
            case 'k':
                return new Keyword(unescape(v));
            case 'D':
                return new java.util.Date(Long.parseLong(v));
            case 'U':
                return java.util.UUID.fromString(v);
            case 'P':
                return new java.io.File(unescape(v));
            case 'C':
                return SeatDispatch.classNamed(unescape(v));
            case 'h':
                return handle(t);
            case 'f':
                return new VsRef(Long.parseLong(v), true);
            case 'o':
                return new VsRef(Long.parseLong(v), false);
            case 'v': {
                int n = Integer.parseInt(v);
                List<Object> l = new ArrayList<>(n);
                for (int i = 0; i < n; i++) {
                    l.add(decode(in));
                }
                return l;
            }
            case 'y': {
                Object key = decode(in);
                return new Entry(key, decode(in));
            }
            case 'e': {
                java.util.Set<Object> l = new java.util.LinkedHashSet<>();
                for (int n = Integer.parseInt(v); n > 0; n--) {
                    l.add(decode(in));
                }
                return l;
            }
            case 'm': {
                Map<Object, Object> m = new java.util.LinkedHashMap<>();
                for (int n = Integer.parseInt(v); n > 0; n--) {
                    Object key = decode(in);
                    m.put(key, decode(in));
                }
                return m;
            }
            case 'a':
                return array(v.charAt(0), Integer.parseInt(v.substring(1)), in);
            default:
                throw new IllegalArgumentException("seat: bad value token " + t);
        }
    }

    static Object array(char k, int n, Fields in) {
        Object[] x = new Object[n];
        for (int i = 0; i < n; i++) {
            x[i] = decode(in);
        }
        switch (k) {
            case 'Z': {
                boolean[] a = new boolean[n];
                for (int i = 0; i < n; i++) a[i] = (Boolean) x[i];
                return a;
            }
            case 'C': {
                char[] a = new char[n];
                for (int i = 0; i < n; i++) a[i] = toChar(x[i]);
                return a;
            }
            case 'S': {
                short[] a = new short[n];
                for (int i = 0; i < n; i++) a[i] = ((Number) x[i]).shortValue();
                return a;
            }
            case 'I': {
                int[] a = new int[n];
                for (int i = 0; i < n; i++) a[i] = ((Number) x[i]).intValue();
                return a;
            }
            case 'J': {
                long[] a = new long[n];
                for (int i = 0; i < n; i++) a[i] = ((Number) x[i]).longValue();
                return a;
            }
            case 'F': {
                float[] a = new float[n];
                for (int i = 0; i < n; i++) a[i] = ((Number) x[i]).floatValue();
                return a;
            }
            case 'D': {
                double[] a = new double[n];
                for (int i = 0; i < n; i++) a[i] = ((Number) x[i]).doubleValue();
                return a;
            }
            default:
                return x;
        }
    }

    static void each(StringBuilder b, Object... xs) {
        for (Object x : xs) {
            b.append('\t');
            encode(x, b);
        }
    }

    static void encode(Object v, StringBuilder b) {
        if (v == VOID || v == null) {
            b.append('_');
        } else if (v instanceof Boolean) {
            b.append(((Boolean) v) ? 'T' : 'F');
        } else if (v instanceof Long || v instanceof Integer || v instanceof Short || v instanceof Byte) {
            b.append('l').append(((Number) v).longValue());
        } else if (v instanceof Double || v instanceof Float) {
            b.append('d').append(((Number) v).doubleValue());
        } else if (v instanceof String) {
            b.append('s').append(escape((String) v));
        } else if (v instanceof Character) {
            b.append('c').append(escape(v.toString()));
        } else if (v instanceof VsRef || v instanceof Proxy) {
            VsRef r = ref(v);
            b.append(r.fn ? 'f' : 'o').append(r.id);
        } else if (v instanceof Keyword) {
            b.append('k').append(escape(((Keyword) v).name));
        } else if (v instanceof Class) {
            b.append('C').append(escape(((Class<?>) v).getName()));
        } else if (v instanceof java.math.BigInteger) {
            b.append('n').append(v);
        } else if (v instanceof java.math.BigDecimal) {
            b.append('N').append(v);
        } else if (v instanceof byte[]) {
            b.append('B').append(java.util.Base64.getEncoder().encodeToString((byte[]) v));
        } else if (isArray(v)) {
            encodeArray(v, b);
        } else if (v.getClass() == java.util.Date.class) {
            b.append('D').append(((java.util.Date) v).getTime());
        } else if (v instanceof java.util.UUID) {
            b.append('U').append(v);
        } else if (v.getClass() == java.io.File.class) {
            b.append('P').append(escape(((java.io.File) v).getPath()));
        } else if (v instanceof Entry) {
            b.append('y');
            each(b, ((Entry) v).key, ((Entry) v).value);
        } else if (v instanceof Elements) {
            b.append('v').append(((Elements) v).xs.size());
            for (Object x : ((Elements) v).xs) {
                each(b, x);
            }
        } else if (SeatDispatch.byValue(v)) {
            if (v instanceof Map) {
                Map<?, ?> m = (Map<?, ?>) v;
                b.append('m').append(m.size());
                for (Map.Entry<?, ?> e : m.entrySet()) {
                    each(b, e.getKey(), e.getValue());
                }
            } else if (v instanceof Map.Entry) {
                b.append('y');
                each(b, ((Map.Entry<?, ?>) v).getKey(), ((Map.Entry<?, ?>) v).getValue());
            } else {
                b.append(v instanceof java.util.Set ? 'e' : 'v').append(((java.util.Collection<?>) v).size());
                for (Object x : (java.util.Collection<?>) v) {
                    each(b, x);
                }
            }
        } else {
            b.append('h').append(idOf(v)).append(':').append(SeatDispatch.classOf(v));
        }
    }

    static void encodeArray(Object v, StringBuilder b) {
        if (v instanceof int[]) {
            int[] a = (int[]) v;
            b.append("aI").append(a.length);
            for (int x : a) b.append("\tl").append(x);
        } else if (v instanceof long[]) {
            long[] a = (long[]) v;
            b.append("aJ").append(a.length);
            for (long x : a) b.append("\tl").append(x);
        } else if (v instanceof short[]) {
            short[] a = (short[]) v;
            b.append("aS").append(a.length);
            for (short x : a) b.append("\tl").append(x);
        } else if (v instanceof double[]) {
            double[] a = (double[]) v;
            b.append("aD").append(a.length);
            for (double x : a) b.append("\td").append(x);
        } else if (v instanceof float[]) {
            float[] a = (float[]) v;
            b.append("aF").append(a.length);
            for (float x : a) b.append("\td").append((double) x);
        } else if (v instanceof boolean[]) {
            boolean[] a = (boolean[]) v;
            b.append("aZ").append(a.length);
            for (boolean x : a) b.append(x ? "\tT" : "\tF");
        } else if (v instanceof char[]) {
            char[] a = (char[]) v;
            b.append("aC").append(a.length);
            for (char x : a) b.append("\tc").append(escape(String.valueOf(x)));
        } else {
            Object[] a = (Object[]) v;
            b.append("aL").append(a.length);
            each(b, a);
        }
    }

    /** A Clojure keyword as Java holds one: its name with its namespace, equal by it. */
    public static final class Keyword implements Comparable<Keyword> {
        final String name;

        Keyword(String name) {
            this.name = name;
        }

        @Override
        public boolean equals(Object o) {
            return o instanceof Keyword && ((Keyword) o).name.equals(name);
        }

        @Override
        public int hashCode() {
            return name.hashCode() + 0x9e3779b9;
        }

        @Override
        public int compareTo(Keyword o) {
            return name.compareTo(o.name);
        }

        @Override
        public String toString() {
            return ":" + name;
        }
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

    /** The elements of a VS array or vector given where Java takes an array of objects; null when x is neither. */
    public static Object[] elements(Object x) {
        return x instanceof Object[] ? (Object[]) x : x instanceof List ? ((List<?>) x).toArray() : null;
    }

    public interface Test {
        boolean accepts(Object x);
    }

    public static boolean all(Object x, Test t) {
        Object[] a = elements(x);
        if (a == null) {
            return false;
        }
        for (Object e : a) {
            if (e != null && !t.accepts(e)) {
                return false;
            }
        }
        return true;
    }

    public static <T> T[] fill(Object x, T[] into) {
        System.arraycopy(elements(x), 0, into, 0, into.length);
        return into;
    }

    public static int size(Object x) {
        return elements(x).length;
    }

    public static boolean isSmall(Object x, long low, long high) {
        return x instanceof Long && (Long) x >= low && (Long) x <= high;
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
