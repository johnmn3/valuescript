package org.teavm.classlib.java.util.concurrent;
public class TCountDownLatch { long c; public TCountDownLatch(int n){c=n;} public void countDown(){ if(c>0)c--; } public long getCount(){return c;}
  public void await() throws InterruptedException { if (c>0) throw new UnsupportedOperationException("CountDownLatch.await would block"); }
  public boolean await(long t, java.util.concurrent.TimeUnit u) throws InterruptedException { return c==0; } }
