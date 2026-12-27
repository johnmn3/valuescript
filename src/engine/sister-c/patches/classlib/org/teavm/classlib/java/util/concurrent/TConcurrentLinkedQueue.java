package org.teavm.classlib.java.util.concurrent;

import java.io.Serializable;
import org.teavm.classlib.java.util.TAbstractQueue;
import org.teavm.classlib.java.util.TCollection;
import org.teavm.classlib.java.util.TIterator;
import org.teavm.classlib.java.util.TNoSuchElementException;
import org.teavm.classlib.java.util.TQueue;

// THE SISTER'S: java.util.concurrent.ConcurrentLinkedQueue, which TeaVM 0.14.1 lacks.
public class TConcurrentLinkedQueue<E> extends TAbstractQueue<E> implements TQueue<E>, Serializable {
    // a removed node keeps its `next`, so an iterator standing on it goes on, as the JDK's weakly consistent one does
    private static class Node<E> {
        E item;
        Node<E> next;
    }

    private Node<E> head = new Node<>();
    private Node<E> tail = head;

    public TConcurrentLinkedQueue() {
    }

    public TConcurrentLinkedQueue(TCollection<? extends E> c) {
        for (TIterator<? extends E> i = c.iterator(); i.hasNext();) {
            offer(i.next());
        }
    }

    @Override
    public boolean add(E e) {
        return offer(e);
    }

    @Override
    public boolean offer(E e) {
        if (e == null) {
            throw new NullPointerException();
        }
        Node<E> n = new Node<>();
        n.item = e;
        tail.next = n;
        tail = n;
        return true;
    }

    private Node<E> first() {
        Node<E> n = head.next;
        while (n != null && n.item == null) {
            head = n;
            n = n.next;
        }
        return n;
    }

    @Override
    public E poll() {
        Node<E> n = first();
        if (n == null) {
            return null;
        }
        E e = n.item;
        n.item = null;
        head = n;
        return e;
    }

    @Override
    public E peek() {
        Node<E> n = first();
        return n == null ? null : n.item;
    }

    @Override
    public boolean isEmpty() {
        return first() == null;
    }

    @Override
    public int size() {
        int k = 0;
        for (Node<E> n = first(); n != null; n = n.next) {
            if (n.item != null) {
                k++;
            }
        }
        return k;
    }

    @Override
    public boolean contains(Object o) {
        for (Node<E> n = first(); n != null; n = n.next) {
            if (n.item != null && n.item.equals(o)) {
                return true;
            }
        }
        return false;
    }

    private void unlink(Node<E> gone) {
        gone.item = null;
        for (Node<E> n = head; n.next != null; n = n.next) {
            if (n.next == gone) {
                n.next = gone.next;
                if (tail == gone) {
                    tail = n;
                    // an iterator on the last node must still see what is added after it
                    gone.next = n;
                }
                return;
            }
        }
    }

    @Override
    public boolean remove(Object o) {
        for (Node<E> n = first(); n != null; n = n.next) {
            if (n.item != null && n.item.equals(o)) {
                unlink(n);
                return true;
            }
        }
        return false;
    }

    @Override
    public TIterator<E> iterator() {
        return new TIterator<>() {
            private Node<E> next = first();
            private E item = next == null ? null : next.item;
            private Node<E> last;

            @Override
            public boolean hasNext() {
                return item != null;
            }

            @Override
            public E next() {
                if (item == null) {
                    throw new TNoSuchElementException();
                }
                E e = item;
                last = next;
                do {
                    next = next.next;
                } while (next != null && next.item == null);
                item = next == null ? null : next.item;
                return e;
            }

            @Override
            public void remove() {
                if (last == null) {
                    throw new IllegalStateException();
                }
                if (last.item != null) {
                    unlink(last);
                }
                last = null;
            }
        };
    }
}
