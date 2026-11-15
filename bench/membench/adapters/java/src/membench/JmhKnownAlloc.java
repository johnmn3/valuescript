package membench;

import java.util.concurrent.TimeUnit;
import org.openjdk.jmh.annotations.Benchmark;
import org.openjdk.jmh.annotations.BenchmarkMode;
import org.openjdk.jmh.annotations.Measurement;
import org.openjdk.jmh.annotations.Mode;
import org.openjdk.jmh.annotations.OutputTimeUnit;
import org.openjdk.jmh.annotations.Scope;
import org.openjdk.jmh.annotations.State;
import org.openjdk.jmh.annotations.Warmup;

/**
 * Java source (a): JMH with -prof gc. The number that matters is
 * gc.alloc.rate.norm (bytes allocated per op, from the JVM's per-thread
 * allocated-bytes accounting). The runner script launches the host JVM
 * at -Xmx512m and runs with -f 0 (no fork): on this box the sandbox's
 * transparent proxy hijacks TCP connections to the hostname's loopback
 * address (127.0.1.1) that JMH's fork link requires — the fork died with
 * a stream header of "muse" (the proxy's banner) instead of the link
 * protocol; 127.0.0.1 itself is exempt but JMH resolves the host name.
 * In-process mode does not affect the per-thread allocation figure.
 */
@BenchmarkMode(Mode.Throughput)
@OutputTimeUnit(TimeUnit.SECONDS)
@Warmup(iterations = 3, time = 1)
@Measurement(iterations = 5, time = 1)
@State(Scope.Benchmark)
public class JmhKnownAlloc {

    byte[][] sink;

    @Benchmark
    public byte[][] allocOp() {
        sink = KnownAlloc.op();
        return sink;
    }

    public static void main(String[] args) throws Exception {
        org.openjdk.jmh.Main.main(args);
    }
}
