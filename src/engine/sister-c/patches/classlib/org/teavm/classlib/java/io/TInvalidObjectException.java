package org.teavm.classlib.java.io;


// THE SISTER'S: java.io.InvalidObjectException, which TeaVM 0.14.1 lacks.
public class TInvalidObjectException extends TObjectStreamException {
    public TInvalidObjectException(String reason) {
        super(reason);
    }

    public TInvalidObjectException(String reason, Throwable cause) {
        super(reason);
        initCause(cause);
    }
}
