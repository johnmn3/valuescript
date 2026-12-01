package org.teavm.classlib.java.security;

import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;

/** Track B patch: java.security.DigestInputStream for TeaVM's classlib (with TMessageDigest), as the JDK's. */
public class TDigestInputStream extends FilterInputStream {
    protected TMessageDigest digest;
    private boolean on = true;

    public TDigestInputStream(InputStream stream, TMessageDigest digest) {
        super(stream);
        this.digest = digest;
    }

    public TMessageDigest getMessageDigest() {
        return digest;
    }

    public void setMessageDigest(TMessageDigest digest) {
        this.digest = digest;
    }

    public void on(boolean on) {
        this.on = on;
    }

    @Override
    public int read() throws IOException {
        int ch = in.read();
        if (on && ch != -1) {
            digest.update((byte) ch);
        }
        return ch;
    }

    @Override
    public int read(byte[] b, int off, int len) throws IOException {
        int n = in.read(b, off, len);
        if (on && n > 0) {
            digest.update(b, off, n);
        }
        return n;
    }
}
