#pragma once
#include <stdint.h>
#include "uchar.h"
#include "string.h"
#include "definitions.h"

#if TEAVM_USE_SETJMP
#include <setjmp.h>
#endif

typedef struct {
    TeaVM_String* value;
} TeaVM_StringPtr;

typedef struct TeaVM_MethodLocation {
    TeaVM_String** fileName;
    TeaVM_String** className;
    TeaVM_String** methodName;
} TeaVM_MethodLocation;

typedef struct TeaVM_CallSiteLocation {
    TeaVM_MethodLocation* method;
    int32_t lineNumber;
    struct TeaVM_CallSiteLocation* next;
} TeaVM_CallSiteLocation;

typedef struct TeaVM_ExceptionHandler {
    int32_t id;
    TeaVM_Class* exceptionClass;
    struct TeaVM_ExceptionHandler* next;
} TeaVM_ExceptionHandler;

typedef struct TeaVM_CallSite {
    TeaVM_ExceptionHandler* firstHandler;
    TeaVM_CallSiteLocation* location;
} TeaVM_CallSite;

#if TEAVM_USE_SETJMP
    typedef struct TeaVM_LongjmpDesc {
        jmp_buf buffer;
        struct TeaVM_LongjmpDesc* previous;
    } TeaVM_LongjmpDesc;
#endif

typedef struct TeaVM_StackFrame {
    struct TeaVM_StackFrame* next;
    #if TEAVM_INCREMENTAL
        TeaVM_CallSite* callSites;
    #endif
    #if TEAVM_USE_SETJMP
        TeaVM_LongjmpDesc* jmpTarget;
    #endif
    int32_t size;
    int32_t callSiteId;
} TeaVM_StackFrame;

#if !TEAVM_INCREMENTAL
    extern TeaVM_CallSite teavm_callSites[];
    #define TEAVM_FIND_CALLSITE(id, frame) (teavm_callSites + id)
#else
    #define TEAVM_FIND_CALLSITE(id, frame) (((TeaVM_StackFrame*) (frame))->callSites + id)
#endif


// valuescript src/engine/sister-c: a function with a TEAVM_TRY declares teavm_tries, the depth its tries nest to
// (CodeGenerator), and there the frame holds one jump buffer a level and is reached through teavm_stackTop. clang's wasm
// setjmp (LLVM's WebAssemblyLowerEmscriptenEHSjLj) stores every value that lives past a setjmp again at each call, the
// address of each stack slot among them, so a buffer a try and an address of the frame kept in a value cost tries x calls.
// MEASURED 2026-12-25 (clang 20, -O2): java.util.concurrent.ThreadPoolExecutor.next, 37 tries and 193 calls, was 99,321
// lines of wasm, 30,944 of them those stores
enum { teavm_tries = 0 };
#if TEAVM_USE_SETJMP
    #define TEAVM_JUMP_BUFFERS TeaVM_LongjmpDesc jumps[teavm_tries];
#else
    #define TEAVM_JUMP_BUFFERS
#endif
#define TEAVM_FRAME ((__typeof__(teavm_shadowStack)*) (teavm_tries ? (void*) teavm_stackTop : (void*) &teavm_shadowStack))

#if TEAVM_INCREMENTAL

    #define TEAVM_ALLOC_STACK_DEF(sz, cs) \
        struct { TeaVM_StackFrame header; void* data[(sz)]; TEAVM_JUMP_BUFFERS } teavm_shadowStack; \
        teavm_shadowStack.header.next = teavm_stackTop; \
        teavm_shadowStack.header.callSites = (cs); \
        teavm_shadowStack.header.size = (sz); \
        teavm_stackTop = &teavm_shadowStack.header

    #define TEAVM_STACK_HEADER_ADD_SIZE 1

#else

    #define TEAVM_ALLOC_STACK(sz) \
        struct { TeaVM_StackFrame header; void* data[(sz)]; TEAVM_JUMP_BUFFERS } teavm_shadowStack; \
        teavm_shadowStack.header.next = teavm_stackTop; \
        teavm_shadowStack.header.size = (sz); \
        teavm_stackTop = &teavm_shadowStack.header

    #define TEAVM_STACK_HEADER_ADD_SIZE 0

#endif


#define TEAVM_RELEASE_STACK (teavm_stackTop = TEAVM_FRAME->header.next)
#define TEAVM_GC_ROOT(index, ptr) TEAVM_FRAME->data[index] = ptr
#define TEAVM_GC_ROOT_RELEASE(index) TEAVM_FRAME->data[index] = NULL
#define TEAVM_GC_ROOTS_COUNT(ptr) (((TeaVM_StackFrame*) (ptr))->size);
#define TEAVM_GET_GC_ROOTS(ptr) &((struct { TeaVM_StackFrame header; void* data[1]; }*) (ptr))->data;
#define TEAVM_CALL_SITE(id) (TEAVM_FRAME->header.callSiteId = (id))
#define TEAVM_WITH_CALL_SITE_ID(id, expr) (TEAVM_CALL_SITE(id), (expr))
#define TEAVM_EXCEPTION_HANDLER (TEAVM_FRAME->header.callSiteId)
#define TEAVM_SET_EXCEPTION_HANDLER(frame, id) (((TeaVM_StackFrame*) (frame))->callSiteId = (id))
#define TEAVM_SET_EXCEPTION_HANDLER_SKIP(frame) (((TeaVM_StackFrame*) (frame))->callSiteId++)
#define TEAVM_SET_EXCEPTION_HANDLER_RESTORE(frame) (((TeaVM_StackFrame*) (frame))->callSiteId--)
#define TEAVM_GET_NEXT_FRAME(frame) (((TeaVM_StackFrame*) (frame))->next)
#define TEAVM_GET_CALL_SITE_ID(frame) (((TeaVM_StackFrame*) (frame))->callSiteId)

extern TeaVM_StackFrame* teavm_stackTop;
