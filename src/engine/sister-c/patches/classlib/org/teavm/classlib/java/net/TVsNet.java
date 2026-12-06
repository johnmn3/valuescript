package org.teavm.classlib.java.net;

import java.util.Base64;
import java.util.Map;

import org.teavm.classlib.java.lang.TVsBridge;

/**
 * Sockets as the vs.host bridge's net family (src/vs/host.vs; served natively by aot/vs-bridge-net.h): listen, accept,
 * connect, read, write, close, each one frame whose answer the calling fiber parks for (TVsBridge). Bytes cross as
 * base64 text ("b64").
 */
public final class TVsNet {
    private TVsNet() {
    }

    public static java.net.SocketException error(String op, Object failure) {
        String why = ((TVsBridge.Failure) failure).why;
        if (why.contains("refused")) {
            return new java.net.ConnectException(op + ": " + why);
        }
        return new java.net.SocketException(op + ": " + why);
    }

    private static Object must(String op, Object v) throws java.net.SocketException {
        if (v instanceof TVsBridge.Failure) {
            throw error(op, v);
        }
        return v;
    }

    /** -> {handle, port} */
    public static int[] listen(String host, int port) throws java.net.SocketException {
        Object v = must("bind " + host + ":" + port,
                TVsBridge.await(TVsBridge.request("net", "listen", host, port)));
        Map<?, ?> m = (Map<?, ?>) v;
        return new int[] { ((Number) m.get("h")).intValue(), ((Number) m.get("port")).intValue() };
    }

    public static int accept(int h, int timeoutMillis) throws java.net.SocketException, java.net.SocketTimeoutException {
        int rid = TVsBridge.request("net", "accept", h);
        Object v = timeoutMillis > 0 ? TVsBridge.awaitTimed(rid, timeoutMillis) : TVsBridge.await(rid);
        if (v == TVsBridge.TIMED_OUT) {
            throw new java.net.SocketTimeoutException("Accept timed out");
        }
        return ((Number) must("accept", v)).intValue();
    }

    public static int connect(String host, int port) throws java.net.SocketException {
        return ((Number) must("connect " + host + ":" + port,
                TVsBridge.await(TVsBridge.request("net", "connect", host, port)))).intValue();
    }

    /** a read's answer: its bytes (empty at end of stream) */
    public static byte[] readAnswer(Object v) throws java.net.SocketException {
        Map<?, ?> m = (Map<?, ?>) must("read", v);
        if (Boolean.TRUE.equals(m.get("eof"))) {
            return null;
        }
        return Base64.getDecoder().decode((String) m.get("data"));
    }

    public static void write(int h, byte[] b, int off, int len) throws java.io.IOException {
        byte[] part = new byte[len];
        System.arraycopy(b, off, part, 0, len);
        must("write", TVsBridge.await(TVsBridge.request("net", "write", h,
                Base64.getEncoder().encodeToString(part), "b64")));
    }

    public static void close(int h) {
        TVsBridge.await(TVsBridge.request("net", "close", h));
    }

    /** a java.net.Socket over connection h (java.nio.channels' SocketChannel.socket()) */
    public static TSocket socketOf(int h) {
        return new TSocket(h);
    }

    /** -> the handle an accept answer names */
    public static int acceptAnswer(Object v) throws java.net.SocketException {
        return ((Number) must("accept", v)).intValue();
    }
}
