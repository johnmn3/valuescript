/*
 *  Copyright 2026 the TeaVM sister (spike patch).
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
package org.teavm.backend.c.intrinsic.reflection;

import java.util.Set;
import org.teavm.ast.InvocationExpr;
import org.teavm.backend.c.intrinsic.Intrinsic;
import org.teavm.backend.c.intrinsic.IntrinsicContext;
import org.teavm.model.MethodReference;
import org.teavm.model.ValueType;

// spike patch (docs/chicory-selfhost/STATUS.md, native runner): the reflection types the C backend generates no
// metadata for. Every method of these classes is native (org.teavm.runtime.reflect), and an instance is only ever
// obtained through an accessor ClassReflectionInfoIntrinsic compiles to abort() (its counts are 0), so each call
// compiles to teavm_unreflected (core.c: names the call on stderr, then abort()) in a typed C expression.
public class UnreflectedIntrinsic implements Intrinsic {
    private static final String PKG = "org.teavm.runtime.reflect.";
    private static final Set<String> CLASSES = Set.of(
            PKG + "MethodInfo", PKG + "MethodReflectionInfo", PKG + "FieldReflectionInfo",
            PKG + "GenericTypeInfo", PKG + "TypeVariableInfo", PKG + "ParameterizedTypeInfo",
            PKG + "GenericArrayInfo", PKG + "WildcardTypeInfo", PKG + "RawTypeInfo",
            PKG + "TypeVariableReference");

    @Override
    public boolean canHandle(MethodReference method) {
        return CLASSES.contains(method.getClassName());
    }

    @Override
    public void apply(IntrinsicContext context, InvocationExpr invocation) {
        abortExpr(context, invocation);
    }

    static void abortExpr(IntrinsicContext context, InvocationExpr invocation) {
        context.includes().includePath("core.h");
        var m = invocation.getMethod();
        String call = "teavm_unreflected(\"" + m.getClassName().substring(m.getClassName().lastIndexOf('.') + 1)
                + "." + m.getName() + "\")";
        ValueType result = m.getReturnType();
        if (result == ValueType.VOID) {
            context.writer().print(call);
        } else if (result instanceof ValueType.Primitive) {
            context.writer().print("(" + call + ", 0)");
        } else {
            context.writer().print("(" + call + ", (void*) 0)");
        }
    }
}
