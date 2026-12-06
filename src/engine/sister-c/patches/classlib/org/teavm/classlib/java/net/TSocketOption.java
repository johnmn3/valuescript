package org.teavm.classlib.java.net;

/** java.net.SocketOption: a socket option's name and value type (the net family keeps no options; channels record them). */
public interface TSocketOption<T> {
    String name();

    Class<T> type();
}
