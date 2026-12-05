package org.teavm.classlib.java.net;

import java.io.InputStream;
import java.io.OutputStream;
import org.teavm.classlib.java.lang.TVsBridge;

/**
 * A TCP socket over the vs.host bridge's net family (TVsNet). A read parks the calling fiber until bytes arrive or
 * getSoTimeout() ms pass (0: no limit; then SocketTimeoutException, as on the JVM); a read that timed out stays
 * outstanding at the host, and the next read takes its answer first, so no byte is lost.
 */
public class TSocket implements AutoCloseable {
    int handle = -1;
    private String host;
    private int port;
    private boolean closed;
    private boolean inputShut;
    private boolean outputShut;
    private boolean eof;
    private int soTimeout;
    private int pendingRead = -1;
    private byte[] buffered;
    private int bufferedAt;
    private InputStream in;
    private OutputStream out;

    public TSocket() {
    }

    public TSocket(String host, int port) throws java.io.IOException {
        connect(new TInetSocketAddress(host, port));
    }

    public TSocket(TInetAddress address, int port) throws java.io.IOException {
        connect(new TInetSocketAddress(address, port));
    }

    TSocket(int handle) {
        this.handle = handle;
    }

    public void connect(TSocketAddress endpoint) throws java.io.IOException {
        connect(endpoint, 0);
    }

    public void connect(TSocketAddress endpoint, int timeout) throws java.io.IOException {
        if (closed) {
            throw new java.net.SocketException("Socket is closed");
        }
        if (handle >= 0) {
            throw new java.net.SocketException("already connected");
        }
        TInetSocketAddress a = (TInetSocketAddress) endpoint;
        host = a.getHostString();
        port = a.getPort();
        handle = TVsNet.connect(host, port);
    }

    int read(byte[] b, int off, int len) throws java.io.IOException {
        if (len == 0) {
            return 0;
        }
        if (inputShut || eof) {
            return -1;
        }
        check();
        if (buffered == null) {
            if (pendingRead < 0) {
                pendingRead = TVsBridge.request("net", "read", handle, Math.max(len, 65536), "b64");
            }
            Object v = soTimeout > 0 ? TVsBridge.awaitTimed(pendingRead, soTimeout) : TVsBridge.await(pendingRead);
            if (v == TVsBridge.TIMED_OUT) {
                throw new java.net.SocketTimeoutException("Read timed out");
            }
            pendingRead = -1;
            byte[] got = TVsNet.readAnswer(v);
            if (got == null) {
                eof = true;
                return -1;
            }
            buffered = got;
            bufferedAt = 0;
        }
        int n = Math.min(len, buffered.length - bufferedAt);
        System.arraycopy(buffered, bufferedAt, b, off, n);
        bufferedAt += n;
        if (bufferedAt >= buffered.length) {
            buffered = null;
        }
        return n;
    }

    public InputStream getInputStream() throws java.io.IOException {
        check();
        if (in == null) {
            in = new InputStream() {
                @Override
                public int read() throws java.io.IOException {
                    byte[] b = new byte[1];
                    int n = read(b, 0, 1);
                    return n <= 0 ? -1 : b[0] & 0xFF;
                }

                @Override
                public int read(byte[] b, int off, int len) throws java.io.IOException {
                    return TSocket.this.read(b, off, len);
                }

                @Override
                public int available() {
                    return buffered == null ? 0 : buffered.length - bufferedAt;
                }

                @Override
                public void close() throws java.io.IOException {
                    TSocket.this.close();
                }
            };
        }
        return in;
    }

    public OutputStream getOutputStream() throws java.io.IOException {
        check();
        if (out == null) {
            out = new OutputStream() {
                @Override
                public void write(int b) throws java.io.IOException {
                    write(new byte[] { (byte) b }, 0, 1);
                }

                @Override
                public void write(byte[] b, int off, int len) throws java.io.IOException {
                    if (outputShut) {
                        throw new java.net.SocketException("Socket output is shutdown");
                    }
                    check();
                    if (len > 0) {
                        TVsNet.write(handle, b, off, len);
                    }
                }

                @Override
                public void close() throws java.io.IOException {
                    TSocket.this.close();
                }
            };
        }
        return out;
    }

    private void check() throws java.net.SocketException {
        if (closed) {
            throw new java.net.SocketException("Socket is closed");
        }
        if (handle < 0) {
            throw new java.net.SocketException("Socket is not connected");
        }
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

    public void shutdownInput() {
        inputShut = true;
    }

    public void shutdownOutput() {
        outputShut = true;
    }

    public boolean isClosed() {
        return closed;
    }

    public boolean isConnected() {
        return handle >= 0;
    }

    public boolean isBound() {
        return handle >= 0;
    }

    public boolean isInputShutdown() {
        return inputShut;
    }

    public boolean isOutputShutdown() {
        return outputShut;
    }

    public int getPort() {
        return port;
    }

    public int getLocalPort() {
        return -1;
    }

    public TInetAddress getInetAddress() {
        return host == null ? null : TInetAddress.getByName(host);
    }

    public TSocketAddress getRemoteSocketAddress() {
        return host == null ? null : new TInetSocketAddress(host, port);
    }

    public void setTcpNoDelay(boolean on) {
    }

    public boolean getTcpNoDelay() {
        return true;
    }

    public void setKeepAlive(boolean on) {
    }

    public void setReuseAddress(boolean on) {
    }

    public void setSoLinger(boolean on, int linger) {
    }

    public void setSoTimeout(int timeout) {
        soTimeout = timeout;
    }

    public int getSoTimeout() {
        return soTimeout;
    }

    public void setReceiveBufferSize(int size) {
    }

    public void setSendBufferSize(int size) {
    }

    @Override
    public String toString() {
        return "Socket[addr=" + host + ",port=" + port + "]";
    }
}
