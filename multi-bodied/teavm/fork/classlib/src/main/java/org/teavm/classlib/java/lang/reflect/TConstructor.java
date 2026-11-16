/*
 *  Copyright 2016 Alexey Andreev.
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
package org.teavm.classlib.java.lang.reflect;

import org.teavm.classlib.java.lang.TClass;
import org.teavm.classlib.java.lang.TIllegalAccessException;
import org.teavm.classlib.java.lang.TIllegalArgumentException;
import org.teavm.classlib.java.lang.TInstantiationException;
import org.teavm.runtime.reflect.MethodInfo;
import org.teavm.runtime.reflect.ModifiersInfo;

public class TConstructor<T> extends TExecutable implements TMember {
    public TConstructor(TClass<?> declaringClass, MethodInfo methodInfo) {
        super(declaringClass, methodInfo);
    }

    /** Lane U open world: a constructor of a run-time (late) class (no MethodInfo). */
    @SuppressWarnings("unchecked")
    public static TConstructor<?> late(TClass<?> declaringClass, TClass<?>[] params, int mods) {
        var c = new TConstructor<Object>(declaringClass, null);
        c.lateParams = params;
        c.lateMods = mods;
        return c;
    }

    @Override
    public String getName() {
        return declaringClass.getSimpleName();
    }

    @Override
    public String toString() {
        StringBuilder sb = new StringBuilder();
        sb.append(TModifier.toString(getModifiers()));
        if (sb.length() > 0) {
            sb.append(' ');
        }
        sb.append(declaringClass.getName()).append('(');
        TClass<?>[] parameterTypes = getParameterTypes();
        for (int i = 0; i < parameterTypes.length; ++i) {
            if (i > 0) {
                sb.append(',');
            }
            sb.append(parameterTypes[i].getName());
        }
        return sb.append(')').toString();
    }

    @SuppressWarnings("unchecked")
    public T newInstance(Object... initargs) throws TInstantiationException, TIllegalAccessException,
            TIllegalArgumentException, TInvocationTargetException {
        if (methodInfo == null) {
            return (T) org.teavm.classlib.java.lang.TLateOverlay.construct(this, initargs == null ? new Object[0] : initargs);
        }
        if ((methodInfo.modifiers() & ModifiersInfo.ABSTRACT) != 0) {
            throw new TInstantiationException();
        }

        // C0 fix vs upstream 0.14.1: same null-varargs contract as
        // TMethod.invoke — a null initargs array means no arguments
        // (Clojure's Reflector passes null for zero-parameter constructors).
        if (initargs == null) {
            initargs = new Object[0];
        }
        if (initargs.length != methodInfo.parameterCount()) {
            throw new TIllegalArgumentException();
        }
        validateArgs(initargs);
        declaringClass.initialize();

        var instance = declaringClass.getClassInfo().newInstance();
        methodInfo.call(instance, initargs);
        return (T) instance;
    }
}
