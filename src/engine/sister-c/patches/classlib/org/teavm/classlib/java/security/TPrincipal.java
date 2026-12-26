package org.teavm.classlib.java.security;


// THE SISTER'S: java.security.Principal, which TeaVM 0.14.1 lacks.
public interface TPrincipal {
    @Override
    boolean equals(Object another);

    @Override
    String toString();

    @Override
    int hashCode();

    String getName();
}
