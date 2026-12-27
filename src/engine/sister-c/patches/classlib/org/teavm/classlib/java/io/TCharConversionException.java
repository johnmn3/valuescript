package org.teavm.classlib.java.io;

import java.io.IOException;

// THE SISTER'S: java.io.CharConversionException, which TeaVM 0.14.1 lacks.
public class TCharConversionException extends IOException {
    public TCharConversionException() {
        super();
    }

    public TCharConversionException(String s) {
        super(s);
    }
}
