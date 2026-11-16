package org.teavm.classlib.java.util.concurrent;
public class TLinkedBlockingQueue<E> extends java.util.ArrayDeque<E> { public TLinkedBlockingQueue(){} public TLinkedBlockingQueue(int n){} public void put(E e){ addLast(e);} public E take(){ return removeFirst(); } public E poll(long timeout, java.util.concurrent.TimeUnit unit){ return null; } }
