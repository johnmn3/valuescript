package org.teavm.classlib.java.io;

/**
 * Classlib completion (Lane G, R1 named widening): the JDK's
 * InvalidObjectException has no classlib counterpart (measured: the
 * stock 0.14.1 classlib jar carries TObjectStreamException but no
 * TInvalidObjectException), so a retained method that constructs it
 * — java.time.temporal.WeekFields.readResolve is the measured case —
 * fails the build with "Class java.io.InvalidObjectException was not
 * found". Mirrors the JDK surface: extends ObjectStreamException,
 * single String constructor.
 */
public class TInvalidObjectException extends TObjectStreamException {
    public TInvalidObjectException(String message) {
        super(message);
    }
}
