package org.teavm.classlib.java.util.concurrent;

/**
 * Synchronous ForkJoinPool companion to TForkJoinTask: invoke/submit
 * run the task on the calling fiber (see TForkJoinTask for why the
 * results are unchanged).
 */
public class TForkJoinPool {
    private static final TForkJoinPool common = new TForkJoinPool();

    public TForkJoinPool() {
    }

    public TForkJoinPool(int parallelism) {
    }

    public static TForkJoinPool commonPool() {
        return common;
    }

    public <T> T invoke(TForkJoinTask<T> task) {
        return task.join();
    }

    public void execute(TForkJoinTask<?> task) {
        task.fork();
    }

    public void execute(Runnable task) {
        task.run();
    }

    public <T> TForkJoinTask<T> submit(TForkJoinTask<T> task) {
        task.fork();
        return task;
    }

    public void shutdown() {
    }

    public boolean isShutdown() {
        return false;
    }

    public boolean isTerminated() {
        return false;
    }

    public int getParallelism() {
        return 1;
    }
}
