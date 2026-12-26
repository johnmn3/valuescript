/*
 *  Copyright 2014 Alexey Andreev.
 *
 *  Licensed under the Apache License, Version 2.0 (the "License");
 *  you may not use this file except in compliance with the License.
 *  You may obtain a copy of the License at
 *
 *       http://www.apache.org/licenses/LICENSE-2.0
 *
 *  Unless required by applicable law or agreed to in writing, software
 *  distributed under the License is distributed on an "AS IS" BASIS,
 *  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 *  See the License for the specific language governing permissions and
 *  limitations under the License.
 */
// THE SISTER'S: the read-only views java.util.Collections answers for sequenced, sorted and navigable collections
// (TCollections, this directory). Reads ask the wrapped collection, views of it are wrapped too, writes throw.
package org.teavm.classlib.java.util;

import org.teavm.classlib.java.util.TMap.Entry;

final class TReadOnlyViews {
    private TReadOnlyViews() {
    }

    static UnsupportedOperationException no() {
        return new UnsupportedOperationException();
    }

    static <T> TIterator<T> reads(TIterator<? extends T> i) {
        return new TIterator<>() {
            @Override public boolean hasNext() {
                return i.hasNext();
            }
            @Override public T next() {
                return i.next();
            }
            @Override public void remove() {
                throw no();
            }
        };
    }

    static <K, V> Entry<K, V> entry(Entry<? extends K, ? extends V> e) {
        return e == null ? null : new TAbstractMap.SimpleImmutableEntry<K, V>(e.getKey(), e.getValue());
    }

    static class SequencedCollection<T> extends TAbstractCollection<T> implements TSequencedCollection<T> {
        private final TSequencedCollection<? extends T> c;

        SequencedCollection(TSequencedCollection<? extends T> c) {
            this.c = TObjects.requireNonNull(c);
        }
        @Override public int size() {
            return c.size();
        }
        @Override public boolean contains(Object o) {
            return c.contains(o);
        }
        @Override public TIterator<T> iterator() {
            return reads(c.iterator());
        }
        @Override public TSequencedCollection<T> reversed() {
            return new SequencedCollection<>(c.reversed());
        }
        @Override public boolean remove(Object o) {
            throw no();
        }
        @Override public boolean removeAll(TCollection<?> o) {
            throw no();
        }
        @Override public boolean retainAll(TCollection<?> o) {
            throw no();
        }
        @Override public void clear() {
            throw no();
        }
        @Override public T removeFirst() {
            throw no();
        }
        @Override public T removeLast() {
            throw no();
        }
    }

    static class SequencedSet<T> extends TAbstractSet<T> implements TSequencedSet<T> {
        private final TSequencedSet<? extends T> s;

        SequencedSet(TSequencedSet<? extends T> s) {
            this.s = TObjects.requireNonNull(s);
        }
        @Override public int size() {
            return s.size();
        }
        @Override public boolean contains(Object o) {
            return s.contains(o);
        }
        @Override public TIterator<T> iterator() {
            return reads(s.iterator());
        }
        @Override public TSequencedSet<T> reversed() {
            return new SequencedSet<>(s.reversed());
        }
        @Override public boolean remove(Object o) {
            throw no();
        }
        @Override public boolean removeAll(TCollection<?> o) {
            throw no();
        }
        @Override public boolean retainAll(TCollection<?> o) {
            throw no();
        }
        @Override public void clear() {
            throw no();
        }
        @Override public T removeFirst() {
            throw no();
        }
        @Override public T removeLast() {
            throw no();
        }
    }

    static class SortedSet<T> extends SequencedSet<T> implements TSortedSet<T> {
        private final TSortedSet<T> s;

        SortedSet(TSortedSet<T> s) {
            super(s);
            this.s = s;
        }
        @Override public TComparator<? super T> comparator() {
            return s.comparator();
        }
        @Override public TSortedSet<T> subSet(T from, T to) {
            return new SortedSet<>(s.subSet(from, to));
        }
        @Override public TSortedSet<T> headSet(T to) {
            return new SortedSet<>(s.headSet(to));
        }
        @Override public TSortedSet<T> tailSet(T from) {
            return new SortedSet<>(s.tailSet(from));
        }
        @Override public T first() {
            return s.first();
        }
        @Override public T last() {
            return s.last();
        }
        @Override public T getFirst() {
            return s.first();
        }
        @Override public T getLast() {
            return s.last();
        }
        @Override public T removeFirst() {
            first();
            throw no();
        }
        @Override public T removeLast() {
            last();
            throw no();
        }
        @Override public TSortedSet<T> reversed() {
            return new SortedSet<>(s.reversed());
        }
    }

    static class NavigableSet<T> extends SortedSet<T> implements TNavigableSet<T> {
        private final TNavigableSet<T> s;

        NavigableSet(TNavigableSet<T> s) {
            super(s);
            this.s = s;
        }
        @Override public T lower(T e) {
            return s.lower(e);
        }
        @Override public T floor(T e) {
            return s.floor(e);
        }
        @Override public T ceiling(T e) {
            return s.ceiling(e);
        }
        @Override public T higher(T e) {
            return s.higher(e);
        }
        @Override public T pollFirst() {
            throw no();
        }
        @Override public T pollLast() {
            throw no();
        }
        @Override public T removeFirst() {
            first();
            throw no();
        }
        @Override public T removeLast() {
            last();
            throw no();
        }
        @Override public TNavigableSet<T> descendingSet() {
            return new NavigableSet<>(s.descendingSet());
        }
        @Override public TNavigableSet<T> reversed() {
            return descendingSet();
        }
        @Override public TIterator<T> descendingIterator() {
            return reads(s.descendingIterator());
        }
        @Override public TNavigableSet<T> subSet(T from, boolean fromInclusive, T to, boolean toInclusive) {
            return new NavigableSet<>(s.subSet(from, fromInclusive, to, toInclusive));
        }
        @Override public TNavigableSet<T> headSet(T to, boolean inclusive) {
            return new NavigableSet<>(s.headSet(to, inclusive));
        }
        @Override public TNavigableSet<T> tailSet(T from, boolean inclusive) {
            return new NavigableSet<>(s.tailSet(from, inclusive));
        }
    }

    static class SequencedMap<K, V> extends TAbstractMap<K, V> implements TSequencedMap<K, V> {
        private final TSequencedMap<? extends K, ? extends V> m;

        SequencedMap(TSequencedMap<? extends K, ? extends V> m) {
            this.m = TObjects.requireNonNull(m);
        }
        @Override public int size() {
            return m.size();
        }
        @Override public boolean containsKey(Object key) {
            return m.containsKey(key);
        }
        @Override public V get(Object key) {
            return m.get(key);
        }
        @Override public TSet<K> keySet() {
            return TCollections.unmodifiableSet(m.keySet());
        }
        @Override public TCollection<V> values() {
            return TCollections.unmodifiableCollection(m.values());
        }
        @Override public TSet<Entry<K, V>> entrySet() {
            return TCollections.unmodifiableMapEntrySet(m.entrySet());
        }
        @Override public V remove(Object key) {
            throw no();
        }
        @Override public void clear() {
            throw no();
        }
        @Override public Entry<K, V> firstEntry() {
            return entry(m.firstEntry());
        }
        @Override public Entry<K, V> lastEntry() {
            return entry(m.lastEntry());
        }
        @Override public Entry<K, V> pollFirstEntry() {
            throw no();
        }
        @Override public Entry<K, V> pollLastEntry() {
            throw no();
        }
        @Override public TSequencedMap<K, V> reversed() {
            return new SequencedMap<>(m.reversed());
        }
        @Override public TSequencedSet<K> sequencedKeySet() {
            return new SequencedSet<>(m.sequencedKeySet());
        }
        @Override public TSequencedCollection<V> sequencedValues() {
            return new SequencedCollection<>(m.sequencedValues());
        }
        @Override public TSequencedSet<Entry<K, V>> sequencedEntrySet() {
            TLinkedHashSet<Entry<K, V>> all = new TLinkedHashSet<>();
            for (TIterator<Entry<K, V>> i = entrySet().iterator(); i.hasNext();) {
                all.add(i.next());
            }
            return new SequencedSet<>(all);
        }
    }

    static class SortedMap<K, V> extends SequencedMap<K, V> implements TSortedMap<K, V> {
        private final TSortedMap<K, ? extends V> m;

        SortedMap(TSortedMap<K, ? extends V> m) {
            super(m);
            this.m = m;
        }
        @Override public TComparator<? super K> comparator() {
            return m.comparator();
        }
        @Override public TSortedMap<K, V> subMap(K from, K to) {
            return new SortedMap<>(m.subMap(from, to));
        }
        @Override public TSortedMap<K, V> headMap(K to) {
            return new SortedMap<>(m.headMap(to));
        }
        @Override public TSortedMap<K, V> tailMap(K from) {
            return new SortedMap<>(m.tailMap(from));
        }
        @Override public K firstKey() {
            return m.firstKey();
        }
        @Override public K lastKey() {
            return m.lastKey();
        }
    }

    static class NavigableMap<K, V> extends SortedMap<K, V> implements TNavigableMap<K, V> {
        private final TNavigableMap<K, ? extends V> m;

        NavigableMap(TNavigableMap<K, ? extends V> m) {
            super(m);
            this.m = m;
        }
        @Override public Entry<K, V> lowerEntry(K key) {
            return entry(m.lowerEntry(key));
        }
        @Override public K lowerKey(K key) {
            return m.lowerKey(key);
        }
        @Override public Entry<K, V> floorEntry(K key) {
            return entry(m.floorEntry(key));
        }
        @Override public K floorKey(K key) {
            return m.floorKey(key);
        }
        @Override public Entry<K, V> ceilingEntry(K key) {
            return entry(m.ceilingEntry(key));
        }
        @Override public K ceilingKey(K key) {
            return m.ceilingKey(key);
        }
        @Override public Entry<K, V> higherEntry(K key) {
            return entry(m.higherEntry(key));
        }
        @Override public K higherKey(K key) {
            return m.higherKey(key);
        }
        @Override public TNavigableMap<K, V> descendingMap() {
            return new NavigableMap<>(m.descendingMap());
        }
        @Override public TNavigableMap<K, V> reversed() {
            return descendingMap();
        }
        @Override public TNavigableSet<K> navigableKeySet() {
            return new NavigableSet<>(m.navigableKeySet());
        }
        @Override public TNavigableSet<K> descendingKeySet() {
            return new NavigableSet<>(m.descendingKeySet());
        }
        @Override public TSequencedSet<K> sequencedKeySet() {
            return navigableKeySet();
        }
        @Override public TNavigableMap<K, V> subMap(K from, boolean fromInclusive, K to, boolean toInclusive) {
            return new NavigableMap<>(m.subMap(from, fromInclusive, to, toInclusive));
        }
        @Override public TNavigableMap<K, V> headMap(K to, boolean inclusive) {
            return new NavigableMap<>(m.headMap(to, inclusive));
        }
        @Override public TNavigableMap<K, V> tailMap(K from, boolean inclusive) {
            return new NavigableMap<>(m.tailMap(from, inclusive));
        }
    }
}
