/*
 *  Copyright 2019 konsoletyper.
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
package org.teavm.model;

import java.util.ArrayList;
import java.util.List;

public class GenericTypeParameter {
    private String name;
    private GenericValueType.Reference classBound;
    private GenericValueType.Reference[] interfaceBounds;

    public GenericTypeParameter(String name, GenericValueType.Reference classBound,
            GenericValueType.Reference[] interfaceBounds) {
        this.name = name;
        this.classBound = classBound;
        // R1 pre-step fix (2026-11-13): a type parameter without interface
        // bounds arrives with a null array on some construction paths, and
        // the null then NPEd extractAllBounds() (List.of(null)) inside
        // ReflectionMetadataGenerator.generateTypeParameters — the defect
        // that forced the reflection supplier to exclude every generic
        // class. Normalise null to the empty array at construction and
        // guard the accessors, so no path can observe the null.
        this.interfaceBounds = interfaceBounds != null
                ? interfaceBounds.clone()
                : new GenericValueType.Reference[0];
    }

    public String getName() {
        return name;
    }

    public GenericValueType.Reference getClassBound() {
        return classBound;
    }

    public GenericValueType.Reference[] getInterfaceBounds() {
        return interfaceBounds != null ? interfaceBounds.clone() : new GenericValueType.Reference[0];
    }

    public List<GenericValueType.Reference> extractAllBounds() {
        var bounds = new ArrayList<GenericValueType.Reference>();
        if (classBound != null && !isTrivialBound(classBound)) {
            bounds.add(classBound);
        }
        if (interfaceBounds != null) {
            bounds.addAll(List.of(interfaceBounds));
        }
        return bounds;
    }

    public static boolean isTrivialBound(GenericValueType.Reference bound) {
        return bound instanceof GenericValueType.Object
                && ((GenericValueType.Object) bound).getFullClassName().equals("java.lang.Object");
    }
}
