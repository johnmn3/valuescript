package org.teavm.classlib.java.security;

// spike stub: thrown by TMessageDigest.getInstance for algorithms
// the TeaVM body does not serve, per the JDK contract.
public class TNoSuchAlgorithmException extends TGeneralSecurityException {
    public TNoSuchAlgorithmException() {
        super();
    }

    public TNoSuchAlgorithmException(String message) {
        super(message);
    }
}
