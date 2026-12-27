package org.teavm.classlib.java.security;

import java.lang.IllegalArgumentException;

// THE SISTER'S: java.security.InvalidParameterException, which TeaVM 0.14.1 lacks.
public class TInvalidParameterException extends IllegalArgumentException {
    public TInvalidParameterException() {
        super();
    }

    public TInvalidParameterException(String msg) {
        super(msg);
    }

    public TInvalidParameterException(String msg, Throwable cause) {
        super(msg, cause);
    }

    public TInvalidParameterException(Throwable cause) {
        super(cause);
    }
}
