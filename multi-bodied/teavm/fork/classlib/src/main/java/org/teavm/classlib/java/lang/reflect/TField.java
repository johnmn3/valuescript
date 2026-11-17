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

import org.teavm.classlib.PlatformDetector;
import org.teavm.classlib.java.lang.TClass;
import org.teavm.classlib.java.lang.TIllegalAccessException;
import org.teavm.classlib.java.lang.TIllegalArgumentException;
import org.teavm.classlib.java.lang.TObject;
import org.teavm.classlib.java.lang.annotation.TAnnotation;
import org.teavm.interop.Address;
import org.teavm.interop.Unmanaged;
import org.teavm.runtime.GC;
import org.teavm.runtime.reflect.AnnotationInfoUtil;
import org.teavm.runtime.reflect.ClassInfo;
import org.teavm.runtime.reflect.ClassInfoUtil;
import org.teavm.runtime.reflect.FieldInfo;
import org.teavm.runtime.reflect.ModifiersInfo;

public class TField extends TAccessibleObject implements TMember {
    private TClass<?> declaringClass;
    private FieldInfo fieldInfo;
    private TAnnotation[] declaredAnnotations;
    private TType genericType;
    private boolean genericTypeInitialized;
    // Lane U open world: a field of a run-time (late) class carries its shape here (fieldInfo == null)
    private String lateName;
    private TClass<?> lateType;
    private int lateMods;
    public Object lateData;

    public static TField late(TClass<?> decl, String name, TClass<?> type, int mods) {
        var f = new TField(decl, null);
        f.lateName = name;
        f.lateType = type;
        f.lateMods = mods;
        return f;
    }

    public TField(TClass<?> declaringClass, FieldInfo fieldInfo) {
        this.declaringClass = declaringClass;
        this.fieldInfo = fieldInfo;
    }

    @Override
    public TClass<?> getDeclaringClass() {
        return declaringClass;
    }

    @Override
    public String getName() {
        if (fieldInfo == null) {
            return lateName;
        }
        return fieldInfo.name().getStringObject();
    }

    @Override
    public int getModifiers() {
        if (fieldInfo == null) {
            return lateMods;
        }
        return fieldInfo.modifiers() & ModifiersInfo.JVM_FLAGS_MASK;
    }

    public boolean isEnumConstant() {
        return fieldInfo != null && (fieldInfo.modifiers() & ModifiersInfo.ENUM) != 0;
    }

    @Override
    public boolean isSynthetic() {
        return fieldInfo != null && (fieldInfo.modifiers() & ModifiersInfo.SYNTHETIC) != 0;
    }

    public TClass<?> getType() {
        if (fieldInfo == null) {
            return lateType;
        }
        return (TClass<?>) (Object) ClassInfoUtil.resolve(fieldInfo.type()).classObject();
    }

    public TType getGenericType() {
        if (!genericTypeInitialized) {
            genericTypeInitialized = true;
            if (fieldInfo == null) {
                genericType = getType();
                return genericType;
            }
            var reflectionInfo = fieldInfo.reflection();
            if (reflectionInfo != null && reflectionInfo.genericType() != null) {
                genericType = TGenericTypeFactory.create(declaringClass, reflectionInfo.genericType());
            } else {
                genericType = getType();
            }
        }
        return genericType;
    }

    @Override
    public String toString() {
        StringBuilder sb = new StringBuilder();
        sb.append(TModifier.toString(getModifiers()));
        if (sb.length() > 0) {
            sb.append(' ');
        }
        sb.append(getType().getName()).append(' ').append(declaringClass.getName()).append(".").append(getName());
        return sb.toString();
    }

    public Object get(Object obj) throws TIllegalArgumentException, TIllegalAccessException {
        checkGetAccess();
        checkInstance(obj);
        return getWithoutCheck(obj);
    }

    public Object getWithoutCheck(Object obj) {
        if (fieldInfo == null) {
            return org.teavm.classlib.java.lang.TLateOverlay.fieldGet(this, obj);
        }
        if ((fieldInfo.modifiers() & ModifiersInfo.STATIC) != 0) {
            declaringClass.initialize();
        }
        return fieldInfo.read(obj);
    }

    public void set(Object obj, Object value) throws TIllegalArgumentException, TIllegalAccessException {
        checkSetAccess();
        checkInstance(obj);
        setWithoutCheck(obj, value);
    }

    @Unmanaged
    public void setWithoutCheck(Object obj, Object value) {
        if (fieldInfo == null) {
            org.teavm.classlib.java.lang.TLateOverlay.fieldSet(this, obj, value);
            return;
        }
        if ((fieldInfo.modifiers() & ModifiersInfo.STATIC) != 0) {
            declaringClass.initialize();
        } else if (PlatformDetector.requiresOwnGC() && fieldInfo.type().arrayDegree() == 0
                && fieldInfo.type().classInfo().primitiveKind() == ClassInfo.PrimitiveKind.NOT) {
            GC.writeBarrier(Address.ofObject(obj).toStructure());
        }
        fieldInfo.write(obj, value);
    }

    private void checkInstance(Object obj) {
        if ((getModifiers() & TModifier.STATIC) == 0) {
            if (obj == null) {
                throw new NullPointerException();
            }
            if (!declaringClass.isInstance((TObject) obj)) {
                throw new TIllegalArgumentException();
            }
        }
    }

    public void checkGetAccess() throws TIllegalAccessException {
    }

    public void checkSetAccess() throws TIllegalAccessException {
    }

    @Override
    public TAnnotation[] getAnnotations() {
        return getDeclaredAnnotations();
    }

    @Override
    public TAnnotation[] getDeclaredAnnotations() {
        if (declaredAnnotations == null) {
            var reflectionInfo = fieldInfo == null ? null : fieldInfo.reflection();
            if (reflectionInfo != null) {
                var count = reflectionInfo.annotationCount();
                declaredAnnotations = new TAnnotation[count];
                for (var i = 0; i < count; ++i) {
                    declaredAnnotations[i] = (TAnnotation) AnnotationInfoUtil.createAnnotation(
                            reflectionInfo.annotation(i));
                }
            } else {
                declaredAnnotations = new TAnnotation[0];
            }
        }
        return declaredAnnotations.clone();
    }
}
