#pragma once
#include "definitions.h"
#include "core.h"
#include <stdint.h>
#include <stddef.h>

#if TEAVM_USE_SETJMP
    #include <setjmp.h>
#endif

#if TEAVM_USE_SETJMP
    #define TEAVM_JUMP_SUPPORTED 1

    #define TEAVM_RESTORE_JUMP_BUFFER \
        TEAVM_FRAME->header.jmpTarget = TEAVM_FRAME->header.jmpTarget->previous

    // stack.h teavm_tries: a try takes its level's buffer of the frame
    enum { teavm_tryDepth = 0 };

    #define TEAVM_TRY \
        do { \
            enum { teavm_tryLevel = teavm_tryDepth }; \
            enum { teavm_tryDepth = teavm_tryLevel + 1 }; \
            TEAVM_FRAME->jumps[teavm_tryLevel].previous = TEAVM_FRAME->header.jmpTarget; \
            TEAVM_FRAME->header.jmpTarget = &TEAVM_FRAME->jumps[teavm_tryLevel]; \
            int teavm_exceptionHandler = setjmp(TEAVM_FRAME->header.jmpTarget->buffer); \
            if (teavm_exceptionHandler == 0) {
    #define TEAVM_CATCH \
                TEAVM_RESTORE_JUMP_BUFFER; \
            } else { \
                TEAVM_RESTORE_JUMP_BUFFER; \
                switch (teavm_exceptionHandler) {
    #define TEAVM_END_TRY \
                    default: \
                        longjmp(TEAVM_FRAME->header.jmpTarget->buffer, teavm_exceptionHandler); \
                        break; \
                } \
            } \
        } while (0);

    #define TEAVM_JUMP_TO_FRAME(frame, id) \
        teavm_stackTop = (TeaVM_StackFrame*) (frame); \
        longjmp(teavm_stackTop->jmpTarget->buffer, id)


    #if TEAVM_UNIX
        #define TEAVM_UNREACHABLE __builtin_unreachable();
    #endif
    #if TEAVM_WINDOWS
        #define TEAVM_UNREACHABLE __assume(0);
    #endif
    #if TEAVM_PSP
        #define TEAVM_UNREACHABLE __builtin_unreachable();
    #endif
    #ifndef TEAVM_UNREACHABLE
        #define TEAVM_UNREACHABLE return;
    #endif

    inline static void* teavm_nullCheck(void* o) {
        if (o == NULL) {
            teavm_throwNullPointerException();
            TEAVM_UNREACHABLE
        }
        return o;
    }

    inline static int32_t teavm_checkBounds(int32_t index, void* array) {
        if (index < 0 || index >= TEAVM_ARRAY_LENGTH(array)) {
            teavm_throwArrayIndexOutOfBoundsException();
            TEAVM_UNREACHABLE
        }
        return index;
    }

    inline static int32_t teavm_checkLowerBound(int32_t index) {
        if (index < 0) {
            teavm_throwArrayIndexOutOfBoundsException();
            TEAVM_UNREACHABLE
        }
        return index;
    }

    inline static int32_t teavm_checkUpperBound(int32_t index, void* array) {
        if (index >= TEAVM_ARRAY_LENGTH(array)) {
            teavm_throwArrayIndexOutOfBoundsException();
            TEAVM_UNREACHABLE
        }
        return index;
    }

#else
    #define TEAVM_JUMP_SUPPORTED 0
    #define TEAVM_JUMP_TO_FRAME(frame, id)
#endif

extern void* teavm_catchException();
