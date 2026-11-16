/*
 *  Copyright 2026 the atom.broker authors.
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
package org.teavm.backend.wasm.gc;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.teavm.junit.EachTestCompiledSeparately;
import org.teavm.junit.OnlyPlatform;
import org.teavm.junit.TeaVMTestRunner;
import org.teavm.junit.TestPlatform;

/**
 * A null held in an Object local and then stored into a more specific
 * local. wasm-gc rejects that store unless the emitter inserts ref.cast:
 * (ref null Object) is not a subtype of (ref null Box).
 */
@RunWith(TeaVMTestRunner.class)
@EachTestCompiledSeparately
@OnlyPlatform(TestPlatform.WEBASSEMBLY_GC)
public class NullRefMoveTest {
    static class Box {
        int n;
    }

    @Test
    public void nullMovedFromObjectLocal() {
        Object held = null;
        Box box = (Box) held;
        assertNull(box);
        assertNull(id(box));
    }

    @Test
    public void nullAndInstanceShareAPhi() {
        Box box = pick(true);
        assertNull(box);
        assertEquals(7, pick(false).n);
    }

    private static Box id(Box box) {
        return box;
    }

    private static Box pick(boolean none) {
        Object value = none ? null : new Box();
        if (!none) {
            ((Box) value).n = 7;
        }
        return (Box) value;
    }
}
