package org.teavm.classlib.java.net;

/**
 * A host as the sockets name it: the host's resolver answers when a socket connects (vs.net.connect), so an address
 * here is its name or literal, held as given. getByName does not resolve.
 */
public class TInetAddress {
    private final String host;

    TInetAddress(String host) {
        this.host = host;
    }

    public static TInetAddress getByName(String host) {
        return new TInetAddress(host == null || host.isEmpty() ? "127.0.0.1" : host);
    }

    public static TInetAddress[] getAllByName(String host) {
        return new TInetAddress[] { getByName(host) };
    }

    public static TInetAddress getLoopbackAddress() {
        return new TInetAddress("127.0.0.1");
    }

    public static TInetAddress getLocalHost() {
        return new TInetAddress("localhost");
    }

    public String getHostName() {
        return host;
    }

    public String getHostAddress() {
        return host;
    }

    public String getCanonicalHostName() {
        return host;
    }

    public boolean isAnyLocalAddress() {
        return host.equals("0.0.0.0") || host.equals("::");
    }

    public boolean isLoopbackAddress() {
        return host.equals("127.0.0.1") || host.equals("::1") || host.equals("localhost");
    }

    @Override
    public boolean equals(Object o) {
        return o instanceof TInetAddress && ((TInetAddress) o).host.equals(host);
    }

    @Override
    public int hashCode() {
        return host.hashCode();
    }

    @Override
    public String toString() {
        return host + "/" + host;
    }
}
