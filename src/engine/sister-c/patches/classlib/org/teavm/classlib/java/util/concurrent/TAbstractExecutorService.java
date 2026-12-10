package org.teavm.classlib.java.util.concurrent;

import java.util.ArrayList;
import java.util.Collection;
import java.util.List;
import java.util.concurrent.Callable;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Future;
import java.util.concurrent.FutureTask;
import java.util.concurrent.RunnableFuture;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

public abstract class TAbstractExecutorService implements java.util.concurrent.ExecutorService {
    protected <T> RunnableFuture<T> newTaskFor(Runnable runnable, T value) {
        return new FutureTask<>(runnable, value);
    }

    protected <T> RunnableFuture<T> newTaskFor(Callable<T> callable) {
        return new FutureTask<>(callable);
    }

    @Override
    public Future<?> submit(Runnable task) {
        RunnableFuture<Object> f = newTaskFor(task, null);
        execute(f);
        return f;
    }

    @Override
    public <T> Future<T> submit(Runnable task, T result) {
        RunnableFuture<T> f = newTaskFor(task, result);
        execute(f);
        return f;
    }

    @Override
    public <T> Future<T> submit(Callable<T> task) {
        RunnableFuture<T> f = newTaskFor(task);
        execute(f);
        return f;
    }

    @Override
    public <T> List<Future<T>> invokeAll(Collection<? extends Callable<T>> tasks) throws InterruptedException {
        List<Future<T>> fs = new ArrayList<>();
        for (Callable<T> t : tasks) {
            fs.add(submit(t));
        }
        for (Future<T> f : fs) {
            try {
                f.get();
            } catch (ExecutionException | java.util.concurrent.CancellationException e) {
                // reported by the future
            }
        }
        return fs;
    }

    @Override
    public <T> List<Future<T>> invokeAll(Collection<? extends Callable<T>> tasks, long timeout, TimeUnit unit)
            throws InterruptedException {
        long deadline = System.currentTimeMillis() + unit.toMillis(timeout);
        List<Future<T>> fs = new ArrayList<>();
        for (Callable<T> t : tasks) {
            fs.add(submit(t));
        }
        for (Future<T> f : fs) {
            long left = deadline - System.currentTimeMillis();
            try {
                if (left <= 0) {
                    throw new TimeoutException();
                }
                f.get(left, TimeUnit.MILLISECONDS);
            } catch (ExecutionException | java.util.concurrent.CancellationException e) {
                // reported by the future
            } catch (TimeoutException e) {
                for (Future<T> g : fs) {
                    g.cancel(true);
                }
                break;
            }
        }
        return fs;
    }

    @Override
    public <T> T invokeAny(Collection<? extends Callable<T>> tasks) throws InterruptedException, ExecutionException {
        try {
            return invokeAny(tasks, Long.MAX_VALUE / 4, TimeUnit.MILLISECONDS);
        } catch (TimeoutException e) {
            throw new ExecutionException(e);
        }
    }

    @Override
    public <T> T invokeAny(Collection<? extends Callable<T>> tasks, long timeout, TimeUnit unit)
            throws InterruptedException, ExecutionException, TimeoutException {
        long deadline = System.currentTimeMillis() + unit.toMillis(timeout);
        Object lock = new Object();
        List<Future<T>> fs = new ArrayList<>();
        Object[] result = new Object[1];
        boolean[] got = new boolean[1];
        int[] failed = new int[1];
        Throwable[] last = new Throwable[1];
        for (Callable<T> t : tasks) {
            fs.add(submit(() -> {
                try {
                    T v = t.call();
                    synchronized (lock) {
                        if (!got[0]) {
                            got[0] = true;
                            result[0] = v;
                        }
                        lock.notifyAll();
                    }
                    return v;
                } catch (Throwable e) {
                    synchronized (lock) {
                        failed[0]++;
                        last[0] = e;
                        lock.notifyAll();
                    }
                    throw e;
                }
            }));
        }
        int n = fs.size();
        try {
            synchronized (lock) {
                while (!got[0] && failed[0] < n) {
                    long left = deadline - System.currentTimeMillis();
                    if (left <= 0) {
                        throw new TimeoutException();
                    }
                    lock.wait(left);
                }
                if (got[0]) {
                    @SuppressWarnings("unchecked")
                    T v = (T) result[0];
                    return v;
                }
                throw new ExecutionException(last[0]);
            }
        } finally {
            for (Future<T> f : fs) {
                f.cancel(true);
            }
        }
    }
}
