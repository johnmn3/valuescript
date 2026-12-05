package org.teavm.classlib.java.net;

import java.util.Base64;
import java.util.Map;
import org.teavm.classlib.java.io.TIOException;
import org.teavm.classlib.java.lang.TVsBridge;

/**
 * Sockets as the vs.host bridge's net family (src/vs/host.vs; served natively by aot/vs-bridge-net.h): listen, accept,
 * connect, read, write, close, each one frame whose answer the calling fiber parks for (TVsBridge). Bytes cross as
 * base64 text ("b64").
 */
final class TVsNet {
    private TVsNet() {
    }

    static TSocketException error(String op, Object failure) {
        String why = ((TVsBridge.Failure) failure).why;
        if (why.contains("refused")) {
            return new TConnectException(op + ": " + why);
        }
        return new TSocketException(op + ": " + why);
    }

    private static Object must(String op, Object v) throws TSocketException {
        if (v instanceof TVsBridge.Failure) {
            throw error(op, v);
        }
        return v;
    }

    /** -> {handle, port} */
    static int[] listen(String host, int port) throws TSocketException {
        Object v = must("bind " + host + ":" + port,
                TVsBridge.await(TVsBridge.request("net", "listen", host, port)));
        Map<?, ?> m = (Map<?, ?>) v;
        return new int[] { ((Number) m.get("h")).intValue(), ((Number) m.get("port")).intValue() };
    }

    static int accept(int h, int timeoutMillis) throws TSocketException, TSocketTimeoutException {
        int rid = TVsBridge.request("net", "accept", h);
        Object v = timeoutMillis > 0 ? TVsBridge.awaitTimed(rid, timeoutMillis) : TVsBridge.await(rid);
        if (v == TVsBridge.TIMED_OUT) {
            throw new TSocketTimeoutException("Accept timed out");
        }
        return ((Number) must("accept", v)).intValue();
    }

    static int connect(String host, int port) throws TSocketException {
        return ((Number) must("connect " + host + ":" + port,
                TVsBridge.await(TVsBridge.request("net", "connect", host, port)))).intValue();
    }

    /** a read's answer: its bytes (empty at end of stream) */
    static byte[] readAnswer(Object v) throws TSocketException {
        Map<?, ?> m = (Map<?, ?>) must("read", v);
        if (Boolean.TRUE.equals(m.get("eof"))) {
            return null;
        }
        return Base64.getDecoder().decode((String) m.get("data"));
    }

    static void write(int h, byte[] b, int off, int len) throws TIOException {
        byte[] part = new byte[len];
        System.arraycopy(b, off, part, 0, len);
        must("write", TVsBridge.await(TVsBridge.request("net", "write", h,
                Base64.getEncoder().encodeToString(part), "b64")));
    }

    static void close(int h) {
        TVsBridge.await(TVsBridge.request("net", "close", h));
    }
}
