import java.io.InputStream;
import java.io.OutputStream;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;

/**
 * The sister's thread and socket probe (src/engine/sister-c): real fibers interleave (sleep), a monitor hands off
 * (wait/notify), and an echo server and a client in this one program talk over a real TCP socket through the native
 * host. Each claim prints one PROBE line; the last line is PROBE ok or the first failure.
 */
public final class SisterProbe {
    static final StringBuilder order = new StringBuilder();
    static final Object lock = new Object();
    static boolean ready;

    public static void main(String[] args) {
        try {
            run();
        } catch (Throwable t) {
            System.out.println("PROBE FAIL threw " + t);
            t.printStackTrace(System.out);
            System.out.flush();
            System.exit(1);
        }
    }

    static void run() throws Exception {
        // 0. the process environment: the host's announcement reaches System.getenv
        String ops = System.getenv("VS_HOST_OPS");
        check("System.getenv sees the host's announcement (VS_HOST_OPS=" + ops + ")", ops != null && ops.contains("net"));
        check("System.getenv() lists it", ops != null && ops.equals(System.getenv().get("VS_HOST_OPS")));

        // 1. two threads sleeping interleave by their deadlines
        Thread a = new Thread(() -> { nap(30); mark("a"); });
        Thread b = new Thread(() -> { nap(10); mark("b"); });
        long t0 = System.currentTimeMillis();
        a.start();
        b.start();
        a.join();
        b.join();
        long dt = System.currentTimeMillis() - t0;
        check("sleep interleaves by deadline (order " + order + ", " + dt + " ms)", order.toString().equals("ba") && dt >= 30);

        // 2. wait/notify hands a monitor between fibers
        Thread waiter = new Thread(() -> {
            synchronized (lock) {
                while (!ready) {
                    try {
                        lock.wait();
                    } catch (InterruptedException e) {
                        return;
                    }
                }
                mark("w");
            }
        });
        waiter.start();
        nap(5);
        synchronized (lock) {
            ready = true;
            lock.notifyAll();
        }
        waiter.join();
        check("wait/notify hands off (order " + order + ")", order.toString().equals("baw"));

        // 2b. an interrupted wait throws holding its monitor; the same thread's next wait ends normally (no stale throw)
        Object ilock = new Object();
        String[] seen = new String[1];
        Thread iw = new Thread(() -> {
            StringBuilder s = new StringBuilder();
            try {
                synchronized (ilock) {
                    ilock.wait();
                }
            } catch (InterruptedException e) {
                s.append("interrupted;");
            } finally {
                s.append(Thread.holdsLock(ilock) ? "held-after;" : "free-after;");
            }
            try {
                synchronized (ilock) {
                    ilock.wait(5);
                    s.append(Thread.holdsLock(ilock) ? "timed-held" : "timed-free");
                }
            } catch (InterruptedException e) {
                s.append("stale-interrupt");
            }
            seen[0] = s.toString();
        });
        iw.start();
        nap(5);
        iw.interrupt();
        iw.join();
        check("an interrupted wait, then a timed wait (" + seen[0] + ")",
                "interrupted;free-after;timed-held".equals(seen[0]));

        // 3. an echo server thread and a client: a real TCP round trip through the host
        ServerSocket server = new ServerSocket(0);
        int port = server.getLocalPort();
        check("listen on an ephemeral port (" + port + ")", port > 0);
        Thread srv = new Thread(() -> {
            try (Socket c = server.accept()) {
                InputStream in = c.getInputStream();
                OutputStream out = c.getOutputStream();
                byte[] buf = new byte[256];
                int n = in.read(buf, 0, buf.length);
                out.write(("echo:" + new String(buf, 0, n, StandardCharsets.UTF_8)).getBytes(StandardCharsets.UTF_8));
                out.flush();
            } catch (Exception e) {
                System.out.println("PROBE server failed: " + e);
            }
        });
        srv.start();
        Thread ticker = new Thread(() -> { nap(1); mark("t"); });   // a timer while the sockets wait
        ticker.start();
        try (Socket c = new Socket("127.0.0.1", port)) {
            c.getOutputStream().write("hello".getBytes(StandardCharsets.UTF_8));
            byte[] buf = new byte[256];
            int n = c.getInputStream().read(buf, 0, buf.length);
            String got = new String(buf, 0, n, StandardCharsets.UTF_8);
            check("TCP echo round trip (" + got + ")", got.equals("echo:hello"));
        }
        srv.join();
        ticker.join();
        check("a timer fired while fibers waited on sockets (order " + order + ")", order.toString().contains("t"));

        // 4. a read times out by its socket timeout
        Thread srv2 = new Thread(() -> {
            try (Socket c = server.accept()) {
                nap(200);
            } catch (Exception e) {
                System.out.println("PROBE server2 failed: " + e);
            }
        });
        srv2.start();
        try (Socket c = new Socket("127.0.0.1", port)) {
            c.setSoTimeout(50);
            long r0 = System.currentTimeMillis();
            boolean timedOut = false;
            try {
                c.getInputStream().read(new byte[8], 0, 8);
            } catch (java.net.SocketTimeoutException e) {
                timedOut = true;
            }
            long rd = System.currentTimeMillis() - r0;
            check("setSoTimeout(50) read times out (" + rd + " ms)", timedOut && rd >= 50 && rd < 200);
        }
        srv2.join();
        server.close();

        // 5. java.util.concurrent on fibers: a pool, futures, a latch, a lock with a condition, a blocking queue
        java.util.concurrent.ExecutorService pool = java.util.concurrent.Executors.newFixedThreadPool(3);
        java.util.concurrent.CountDownLatch latch = new java.util.concurrent.CountDownLatch(3);
        java.util.List<java.util.concurrent.Future<Integer>> fs = new java.util.ArrayList<>();
        for (int i = 1; i <= 3; i++) {
            int k = i;
            fs.add(pool.submit(() -> {
                nap(10 * (4 - k));
                latch.countDown();
                return k * k;
            }));
        }
        latch.await();
        int sum = 0;
        for (java.util.concurrent.Future<Integer> f : fs) {
            sum += f.get();
        }
        check("pool futures and a latch (sum " + sum + ")", sum == 14);
        java.util.concurrent.BlockingQueue<String> q = new java.util.concurrent.LinkedBlockingQueue<>(1);
        java.util.concurrent.Future<String> consumer = pool.submit(() -> q.take() + q.take() + q.take());
        q.put("x");
        q.put("y");
        q.put("z");
        check("a bounded blocking queue hands off (" + consumer.get() + ")", consumer.get().equals("xyz"));
        java.util.concurrent.locks.ReentrantLock lk = new java.util.concurrent.locks.ReentrantLock();
        java.util.concurrent.locks.Condition cond = lk.newCondition();
        boolean[] flag = new boolean[1];
        java.util.concurrent.Future<Boolean> w2 = pool.submit(() -> {
            lk.lock();
            try {
                while (!flag[0]) {
                    cond.await();
                }
                return true;
            } finally {
                lk.unlock();
            }
        });
        nap(5);
        lk.lock();
        try {
            flag[0] = true;
            cond.signalAll();
        } finally {
            lk.unlock();
        }
        check("a lock's condition signals across fibers", w2.get(1, java.util.concurrent.TimeUnit.SECONDS));
        java.util.concurrent.locks.ReentrantReadWriteLock rwl = new java.util.concurrent.locks.ReentrantReadWriteLock();
        java.util.concurrent.locks.Condition wc = rwl.writeLock().newCondition();
        boolean[] go = new boolean[1];
        java.util.concurrent.Future<Boolean> w3 = pool.submit(() -> {
            rwl.writeLock().lock();
            try {
                while (!go[0]) {
                    wc.await();
                }
                return rwl.isWriteLockedByCurrentThread();
            } finally {
                rwl.writeLock().unlock();
            }
        });
        nap(5);
        rwl.writeLock().lock();
        try {
            go[0] = true;
            wc.signal();
        } finally {
            rwl.writeLock().unlock();
        }
        check("a write lock's condition releases and retakes the lock", w3.get(1, java.util.concurrent.TimeUnit.SECONDS));
        pool.shutdown();
        check("the pool terminates", pool.awaitTermination(1, java.util.concurrent.TimeUnit.SECONDS));
        System.out.println(failures == 0 ? "PROBE ok" : "PROBE FAIL " + failures);
    }

    static int failures;

    static void check(String what, boolean ok) {
        System.out.println("PROBE " + (ok ? "pass " : "FAIL ") + what);
        if (!ok) {
            failures++;
        }
    }

    static synchronized void mark(String s) {
        order.append(s);
    }

    static void nap(long ms) {
        try {
            Thread.sleep(ms);
        } catch (InterruptedException e) {
            throw new RuntimeException(e);
        }
    }
}
