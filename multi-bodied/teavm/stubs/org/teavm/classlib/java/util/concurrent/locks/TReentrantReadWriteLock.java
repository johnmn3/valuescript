package org.teavm.classlib.java.util.concurrent.locks;
public class TReentrantReadWriteLock { final ReadLock r = new ReadLock(); final WriteLock w = new WriteLock();
  public ReadLock readLock(){ return r; } public WriteLock writeLock(){ return w; }
  public static class ReadLock implements TLock { public void lock(){} public void unlock(){} public boolean tryLock(){return true;} public boolean tryLock(long t, java.util.concurrent.TimeUnit u){return true;} }
  public static class WriteLock implements TLock { public void lock(){} public void unlock(){} public boolean tryLock(){return true;} public boolean tryLock(long t, java.util.concurrent.TimeUnit u){return true;} } }
