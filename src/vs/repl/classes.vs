(ns vs.repl.classes
  "vs.repl.classes — the host classes the `vs -e` evaluator carries (toolchain/eval-any.vs), so that an everyday line that calls
   one — (.toUpperCase s), (Math/sqrt 2), (Integer/parseInt s), (java.util.UUID/randomUUID) — is answered by it and not by a
   compile of the whole program (MEASURED 2026-12-25: minutes, on a fresh install). They are the ValueScript sources of src/java and
   src/clojure/lang (`(catch clojure.lang.ExceptionInfo e …)`); no
   Java code, no JVM.

   Which: the everyday ones and what they require. The module that holds them is translated to C in one piece, and the
   translator that ships cannot take one of 27 MB (measured; 25.5 passes), so a rare class stays out: a line that names one is
   handed on to the compiled program, which has it (vs.repl.line). Out for another reason, not size: whatever starts a thread
   (java.lang.Thread, the java.util.concurrent executors and futures), which this evaluator, one thread, cannot answer for." {:vs/lang true}
  (:require [clojure.java.io] [java.io.BufferedInputStream] [java.io.BufferedOutputStream] [java.io.BufferedReader]
            [java.io.BufferedWriter] [java.io.ByteArrayInputStream] [java.io.ByteArrayOutputStream]
            [java.io.CharArrayReader] [java.io.EOFException] [java.io.File] [java.io.FileInputStream]
            [java.io.FileNotFoundException] [java.io.FileOutputStream] [java.io.FilterReader] [java.io.IOException]
            [java.io.InputStream] [java.io.InputStreamReader] [java.io.OutputStream] [java.io.OutputStreamWriter]
            [java.io.PrintWriter] [java.io.PushbackReader] [java.io.Reader] [java.io.StringReader]
            [java.io.StringWriter] [java.io.UnsupportedEncodingException] [java.io.Writer] [java.lang.Boolean]
            [java.lang.Byte] [java.lang.Character] [java.lang.Class] [java.lang.Double] [java.lang.Float]
            [java.lang.Integer] [java.lang.Long] [java.lang.Math] [java.lang.Number] [java.lang.Object]
            [java.lang.Runtime] [java.lang.Short] [java.lang.StrictMath] [java.lang.String] [java.lang.StringBuffer]
            [java.lang.StringBuilder] [java.lang.System] [java.lang.Throwable] [java.math.BigDecimal]
            [java.net.MalformedURLException] [java.net.URI] [java.net.URISyntaxException] [java.net.URL]
            [java.net.URLDecoder] [java.net.URLEncoder] [java.net.UnknownHostException] [java.nio.charset.Charset]
            [java.nio.charset.IllegalCharsetNameException] [java.nio.charset.UnsupportedCharsetException]
            [java.nio.charset.arraybytes] [java.nio.charset.cjk] [java.time.Instant] [java.util.AbstractCollection]
            [java.util.AbstractList]
            [java.util.AbstractMap] [java.util.AbstractSequentialList] [java.util.AbstractSet] [java.util.ArrayDeque]
            [java.util.ArrayList] [java.util.Arrays] [java.util.Collection] [java.util.Collections]
            [java.util.Comparator] [java.util.ConcurrentModificationException] [java.util.Date]
            [java.util.DuplicateFormatFlagsException] [java.util.EmptyStackException] [java.util.Enumeration]
            [java.util.FormatFlagsConversionMismatchException] [java.util.HashMap] [java.util.HashSet]
            [java.util.IllegalFormatArgumentIndexException] [java.util.IllegalFormatCodePointException]
            [java.util.IllegalFormatConversionException] [java.util.IllegalFormatException]
            [java.util.IllegalFormatFlagsException] [java.util.IllegalFormatPrecisionException]
            [java.util.IllegalFormatWidthException] [java.util.Iterator] [java.util.LinkedHashMap]
            [java.util.LinkedHashSet] [java.util.LinkedList] [java.util.List] [java.util.Locale] [java.util.Map]
            [java.util.Map$Entry] [java.util.MissingFormatArgumentException] [java.util.MissingFormatWidthException]
            [java.util.NoSuchElementException] [java.util.Objects] [java.util.Optional] [java.util.PriorityQueue]
            [java.util.Random] [java.util.Set] [java.util.Stack] [java.util.StringJoiner] [java.util.TimeZone]
            [java.util.TreeMap] [java.util.TreeSet] [java.util.UUID] [java.util.UnknownFormatConversionException]
            [java.util.UnknownFormatFlagsException] [java.util.Vector] [java.util.concurrent.ConcurrentHashMap]
            [java.util.concurrent.ExecutionException] [java.util.concurrent.TimeUnit]
            [java.util.concurrent.TimeoutException] [java.util.concurrent.atomic.AtomicBoolean]
            [java.util.concurrent.atomic.AtomicInteger] [java.util.concurrent.atomic.AtomicLong]
            [java.util.concurrent.atomic.AtomicReference] [java.util.function.Predicate] [java.util.regex.Matcher]
            [java.util.regex.Pattern] [java.util.regex.PatternSyntaxException] [java.util.zip.CRC32]
            [clojure.lang.AFn] [clojure.lang.APersistentMap] [clojure.lang.APersistentSet]
            [clojure.lang.APersistentVector] [clojure.lang.ASeq] [clojure.lang.ExceptionInfo] [clojure.lang.Keyword]
            [clojure.lang.LazySeq] [clojure.lang.MapEntry] [clojure.lang.Murmur3] [clojure.lang.PersistentArrayMap]
            [clojure.lang.PersistentHashMap] [clojure.lang.PersistentHashSet] [clojure.lang.PersistentList]
            [clojure.lang.PersistentVector] [clojure.lang.RT] [clojure.lang.SeqIterator] [clojure.lang.Symbol]
            [clojure.lang.Util] [clojure.lang.Var]))

;; the classes themselves: a compiled library is no namespace the program can find by its name (MEASURED 2026-12-25: `(find-ns
;; 'vs.interop)` answered nil in the evaluator that carries it), nor are its functions; so both are listed.
;; test/vs/repl_classes_test.vs holds the two lists equal to the sources
(def carried
  #{"clojure.java.io" "java.io.BufferedInputStream" "java.io.BufferedOutputStream" "java.io.BufferedReader"
    "java.io.BufferedWriter" "java.io.ByteArrayInputStream" "java.io.ByteArrayOutputStream" "java.io.CharArrayReader"
    "java.io.EOFException" "java.io.File" "java.io.FileInputStream" "java.io.FileNotFoundException"
    "java.io.FileOutputStream" "java.io.FilterReader" "java.io.IOException" "java.io.InputStream"
    "java.io.InputStreamReader" "java.io.OutputStream" "java.io.OutputStreamWriter" "java.io.PrintWriter"
    "java.io.PushbackReader" "java.io.Reader" "java.io.StringReader" "java.io.StringWriter"
    "java.io.UnsupportedEncodingException" "java.io.Writer" "java.lang.Boolean" "java.lang.Byte" "java.lang.Character"
    "java.lang.Class" "java.lang.Double" "java.lang.Float" "java.lang.Integer" "java.lang.Long" "java.lang.Math"
    "java.lang.Number" "java.lang.Object" "java.lang.Runtime" "java.lang.Short" "java.lang.StrictMath"
    "java.lang.String" "java.lang.StringBuffer" "java.lang.StringBuilder" "java.lang.System" "java.lang.Throwable"
    "java.math.BigDecimal" "java.net.MalformedURLException" "java.net.URI" "java.net.URISyntaxException"
    "java.net.URL" "java.net.URLDecoder" "java.net.URLEncoder" "java.net.UnknownHostException"
    "java.nio.charset.Charset" "java.nio.charset.IllegalCharsetNameException"
    "java.nio.charset.UnsupportedCharsetException" "java.nio.charset.arraybytes" "java.nio.charset.cjk" "java.time.Instant"
    "java.util.AbstractCollection" "java.util.AbstractList" "java.util.AbstractMap" "java.util.AbstractSequentialList"
    "java.util.AbstractSet" "java.util.ArrayDeque" "java.util.ArrayList" "java.util.Arrays" "java.util.Collection"
    "java.util.Collections" "java.util.Comparator" "java.util.ConcurrentModificationException" "java.util.Date"
    "java.util.DuplicateFormatFlagsException" "java.util.EmptyStackException" "java.util.Enumeration"
    "java.util.FormatFlagsConversionMismatchException" "java.util.HashMap" "java.util.HashSet"
    "java.util.IllegalFormatArgumentIndexException" "java.util.IllegalFormatCodePointException"
    "java.util.IllegalFormatConversionException" "java.util.IllegalFormatException"
    "java.util.IllegalFormatFlagsException" "java.util.IllegalFormatPrecisionException"
    "java.util.IllegalFormatWidthException" "java.util.Iterator" "java.util.LinkedHashMap" "java.util.LinkedHashSet"
    "java.util.LinkedList" "java.util.List" "java.util.Locale" "java.util.Map" "java.util.Map$Entry"
    "java.util.MissingFormatArgumentException" "java.util.MissingFormatWidthException"
    "java.util.NoSuchElementException" "java.util.Objects" "java.util.Optional" "java.util.PriorityQueue"
    "java.util.Random" "java.util.Set" "java.util.Stack" "java.util.StringJoiner" "java.util.TimeZone"
    "java.util.TreeMap" "java.util.TreeSet" "java.util.UUID" "java.util.UnknownFormatConversionException"
    "java.util.UnknownFormatFlagsException" "java.util.Vector" "java.util.concurrent.ConcurrentHashMap"
    "java.util.concurrent.ExecutionException" "java.util.concurrent.TimeUnit" "java.util.concurrent.TimeoutException"
    "java.util.concurrent.atomic.AtomicBoolean" "java.util.concurrent.atomic.AtomicInteger"
    "java.util.concurrent.atomic.AtomicLong" "java.util.concurrent.atomic.AtomicReference"
    "java.util.function.Predicate" "java.util.regex.Matcher" "java.util.regex.Pattern"
    "java.util.regex.PatternSyntaxException" "java.util.zip.CRC32" "clojure.lang.AFn" "clojure.lang.APersistentMap"
    "clojure.lang.APersistentSet" "clojure.lang.APersistentVector" "clojure.lang.ASeq" "clojure.lang.ExceptionInfo"
    "clojure.lang.Keyword" "clojure.lang.LazySeq" "clojure.lang.MapEntry" "clojure.lang.Murmur3"
    "clojure.lang.PersistentArrayMap" "clojure.lang.PersistentHashMap" "clojure.lang.PersistentHashSet"
    "clojure.lang.PersistentList" "clojure.lang.PersistentVector" "clojure.lang.RT" "clojure.lang.SeqIterator"
    "clojure.lang.Symbol" "clojure.lang.Util" "clojure.lang.Var"})

;; "<class>/<static>" -> it: every public def and defn of theirs, methods called on the class and constants
(def statics
  {"clojure.java.io/as-file" clojure.java.io/as-file
   "clojure.java.io/as-url" clojure.java.io/as-url
   "clojure.java.io/make-input-stream" clojure.java.io/make-input-stream
   "clojure.java.io/make-output-stream" clojure.java.io/make-output-stream
   "clojure.java.io/make-reader" clojure.java.io/make-reader
   "clojure.java.io/make-writer" clojure.java.io/make-writer
   "clojure.java.io/reader" clojure.java.io/reader
   "clojure.java.io/writer" clojure.java.io/writer
   "clojure.java.io/input-stream" clojure.java.io/input-stream
   "clojure.java.io/output-stream" clojure.java.io/output-stream
   "clojure.java.io/copy" clojure.java.io/copy
   "clojure.java.io/as-relative-path" clojure.java.io/as-relative-path
   "clojure.java.io/file" clojure.java.io/file
   "clojure.java.io/delete-file" clojure.java.io/delete-file
   "clojure.java.io/make-parents" clojure.java.io/make-parents
   "clojure.java.io/resource" clojure.java.io/resource
   "java.io.File/separator" java.io.File/separator
   "java.io.File/separatorChar" java.io.File/separatorChar
   "java.io.File/pathSeparator" java.io.File/pathSeparator
   "java.io.File/pathSeparatorChar" java.io.File/pathSeparatorChar
   "java.io.File/createTempFile" java.io.File/createTempFile
   "java.io.File/listRoots" java.io.File/listRoots
   "java.io.InputStream/nullInputStream" java.io.InputStream/nullInputStream
   "java.io.OutputStream/nullOutputStream" java.io.OutputStream/nullOutputStream
   "java.io.Reader/nullReader" java.io.Reader/nullReader
   "java.io.Writer/nullWriter" java.io.Writer/nullWriter
   "java.lang.Boolean/TRUE" java.lang.Boolean/TRUE
   "java.lang.Boolean/FALSE" java.lang.Boolean/FALSE
   "java.lang.Boolean/TYPE" java.lang.Boolean/TYPE
   "java.lang.Boolean/parseBoolean" java.lang.Boolean/parseBoolean
   "java.lang.Boolean/valueOf" java.lang.Boolean/valueOf
   "java.lang.Boolean/toString" java.lang.Boolean/toString
   "java.lang.Boolean/hashCode" java.lang.Boolean/hashCode
   "java.lang.Boolean/compare-booleans" java.lang.Boolean/compare-booleans
   "java.lang.Boolean/compare" java.lang.Boolean/compare
   "java.lang.Boolean/logicalAnd" java.lang.Boolean/logicalAnd
   "java.lang.Boolean/logicalOr" java.lang.Boolean/logicalOr
   "java.lang.Boolean/logicalXor" java.lang.Boolean/logicalXor
   "java.lang.Boolean/getBoolean" java.lang.Boolean/getBoolean
   "java.lang.Byte/MIN_VALUE" java.lang.Byte/MIN_VALUE
   "java.lang.Byte/MAX_VALUE" java.lang.Byte/MAX_VALUE
   "java.lang.Byte/SIZE" java.lang.Byte/SIZE
   "java.lang.Byte/BYTES" java.lang.Byte/BYTES
   "java.lang.Byte/TYPE" java.lang.Byte/TYPE
   "java.lang.Byte/parseByte" java.lang.Byte/parseByte
   "java.lang.Byte/valueOf" java.lang.Byte/valueOf
   "java.lang.Byte/decode" java.lang.Byte/decode
   "java.lang.Byte/toString" java.lang.Byte/toString
   "java.lang.Byte/compare" java.lang.Byte/compare
   "java.lang.Byte/hashCode" java.lang.Byte/hashCode
   "java.lang.Byte/toUnsignedInt" java.lang.Byte/toUnsignedInt
   "java.lang.Character/MIN_RADIX" java.lang.Character/MIN_RADIX
   "java.lang.Character/MAX_RADIX" java.lang.Character/MAX_RADIX
   "java.lang.Character/MIN_CODE_POINT" java.lang.Character/MIN_CODE_POINT
   "java.lang.Character/MAX_CODE_POINT" java.lang.Character/MAX_CODE_POINT
   "java.lang.Character/MIN_SUPPLEMENTARY_CODE_POINT" java.lang.Character/MIN_SUPPLEMENTARY_CODE_POINT
   "java.lang.Character/MIN_HIGH_SURROGATE" java.lang.Character/MIN_HIGH_SURROGATE
   "java.lang.Character/MAX_HIGH_SURROGATE" java.lang.Character/MAX_HIGH_SURROGATE
   "java.lang.Character/MIN_LOW_SURROGATE" java.lang.Character/MIN_LOW_SURROGATE
   "java.lang.Character/MAX_LOW_SURROGATE" java.lang.Character/MAX_LOW_SURROGATE
   "java.lang.Character/SIZE" java.lang.Character/SIZE
   "java.lang.Character/BYTES" java.lang.Character/BYTES
   "java.lang.Character/TYPE" java.lang.Character/TYPE
   "java.lang.Character/cp" java.lang.Character/cp
   "java.lang.Character/in-kind" java.lang.Character/in-kind
   "java.lang.Character/digit-zeros" java.lang.Character/digit-zeros
   "java.lang.Character/decimal-value" java.lang.Character/decimal-value
   "java.lang.Character/digit-value" java.lang.Character/digit-value
   "java.lang.Character/digit" java.lang.Character/digit
   "java.lang.Character/forDigit" java.lang.Character/forDigit
   "java.lang.Character/getNumericValue" java.lang.Character/getNumericValue
   "java.lang.Character/in-ranges?" java.lang.Character/in-ranges?
   "java.lang.Character/letter-ranges" java.lang.Character/letter-ranges
   "java.lang.Character/whitespace-ranges" java.lang.Character/whitespace-ranges
   "java.lang.Character/space-ranges" java.lang.Character/space-ranges
   "java.lang.Character/letter-cp?" java.lang.Character/letter-cp?
   "java.lang.Character/digit-cp?" java.lang.Character/digit-cp?
   "java.lang.Character/whitespace-cp?" java.lang.Character/whitespace-cp?
   "java.lang.Character/isLetter" java.lang.Character/isLetter
   "java.lang.Character/isDigit" java.lang.Character/isDigit
   "java.lang.Character/isLetterOrDigit" java.lang.Character/isLetterOrDigit
   "java.lang.Character/isAlphabetic" java.lang.Character/isAlphabetic
   "java.lang.Character/isWhitespace" java.lang.Character/isWhitespace
   "java.lang.Character/isSpaceChar" java.lang.Character/isSpaceChar
   "java.lang.Character/isISOControl" java.lang.Character/isISOControl
   "java.lang.Character/isHighSurrogate" java.lang.Character/isHighSurrogate
   "java.lang.Character/isLowSurrogate" java.lang.Character/isLowSurrogate
   "java.lang.Character/isSurrogate" java.lang.Character/isSurrogate
   "java.lang.Character/isSupplementaryCodePoint" java.lang.Character/isSupplementaryCodePoint
   "java.lang.Character/isBmpCodePoint" java.lang.Character/isBmpCodePoint
   "java.lang.Character/isValidCodePoint" java.lang.Character/isValidCodePoint
   "java.lang.Character/charCount" java.lang.Character/charCount
   "java.lang.Character/isJavaIdentifierStart" java.lang.Character/isJavaIdentifierStart
   "java.lang.Character/isJavaIdentifierPart" java.lang.Character/isJavaIdentifierPart
   "java.lang.Character/pair-upper" java.lang.Character/pair-upper
   "java.lang.Character/upper-cp" java.lang.Character/upper-cp
   "java.lang.Character/lower-cp" java.lang.Character/lower-cp
   "java.lang.Character/upper-case-cp?" java.lang.Character/upper-case-cp?
   "java.lang.Character/lower-case-cp?" java.lang.Character/lower-case-cp?
   "java.lang.Character/toUpperCase" java.lang.Character/toUpperCase
   "java.lang.Character/toLowerCase" java.lang.Character/toLowerCase
   "java.lang.Character/toTitleCase" java.lang.Character/toTitleCase
   "java.lang.Character/isUpperCase" java.lang.Character/isUpperCase
   "java.lang.Character/isLowerCase" java.lang.Character/isLowerCase
   "java.lang.Character/isTitleCase" java.lang.Character/isTitleCase
   "java.lang.Character/valueOf" java.lang.Character/valueOf
   "java.lang.Character/toString" java.lang.Character/toString
   "java.lang.Character/hashCode" java.lang.Character/hashCode
   "java.lang.Character/compare-chars" java.lang.Character/compare-chars
   "java.lang.Character/compare" java.lang.Character/compare
   "java.lang.Character/reverseBytes" java.lang.Character/reverseBytes
   "java.lang.Character/toChars" java.lang.Character/toChars
   "java.lang.Character/codePointAt" java.lang.Character/codePointAt
   "java.lang.Character/getType" java.lang.Character/getType
   "java.lang.Class/interface-names" java.lang.Class/interface-names
   "java.lang.Class/class-name" java.lang.Class/class-name
   "java.lang.Class/interface?" java.lang.Class/interface?
   "java.lang.Class/known?" java.lang.Class/known?
   "java.lang.Class/forName" java.lang.Class/forName
   "java.lang.Class/simple-name" java.lang.Class/simple-name
   "java.lang.Class/superclass" java.lang.Class/superclass
   "java.lang.Class/cast!" java.lang.Class/cast!
   "java.lang.Class/box-types" java.lang.Class/box-types
   "java.lang.Class/field" java.lang.Class/field
   "java.lang.Double/POSITIVE_INFINITY" java.lang.Double/POSITIVE_INFINITY
   "java.lang.Double/NEGATIVE_INFINITY" java.lang.Double/NEGATIVE_INFINITY
   "java.lang.Double/NaN" java.lang.Double/NaN
   "java.lang.Double/MAX_VALUE" java.lang.Double/MAX_VALUE
   "java.lang.Double/MIN_VALUE" java.lang.Double/MIN_VALUE
   "java.lang.Double/MIN_NORMAL" java.lang.Double/MIN_NORMAL
   "java.lang.Double/MAX_EXPONENT" java.lang.Double/MAX_EXPONENT
   "java.lang.Double/MIN_EXPONENT" java.lang.Double/MIN_EXPONENT
   "java.lang.Double/SIZE" java.lang.Double/SIZE
   "java.lang.Double/BYTES" java.lang.Double/BYTES
   "java.lang.Double/TYPE" java.lang.Double/TYPE
   "java.lang.Double/isNaN" java.lang.Double/isNaN
   "java.lang.Double/isInfinite" java.lang.Double/isInfinite
   "java.lang.Double/isFinite" java.lang.Double/isFinite
   "java.lang.Double/neg-zero?" java.lang.Double/neg-zero?
   "java.lang.Double/scale2" java.lang.Double/scale2
   "java.lang.Double/binary-exponent" java.lang.Double/binary-exponent
   "java.lang.Double/double-limbs" java.lang.Double/double-limbs
   "java.lang.Double/doubleToLongBits" java.lang.Double/doubleToLongBits
   "java.lang.Double/doubleToRawLongBits" java.lang.Double/doubleToRawLongBits
   "java.lang.Double/longBitsToDouble" java.lang.Double/longBitsToDouble
   "java.lang.Double/shortest-digits" java.lang.Double/shortest-digits
   "java.lang.Double/two-digit-subnormal" java.lang.Double/two-digit-subnormal
   "java.lang.Double/layout" java.lang.Double/layout
   "java.lang.Double/toString" java.lang.Double/toString
   "java.lang.Double/toFixed" java.lang.Double/toFixed
   "java.lang.Double/toExponential" java.lang.Double/toExponential
   "java.lang.Double/toPrecision" java.lang.Double/toPrecision
   "java.lang.Double/java-trim" java.lang.Double/java-trim
   "java.lang.Double/parse-hex" java.lang.Double/parse-hex
   "java.lang.Double/parseDouble" java.lang.Double/parseDouble
   "java.lang.Double/valueOf" java.lang.Double/valueOf
   "java.lang.Double/compare-doubles" java.lang.Double/compare-doubles
   "java.lang.Double/compare" java.lang.Double/compare
   "java.lang.Double/hashCode" java.lang.Double/hashCode
   "java.lang.Double/sum" java.lang.Double/sum
   "java.lang.Double/max" java.lang.Double/max
   "java.lang.Double/min" java.lang.Double/min
   "java.lang.Double/equals?" java.lang.Double/equals?
   "java.lang.Float/MAX_VALUE" java.lang.Float/MAX_VALUE
   "java.lang.Float/MIN_VALUE" java.lang.Float/MIN_VALUE
   "java.lang.Float/MIN_NORMAL" java.lang.Float/MIN_NORMAL
   "java.lang.Float/POSITIVE_INFINITY" java.lang.Float/POSITIVE_INFINITY
   "java.lang.Float/NEGATIVE_INFINITY" java.lang.Float/NEGATIVE_INFINITY
   "java.lang.Float/NaN" java.lang.Float/NaN
   "java.lang.Float/MAX_EXPONENT" java.lang.Float/MAX_EXPONENT
   "java.lang.Float/MIN_EXPONENT" java.lang.Float/MIN_EXPONENT
   "java.lang.Float/SIZE" java.lang.Float/SIZE
   "java.lang.Float/BYTES" java.lang.Float/BYTES
   "java.lang.Float/TYPE" java.lang.Float/TYPE
   "java.lang.Float/round-half-even" java.lang.Float/round-half-even
   "java.lang.Float/two128" java.lang.Float/two128
   "java.lang.Float/round-float" java.lang.Float/round-float
   "java.lang.Float/float-cast!" java.lang.Float/float-cast!
   "java.lang.Float/parseFloat" java.lang.Float/parseFloat
   "java.lang.Float/valueOf" java.lang.Float/valueOf
   "java.lang.Float/isNaN" java.lang.Float/isNaN
   "java.lang.Float/isInfinite" java.lang.Float/isInfinite
   "java.lang.Float/isFinite" java.lang.Float/isFinite
   "java.lang.Float/float-bits" java.lang.Float/float-bits
   "java.lang.Float/floatToIntBits" java.lang.Float/floatToIntBits
   "java.lang.Float/floatToRawIntBits" java.lang.Float/floatToRawIntBits
   "java.lang.Float/intBitsToFloat" java.lang.Float/intBitsToFloat
   "java.lang.Float/round-digits" java.lang.Float/round-digits
   "java.lang.Float/toString" java.lang.Float/toString
   "java.lang.Float/compare" java.lang.Float/compare
   "java.lang.Float/hashCode" java.lang.Float/hashCode
   "java.lang.Float/sum" java.lang.Float/sum
   "java.lang.Float/max" java.lang.Float/max
   "java.lang.Float/min" java.lang.Float/min
   "java.lang.Integer/MIN_VALUE" java.lang.Integer/MIN_VALUE
   "java.lang.Integer/MAX_VALUE" java.lang.Integer/MAX_VALUE
   "java.lang.Integer/SIZE" java.lang.Integer/SIZE
   "java.lang.Integer/BYTES" java.lang.Integer/BYTES
   "java.lang.Integer/TYPE" java.lang.Integer/TYPE
   "java.lang.Integer/pos-lo" java.lang.Integer/pos-lo
   "java.lang.Integer/neg-lo" java.lang.Integer/neg-lo
   "java.lang.Integer/parseInt" java.lang.Integer/parseInt
   "java.lang.Integer/valueOf" java.lang.Integer/valueOf
   "java.lang.Integer/decode" java.lang.Integer/decode
   "java.lang.Integer/toString" java.lang.Integer/toString
   "java.lang.Integer/toHexString" java.lang.Integer/toHexString
   "java.lang.Integer/toOctalString" java.lang.Integer/toOctalString
   "java.lang.Integer/toBinaryString" java.lang.Integer/toBinaryString
   "java.lang.Integer/toUnsignedString" java.lang.Integer/toUnsignedString
   "java.lang.Integer/compare" java.lang.Integer/compare
   "java.lang.Integer/signum" java.lang.Integer/signum
   "java.lang.Integer/hashCode" java.lang.Integer/hashCode
   "java.lang.Integer/sum" java.lang.Integer/sum
   "java.lang.Integer/max" java.lang.Integer/max
   "java.lang.Integer/min" java.lang.Integer/min
   "java.lang.Integer/bitCount" java.lang.Integer/bitCount
   "java.lang.Long/MIN_VALUE" java.lang.Long/MIN_VALUE
   "java.lang.Long/MAX_VALUE" java.lang.Long/MAX_VALUE
   "java.lang.Long/SIZE" java.lang.Long/SIZE
   "java.lang.Long/BYTES" java.lang.Long/BYTES
   "java.lang.Long/TYPE" java.lang.Long/TYPE
   "java.lang.Long/pos-hi" java.lang.Long/pos-hi
   "java.lang.Long/pos-lo" java.lang.Long/pos-lo
   "java.lang.Long/neg-hi" java.lang.Long/neg-hi
   "java.lang.Long/neg-lo" java.lang.Long/neg-lo
   "java.lang.Long/parseLong" java.lang.Long/parseLong
   "java.lang.Long/valueOf" java.lang.Long/valueOf
   "java.lang.Long/decode" java.lang.Long/decode
   "java.lang.Long/toString" java.lang.Long/toString
   "java.lang.Long/toHexString" java.lang.Long/toHexString
   "java.lang.Long/toOctalString" java.lang.Long/toOctalString
   "java.lang.Long/toBinaryString" java.lang.Long/toBinaryString
   "java.lang.Long/toUnsignedString" java.lang.Long/toUnsignedString
   "java.lang.Long/compare-longs" java.lang.Long/compare-longs
   "java.lang.Long/compare" java.lang.Long/compare
   "java.lang.Long/signum" java.lang.Long/signum
   "java.lang.Long/hashCode" java.lang.Long/hashCode
   "java.lang.Long/numberOfLeadingZeros" java.lang.Long/numberOfLeadingZeros
   "java.lang.Long/numberOfTrailingZeros" java.lang.Long/numberOfTrailingZeros
   "java.lang.Long/bitCount" java.lang.Long/bitCount
   "java.lang.Long/reverse" java.lang.Long/reverse
   "java.lang.Long/sum" java.lang.Long/sum
   "java.lang.Long/max" java.lang.Long/max
   "java.lang.Long/min" java.lang.Long/min
   "java.lang.Long/abs" java.lang.Long/abs
   "java.lang.Math/E" java.lang.Math/E
   "java.lang.Math/PI" java.lang.Math/PI
   "java.lang.Math/TAU" java.lang.Math/TAU
   "java.lang.Math/sin" java.lang.Math/sin
   "java.lang.Math/cos" java.lang.Math/cos
   "java.lang.Math/tan" java.lang.Math/tan
   "java.lang.Math/asin" java.lang.Math/asin
   "java.lang.Math/acos" java.lang.Math/acos
   "java.lang.Math/atan" java.lang.Math/atan
   "java.lang.Math/atan2" java.lang.Math/atan2
   "java.lang.Math/sinh" java.lang.Math/sinh
   "java.lang.Math/cosh" java.lang.Math/cosh
   "java.lang.Math/tanh" java.lang.Math/tanh
   "java.lang.Math/exp" java.lang.Math/exp
   "java.lang.Math/expm1" java.lang.Math/expm1
   "java.lang.Math/log" java.lang.Math/log
   "java.lang.Math/log10" java.lang.Math/log10
   "java.lang.Math/log1p" java.lang.Math/log1p
   "java.lang.Math/sqrt" java.lang.Math/sqrt
   "java.lang.Math/cbrt" java.lang.Math/cbrt
   "java.lang.Math/hypot" java.lang.Math/hypot
   "java.lang.Math/pow" java.lang.Math/pow
   "java.lang.Math/IEEEremainder" java.lang.Math/IEEEremainder
   "java.lang.Math/toRadians" java.lang.Math/toRadians
   "java.lang.Math/toDegrees" java.lang.Math/toDegrees
   "java.lang.Math/floor" java.lang.Math/floor
   "java.lang.Math/ceil" java.lang.Math/ceil
   "java.lang.Math/rint" java.lang.Math/rint
   "java.lang.Math/round" java.lang.Math/round
   "java.lang.Math/abs" java.lang.Math/abs
   "java.lang.Math/max" java.lang.Math/max
   "java.lang.Math/min" java.lang.Math/min
   "java.lang.Math/clamp" java.lang.Math/clamp
   "java.lang.Math/signum" java.lang.Math/signum
   "java.lang.Math/copySign" java.lang.Math/copySign
   "java.lang.Math/ulp" java.lang.Math/ulp
   "java.lang.Math/getExponent" java.lang.Math/getExponent
   "java.lang.Math/nextUp" java.lang.Math/nextUp
   "java.lang.Math/nextDown" java.lang.Math/nextDown
   "java.lang.Math/nextAfter" java.lang.Math/nextAfter
   "java.lang.Math/scalb" java.lang.Math/scalb
   "java.lang.Math/addExact" java.lang.Math/addExact
   "java.lang.Math/subtractExact" java.lang.Math/subtractExact
   "java.lang.Math/multiplyExact" java.lang.Math/multiplyExact
   "java.lang.Math/incrementExact" java.lang.Math/incrementExact
   "java.lang.Math/decrementExact" java.lang.Math/decrementExact
   "java.lang.Math/negateExact" java.lang.Math/negateExact
   "java.lang.Math/toIntExact" java.lang.Math/toIntExact
   "java.lang.Math/absExact" java.lang.Math/absExact
   "java.lang.Math/multiplyFull" java.lang.Math/multiplyFull
   "java.lang.Math/multiplyHigh" java.lang.Math/multiplyHigh
   "java.lang.Math/floorDiv" java.lang.Math/floorDiv
   "java.lang.Math/floorMod" java.lang.Math/floorMod
   "java.lang.Math/ceilDiv" java.lang.Math/ceilDiv
   "java.lang.Math/ceilMod" java.lang.Math/ceilMod
   "java.lang.Math/divideExact" java.lang.Math/divideExact
   "java.lang.Math/floorDivExact" java.lang.Math/floorDivExact
   "java.lang.Math/ceilDivExact" java.lang.Math/ceilDivExact
   "java.lang.Math/random" java.lang.Math/random
   "java.lang.Number/two32" java.lang.Number/two32
   "java.lang.Number/two31" java.lang.Number/two31
   "java.lang.Number/nfe!" java.lang.Number/nfe!
   "java.lang.Number/input-string" java.lang.Number/input-string
   "java.lang.Number/class-cast!" java.lang.Number/class-cast!
   "java.lang.Number/string-arg!" java.lang.Number/string-arg!
   "java.lang.Number/radix!" java.lang.Number/radix!
   "java.lang.Number/digit-value" java.lang.Number/digit-value
   "java.lang.Number/digit-chars" java.lang.Number/digit-chars
   "java.lang.Number/floor-num" java.lang.Number/floor-num
   "java.lang.Number/split64" java.lang.Number/split64
   "java.lang.Number/join64" java.lang.Number/join64
   "java.lang.Number/neg-limbs" java.lang.Number/neg-limbs
   "java.lang.Number/limbs->string" java.lang.Number/limbs->string
   "java.lang.Number/integral->string" java.lang.Number/integral->string
   "java.lang.Number/unsigned->string" java.lang.Number/unsigned->string
   "java.lang.Number/parse-integral" java.lang.Number/parse-integral
   "java.lang.Number/parse-integral!" java.lang.Number/parse-integral!
   "java.lang.Number/decode-integral!" java.lang.Number/decode-integral!
   "java.lang.Number/wrap-bits" java.lang.Number/wrap-bits
   "java.lang.Number/nan?*" java.lang.Number/nan?*
   "java.lang.Number/d2i" java.lang.Number/d2i
   "java.lang.Number/number-arg!" java.lang.Number/number-arg!
   "java.lang.Object/string-hash" java.lang.Object/string-hash
   "java.lang.Object/counter" java.lang.Object/counter
   "java.lang.Object/hex" java.lang.Object/hex
   "java.lang.Object/object?*" java.lang.Object/object?*
   "java.lang.Runtime/the-runtime" java.lang.Runtime/the-runtime
   "java.lang.Runtime/getRuntime" java.lang.Runtime/getRuntime
   "java.lang.Runtime/version" java.lang.Runtime/version
   "java.lang.Short/MIN_VALUE" java.lang.Short/MIN_VALUE
   "java.lang.Short/MAX_VALUE" java.lang.Short/MAX_VALUE
   "java.lang.Short/SIZE" java.lang.Short/SIZE
   "java.lang.Short/BYTES" java.lang.Short/BYTES
   "java.lang.Short/TYPE" java.lang.Short/TYPE
   "java.lang.Short/parseShort" java.lang.Short/parseShort
   "java.lang.Short/valueOf" java.lang.Short/valueOf
   "java.lang.Short/decode" java.lang.Short/decode
   "java.lang.Short/toString" java.lang.Short/toString
   "java.lang.Short/compare" java.lang.Short/compare
   "java.lang.Short/hashCode" java.lang.Short/hashCode
   "java.lang.StrictMath/E" java.lang.StrictMath/E
   "java.lang.StrictMath/PI" java.lang.StrictMath/PI
   "java.lang.StrictMath/TAU" java.lang.StrictMath/TAU
   "java.lang.StrictMath/addExact" java.lang.StrictMath/addExact
   "java.lang.StrictMath/subtractExact" java.lang.StrictMath/subtractExact
   "java.lang.StrictMath/multiplyExact" java.lang.StrictMath/multiplyExact
   "java.lang.StrictMath/incrementExact" java.lang.StrictMath/incrementExact
   "java.lang.StrictMath/decrementExact" java.lang.StrictMath/decrementExact
   "java.lang.StrictMath/negateExact" java.lang.StrictMath/negateExact
   "java.lang.StrictMath/toIntExact" java.lang.StrictMath/toIntExact
   "java.lang.StrictMath/absExact" java.lang.StrictMath/absExact
   "java.lang.StrictMath/multiplyFull" java.lang.StrictMath/multiplyFull
   "java.lang.StrictMath/multiplyHigh" java.lang.StrictMath/multiplyHigh
   "java.lang.StrictMath/floorDiv" java.lang.StrictMath/floorDiv
   "java.lang.StrictMath/floorMod" java.lang.StrictMath/floorMod
   "java.lang.StrictMath/ceilDiv" java.lang.StrictMath/ceilDiv
   "java.lang.StrictMath/ceilMod" java.lang.StrictMath/ceilMod
   "java.lang.StrictMath/divideExact" java.lang.StrictMath/divideExact
   "java.lang.StrictMath/floorDivExact" java.lang.StrictMath/floorDivExact
   "java.lang.StrictMath/ceilDivExact" java.lang.StrictMath/ceilDivExact
   "java.lang.StrictMath/sin" java.lang.StrictMath/sin
   "java.lang.StrictMath/cos" java.lang.StrictMath/cos
   "java.lang.StrictMath/tan" java.lang.StrictMath/tan
   "java.lang.StrictMath/asin" java.lang.StrictMath/asin
   "java.lang.StrictMath/acos" java.lang.StrictMath/acos
   "java.lang.StrictMath/atan" java.lang.StrictMath/atan
   "java.lang.StrictMath/atan2" java.lang.StrictMath/atan2
   "java.lang.StrictMath/exp" java.lang.StrictMath/exp
   "java.lang.StrictMath/log" java.lang.StrictMath/log
   "java.lang.StrictMath/log10" java.lang.StrictMath/log10
   "java.lang.StrictMath/log1p" java.lang.StrictMath/log1p
   "java.lang.StrictMath/expm1" java.lang.StrictMath/expm1
   "java.lang.StrictMath/sinh" java.lang.StrictMath/sinh
   "java.lang.StrictMath/cosh" java.lang.StrictMath/cosh
   "java.lang.StrictMath/tanh" java.lang.StrictMath/tanh
   "java.lang.StrictMath/sqrt" java.lang.StrictMath/sqrt
   "java.lang.StrictMath/cbrt" java.lang.StrictMath/cbrt
   "java.lang.StrictMath/hypot" java.lang.StrictMath/hypot
   "java.lang.StrictMath/pow" java.lang.StrictMath/pow
   "java.lang.StrictMath/IEEEremainder" java.lang.StrictMath/IEEEremainder
   "java.lang.StrictMath/floor" java.lang.StrictMath/floor
   "java.lang.StrictMath/ceil" java.lang.StrictMath/ceil
   "java.lang.StrictMath/rint" java.lang.StrictMath/rint
   "java.lang.StrictMath/toRadians" java.lang.StrictMath/toRadians
   "java.lang.StrictMath/toDegrees" java.lang.StrictMath/toDegrees
   "java.lang.StrictMath/round" java.lang.StrictMath/round
   "java.lang.StrictMath/signum" java.lang.StrictMath/signum
   "java.lang.StrictMath/ulp" java.lang.StrictMath/ulp
   "java.lang.StrictMath/getExponent" java.lang.StrictMath/getExponent
   "java.lang.StrictMath/nextUp" java.lang.StrictMath/nextUp
   "java.lang.StrictMath/nextDown" java.lang.StrictMath/nextDown
   "java.lang.StrictMath/nextAfter" java.lang.StrictMath/nextAfter
   "java.lang.StrictMath/copySign" java.lang.StrictMath/copySign
   "java.lang.StrictMath/scalb" java.lang.StrictMath/scalb
   "java.lang.StrictMath/abs" java.lang.StrictMath/abs
   "java.lang.StrictMath/max" java.lang.StrictMath/max
   "java.lang.StrictMath/min" java.lang.StrictMath/min
   "java.lang.StrictMath/clamp" java.lang.StrictMath/clamp
   "java.lang.StrictMath/random" java.lang.StrictMath/random
   "java.lang.String/units" java.lang.String/units
   "java.lang.String/code-points" java.lang.String/code-points
   "java.lang.String/from-units" java.lang.String/from-units
   "java.lang.String/all-ascii?" java.lang.String/all-ascii?
   "java.lang.String/npe!" java.lang.String/npe!
   "java.lang.String/sioobe!" java.lang.String/sioobe!
   "java.lang.String/cast-string!" java.lang.String/cast-string!
   "java.lang.String/cs-arg!" java.lang.String/cs-arg!
   "java.lang.String/needle-units" java.lang.String/needle-units
   "java.lang.String/match-at?" java.lang.String/match-at?
   "java.lang.String/index-of-units" java.lang.String/index-of-units
   "java.lang.String/last-index-of-units" java.lang.String/last-index-of-units
   "java.lang.String/needle-text" java.lang.String/needle-text
   "java.lang.String/index-of-ascii" java.lang.String/index-of-ascii
   "java.lang.String/last-index-of-ascii" java.lang.String/last-index-of-ascii
   "java.lang.String/indexOf*" java.lang.String/indexOf*
   "java.lang.String/lastIndexOf*" java.lang.String/lastIndexOf*
   "java.lang.String/starts-with?*" java.lang.String/starts-with?*
   "java.lang.String/ends-with?*" java.lang.String/ends-with?*
   "java.lang.String/char-at" java.lang.String/char-at
   "java.lang.String/substring*" java.lang.String/substring*
   "java.lang.String/code-point-at" java.lang.String/code-point-at
   "java.lang.String/upper-case*" java.lang.String/upper-case*
   "java.lang.String/lower-case*" java.lang.String/lower-case*
   "java.lang.String/trim-by" java.lang.String/trim-by
   "java.lang.String/control-or-space?" java.lang.String/control-or-space?
   "java.lang.String/blank?*" java.lang.String/blank?*
   "java.lang.String/string-arg!" java.lang.String/string-arg!
   "java.lang.String/compare-units" java.lang.String/compare-units
   "java.lang.String/fold-case" java.lang.String/fold-case
   "java.lang.String/compareTo*" java.lang.String/compareTo*
   "java.lang.String/compareToIgnoreCase*" java.lang.String/compareToIgnoreCase*
   "java.lang.String/equalsIgnoreCase*" java.lang.String/equalsIgnoreCase*
   "java.lang.String/replace*" java.lang.String/replace*
   "java.lang.String/regex-arg!" java.lang.String/regex-arg!
   "java.lang.String/split*" java.lang.String/split*
   "java.lang.String/get-bytes" java.lang.String/get-bytes
   "java.lang.String/decode-bytes" java.lang.String/decode-bytes
   "java.lang.String/char-array?" java.lang.String/char-array?
   "java.lang.String/str-of" java.lang.String/str-of
   "java.lang.String/valueOf" java.lang.String/valueOf
   "java.lang.String/copyValueOf" java.lang.String/copyValueOf
   "java.lang.String/join" java.lang.String/join
   "java.lang.String/format" java.lang.String/format
   "java.lang.String/CASE_INSENSITIVE_ORDER" java.lang.String/CASE_INSENSITIVE_ORDER
   "java.lang.String/new-string" java.lang.String/new-string
   "java.lang.StringBuilder/ids" java.lang.StringBuilder/ids
   "java.lang.StringBuilder/new-builder" java.lang.StringBuilder/new-builder
   "java.lang.StringBuilder/ctor" java.lang.StringBuilder/ctor
   "java.lang.StringBuilder/content" java.lang.StringBuilder/content
   "java.lang.StringBuilder/set-content!" java.lang.StringBuilder/set-content!
   "java.lang.StringBuilder/sioobe!" java.lang.StringBuilder/sioobe!
   "java.lang.StringBuilder/append!" java.lang.StringBuilder/append!
   "java.lang.StringBuilder/insert!" java.lang.StringBuilder/insert!
   "java.lang.StringBuilder/check-index!" java.lang.StringBuilder/check-index!
   "java.lang.StringBuilder/delete!" java.lang.StringBuilder/delete!
   "java.lang.StringBuilder/replace!" java.lang.StringBuilder/replace!
   "java.lang.StringBuilder/set-length!" java.lang.StringBuilder/set-length!
   "java.lang.StringBuilder/set-char-at!" java.lang.StringBuilder/set-char-at!
   "java.lang.System/defaults" java.lang.System/defaults
   "java.lang.System/overrides" java.lang.System/overrides
   "java.lang.System/key!" java.lang.System/key!
   "java.lang.System/getenv" java.lang.System/getenv
   "java.lang.System/property" java.lang.System/property
   "java.lang.System/getProperty" java.lang.System/getProperty
   "java.lang.System/setProperty" java.lang.System/setProperty
   "java.lang.System/clearProperty" java.lang.System/clearProperty
   "java.lang.System/getProperties" java.lang.System/getProperties
   "java.lang.System/lineSeparator" java.lang.System/lineSeparator
   "java.lang.System/currentTimeMillis" java.lang.System/currentTimeMillis
   "java.lang.System/nanoTime" java.lang.System/nanoTime
   "java.lang.System/exit" java.lang.System/exit
   "java.lang.System/identityHashCode" java.lang.System/identityHashCode
   "java.lang.System/gc" java.lang.System/gc
   "java.lang.System/runFinalization" java.lang.System/runFinalization
   "java.lang.Throwable/recorded-causes" java.lang.Throwable/recorded-causes
   "java.lang.Throwable/recorded-suppressed" java.lang.Throwable/recorded-suppressed
   "java.lang.Throwable/message" java.lang.Throwable/message
   "java.lang.Throwable/cause" java.lang.Throwable/cause
   "java.lang.Throwable/init-cause" java.lang.Throwable/init-cause
   "java.lang.Throwable/add-suppressed" java.lang.Throwable/add-suppressed
   "java.math.BigDecimal/compareTo" java.math.BigDecimal/compareTo
   "java.math.BigDecimal/signum" java.math.BigDecimal/signum
   "java.math.BigDecimal/min*" java.math.BigDecimal/min*
   "java.math.BigDecimal/max*" java.math.BigDecimal/max*
   "java.net.URI/create" java.net.URI/create
   "java.net.URLDecoder/decode" java.net.URLDecoder/decode
   "java.net.URLEncoder/encode" java.net.URLEncoder/encode
   "java.nio.charset.Charset/forName" java.nio.charset.Charset/forName
   "java.nio.charset.Charset/defaultCharset" java.nio.charset.Charset/defaultCharset
   "java.nio.charset.Charset/isSupported" java.nio.charset.Charset/isSupported
   "java.nio.charset.Charset/availableCharsets" java.nio.charset.Charset/availableCharsets
   "java.nio.charset.cjk/sjis-encode" java.nio.charset.cjk/sjis-encode
   "java.nio.charset.cjk/sjis-decode" java.nio.charset.cjk/sjis-decode
   "java.nio.charset.cjk/eucjp-encode" java.nio.charset.cjk/eucjp-encode
   "java.nio.charset.cjk/eucjp-decode" java.nio.charset.cjk/eucjp-decode
   "java.nio.charset.cjk/iso2022jp-encode" java.nio.charset.cjk/iso2022jp-encode
   "java.nio.charset.cjk/iso2022jp-decode" java.nio.charset.cjk/iso2022jp-decode
   "java.time.Instant/ofEpochMilli" java.time.Instant/ofEpochMilli
   "java.time.Instant/ofEpochSecond" java.time.Instant/ofEpochSecond
   "java.util.Arrays/sort" java.util.Arrays/sort
   "java.util.Arrays/parallelSort" java.util.Arrays/parallelSort
   "java.util.Arrays/fill" java.util.Arrays/fill
   "java.util.Arrays/setAll" java.util.Arrays/setAll
   "java.util.Arrays/copyOf" java.util.Arrays/copyOf
   "java.util.Arrays/copyOfRange" java.util.Arrays/copyOfRange
   "java.util.Arrays/toString" java.util.Arrays/toString
   "java.util.Arrays/deepToString" java.util.Arrays/deepToString
   "java.util.Arrays/equals" java.util.Arrays/equals
   "java.util.Arrays/deepEquals" java.util.Arrays/deepEquals
   "java.util.Arrays/hashCode" java.util.Arrays/hashCode
   "java.util.Arrays/deepHashCode" java.util.Arrays/deepHashCode
   "java.util.Arrays/binarySearch" java.util.Arrays/binarySearch
   "java.util.Arrays/mismatch" java.util.Arrays/mismatch
   "java.util.Arrays/compare" java.util.Arrays/compare
   "java.util.Arrays/asList" java.util.Arrays/asList
   "java.util.Arrays/stream" java.util.Arrays/stream
   "java.util.Collections/unmodifiableList" java.util.Collections/unmodifiableList
   "java.util.Collections/unmodifiableCollection" java.util.Collections/unmodifiableCollection
   "java.util.Collections/unmodifiableSequencedCollection" java.util.Collections/unmodifiableSequencedCollection
   "java.util.Collections/unmodifiableSet" java.util.Collections/unmodifiableSet
   "java.util.Collections/unmodifiableSortedSet" java.util.Collections/unmodifiableSortedSet
   "java.util.Collections/unmodifiableNavigableSet" java.util.Collections/unmodifiableNavigableSet
   "java.util.Collections/unmodifiableSequencedSet" java.util.Collections/unmodifiableSequencedSet
   "java.util.Collections/unmodifiableMap" java.util.Collections/unmodifiableMap
   "java.util.Collections/unmodifiableSortedMap" java.util.Collections/unmodifiableSortedMap
   "java.util.Collections/unmodifiableNavigableMap" java.util.Collections/unmodifiableNavigableMap
   "java.util.Collections/unmodifiableSequencedMap" java.util.Collections/unmodifiableSequencedMap
   "java.util.Collections/synchronizedList" java.util.Collections/synchronizedList
   "java.util.Collections/synchronizedCollection" java.util.Collections/synchronizedCollection
   "java.util.Collections/synchronizedSet" java.util.Collections/synchronizedSet
   "java.util.Collections/synchronizedSortedSet" java.util.Collections/synchronizedSortedSet
   "java.util.Collections/synchronizedNavigableSet" java.util.Collections/synchronizedNavigableSet
   "java.util.Collections/synchronizedMap" java.util.Collections/synchronizedMap
   "java.util.Collections/synchronizedSortedMap" java.util.Collections/synchronizedSortedMap
   "java.util.Collections/synchronizedNavigableMap" java.util.Collections/synchronizedNavigableMap
   "java.util.Collections/checkedList" java.util.Collections/checkedList
   "java.util.Collections/checkedCollection" java.util.Collections/checkedCollection
   "java.util.Collections/checkedSet" java.util.Collections/checkedSet
   "java.util.Collections/checkedMap" java.util.Collections/checkedMap
   "java.util.Collections/emptyList" java.util.Collections/emptyList
   "java.util.Collections/emptySet" java.util.Collections/emptySet
   "java.util.Collections/emptySortedSet" java.util.Collections/emptySortedSet
   "java.util.Collections/emptyNavigableSet" java.util.Collections/emptyNavigableSet
   "java.util.Collections/emptyMap" java.util.Collections/emptyMap
   "java.util.Collections/emptySortedMap" java.util.Collections/emptySortedMap
   "java.util.Collections/emptyNavigableMap" java.util.Collections/emptyNavigableMap
   "java.util.Collections/emptyIterator" java.util.Collections/emptyIterator
   "java.util.Collections/emptyListIterator" java.util.Collections/emptyListIterator
   "java.util.Collections/emptyEnumeration" java.util.Collections/emptyEnumeration
   "java.util.Collections/singletonList" java.util.Collections/singletonList
   "java.util.Collections/singleton" java.util.Collections/singleton
   "java.util.Collections/singletonMap" java.util.Collections/singletonMap
   "java.util.Collections/nCopies" java.util.Collections/nCopies
   "java.util.Collections/sort" java.util.Collections/sort
   "java.util.Collections/reverse" java.util.Collections/reverse
   "java.util.Collections/swap" java.util.Collections/swap
   "java.util.Collections/shuffle" java.util.Collections/shuffle
   "java.util.Collections/fill" java.util.Collections/fill
   "java.util.Collections/copy" java.util.Collections/copy
   "java.util.Collections/rotate" java.util.Collections/rotate
   "java.util.Collections/max" java.util.Collections/max
   "java.util.Collections/min" java.util.Collections/min
   "java.util.Collections/frequency" java.util.Collections/frequency
   "java.util.Collections/disjoint" java.util.Collections/disjoint
   "java.util.Collections/binarySearch" java.util.Collections/binarySearch
   "java.util.Collections/indexOfSubList" java.util.Collections/indexOfSubList
   "java.util.Collections/lastIndexOfSubList" java.util.Collections/lastIndexOfSubList
   "java.util.Collections/addAll" java.util.Collections/addAll
   "java.util.Collections/reverseOrder" java.util.Collections/reverseOrder
   "java.util.Collections/enumeration" java.util.Collections/enumeration
   "java.util.Collections/list" java.util.Collections/list
   "java.util.Collections/newSetFromMap" java.util.Collections/newSetFromMap
   "java.util.Comparator/naturalOrder" java.util.Comparator/naturalOrder
   "java.util.Comparator/reverseOrder" java.util.Comparator/reverseOrder
   "java.util.Comparator/comparing" java.util.Comparator/comparing
   "java.util.Comparator/comparingInt" java.util.Comparator/comparingInt
   "java.util.Comparator/comparingLong" java.util.Comparator/comparingLong
   "java.util.Comparator/comparingDouble" java.util.Comparator/comparingDouble
   "java.util.Comparator/nullsFirst" java.util.Comparator/nullsFirst
   "java.util.Comparator/nullsLast" java.util.Comparator/nullsLast
   "java.util.Date/UTC" java.util.Date/UTC
   "java.util.List/of" java.util.List/of
   "java.util.List/copyOf" java.util.List/copyOf
   "java.util.Locale/US" java.util.Locale/US
   "java.util.Locale/ENGLISH" java.util.Locale/ENGLISH
   "java.util.Locale/UK" java.util.Locale/UK
   "java.util.Locale/ROOT" java.util.Locale/ROOT
   "java.util.Locale/getDefault" java.util.Locale/getDefault
   "java.util.Map/of" java.util.Map/of
   "java.util.Map/ofEntries" java.util.Map/ofEntries
   "java.util.Map/entry" java.util.Map/entry
   "java.util.Map/copyOf" java.util.Map/copyOf
   "java.util.Map$Entry/comparingByKey" java.util.Map$Entry/comparingByKey
   "java.util.Map$Entry/comparingByValue" java.util.Map$Entry/comparingByValue
   "java.util.Map$Entry/copyOf" java.util.Map$Entry/copyOf
   "java.util.Objects/equals" java.util.Objects/equals
   "java.util.Objects/deepEquals" java.util.Objects/deepEquals
   "java.util.Objects/hashCode" java.util.Objects/hashCode
   "java.util.Objects/hash" java.util.Objects/hash
   "java.util.Objects/toString" java.util.Objects/toString
   "java.util.Objects/toIdentityString" java.util.Objects/toIdentityString
   "java.util.Objects/requireNonNull" java.util.Objects/requireNonNull
   "java.util.Objects/requireNonNullElse" java.util.Objects/requireNonNullElse
   "java.util.Objects/requireNonNullElseGet" java.util.Objects/requireNonNullElseGet
   "java.util.Objects/isNull" java.util.Objects/isNull
   "java.util.Objects/nonNull" java.util.Objects/nonNull
   "java.util.Objects/compare" java.util.Objects/compare
   "java.util.Objects/checkIndex" java.util.Objects/checkIndex
   "java.util.Objects/checkFromToIndex" java.util.Objects/checkFromToIndex
   "java.util.Objects/checkFromIndexSize" java.util.Objects/checkFromIndexSize
   "java.util.Optional/empty" java.util.Optional/empty
   "java.util.Optional/of" java.util.Optional/of
   "java.util.Optional/ofNullable" java.util.Optional/ofNullable
   "java.util.Set/of" java.util.Set/of
   "java.util.Set/copyOf" java.util.Set/copyOf
   "java.util.TimeZone/SHORT" java.util.TimeZone/SHORT
   "java.util.TimeZone/LONG" java.util.TimeZone/LONG
   "java.util.TimeZone/getTimeZone" java.util.TimeZone/getTimeZone
   "java.util.TimeZone/getDefault" java.util.TimeZone/getDefault
   "java.util.TimeZone/setDefault" java.util.TimeZone/setDefault
   "java.util.TimeZone/getAvailableIDs" java.util.TimeZone/getAvailableIDs
   "java.util.UUID/fromString" java.util.UUID/fromString
   "java.util.UUID/randomUUID" java.util.UUID/randomUUID
   "java.util.UUID/nameUUIDFromBytes" java.util.UUID/nameUUIDFromBytes
   "java.util.concurrent.TimeUnit/NANOSECONDS" java.util.concurrent.TimeUnit/NANOSECONDS
   "java.util.concurrent.TimeUnit/MICROSECONDS" java.util.concurrent.TimeUnit/MICROSECONDS
   "java.util.concurrent.TimeUnit/MILLISECONDS" java.util.concurrent.TimeUnit/MILLISECONDS
   "java.util.concurrent.TimeUnit/SECONDS" java.util.concurrent.TimeUnit/SECONDS
   "java.util.concurrent.TimeUnit/MINUTES" java.util.concurrent.TimeUnit/MINUTES
   "java.util.concurrent.TimeUnit/HOURS" java.util.concurrent.TimeUnit/HOURS
   "java.util.concurrent.TimeUnit/DAYS" java.util.concurrent.TimeUnit/DAYS
   "java.util.concurrent.TimeUnit/values" java.util.concurrent.TimeUnit/values
   "java.util.concurrent.TimeUnit/valueOf" java.util.concurrent.TimeUnit/valueOf
   "java.util.function.Predicate/isEqual" java.util.function.Predicate/isEqual
   "java.util.regex.Matcher/quoteReplacement" java.util.regex.Matcher/quoteReplacement
   "java.util.regex.Pattern/UNIX_LINES" java.util.regex.Pattern/UNIX_LINES
   "java.util.regex.Pattern/CASE_INSENSITIVE" java.util.regex.Pattern/CASE_INSENSITIVE
   "java.util.regex.Pattern/COMMENTS" java.util.regex.Pattern/COMMENTS
   "java.util.regex.Pattern/MULTILINE" java.util.regex.Pattern/MULTILINE
   "java.util.regex.Pattern/LITERAL" java.util.regex.Pattern/LITERAL
   "java.util.regex.Pattern/DOTALL" java.util.regex.Pattern/DOTALL
   "java.util.regex.Pattern/UNICODE_CASE" java.util.regex.Pattern/UNICODE_CASE
   "java.util.regex.Pattern/CANON_EQ" java.util.regex.Pattern/CANON_EQ
   "java.util.regex.Pattern/UNICODE_CHARACTER_CLASS" java.util.regex.Pattern/UNICODE_CHARACTER_CLASS
   "java.util.regex.Pattern/compile" java.util.regex.Pattern/compile
   "java.util.regex.Pattern/matches" java.util.regex.Pattern/matches
   "java.util.regex.Pattern/quote" java.util.regex.Pattern/quote
   "clojure.lang.AFn/compare-by" clojure.lang.AFn/compare-by
   "clojure.lang.AFn/fn-methods" clojure.lang.AFn/fn-methods
   "clojure.lang.APersistentVector/ioobe!" clojure.lang.APersistentVector/ioobe!
   "clojure.lang.APersistentVector/nth*" clojure.lang.APersistentVector/nth*
   "clojure.lang.APersistentVector/index-of*" clojure.lang.APersistentVector/index-of*
   "clojure.lang.APersistentVector/last-index-of*" clojure.lang.APersistentVector/last-index-of*
   "clojure.lang.APersistentVector/compare-vectors" clojure.lang.APersistentVector/compare-vectors
   "clojure.lang.ASeq/nth-seq" clojure.lang.ASeq/nth-seq
   "clojure.lang.ASeq/seq-methods" clojure.lang.ASeq/seq-methods
   "clojure.lang.Keyword/keyword-of" clojure.lang.Keyword/keyword-of
   "clojure.lang.Keyword/intern" clojure.lang.Keyword/intern
   "clojure.lang.Keyword/find" clojure.lang.Keyword/find
   "clojure.lang.MapEntry/create" clojure.lang.MapEntry/create
   "clojure.lang.Murmur3/C1" clojure.lang.Murmur3/C1
   "clojure.lang.Murmur3/C2" clojure.lang.Murmur3/C2
   "clojure.lang.Murmur3/int32" clojure.lang.Murmur3/int32
   "clojure.lang.Murmur3/imul" clojure.lang.Murmur3/imul
   "clojure.lang.Murmur3/rotl" clojure.lang.Murmur3/rotl
   "clojure.lang.Murmur3/mix-k1" clojure.lang.Murmur3/mix-k1
   "clojure.lang.Murmur3/mix-h1" clojure.lang.Murmur3/mix-h1
   "clojure.lang.Murmur3/fmix" clojure.lang.Murmur3/fmix
   "clojure.lang.Murmur3/hashInt" clojure.lang.Murmur3/hashInt
   "clojure.lang.Murmur3/hashLong" clojure.lang.Murmur3/hashLong
   "clojure.lang.Murmur3/char-units" clojure.lang.Murmur3/char-units
   "clojure.lang.Murmur3/hashUnencodedChars" clojure.lang.Murmur3/hashUnencodedChars
   "clojure.lang.Murmur3/mixCollHash" clojure.lang.Murmur3/mixCollHash
   "clojure.lang.Murmur3/hash-combine" clojure.lang.Murmur3/hash-combine
   "clojure.lang.Murmur3/symbol-hasheq" clojure.lang.Murmur3/symbol-hasheq
   "clojure.lang.Murmur3/float-box?" clojure.lang.Murmur3/float-box?
   "clojure.lang.Murmur3/hashOrdered" clojure.lang.Murmur3/hashOrdered
   "clojure.lang.Murmur3/hashUnordered" clojure.lang.Murmur3/hashUnordered
   "clojure.lang.Murmur3/hasheq*" clojure.lang.Murmur3/hasheq*
   "clojure.lang.PersistentArrayMap/EMPTY" clojure.lang.PersistentArrayMap/EMPTY
   "clojure.lang.PersistentArrayMap/createWithCheck" clojure.lang.PersistentArrayMap/createWithCheck
   "clojure.lang.PersistentHashMap/EMPTY" clojure.lang.PersistentHashMap/EMPTY
   "clojure.lang.PersistentHashMap/create" clojure.lang.PersistentHashMap/create
   "clojure.lang.PersistentHashMap/createWithCheck" clojure.lang.PersistentHashMap/createWithCheck
   "clojure.lang.PersistentHashSet/EMPTY" clojure.lang.PersistentHashSet/EMPTY
   "clojure.lang.PersistentHashSet/create" clojure.lang.PersistentHashSet/create
   "clojure.lang.PersistentHashSet/createWithCheck" clojure.lang.PersistentHashSet/createWithCheck
   "clojure.lang.PersistentList/EMPTY" clojure.lang.PersistentList/EMPTY
   "clojure.lang.PersistentList/create" clojure.lang.PersistentList/create
   "clojure.lang.PersistentVector/EMPTY" clojure.lang.PersistentVector/EMPTY
   "clojure.lang.PersistentVector/create" clojure.lang.PersistentVector/create
   "clojure.lang.PersistentVector/adopt" clojure.lang.PersistentVector/adopt
   "clojure.lang.PersistentVector/interface!" clojure.lang.PersistentVector/interface!
   "clojure.lang.RT/classForName" clojure.lang.RT/classForName
   "clojure.lang.RT/classForNameNonLoading" clojure.lang.RT/classForNameNonLoading
   "clojure.lang.RT/loadClassForName" clojure.lang.RT/loadClassForName
   "clojure.lang.RT/booleanCast" clojure.lang.RT/booleanCast
   "clojure.lang.RT/intCast" clojure.lang.RT/intCast
   "clojure.lang.SeqIterator/iterator-of" clojure.lang.SeqIterator/iterator-of
   "clojure.lang.Symbol/split-name" clojure.lang.Symbol/split-name
   "clojure.lang.Symbol/intern" clojure.lang.Symbol/intern
   "clojure.lang.Symbol/create" clojure.lang.Symbol/create
   "clojure.lang.Symbol/compare-symbols" clojure.lang.Symbol/compare-symbols
   "clojure.lang.Util/hashCombine" clojure.lang.Util/hashCombine
   "clojure.lang.Util/hasheq" clojure.lang.Util/hasheq
   "clojure.lang.Util/java-hash" clojure.lang.Util/java-hash
   "clojure.lang.Util/equiv" clojure.lang.Util/equiv
   "clojure.lang.Util/equals" clojure.lang.Util/equals
   "clojure.lang.Util/identical" clojure.lang.Util/identical
   "clojure.lang.Util/value-hash-methods" clojure.lang.Util/value-hash-methods
   "clojure.lang.Var/find" clojure.lang.Var/find
   "clojure.lang.Var/intern" clojure.lang.Var/intern})
