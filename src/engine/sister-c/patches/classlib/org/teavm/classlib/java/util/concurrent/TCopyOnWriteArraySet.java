package org.teavm.classlib.java.util.concurrent;

import java.io.Serializable;
import org.teavm.classlib.java.util.TAbstractSet;
import org.teavm.classlib.java.util.TCollection;
import org.teavm.classlib.java.util.TIterator;

// THE SISTER'S: java.util.concurrent.CopyOnWriteArraySet, which TeaVM 0.14.1 lacks.
public class TCopyOnWriteArraySet<E> extends TAbstractSet<E> implements Serializable {
    private final TCopyOnWriteArrayList<E> all = new TCopyOnWriteArrayList<>();

    public TCopyOnWriteArraySet() {
    }

    public TCopyOnWriteArraySet(TCollection<? extends E> c) {
        addAll(c);
    }

    @Override
    public int size() {
        return all.size();
    }

    @Override
    public boolean contains(Object o) {
        return all.contains(o);
    }

    @Override
    public boolean add(E e) {
        return !all.contains(e) && all.add(e);
    }

    @Override
    public boolean remove(Object o) {
        return all.remove(o);
    }

    @Override
    public void clear() {
        all.clear();
    }

    // the list's iterator reads a copy and refuses remove, so these are its own
    @Override
    public boolean removeAll(TCollection<?> c) {
        return all.removeAll(c);
    }

    @Override
    public boolean retainAll(TCollection<?> c) {
        return all.retainAll(c);
    }

    @Override
    public TIterator<E> iterator() {
        return all.iterator();
    }
}
