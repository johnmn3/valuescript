package org.teavm.classlib.java.lang;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.teavm.interop.Address;
import org.teavm.interop.Async;
import org.teavm.interop.AsyncCallback;
import org.teavm.interop.Import;
import org.teavm.interop.c.Include;
import org.teavm.runtime.EventQueue;

/**
 * The TeaVM sister's client of the vs.host bridge (valuescript src/vs/host.vs is the wire; src/engine/sister-c). A Java
 * call that needs the host — a socket, a timer the host keeps — is one frame on fd 1, [rid family verb arg …], and its
 * answer one JSON line on fd 0. The calling fiber parks until the answer; the others run. While any fiber is parked
 * here, the event queue's idle wait is this class's (EventQueue.idleWaiter): it polls fd 0 until the next timer is
 * due and offers each answered fiber's resume as an event, so timers and answers interleave in one loop.
 */
public final class TVsBridge {
    /** an answer that is a failure: the host's "error" text */
    public static final class Failure {
        public final String why;

        Failure(String why) {
            this.why = why;
        }
    }

    /** what a timed wait gives when its time ran out first */
    public static final Object TIMED_OUT = new Object();

    private static final class Parked {
        final TThread thread;
        final AsyncCallback<Object> callback;
        int timer = -1;

        Parked(TThread thread, AsyncCallback<Object> callback) {
            this.thread = thread;
            this.callback = callback;
        }
    }

    private static int nextRid = 1;
    private static final Map<Integer, Parked> parked = new HashMap<>();
    private static final Map<Integer, Object> early = new HashMap<>();
    // a rid an awaitAny watches -> its group: {the local rid its fiber parks on, the rids it watches}
    private static final Map<Integer, int[]> watch = new HashMap<>();
    private static final StringBuilder line = new StringBuilder();
    private static final byte[] chunk = new byte[65536];
    private static boolean installed;
    private static boolean hostGone;

    private TVsBridge() {
    }

    @Import(name = "vs_bridge_send")
    @Include(value = "vsbridge.h", isSystem = false)
    private static native int send(Address buf, int len);

    @Import(name = "vs_bridge_poll")
    @Include(value = "vsbridge.h", isSystem = false)
    private static native int poll(long timeoutMillis);

    @Import(name = "vs_bridge_read")
    @Include(value = "vsbridge.h", isSystem = false)
    private static native int read(Address buf, int max);

    private static java.util.Set<String> served;

    /** does the host serve op family f? (VS_HOST_OPS, comma separated, read once) */
    public static boolean serves(String f) {
        if (served == null) {
            served = new java.util.HashSet<>();
            String v = System.getenv("VS_HOST_OPS");
            if (v != null) {
                for (String s : v.split(",")) {
                    served.add(s.trim());
                }
            }
        }
        return served.contains(f);
    }

    private static void install() {
        if (installed) {
            return;
        }
        installed = true;
        EventQueue.idleWaiter = new EventQueue.IdleWaiter() {
            @Override
            public boolean busy() {
                return !parked.isEmpty();
            }

            @Override
            public void waitUntil(long time) {
                idle(time);
            }
        };
    }

    /** sends [rid family verb args…]; -> rid, whose answer request() or await() takes */
    public static int request(String family, String verb, Object... args) {
        install();
        int rid = nextRid++;
        if (!serves(family)) {
            // the runtime half of the capability mapping (vs.host require-family!): a family the host was not
            // granted (VS_HOST_OPS) is refused here, loudly, before any frame is written
            early.put(rid, new Failure("no host serves op family :" + family + " (VS_HOST_OPS="
                    + System.getenv("VS_HOST_OPS") + ")"));
            return rid;
        }
        StringBuilder sb = new StringBuilder();
        sb.append("\u001b_vshost [").append(rid).append(',');
        writeJson(sb, family);
        sb.append(',');
        writeJson(sb, verb);
        for (Object a : args) {
            sb.append(',');
            writeJson(sb, a);
        }
        sb.append("]\u001b\\");
        byte[] b = sb.toString().getBytes(StandardCharsets.UTF_8);
        if (send(Address.ofData(b), b.length) != 0) {
            early.put(rid, new Failure("the host bridge's fd 1 refused the frame"));
        }
        return rid;
    }

    /** the answer to rid: the value, or a Failure */
    public static Object await(int rid) {
        Object v = early.remove(rid);
        return v != null ? v : await(rid, 0L);
    }

    /** as await, giving TIMED_OUT when timeoutMillis (> 0) passes first; the answer, when it comes, is kept for rid */
    public static Object awaitTimed(int rid, long timeoutMillis) {
        Object v = early.remove(rid);
        return v != null ? v : await(rid, timeoutMillis);
    }

    @Async
    private static native Object await(int rid, long timeoutMillis);

    private static void await(int rid, long timeoutMillis, AsyncCallback<Object> callback) {
        if (hostGone) {
            callback.complete(new Failure("the host bridge's fd 0 is closed"));
            return;
        }
        Parked p = new Parked(TThread.currentThread(), callback);
        parked.put(rid, p);
        if (timeoutMillis > 0) {
            p.timer = EventQueue.offer(() -> {
                if (parked.get(rid) == p) {
                    parked.remove(rid);
                    TThread.setCurrentThread(p.thread);
                    p.callback.complete(TIMED_OUT);
                }
            }, System.currentTimeMillis() + timeoutMillis);
        }
    }

    // ── many requests at once (java.nio.channels' Selector) ──

    /** has rid an answer no await took yet? */
    public static boolean answered(int rid) {
        return early.containsKey(rid);
    }

    /** takes rid's waiting answer: the value, a Failure, or null when none came yet */
    public static Object take(int rid) {
        return early.remove(rid);
    }

    /** a rid no frame carries, answered only by post: a selector's wakeup */
    public static int localRid() {
        install();
        return nextRid++;
    }

    /** answers rid here, as the host would: its waiter resumes, or the answer waits for take */
    public static void post(int rid, Object v) {
        answer(rid, v);
    }

    /**
     * Parks the calling fiber until one of rids has an answer or timeoutMillis passes (0: no limit; < 0: does not
     * park). The answers stay waiting for take. -> true when one has an answer. The fiber parks on one local rid
     * through await, the path every socket wait takes: each watched rid names its group {the parked rid, the watched rids},
     * and answer() drops the group and wakes the waiter. No local but the park's own lives across the park (the C
     * target's coroutine split merged an int loop variable there with an object one: Selector.c failed to compile).
     */
    public static boolean awaitAny(int[] rids, long timeoutMillis) {
        if (anyAnswered(rids)) {
            return true;
        }
        if (timeoutMillis < 0 || rids.length == 0 && timeoutMillis == 0) {
            return false;
        }
        return (timeoutMillis > 0 ? awaitTimed(watchGroup(rids), timeoutMillis) : await(watchGroup(rids))) != TIMED_OUT;
    }

    private static boolean anyAnswered(int[] rids) {
        for (int r : rids) {
            if (early.containsKey(r)) {
                return true;
            }
        }
        return false;
    }

    /** a local rid, watched by each of rids; -> it */
    private static int watchGroup(int[] rids) {
        int[] g = new int[rids.length + 1];
        g[0] = localRid();
        for (int i = 0; i < rids.length; i++) {
            g[i + 1] = rids[i];
            watch.put(rids[i], g);
        }
        return g[0];
    }

    /** rid has its answer: the group watching it is dropped, and its waiter, while parked, wakes */
    private static void wake(int rid) {
        int[] g = watch.remove(rid);
        if (g == null) {
            return;
        }
        for (int i = 1; i < g.length; i++) {
            if (watch.get(g[i]) == g) {
                watch.remove(g[i]);
            }
        }
        if (parked.containsKey(g[0])) {
            answer(g[0], Boolean.TRUE);
        }
    }


    /** request, then await: the value, or throws the host's failure as an IOException */
    public static Object call(String family, String verb, Object... args) throws java.io.IOException {
        Object v = await(request(family, verb, args));
        if (v instanceof Failure) {
            throw new java.io.IOException(family + " " + verb + ": " + ((Failure) v).why);
        }
        return v;
    }

    // ── the idle wait ──

    private static void idle(long time) {
        long timeout = time == Long.MAX_VALUE ? -1 : Math.max(0, time - System.currentTimeMillis());
        if (poll(timeout) == 0) {
            return;
        }
        int n = read(Address.ofData(chunk), chunk.length);
        if (n <= 0) {
            hostGone = true;
            List<Integer> rids = new ArrayList<>(parked.keySet());
            for (Integer rid : rids) {
                answer(rid, new Failure("the host bridge's fd 0 is closed"));
            }
            return;
        }
        String s = new String(chunk, 0, n, StandardCharsets.UTF_8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            if (c == '\n') {
                dispatch(line.toString());
                line.setLength(0);
            } else {
                line.append(c);
            }
        }
    }

    private static void dispatch(String text) {
        if (text.isEmpty()) {
            return;
        }
        Object m = new Json(text).value();
        if (!(m instanceof Map)) {
            return;
        }
        Map<?, ?> msg = (Map<?, ?>) m;
        if (!"ans".equals(msg.get("t")) || !(msg.get("r") instanceof Number)) {
            return;
        }
        int rid = ((Number) msg.get("r")).intValue();
        Object v = msg.containsKey("error") ? new Failure(String.valueOf(msg.get("error"))) : msg.get("v");
        answer(rid, v);
    }

    private static void answer(int rid, Object v) {
        Parked p = parked.remove(rid);
        if (p == null) {
            early.put(rid, v);
            wake(rid);
            return;
        }
        if (p.timer >= 0) {
            EventQueue.kill(p.timer);
        }
        EventQueue.offer(() -> {
            TThread.setCurrentThread(p.thread);
            p.callback.complete(v);
        });
    }

    // ── JSON ──

    static void writeJson(StringBuilder sb, Object v) {
        if (v == null) {
            sb.append("null");
        } else if (v instanceof String) {
            String s = (String) v;
            sb.append('"');
            for (int i = 0; i < s.length(); i++) {
                char c = s.charAt(i);
                switch (c) {
                    case '"': sb.append("\\\""); break;
                    case '\\': sb.append("\\\\"); break;
                    case '\n': sb.append("\\n"); break;
                    case '\r': sb.append("\\r"); break;
                    case '\t': sb.append("\\t"); break;
                    default:
                        if (c < 0x20) {
                            String h = Integer.toHexString(c);
                            sb.append("\\u");
                            for (int k = h.length(); k < 4; k++) {
                                sb.append('0');
                            }
                            sb.append(h);
                        } else {
                            sb.append(c);
                        }
                }
            }
            sb.append('"');
        } else if (v instanceof Boolean || v instanceof Integer || v instanceof Long) {
            sb.append(v);
        } else if (v instanceof Number) {
            double d = ((Number) v).doubleValue();
            if (d == Math.rint(d) && Math.abs(d) < 1e15) {
                sb.append((long) d);
            } else {
                sb.append(d);
            }
        } else if (v instanceof Map) {
            sb.append('{');
            boolean first = true;
            for (Map.Entry<?, ?> e : ((Map<?, ?>) v).entrySet()) {
                if (!first) {
                    sb.append(',');
                }
                first = false;
                writeJson(sb, String.valueOf(e.getKey()));
                sb.append(':');
                writeJson(sb, e.getValue());
            }
            sb.append('}');
        } else if (v instanceof List) {
            sb.append('[');
            boolean first = true;
            for (Object x : (List<?>) v) {
                if (!first) {
                    sb.append(',');
                }
                first = false;
                writeJson(sb, x);
            }
            sb.append(']');
        } else {
            writeJson(sb, String.valueOf(v));
        }
    }

    /** a JSON reader: objects are LinkedHashMaps, arrays ArrayLists, numbers Doubles (or Longs when integral) */
    static final class Json {
        private final String s;
        private int i;

        Json(String s) {
            this.s = s;
        }

        Object value() {
            ws();
            if (i >= s.length()) {
                return null;
            }
            char c = s.charAt(i);
            if (c == '{') {
                i++;
                Map<String, Object> m = new LinkedHashMap<>();
                ws();
                if (peek() == '}') {
                    i++;
                    return m;
                }
                while (true) {
                    ws();
                    String k = string();
                    ws();
                    i++;                       // ':'
                    m.put(k, value());
                    ws();
                    char d = s.charAt(i++);
                    if (d == '}') {
                        return m;
                    }
                }
            }
            if (c == '[') {
                i++;
                List<Object> l = new ArrayList<>();
                ws();
                if (peek() == ']') {
                    i++;
                    return l;
                }
                while (true) {
                    l.add(value());
                    ws();
                    char d = s.charAt(i++);
                    if (d == ']') {
                        return l;
                    }
                }
            }
            if (c == '"') {
                return string();
            }
            if (s.startsWith("true", i)) {
                i += 4;
                return Boolean.TRUE;
            }
            if (s.startsWith("false", i)) {
                i += 5;
                return Boolean.FALSE;
            }
            if (s.startsWith("null", i)) {
                i += 4;
                return null;
            }
            int j = i;
            while (i < s.length() && "+-0123456789.eE".indexOf(s.charAt(i)) >= 0) {
                i++;
            }
            String num = s.substring(j, i);
            if (num.indexOf('.') < 0 && num.indexOf('e') < 0 && num.indexOf('E') < 0) {
                return Long.parseLong(num);
            }
            return Double.parseDouble(num);
        }

        private char peek() {
            return i < s.length() ? s.charAt(i) : 0;
        }

        private void ws() {
            while (i < s.length() && Character.isWhitespace(s.charAt(i))) {
                i++;
            }
        }

        private String string() {
            StringBuilder b = new StringBuilder();
            i++;                               // '"'
            while (true) {
                char c = s.charAt(i++);
                if (c == '"') {
                    return b.toString();
                }
                if (c != '\\') {
                    b.append(c);
                    continue;
                }
                char e = s.charAt(i++);
                switch (e) {
                    case 'n': b.append('\n'); break;
                    case 'r': b.append('\r'); break;
                    case 't': b.append('\t'); break;
                    case 'b': b.append('\b'); break;
                    case 'f': b.append('\f'); break;
                    case 'u':
                        b.append((char) Integer.parseInt(s.substring(i, i + 4), 16));
                        i += 4;
                        break;
                    default: b.append(e);
                }
            }
        }
    }
}
