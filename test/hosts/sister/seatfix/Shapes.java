package seatfix;

import java.util.AbstractList;
import java.util.AbstractMap;
import java.util.AbstractSet;
import java.util.Collections;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/**
 * A library's own collection, map, set, iterable, text, number and entry (seat_values.vs): each is an object with a method
 * of its own (`mine`), and Clojure reads each as the JVM's of its kind. The classes are of no public name, so a program
 * meets them only through what `Shapes` answers.
 */
public final class Shapes {
    private Shapes() {
    }

    /** What each of them is beside its JDK type. */
    public interface Mine {
        String mine();
    }

    static final class L extends AbstractList<Object> implements Mine {
        public Object get(int i) {
            return "abc".substring(i, i + 1);
        }

        public int size() {
            return 3;
        }

        public String mine() {
            return "list";
        }
    }

    static final class M extends AbstractMap<String, Object> implements Mine {
        public Set<Map.Entry<String, Object>> entrySet() {
            Map<String, Object> m = new TreeMap<>();
            m.put("a", 1);
            m.put("b", new L());
            return m.entrySet();
        }

        public String mine() {
            return "map";
        }
    }

    static final class S extends AbstractSet<Object> implements Mine {
        public Iterator<Object> iterator() {
            return Collections.<Object>singletonList("x").iterator();
        }

        public int size() {
            return 1;
        }

        public String mine() {
            return "set";
        }
    }

    static final class I implements Iterable<Integer>, Mine {
        public Iterator<Integer> iterator() {
            return new Iterator<Integer>() {
                private int n;

                public boolean hasNext() {
                    return true;
                }

                public Integer next() {
                    return n++;
                }
            };
        }

        public String mine() {
            return "iterable";
        }
    }

    static final class T implements CharSequence, Mine {
        public int length() {
            return 2;
        }

        public char charAt(int i) {
            return "hi".charAt(i);
        }

        public CharSequence subSequence(int a, int b) {
            return "hi".substring(a, b);
        }

        public String toString() {
            return "hi";
        }

        public String mine() {
            return "text";
        }
    }

    static final class N extends Number implements Comparable<N>, Mine {
        public int intValue() {
            return 7;
        }

        public long longValue() {
            return 7;
        }

        public float floatValue() {
            return 7;
        }

        public double doubleValue() {
            return 7.5;
        }

        public int compareTo(N o) {
            return 0;
        }

        public String mine() {
            return "number";
        }
    }

    static final class E implements Map.Entry<String, Object>, Mine {
        public String getKey() {
            return "k";
        }

        public Object getValue() {
            return 5;
        }

        public Object setValue(Object v) {
            throw new UnsupportedOperationException();
        }

        public String mine() {
            return "entry";
        }
    }

    public static List<Object> list() {
        return new L();
    }

    public static Map<String, Object> map() {
        return new M();
    }

    public static Set<Object> set() {
        return new S();
    }

    public static Iterable<Integer> iterable() {
        return new I();
    }

    public static CharSequence text() {
        return new T();
    }

    public static Number number() {
        return new N();
    }

    public static Map.Entry<String, Object> entry() {
        return new E();
    }

    /** The JDK's own, which cross by value. */
    public static Map<String, Object> jdkMap() {
        return new TreeMap<>(new M());
    }

    public static Map.Entry<String, Object> jdkEntry() {
        return new AbstractMap.SimpleEntry<>("k", 5);
    }

    /** An entry of the program's, which only a Map.Entry can be here, given back. */
    public static Object same(Map.Entry<?, ?> e) {
        return e;
    }

    /** Whether the object given is the very one of that kind: a library's object crosses as itself. */
    public static boolean isMine(Object o, String what) {
        return o instanceof Mine && ((Mine) o).mine().equals(what);
    }
}
