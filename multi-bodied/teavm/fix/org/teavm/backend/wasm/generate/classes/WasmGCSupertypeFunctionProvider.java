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
package org.teavm.backend.wasm.generate.classes;

import java.util.List;
import org.teavm.backend.wasm.model.WasmFunction;
import org.teavm.backend.wasm.model.WasmFunctionType;
import org.teavm.model.ValueType;
import org.teavm.model.classes.TagRegistry;

public interface WasmGCSupertypeFunctionProvider {
    WasmFunction getIsSupertypeFunction(ValueType type);

    WasmFunctionType getFunctionType();

    // [C0-classlib O6] Sorted tag ranges of all subtypes of the given class
    // type — the same ranges the per-type @isSupertypes function tests — so
    // method generation can inline the test at the call site instead of
    // emitting a call. Returns null when type is not a class type (the
    // caller then falls back to the function call).
    List<TagRegistry.Range> getSupertypeRanges(ValueType type);
}
