package org.teavm.classlib.java.net;

/** A listening TCP socket over the vs.host bridge's net family; accept parks the calling fiber until a peer connects. */
public class TServerSocket implements AutoCloseable {
    private int handle = -1;
    private int localPort = -1;
    private boolean closed;
    private int soTimeout;

    public TServerSocket() {
    }

    public TServerSocket(int port) throws java.io.IOException {
        this(port, 50, null);
    }

    public TServerSocket(int port, int backlog) throws java.io.IOException {
        this(port, backlog, null);
    }

    public TServerSocket(int port, int backlog, TInetAddress bindAddr) throws java.io.IOException {
        bind(new TInetSocketAddress(bindAddr, port), backlog);
    }

    public void bind(TSocketAddress endpoint) throws java.io.IOException {
        bind(endpoint, 50);
    }

    public void bind(TSocketAddress endpoint, int backlog) throws java.io.IOException {
        if (closed) {
            throw new java.net.SocketException("Socket is closed");
        }
        TInetSocketAddress a = endpoint == null ? new TInetSocketAddress(0) : (TInetSocketAddress) endpoint;
        int[] r = TVsNet.listen(a.getHostString(), a.getPort());
        handle = r[0];
        localPort = r[1];
    }

    public TSocket accept() throws java.io.IOException {
        if (closed) {
            throw new java.net.SocketException("Socket is closed");
        }
        if (handle < 0) {
            throw new java.net.SocketException("Socket is not bound yet");
        }
        return new TSocket(TVsNet.accept(handle, soTimeout));
    }

    @Override
    public void close() {
        if (!closed) {
            closed = true;
            if (handle >= 0) {
                TVsNet.close(handle);
            }
        }
    }

    public boolean isClosed() {
        return closed;
    }

    public boolean isBound() {
        return handle >= 0;
    }

    public int getLocalPort() {
        return localPort;
    }

    public TInetAddress getInetAddress() {
        return TInetAddress.getByName("0.0.0.0");
    }

    public TSocketAddress getLocalSocketAddress() {
        return new TInetSocketAddress(localPort);
    }

    public void setReuseAddress(boolean on) {
    }

    public void setReceiveBufferSize(int size) {
    }

    public void setSoTimeout(int timeout) {
        soTimeout = timeout;
    }

    public int getSoTimeout() {
        return soTimeout;
    }

    @Override
    public String toString() {
        return "ServerSocket[addr=0.0.0.0,localport=" + localPort + "]";
    }
}
