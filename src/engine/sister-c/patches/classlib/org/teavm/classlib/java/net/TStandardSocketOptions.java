package org.teavm.classlib.java.net;

/** java.net.StandardSocketOptions: the options NIO servers set (Jetty's connectors among them). */
public final class TStandardSocketOptions {
    private TStandardSocketOptions() {
    }

    static final class Opt<T> implements TSocketOption<T> {
        private final String name;
        private final Class<T> type;

        Opt(String name, Class<T> type) {
            this.name = name;
            this.type = type;
        }

        @Override
        public String name() {
            return name;
        }

        @Override
        public Class<T> type() {
            return type;
        }

        @Override
        public String toString() {
            return name;
        }
    }

    public static final TSocketOption<Boolean> SO_BROADCAST = new Opt<>("SO_BROADCAST", Boolean.class);
    public static final TSocketOption<Boolean> SO_KEEPALIVE = new Opt<>("SO_KEEPALIVE", Boolean.class);
    public static final TSocketOption<Integer> SO_SNDBUF = new Opt<>("SO_SNDBUF", Integer.class);
    public static final TSocketOption<Integer> SO_RCVBUF = new Opt<>("SO_RCVBUF", Integer.class);
    public static final TSocketOption<Boolean> SO_REUSEADDR = new Opt<>("SO_REUSEADDR", Boolean.class);
    public static final TSocketOption<Boolean> SO_REUSEPORT = new Opt<>("SO_REUSEPORT", Boolean.class);
    public static final TSocketOption<Integer> SO_LINGER = new Opt<>("SO_LINGER", Integer.class);
    public static final TSocketOption<Integer> IP_TOS = new Opt<>("IP_TOS", Integer.class);
    public static final TSocketOption<Boolean> TCP_NODELAY = new Opt<>("TCP_NODELAY", Boolean.class);
}
