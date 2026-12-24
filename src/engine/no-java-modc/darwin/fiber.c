/* TeaVM 0.14.1's fiber.c (org/teavm/backend/c/fiber.c, Apache-2.0) with a macOS branch: no POSIX timers there.
 * build-modc-native (and the no-java-newprog workflow) copy it over the generated fiber.c on darwin only, as Track B
 * copies its wasi-port C files for wasi (spike/endive-jit-teavm/test/fixtures.vs). Linux and Windows keep TeaVM's. */
#include "fiber.h"
#include "definitions.h"
#include <stddef.h>
#include <locale.h>
#include <time.h>

#if TEAVM_UNIX
    #include <signal.h>
#endif
#if TEAVM_WINDOWS
    #include <Windows.h>
    #include <synchapi.h>
#endif
#if TEAVM_PSP
    #include <pspkernel.h>
#endif

#if TEAVM_UNIX && !defined(__APPLE__)
    static timer_t teavm_queueTimer;
#endif
#if TEAVM_UNIX && defined(__APPLE__)
    /* macOS has no POSIX timers (timer_create, SIGRTMIN, sigwaitinfo): the event queue's wait is a condition
     * variable with a deadline, and teavm_interrupt signals it */
    #include <pthread.h>
    #include <sys/time.h>
    static pthread_mutex_t teavm_queueLock = PTHREAD_MUTEX_INITIALIZER;
    static pthread_cond_t teavm_queueCond = PTHREAD_COND_INITIALIZER;
    static int teavm_queueInterrupted = 0;
#endif
#if TEAVM_WINDOWS
    static HANDLE teavm_queueTimer;
#endif

void teavm_initFiber() {

    #if TEAVM_UNIX && defined(__APPLE__)
        setlocale (LC_ALL, "");
    #endif
    #if TEAVM_UNIX && !defined(__APPLE__)
        #ifndef __EMSCRIPTEN__
            setlocale (LC_ALL, "");

            struct sigaction sigact;
            sigact.sa_flags = 0;
            sigact.sa_handler = NULL;
            sigaction(SIGRTMIN, &sigact, NULL);

            sigset_t signals;
            sigemptyset(&signals);
            sigaddset(&signals, SIGRTMIN);
            sigprocmask(SIG_BLOCK, &signals, NULL);

            struct sigevent sev;
            sev.sigev_notify = SIGEV_SIGNAL;
            sev.sigev_signo = SIGRTMIN;
            timer_create(CLOCK_REALTIME, &sev, &teavm_queueTimer);
        #endif
    #endif

    #if TEAVM_WINDOWS
        LARGE_INTEGER perf = { .QuadPart  = 0 };
        QueryPerformanceFrequency(&perf);
        teavm_perfFrequency = perf.QuadPart;
        QueryPerformanceCounter(&perf);
        teavm_perfInitTime = perf.QuadPart;

        teavm_queueTimer = CreateEvent(NULL, TRUE, FALSE, TEXT("TeaVM_eventQueue"));

        SYSTEMTIME unixEpochStart = {
            .wYear = 1970,
            .wMonth = 1,
            .wDayOfWeek = 3,
            .wDay = 1
        };
        FILETIME fileTimeStart;
        SystemTimeToFileTime(&unixEpochStart, &fileTimeStart);
        teavm_unixTimeOffset = fileTimeStart.dwLowDateTime | ((uint64_t) fileTimeStart.dwHighDateTime << 32);
    #endif
}


#if TEAVM_UNIX && defined(__APPLE__)
    void teavm_waitFor(int64_t timeout) {
        struct timeval now;
        gettimeofday(&now, NULL);
        int64_t ns = (int64_t) now.tv_usec * 1000 + (timeout % 1000) * 1000000L;
        struct timespec until = { .tv_sec = now.tv_sec + timeout / 1000 + ns / 1000000000L, .tv_nsec = ns % 1000000000L };
        pthread_mutex_lock(&teavm_queueLock);
        while (!teavm_queueInterrupted) {
            if (pthread_cond_timedwait(&teavm_queueCond, &teavm_queueLock, &until) != 0) break;
        }
        teavm_queueInterrupted = 0;
        pthread_mutex_unlock(&teavm_queueLock);
    }

    void teavm_interrupt() {
        pthread_mutex_lock(&teavm_queueLock);
        teavm_queueInterrupted = 1;
        pthread_cond_signal(&teavm_queueCond);
        pthread_mutex_unlock(&teavm_queueLock);
    }
#endif

#if TEAVM_UNIX && !defined(__APPLE__)
    #ifdef __EMSCRIPTEN__
        void teavm_waitFor(int64_t timeout) {
            abort();
        }
        void teavm_interrupt() {
            abort();
        }
    #else
        void teavm_waitFor(int64_t timeout) {
            struct itimerspec its = {0};
            its.it_value.tv_sec = timeout / 1000;
            its.it_value.tv_nsec = (timeout % 1000) * 1000000L;
            timer_settime(teavm_queueTimer, 0, &its, NULL);

            sigset_t signals;
            sigemptyset(&signals);
            sigaddset(&signals, SIGRTMIN);
            siginfo_t actualSignal;
            sigwaitinfo(&signals, &actualSignal);
        }

        void teavm_interrupt() {
            struct itimerspec its = {0};
            timer_settime(teavm_queueTimer, 0, &its, NULL);
            raise(SIGRTMIN);
        }
    #endif
#endif

#if TEAVM_WINDOWS
    void teavm_waitFor(int64_t timeout) {
        WaitForSingleObject(teavm_queueTimer, (DWORD) timeout);
        ResetEvent(teavm_queueTimer);
    }

    void teavm_interrupt() {
        SetEvent(teavm_queueTimer);
    }
#endif

#if TEAVM_PSP
    void teavm_waitFor(int64_t timeout) {
        // PSP implementation: simple delay
        if (timeout > 0) {
            sceKernelDelayThread(timeout * 1000); // timeout in ms, sceKernelDelayThread in us
        }
    }

    void teavm_interrupt() {
        // Stub for PSP
    }
#endif
