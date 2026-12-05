package org.teavm.classlib.java.net;

public class TInetSocketAddress extends TSocketAddress {
    private final String host;
    private final int port;

    public TInetSocketAddress(int port) {
        this("0.0.0.0", port);
    }

    public TInetSocketAddress(String host, int port) {
        this.host = host == null ? "0.0.0.0" : host;
        this.port = port;
    }

    public TInetSocketAddress(TInetAddress address, int port) {
        this(address == null ? "0.0.0.0" : address.getHostAddress(), port);
    }

    public static TInetSocketAddress createUnresolved(String host, int port) {
        return new TInetSocketAddress(host, port);
    }

    public int getPort() {
        return port;
    }

    public String getHostString() {
        return host;
    }

    public String getHostName() {
        return host;
    }

    public TInetAddress getAddress() {
        return TInetAddress.getByName(host);
    }

    public boolean isUnresolved() {
        return false;
    }

    @Override
    public boolean equals(Object o) {
        return o instanceof TInetSocketAddress && ((TInetSocketAddress) o).port == port
                && ((TInetSocketAddress) o).host.equals(host);
    }

    @Override
    public int hashCode() {
        return host.hashCode() * 31 + port;
    }

    @Override
    public String toString() {
        return host + ":" + port;
    }
}
