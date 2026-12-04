package org.teavm.classlib.java.security;

import java.io.IOException;
import org.teavm.classlib.java.io.TFilterInputStream;
import org.teavm.classlib.java.io.TInputStream;

// spike stub (Chicory self-hosting spike, valuescript docs/chicory-selfhost):
// the fork classlib has no java.security.DigestInputStream, and Chicory 1.7.5
// wraps every module parse in one (Parser.parse, Parser.java:265). The JDK
// contract, over the stub TMessageDigest: bytes read while the stream is on
// are fed to the digest; off passes them through untouched.
public class TDigestInputStream extends TFilterInputStream {
    protected TMessageDigest digest;
    private boolean on = true;

    public TDigestInputStream(TInputStream stream, TMessageDigest digest) {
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
        int b = in.read();
        if (on && b != -1) {
            digest.update((byte) b);
        }
        return b;
    }

    @Override
    public int read(byte[] b, int off, int len) throws IOException {
        int n = in.read(b, off, len);
        if (on && n > 0) {
            digest.update(b, off, n);
        }
        return n;
    }

    @Override
    public String toString() {
        return "[Digest Input Stream] " + digest.toString();
    }
}
