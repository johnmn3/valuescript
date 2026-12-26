package org.teavm.classlib.java.util.concurrent;

import java.lang.RuntimeException;

// THE SISTER'S: java.util.concurrent.CompletionException, which TeaVM 0.14.1 lacks.
public class TCompletionException extends RuntimeException {
    public TCompletionException(String message, Throwable cause) {
        super(message, cause);
    }

    public TCompletionException(Throwable cause) {
        super(cause);
    }
}
