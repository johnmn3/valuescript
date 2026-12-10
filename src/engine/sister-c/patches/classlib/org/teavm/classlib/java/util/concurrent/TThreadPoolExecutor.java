package org.teavm.classlib.java.util.concurrent;

import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.ThreadFactory;
import java.util.concurrent.TimeUnit;

/**
 * A pool of worker threads (fibers) taking tasks from a blocking queue: up to core workers are started as tasks come;
 * past core, a task the queue refuses starts a worker up to max; an idle worker past core leaves after keepAlive.
 */
public class TThreadPoolExecutor extends TAbstractExecutorService {
    private final BlockingQueue<Runnable> queue;
    private final ThreadFactory factory;
    private int core;
    private int max;
    private long keepAliveMillis;
    private int workers;
    private int idle;
    private boolean shutdown;
    private final List<Thread> threads = new ArrayList<>();

    public TThreadPoolExecutor(int core, int max, long keepAlive, TimeUnit unit, BlockingQueue<Runnable> queue) {
        this(core, max, keepAlive, unit, queue, r -> new Thread(r));
    }

    public TThreadPoolExecutor(int core, int max, long keepAlive, TimeUnit unit, BlockingQueue<Runnable> queue,
            ThreadFactory factory) {
        if (core < 0 || max <= 0 || max < core) {
            throw new IllegalArgumentException();
        }
        this.core = core;
        this.max = max;
        this.keepAliveMillis = unit.toMillis(keepAlive);
        this.queue = queue;
        this.factory = factory;
    }

    @Override
    public void execute(Runnable task) {
        if (task == null) {
            throw new NullPointerException();
        }
        synchronized (this) {
            if (shutdown) {
                throw new java.util.concurrent.RejectedExecutionException("executor is shut down");
            }
            if (workers < core) {
                startWorker(task);
                return;
            }
        }
        if (queue.offer(task)) {
            synchronized (this) {
                if (workers == 0) {
                    startWorker(null);
                }
            }
            return;
        }
        synchronized (this) {
            if (workers < max) {
                startWorker(task);
                return;
            }
        }
        throw new java.util.concurrent.RejectedExecutionException("queue full and " + max + " workers busy");
    }

    private void startWorker(Runnable first) {
        workers++;
        Thread t = factory.newThread(() -> work(first));
        threads.add(t);
        t.start();
    }

    private void work(Runnable first) {
        Runnable task = first;
        try {
            while (true) {
                if (task == null) {
                    task = next();
                    if (task == null) {
                        return;
                    }
                }
                try {
                    task.run();
                } catch (Throwable e) {
                    Thread t = Thread.currentThread();
                    t.getUncaughtExceptionHandler().uncaughtException(t, e);
                }
                task = null;
            }
        } finally {
            synchronized (this) {
                workers--;
                threads.remove(Thread.currentThread());
                notifyAll();
            }
        }
    }

    private Runnable next() {
        while (true) {
            boolean timed;
            synchronized (this) {
                if (shutdown && queue.isEmpty()) {
                    return null;
                }
                timed = workers > core;
                idle++;
            }
            try {
                Runnable r = timed ? queue.poll(keepAliveMillis, TimeUnit.MILLISECONDS)
                        : queue.poll(shutdownPollMillis(), TimeUnit.MILLISECONDS);
                if (r != null) {
                    return r;
                }
                if (timed) {
                    return null;
                }
            } catch (InterruptedException e) {
                synchronized (this) {
                    if (shutdown) {
                        return null;
                    }
                }
            } finally {
                synchronized (this) {
                    idle--;
                }
            }
        }
    }

    // a core worker waits on the queue until a task or shutdown (shutdown interrupts it)
    private long shutdownPollMillis() {
        return Long.MAX_VALUE / 4;
    }

    @Override
    public void shutdown() {
        List<Thread> ts;
        synchronized (this) {
            shutdown = true;
            ts = new ArrayList<>(threads);
        }
        if (queue.isEmpty()) {
            for (Thread t : ts) {
                t.interrupt();
            }
        }
    }

    @Override
    public List<Runnable> shutdownNow() {
        List<Runnable> left = new ArrayList<>();
        queue.drainTo(left);
        List<Thread> ts;
        synchronized (this) {
            shutdown = true;
            ts = new ArrayList<>(threads);
        }
        for (Thread t : ts) {
            t.interrupt();
        }
        return left;
    }

    @Override
    public synchronized boolean isShutdown() {
        return shutdown;
    }

    @Override
    public synchronized boolean isTerminated() {
        return shutdown && workers == 0;
    }

    @Override
    public synchronized boolean awaitTermination(long timeout, TimeUnit unit) throws InterruptedException {
        long deadline = System.currentTimeMillis() + unit.toMillis(timeout);
        while (!(shutdown && workers == 0)) {
            long left = deadline - System.currentTimeMillis();
            if (left <= 0) {
                return false;
            }
            wait(left);
        }
        return true;
    }

    public synchronized int getPoolSize() {
        return workers;
    }

    public synchronized int getActiveCount() {
        return workers - idle;
    }

    public BlockingQueue<Runnable> getQueue() {
        return queue;
    }

    public synchronized void setCorePoolSize(int n) {
        core = n;
    }

    public synchronized int getCorePoolSize() {
        return core;
    }

    public synchronized void setMaximumPoolSize(int n) {
        max = n;
    }

    public synchronized int getMaximumPoolSize() {
        return max;
    }

    public synchronized void setKeepAliveTime(long t, TimeUnit unit) {
        keepAliveMillis = unit.toMillis(t);
    }

    public void allowCoreThreadTimeOut(boolean value) {
    }
}
