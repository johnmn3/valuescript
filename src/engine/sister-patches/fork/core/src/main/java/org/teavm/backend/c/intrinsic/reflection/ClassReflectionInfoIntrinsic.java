/*
 *  Copyright 2026 Alexey Andreev.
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

import org.teavm.ast.InvocationExpr;
import org.teavm.backend.c.intrinsic.Intrinsic;
import org.teavm.backend.c.intrinsic.IntrinsicContext;
import org.teavm.model.MethodReference;
import org.teavm.runtime.reflect.ClassReflectionInfo;

public class ClassReflectionInfoIntrinsic implements Intrinsic {
    @Override
    public boolean canHandle(MethodReference method) {
        return method.getClassName().equals(ClassReflectionInfo.class.getName());
    }

    @Override
    public void apply(IntrinsicContext context, InvocationExpr invocation) {
        switch (invocation.getMethod().getName()) {
            case "fieldCount":
                context.includes().includePath("reflection.h");
                context.writer().print("teavm_reflection_fieldCount((TeaVM_ClassReflection*) ");
                context.emit(invocation.getArguments().get(0));
                context.writer().print(")");
                break;
            case "field":
                context.includes().includePath("reflection.h");
                context.writer().print("(&((TeaVM_ClassReflection*) ");
                context.emit(invocation.getArguments().get(0));
                context.writer().print(")->fields->data[");
                context.emit(invocation.getArguments().get(1));
                context.writer().print("])");
                break;
            case "annotationCount":
                context.includes().includePath("reflection.h");
                context.writer().print("teavm_reflection_annotationCount((TeaVM_ClassReflection*) ");
                context.emit(invocation.getArguments().get(0));
                context.writer().print(")");
                break;
            case "annotation":
                context.includes().includePath("reflection.h");
                context.writer().print("(&((TeaVM_ClassReflection*) (");
                context.emit(invocation.getArguments().get(0));
                context.writer().print("))->annotations->data[");
                context.emit(invocation.getArguments().get(1));
                context.writer().print("])");
                break;
            // spike patch (docs/chicory-selfhost/STATUS.md, native runner): the C backend generates no method,
            // type-parameter or inner-class metadata (TeaVM_ClassReflection holds fields and annotations only), so
            // each count is 0 -- what the classlib already answers for a class without reflection -- and an
            // element accessor, reachable only past a non-zero count, stops loudly (UnreflectedIntrinsic). Before this
            // patch the C backend's compiler threw IllegalArgumentException("methodCount") for any program that
            // reaches Class.getMethod (TClass.getDeclaredMethods), e.g. Endive's OpcodeImpl.<clinit> fallback.
            case "methodCount":
            case "typeParameterCount":
            case "innerClassCount":
                context.writer().print("0");
                break;
            case "method":
            case "typeParameter":
            case "innerClass":
                UnreflectedIntrinsic.abortExpr(context, invocation);
                break;
            default:
                throw new IllegalArgumentException(invocation.getMethod().getName());
        }
    }
}
