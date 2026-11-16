package org.teavm.classlib.java.nio.file;

/**
 * Classlib completion (Lane G, R1 named widening): the JDK's
 * ProviderMismatchException has no classlib counterpart (measured:
 * the stock 0.14.1 classlib jar carries TFiles but no
 * TProviderMismatchException), so any retained caller of the
 * java.nio.file machinery that names it — the JDK's own jrtfs
 * provider classes, reached from Files.createTempFile — fails the
 * build with "Class java.nio.file.ProviderMismatchException was not
 * found". The class is a plain RuntimeException with a single
 * String constructor in the JDK; this mirrors exactly that surface.
 */
public class TProviderMismatchException extends RuntimeException {
    public TProviderMismatchException(String message) {
        super(message);
    }
}
