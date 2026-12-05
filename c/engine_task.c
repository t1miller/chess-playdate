// See engine_task.h.

#if !defined(TARGET_PLAYDATE)
    // ucontext is deprecated on macOS but still works (also on Apple Silicon)
    #define _XOPEN_SOURCE 600
    #pragma GCC diagnostic ignored "-Wdeprecated-declarations"
#endif

#include <stdint.h>
#include <stdlib.h>

#include "engine_task.h"

// 64 KB: Ethereal needs ~7 KB to start a search plus ~200 bytes per ply
// (see c/ethereal/search.h), so this covers its maximum depth with room
// for evaluation and interrupts.
#define TASK_STACK_SIZE (64 * 1024)

enum { TASK_IDLE, TASK_READY, TASK_RUNNING, TASK_DONE };

static int state = TASK_IDLE;
static int inside = 0;
static EngineTaskFn taskFn;
static void *taskArg;
static char *stack = NULL;

#if defined(TARGET_PLAYDATE)

#include <setjmp.h>

static jmp_buf callerContext, taskContext;

static void __attribute__((noinline, noreturn)) taskEntry(void) {
    taskFn(taskArg);
    state = TASK_DONE;
    inside = 0;
    // the frame that called us lives on the other stack: never return
    longjmp(callerContext, 1);
    __builtin_unreachable();
}

int engine_task_resume(void) {
    if (state != TASK_READY && state != TASK_RUNNING) return 0;
    if (setjmp(callerContext) == 0) {
        inside = 1;
        if (state == TASK_READY) {
            state = TASK_RUNNING;
            // start taskEntry with the stack pointer at the top of our stack
            // (the stack grows down; AAPCS wants 8-byte alignment)
            void *top = (void *) (((uintptr_t) (stack + TASK_STACK_SIZE)) & ~(uintptr_t) 7);
            void (*entry)(void) = taskEntry;
            __asm__ volatile(
                "mov sp, %0\n\t"
                "blx %1\n\t"
                : : "r" (top), "r" (entry) : "memory");
            __builtin_unreachable();
        }
        longjmp(taskContext, 1);
    }
    return state == TASK_RUNNING;
}

void engine_task_yield(void) {
    if (!inside) return;
    if (setjmp(taskContext) == 0) {
        inside = 0;
        longjmp(callerContext, 1);
    }
}

#else // Simulator and desktop: ucontext

#include <ucontext.h>

static ucontext_t callerContext, taskContext;

static void taskEntry(void) {
    taskFn(taskArg);
    state = TASK_DONE;
    inside = 0;
    // returning switches to uc_link (the caller of engine_task_resume)
}

int engine_task_resume(void) {
    if (state != TASK_READY && state != TASK_RUNNING) return 0;
    if (state == TASK_READY) {
        getcontext(&taskContext);
        taskContext.uc_stack.ss_sp = stack;
        taskContext.uc_stack.ss_size = TASK_STACK_SIZE;
        taskContext.uc_link = &callerContext;
        makecontext(&taskContext, taskEntry, 0);
        state = TASK_RUNNING;
    }
    inside = 1;
    swapcontext(&callerContext, &taskContext);
    return state == TASK_RUNNING;
}

void engine_task_yield(void) {
    if (!inside) return;
    inside = 0;
    swapcontext(&taskContext, &callerContext);
}

#endif

int engine_task_start(EngineTaskFn fn, void *arg) {
    if (state == TASK_READY || state == TASK_RUNNING) return -1;
    if (stack == NULL) {
        stack = malloc(TASK_STACK_SIZE);
        if (stack == NULL) return -1;
    }
    taskFn = fn;
    taskArg = arg;
    state = TASK_READY;
    return 0;
}

int engine_task_inside(void) {
    return inside;
}

int engine_task_active(void) {
    return state == TASK_READY || state == TASK_RUNNING;
}

int engine_task_run(EngineTaskFn fn, void *arg) {
    if (engine_task_start(fn, arg) != 0) return -1;
    while (engine_task_resume()) { }
    return 0;
}
