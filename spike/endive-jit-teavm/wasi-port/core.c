#include "runtime.h"
#include "time.h"
#include "fiber.h"
#include "string.h"
#include "definitions.h"
#include "core_gen.h"
#include <string.h>
#include <stdint.h>
#include <stdlib.h>
#include <time.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>

#if TEAVM_INCREMENTAL
    #include "virtcall.h"
#endif

#if TEAVM_UNIX
    #include <locale.h>
#endif

#if TEAVM_WINDOWS
    #include <Windows.h>
#endif

// spike patch (docs/chicory-selfhost/STATUS.md, native runner): java.security.SecureRandom's source on C. Before it,
// TSecureRandom.nextBytes on C fell back to super.nextBytes -> nextInt -> TRandom.next, which TSecureRandom overrides
// to call nextBytes: unbounded recursion (TeaVM's own TODO there: "Implement proper randomness source in C backend
// (/dev/urandom, etc.)"). The OS's CSPRNG: getentropy (Linux glibc >= 2.25, macOS >= 10.12; 256 bytes per call),
// /dev/urandom if it fails; BCryptGenRandom on Windows. No source is a stop, never weaker bytes.
#if TEAVM_UNIX
    #include <sys/random.h>
#endif
#if TEAVM_WINDOWS
    #include <bcrypt.h>
    #pragma comment(lib, "bcrypt")
#endif

void teavm_randomBytes(void* buffer, int32_t count) {
    unsigned char* p = (unsigned char*) buffer;
    #if TEAVM_WINDOWS
        if (count > 0 && BCryptGenRandom(NULL, p, (ULONG) count, BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
            fprintf(stderr, "TeaVM C backend: SecureRandom: BCryptGenRandom failed\n");
            abort();
        }
    #else
        while (count > 0) {
            int32_t n = count < 256 ? count : 256;
            if (getentropy(p, (size_t) n) != 0) {
                FILE* f = fopen("/dev/urandom", "rb");
                if (f == NULL || fread(p, 1, (size_t) count, f) != (size_t) count) {
                    fprintf(stderr, "TeaVM C backend: SecureRandom: no entropy source (getentropy, /dev/urandom)\n");
                    abort();
                }
                fclose(f);
                return;
            }
            p += n;
            count -= n;
        }
    #endif
}

char *teavm_beforeClasses;

double teavm_rand() {
    return rand() / ((double) RAND_MAX + 1);
}

void teavm_beforeInit() {
    srand((unsigned int) time(NULL));

    #if TEAVM_UNIX
        setlocale (LC_ALL, "");
    #endif

    teavm_initFiber();
    teavm_initTime();
}

TeaVM_Array* teavm_parseArguments(int argc, char** argv) {
    TeaVM_Array* array = teavm_allocateStringArray(argc > 0 ? argc - 1 : 0);
    TeaVM_String** arrayData = TEAVM_ARRAY_DATA(array, TeaVM_String*);
    for (int i = 1; i < argc; ++i) {
        arrayData[i - 1] = teavm_cToString(argv[i]);
    }
    return array;
}

void teavm_afterInitClasses() {
    teavm_initStaticGcRoots();
    #if TEAVM_INCREMENTAL
        teavm_vc_done();
    #endif
}

TeaVM_Class* teavm_firstClass = NULL;
TeaVM_Class* teavm_classCursor = NULL; // spike patch: see core.h
TeaVM_Class* teavm_classCursorPrev = NULL;

void teavm_unreflected(const char* what) {
    fprintf(stderr, "TeaVM C backend: %s: no reflection metadata is generated for C\n", what);
    abort();
}
TeaVM_Class* teavm_classClass;
TeaVM_Class* teavm_objectClass;
TeaVM_Class* teavm_stringClass;
TeaVM_Class* teavm_charArrayClass;

void teavm_initClasses() {
    teavm_beforeClasses = (char*) teavm_classReferences[0];
    for (int i = 1; i < teavm_classReferencesCount; ++i) {
        char* c = (char*) teavm_classReferences[i];
        if (c < teavm_beforeClasses) teavm_beforeClasses = c;
    }
    teavm_beforeClasses -= 4096;
    for (int i = 0; i < teavm_classReferencesCount; ++i) {
        TeaVM_Class* cls = teavm_classReferences[i];
        cls->next = teavm_firstClass;
        teavm_firstClass = cls;
    }
}

// The class-object factory (java.lang.Class.createClass, named by core_gen.h's TEAVM_CREATE_CLASS_OBJECT), declared
// here so this file also compiles as its own translation unit (TeaVM's all.txt; the one-TU all.c declared it earlier).
extern void* TEAVM_CREATE_CLASS_OBJECT(void*);

TeaVM_Object* teavm_getClassObject(TeaVM_Class* cls) {
    // Track B patch (spike/endive-jit-teavm): a class literal of an unmanaged type (org.teavm.interop: Address,
    // Structure, ...) is written as a NULL class (CodeGeneratorUtil.writeTypeReference), and main()'s type-literal
    // preload calls this with it: a segfault natively, a silent write to address 0 on wasm32. Such a type has no
    // instances, so it has no class object either.
    if (cls == NULL) {
        return NULL;
    }
    TeaVM_Object* result = cls->classObject;
    if (result == NULL) {
        result = TEAVM_CREATE_CLASS_OBJECT(cls);
        cls->classObject = result;
    }
    return result;
}

#define TEAVM_FILL_ARRAY_F(name, type, arrayType) \
    void* name(void* array, ...) { \
        type* data = TEAVM_ARRAY_DATA(array, type); \
        int32_t size = TEAVM_ARRAY_LENGTH(array); \
        va_list args; \
        va_start(args, array); \
        for (int32_t i = 0; i < size; ++i) { \
            *data++ = (type) va_arg(args, arrayType); \
        } \
        va_end(args); \
        return array; \
    }

TEAVM_FILL_ARRAY_F(teavm_fillArray, void*, void*)
TEAVM_FILL_ARRAY_F(teavm_fillBooleanArray, int8_t, int)
TEAVM_FILL_ARRAY_F(teavm_fillByteArray, int8_t, int)
TEAVM_FILL_ARRAY_F(teavm_fillShortArray, int16_t, int)
TEAVM_FILL_ARRAY_F(teavm_fillCharArray, char16_t, int)
TEAVM_FILL_ARRAY_F(teavm_fillIntArray, int32_t, int)
TEAVM_FILL_ARRAY_F(teavm_fillLongArray, int64_t, int64_t)
TEAVM_FILL_ARRAY_F(teavm_fillFloatArray, float, double)
TEAVM_FILL_ARRAY_F(teavm_fillDoubleArray, double, double)

