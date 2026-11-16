### src/eve/flat.cljc: 9 top-level forms, 2893 B selected
- form: `defn`×7, `catch`×1, `defn-`×1, `requiring-resolve`×1, `try`×1

### src/eve/flat/source.cljc: 3 top-level forms, 1188 B selected
- form: `defprotocol`×2

### src/eve/flat/sio.cljc: 12 top-level forms, 5671 B selected
- import: `java.util.Arrays`×1
- static: `Arrays/copyOf`×3, `System/arraycopy`×2, `Arrays/binarySearch`×1, `Arrays/copyOfRange`×1
- ctor: `FlatSio`×2
- hint: `long`×7, `bytes`×3
- form: `aset`×9, `aget`×8, `alength`×5, `defn`×5, `set!`×5, `defn-`×3, `defprotocol`×2, `int-array`×2, `byte-array`×1, `deftype`×1, `satisfies?`×1

### src/eve/flat/contract.cljc: 38 top-level forms, 5350 B selected
- form: `def`×18, `defn`×12, `defn-`×7, `aget`×1, `aset`×1

### src/eve/flat/image.cljc: 44 top-level forms, 21788 B selected
- import: `java.util.ArrayDeque`×1, `java.util.Arrays`×1
- static: `Arrays/copyOf`×9, `System/arraycopy`×3, `Arrays/fill`×2, `java.util.Arrays/fill`×1
- ctor: `Image`×3, `ArrayDeque`×1
- fqcn: `clojure.lang.IAtom`×1, `java.util.Arrays`×1
- method: `.-boff`×2, `.-bs`×2, `.-bsz`×2, `.-length`×2, `.-root`×2, `.-rown`×1, `.-rpos`×1, `.-rtgt`×1, `.-src`×1, `.isEmpty`×1, `.pop`×1, `.push`×1
- hint: `long`×46, `ints`×15, `Image`×7, `bytes`×7, `objects`×4
- form: `aget`×79, `aset`×35, `defn-`×23, `int-array`×20, `loop`×15, `defn`×14, `alength`×11, `case`×5, `def`×4, `instance?`×2, `byte-array`×1, `declare`×1, `deftype`×1, `object-array`×1, `satisfies?`×1

### src/eve/flat/chunk.cljc: 178 top-level forms, 78537 B selected
- import: `java.util.ArrayList`×1, `java.util.Arrays`×1, `java.util.HashMap`×1
- static: `Float/intBitsToFloat`×2, `Class/forName`×1, `Double/doubleToRawLongBits`×1, `Double/longBitsToDouble`×1, `Float/floatToRawIntBits`×1, `Integer/MAX_VALUE`×1, `Integer/MIN_VALUE`×1, `java.security.MessageDigest/getInstance`×1
- ctor: `MetaVal`×6, `HashMap`×4, `TypedVal`×4, `clojure.lang.MapEntry`×3, `clojure.lang.SeqIterator`×3, `Buf`×2, `Ctx`×2, `IllegalStateException`×2, `IndexOutOfBoundsException`×2, `BytesVal`×1, `Exception`×1, `IllegalArgumentException`×1
- fqcn: `clojure.lang.MapEntry`×6, `clojure.lang.IObj`×5, `clojure.lang.IReduce`×4, `clojure.lang.IReduceInit`×4, `clojure.lang.SeqIterator`×3, `clojure.lang.Associative`×2, `clojure.lang.Atom`×2, `clojure.lang.Counted`×2, `clojure.lang.IHashEq`×2, `clojure.lang.ILookup`×2, `clojure.lang.IPersistentCollection`×2, `clojure.lang.IPersistentList`×2, `clojure.lang.IPersistentStack`×2, `clojure.lang.IPersistentVector`×2, `clojure.lang.Indexed`×2, `clojure.lang.Seqable`×2, `java.io.Writer`×2, `java.lang.Iterable`×2, `java.util.Map`×2, `java.util.Map$Entry`×2, `clojure.lang.APersistentMap`×1, `clojure.lang.APersistentSet`×1, `clojure.lang.BigInt`×1, `clojure.lang.ExceptionInfo`×1, `clojure.lang.IPersistentSet`×1, `java.math.BigDecimal`×1, `java.math.BigInteger`×1, `java.security.MessageDigest`×1
- method: `.-b`×32, `.-wide`×30, `.-shapes`×13, `.-fields`×12, `.count`×12, `.-tkey`×8, `.-fp`×7, `.-inner`×7, `.-syms`×7, `.containsKey`×6, `.-types`×5, `.get`×5, `.put`×5, `.-meta`×4, `.-root`×4, `.-decodes`×3, `.-plans`×3, `.-width`×3, `.hasheq`×3, `.size`×3, `.-rdigest`×2, `.-rhq`×2, `.write`×2, `.-bs`×1, `.digest`×1, `.entrySet`×1, `.f64`×1, `.getBytes`×1, `.getKey`×1, `.getMethod`×1, `.getName`×1, `.getValue`×1, `.i64`×1, `.invoke`×1, `.key`×1, `.lastIndexOf`×1, `.off`×1, `.patchU32`×1, `.pos`×1, `.putBytes`×1, `.raw`×1, `.seek`×1, `.u16`×1, `.u32`×1, `.u8`×1, `.val`×1, `.varint`×1
- hint: `long`×94, `bytes`×41, `Ctx`×34, `TypedVal`×19, `Buf`×16, `MetaVal`×10, `HashMap`×6, `double`×3, `longs`×3, `Class`×2, `String`×2, `clojure.lang.Atom`×2, `clojure.lang.MapEntry`×2, `java.io.Writer`×2, `java.util.Map$Entry`×2, `BytesVal`×1, `java.util.Map`×1
- form: `defn-`×131, `instance?`×39, `defn`×33, `aget`×26, `aset`×24, `satisfies?`×22, `loop`×21, `alength`×19, `declare`×17, `catch`×13, `try`×13, `byte-array`×9, `case`×9, `defprotocol`×8, `deftype`×8, `set!`×8, `def`×5, `object-array`×3, `defmacro`×2, `defonce`×2, `proxy`×2, `definterface`×1, `into-array`×1, `letfn`×1, `long-array`×1

### src/eve/flat/check.cljc: 35 top-level forms, 25760 B selected
- ctor: `CheckedBytes`×1
- method: `.-buf`×2
- hint: `CheckedBytes`×2, `bytes`×1
- form: `defn-`×22, `def`×6, `case`×5, `loop`×5, `defn`×4, `aget`×1, `alength`×1, `declare`×1, `deftype`×1, `instance?`×1

### src/eve/flat/build.cljc: 2 top-level forms, 21914 B selected
- import: `java.util.ArrayList`×1, `java.util.Arrays`×1, `java.util.HashMap`×1
- static: `Arrays/copyOf`×3, `System/arraycopy`×3, `Arrays/copyOfRange`×1
- ctor: `ArrayList`×3, `HashMap`×2, `BuildSio`×1
- method: `.get`×9, `.add`×4, `.size`×4, `.tail`×4, `.appendRaw`×3, `.put`×2, `.allocCount`×1, `.allocations`×1, `.blockSize`×1, `.buf`×1, `.seal`×1
- hint: `bytes`×25, `IBuildSio`×12, `long`×9, `ArrayList`×8, `HashMap`×2, `boolean`×1
- form: `defn-`×23, `alength`×21, `loop`×17, `aget`×13, `aset`×12, `defn`×9, `set!`×5, `byte-array`×4, `case`×4, `satisfies?`×4, `volatile!`×3, `declare`×1, `def`×1, `definterface`×1, `deftype`×1, `object-array`×1

### src/eve/flat/place.cljc: 17 top-level forms, 18230 B selected
- import: `java.util.Arrays`×1
- static: `java.util.Arrays/sort`×2, `Arrays/copyOfRange`×1, `Long/MAX_VALUE`×1, `System/arraycopy`×1
- fqcn: `java.util.Arrays`×2
- hint: `bytes`×6, `long`×6, `ints`×3, `longs`×2, `booleans`×1
- form: `aget`×85, `aset`×42, `long-array`×18, `int-array`×11, `defn-`×9, `defn`×6, `loop`×6, `catch`×2, `try`×2, `alength`×1, `def`×1, `letfn`×1, `object-array`×1, `volatile!`×1

### src/eve/flat/freeze.cljc: 43 top-level forms, 20408 B selected
- ctor: `BasedValue`×6, `ConcatBatch`×6, `IndexOutOfBoundsException`×3, `IllegalArgumentException`×2, `IllegalStateException`×2, `clojure.lang.MapEntry`×2, `UnsupportedOperationException`×1
- fqcn: `clojure.lang.Associative`×3, `clojure.lang.IHashEq`×3, `clojure.lang.ILookup`×3, `clojure.lang.IPersistentCollection`×3, `clojure.lang.Indexed`×3, `clojure.lang.Seqable`×3, `clojure.lang.Counted`×2, `clojure.lang.IMeta`×2, `clojure.lang.IObj`×2, `clojure.lang.IPersistentVector`×2, `clojure.lang.MapEntry`×2, `clojure.lang.IPersistentStack`×1
- method: `.-hdr`×3, `.-sio`×3, `.containsKey`×2, `.equals`×2, `.-cells`×1, `.-handles`×1
- hint: `long`×14, `bytes`×10, `FrozenValue`×3
- form: `defn`×19, `aset`×9, `instance?`×9, `aget`×6, `byte-array`×6, `defn-`×6, `loop`×6, `satisfies?`×6, `catch`×3, `declare`×3, `def`×3, `deftype`×3, `try`×3, `alength`×2, `case`×1, `object-array`×1

### src/eve/flat/sister.cljc: 31 top-level forms, 13666 B selected
- static: `Double/longBitsToDouble`×1, `Float/intBitsToFloat`×1
- hint: `long`×1
- form: `defn`×15, `satisfies?`×9, `defn-`×8, `defonce`×5, `case`×2, `catch`×1, `declare`×1, `defprotocol`×1, `loop`×1, `requiring-resolve`×1, `try`×1

### src/eve/flat/column.cljc: 27 top-level forms, 25263 B selected
- import: `java.nio.ByteBuffer`×1, `java.nio.ByteOrder`×1
- static: `ByteBuffer/wrap`×3, `ByteOrder/LITTLE_ENDIAN`×3, `System/arraycopy`×3, `Double/longBitsToDouble`×1, `Float/intBitsToFloat`×1
- ctor: `String`×1
- fqcn: `clojure.lang.BigInt`×1, `java.math.BigDecimal`×1, `java.math.BigInteger`×1
- method: `.asReadOnlyBuffer`×6, `.order`×3, `.putLong`×2, `.asDoubleBuffer`×1, `.asFloatBuffer`×1, `.asIntBuffer`×1, `.asLongBuffer`×1, `.asShortBuffer`×1, `.getBytes`×1, `.getDouble`×1, `.getFloat`×1, `.getInt`×1, `.getLong`×1, `.putDouble`×1, `.putFloat`×1, `.putInt`×1, `.putShort`×1
- hint: `long`×34, `bytes`×21, `ByteBuffer`×6, `String`×1
- form: `loop`×24, `defn-`×23, `aset`×20, `defn`×15, `alength`×11, `case`×10, `instance?`×5, `byte-array`×3, `aget`×2, `declare`×2, `def`×1

### src/eve/flat/container.cljc: 40 top-level forms, 12279 B selected
- import: `java.io.ByteArrayOutputStream`×1, `java.util.Arrays`×1, `java.util.zip.Deflater`×1, `java.util.zip.Inflater`×1
- static: `Arrays/copyOfRange`×1, `System/arraycopy`×1
- ctor: `ByteArrayOutputStream`×4, `Deflater`×2, `Inflater`×1
- method: `.write`×7, `.toByteArray`×4, `.end`×3, `.finished`×3, `.setInput`×3, `.deflate`×2, `.finish`×2, `.inflate`×1
- hint: `bytes`×37, `long`×28, `ByteArrayOutputStream`×2
- form: `defn`×19, `alength`×16, `defn-`×14, `loop`×8, `def`×6, `byte-array`×5, `aset`×2, `aget`×1

### src/eve/flat/io.cljc: 23 top-level forms, 8129 B selected
- import: `java.io.ByteArrayInputStream`×1, `java.io.ByteArrayOutputStream`×1, `java.io.Closeable`×1, `java.io.File`×1, `java.io.InputStream`×1, `java.io.OutputStream`×1, `java.util.Arrays`×1
- static: `Arrays/copyOf`×1
- ctor: `File`×2, `ByteArrayInputStream`×1, `ByteArrayOutputStream`×1, `Reader`×1, `Writer`×1, `java.io.FileInputStream`×1, `java.io.FileOutputStream`×1
- fqcn: `java.io.FileInputStream`×1, `java.io.FileOutputStream`×1
- method: `.write`×5, `.close`×3, `.flush`×2, `.read`×1, `.toByteArray`×1
- hint: `bytes`×6, `InputStream`×4, `OutputStream`×4, `Reader`×4, `Writer`×3, `long`×1
- form: `defn`×11, `defn-`×6, `alength`×5, `aget`×4, `byte-array`×2, `defprotocol`×2, `deftype`×2, `instance?`×2, `loop`×2, `set!`×2, `def`×1

### src/eve/flat/stream.cljc: 35 top-level forms, 28483 B selected
- import: `eve.deftype_proto.alloc.JvmSlabCtx`×1, `java.io.ByteArrayOutputStream`×1, `java.util.ArrayList`×1, `java.util.Arrays`×1
- static: `System/arraycopy`×9, `Arrays/copyOfRange`×3, `Arrays/copyOf`×1, `Long/MAX_VALUE`×1
- ctor: `ArrayList`×7, `Long`×3, `Integer`×2, `java.util.HashMap`×2
- fqcn: `java.util.HashMap`×2
- method: `.size`×13, `.add`×10, `.-cells`×8, `.get`×5, `.-sio`×3, `.-arrs`×2, `.-bases`×2, `.-block_sizes`×2, `.-resolved`×2, `.-sizes`×2, `.put`×2, `.-root`×1, `.clear`×1, `.remove`×1
- hint: `objects`×61, `longs`×28, `long`×25, `bytes`×13, `ints`×6, `ArrayList`×3, `Cursor`×3, `Frames`×3, `Idx`×3, `booleans`×3, `JvmSlabCtx`×2
- form: `aget`×243, `aset`×88, `long-array`×24, `defn-`×21, `alength`×17, `object-array`×13, `int-array`×12, `loop`×8, `defn`×7, `catch`×5, `try`×5, `byte-array`×4, `deftype`×3, `instance?`×2, `satisfies?`×2, `declare`×1, `def`×1, `defmacro`×1, `letfn`×1

### src/eve/flat/transfer.cljc: 39 top-level forms, 23346 B selected
- import: `eve.deftype_proto.alloc.JvmSlabCtx`×1, `java.util.ArrayDeque`×1, `java.util.ArrayList`×1, `java.util.Arrays`×1, `java.util.HashMap`×1
- static: `Arrays/copyOf`×1, `Integer/bitCount`×1
- ctor: `Long`×2, `ArrayDeque`×1, `ArrayList`×1, `HashMap`×1, `Integer`×1
- method: `.get`×2, `.push`×2, `.size`×2, `.-block_sizes`×1, `.add`×1, `.isEmpty`×1, `.pop`×1, `.put`×1, `.set`×1
- hint: `long`×41, `bytes`×16, `JvmSlabCtx`×1, `ints`×1, `longs`×1
- form: `aget`×26, `defn-`×25, `defn`×8, `aset`×7, `loop`×6, `satisfies?`×6, `catch`×5, `try`×5, `case`×4, `def`×4, `long-array`×4, `alength`×3, `byte-array`×3, `declare`×1, `instance?`×1, `requiring-resolve`×1, `volatile!`×1

### src/eve/flat/transit.cljc: 2 top-level forms, 2316 B selected
- static: `Class/forName`×1
- method: `.-handles`×1
- form: `defn-`×4, `defn`×3, `instance?`×3, `requiring-resolve`×2, `def`×1

### ALL FILES
- import (15 distinct): `java.util.Arrays`×9, `java.util.ArrayList`×4, `java.io.ByteArrayOutputStream`×3, `java.util.HashMap`×3, `eve.deftype_proto.alloc.JvmSlabCtx`×2, `java.util.ArrayDeque`×2, `java.io.ByteArrayInputStream`×1, `java.io.Closeable`×1, `java.io.File`×1, `java.io.InputStream`×1, `java.io.OutputStream`×1, `java.nio.ByteBuffer`×1, `java.nio.ByteOrder`×1, `java.util.zip.Deflater`×1, `java.util.zip.Inflater`×1
- static (19 distinct): `System/arraycopy`×22, `Arrays/copyOf`×18, `Arrays/copyOfRange`×7, `Float/intBitsToFloat`×4, `ByteBuffer/wrap`×3, `ByteOrder/LITTLE_ENDIAN`×3, `Double/longBitsToDouble`×3, `Arrays/fill`×2, `Class/forName`×2, `Long/MAX_VALUE`×2, `java.util.Arrays/sort`×2, `Arrays/binarySearch`×1, `Double/doubleToRawLongBits`×1, `Float/floatToRawIntBits`×1, `Integer/MAX_VALUE`×1, `Integer/MIN_VALUE`×1, `Integer/bitCount`×1, `java.security.MessageDigest/getInstance`×1, `java.util.Arrays/fill`×1
- ctor (34 distinct): `ArrayList`×11, `HashMap`×7, `BasedValue`×6, `ConcatBatch`×6, `MetaVal`×6, `ByteArrayOutputStream`×5, `IndexOutOfBoundsException`×5, `Long`×5, `clojure.lang.MapEntry`×5, `IllegalStateException`×4, `TypedVal`×4, `IllegalArgumentException`×3, `Image`×3, `Integer`×3, `clojure.lang.SeqIterator`×3, `ArrayDeque`×2, `Buf`×2, `Ctx`×2, `Deflater`×2, `File`×2, `FlatSio`×2, `java.util.HashMap`×2, `BuildSio`×1, `ByteArrayInputStream`×1, `BytesVal`×1, `CheckedBytes`×1, `Exception`×1, `Inflater`×1, `Reader`×1, `String`×1, `UnsupportedOperationException`×1, `Writer`×1, `java.io.FileInputStream`×1, `java.io.FileOutputStream`×1
- fqcn (34 distinct): `clojure.lang.MapEntry`×8, `clojure.lang.IObj`×7, `clojure.lang.Associative`×5, `clojure.lang.IHashEq`×5, `clojure.lang.ILookup`×5, `clojure.lang.IPersistentCollection`×5, `clojure.lang.Indexed`×5, `clojure.lang.Seqable`×5, `clojure.lang.Counted`×4, `clojure.lang.IPersistentVector`×4, `clojure.lang.IReduce`×4, `clojure.lang.IReduceInit`×4, `clojure.lang.IPersistentStack`×3, `clojure.lang.SeqIterator`×3, `java.util.Arrays`×3, `clojure.lang.Atom`×2, `clojure.lang.BigInt`×2, `clojure.lang.IMeta`×2, `clojure.lang.IPersistentList`×2, `java.io.Writer`×2, `java.lang.Iterable`×2, `java.math.BigDecimal`×2, `java.math.BigInteger`×2, `java.util.HashMap`×2, `java.util.Map`×2, `java.util.Map$Entry`×2, `clojure.lang.APersistentMap`×1, `clojure.lang.APersistentSet`×1, `clojure.lang.ExceptionInfo`×1, `clojure.lang.IAtom`×1, `clojure.lang.IPersistentSet`×1, `java.io.FileInputStream`×1, `java.io.FileOutputStream`×1, `java.security.MessageDigest`×1
- method (105 distinct): `.-b`×32, `.-wide`×30, `.size`×22, `.get`×21, `.add`×15, `.write`×14, `.-shapes`×13, `.-fields`×12, `.count`×12, `.put`×10, `.-cells`×9, `.-tkey`×8, `.containsKey`×8, `.-fp`×7, `.-inner`×7, `.-root`×7, `.-syms`×7, `.-sio`×6, `.asReadOnlyBuffer`×6, `.-types`×5, `.toByteArray`×5, `.-meta`×4, `.tail`×4, `.-block_sizes`×3, `.-bs`×3, `.-decodes`×3, `.-hdr`×3, `.-plans`×3, `.-width`×3, `.appendRaw`×3, `.close`×3, `.end`×3, `.finished`×3, `.hasheq`×3, `.order`×3, `.push`×3, `.setInput`×3, `.-arrs`×2, `.-bases`×2, `.-boff`×2, `.-bsz`×2, `.-buf`×2, `.-handles`×2, `.-length`×2, `.-rdigest`×2, `.-resolved`×2, `.-rhq`×2, `.-sizes`×2, `.deflate`×2, `.equals`×2, `.finish`×2, `.flush`×2, `.getBytes`×2, `.isEmpty`×2, `.pop`×2, `.putLong`×2, `.-rown`×1, `.-rpos`×1, `.-rtgt`×1, `.-src`×1, `.allocCount`×1, `.allocations`×1, `.asDoubleBuffer`×1, `.asFloatBuffer`×1, `.asIntBuffer`×1, `.asLongBuffer`×1, `.asShortBuffer`×1, `.blockSize`×1, `.buf`×1, `.clear`×1, `.digest`×1, `.entrySet`×1, `.f64`×1, `.getDouble`×1, `.getFloat`×1, `.getInt`×1, `.getKey`×1, `.getLong`×1, `.getMethod`×1, `.getName`×1, `.getValue`×1, `.i64`×1, `.inflate`×1, `.invoke`×1, `.key`×1, `.lastIndexOf`×1, `.off`×1, `.patchU32`×1, `.pos`×1, `.putBytes`×1, `.putDouble`×1, `.putFloat`×1, `.putInt`×1, `.putShort`×1, `.raw`×1, `.read`×1, `.remove`×1, `.seal`×1, `.seek`×1, `.set`×1, `.u16`×1, `.u32`×1, `.u8`×1, `.val`×1, `.varint`×1
- hint (36 distinct): `long`×306, `bytes`×186, `objects`×65, `Ctx`×34, `longs`×34, `ints`×25, `TypedVal`×19, `Buf`×16, `IBuildSio`×12, `ArrayList`×11, `MetaVal`×10, `HashMap`×8, `Image`×7, `ByteBuffer`×6, `InputStream`×4, `OutputStream`×4, `Reader`×4, `booleans`×4, `Cursor`×3, `Frames`×3, `FrozenValue`×3, `Idx`×3, `JvmSlabCtx`×3, `String`×3, `Writer`×3, `double`×3, `ByteArrayOutputStream`×2, `CheckedBytes`×2, `Class`×2, `clojure.lang.Atom`×2, `clojure.lang.MapEntry`×2, `java.io.Writer`×2, `java.util.Map$Entry`×2, `BytesVal`×1, `boolean`×1, `java.util.Map`×1
- form (28 distinct): `aget`×495, `defn-`×326, `aset`×249, `defn`×187, `loop`×119, `alength`×112, `instance?`×64, `def`×52, `satisfies?`×51, `long-array`×47, `int-array`×45, `case`×40, `byte-array`×38, `catch`×30, `try`×30, `declare`×28, `deftype`×20, `object-array`×20, `set!`×20, `defprotocol`×15, `defonce`×7, `requiring-resolve`×5, `volatile!`×5, `defmacro`×3, `letfn`×3, `definterface`×2, `proxy`×2, `into-array`×1
