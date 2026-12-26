package org.teavm.classlib.java.lang;


// THE SISTER'S: java.lang.ExceptionInInitializerError, which TeaVM 0.14.1 lacks.
public class TExceptionInInitializerError extends LinkageError {
    public TExceptionInInitializerError() {
        initCause(null);
    }

    public TExceptionInInitializerError(Throwable thrown) {
        super(null);
        initCause(thrown);
    }

    public TExceptionInInitializerError(String s) {
        super(s);
        initCause(null);
    }

    public Throwable getException() {
        return getCause();
    }
}
