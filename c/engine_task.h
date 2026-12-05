// A pausable task with its own stack, for the chess engine.
//
// Games on the Playdate get only about 10 KB of stack, far too little for a
// chess search, and a long search must not freeze the game (the system
// resets games that stop responding). The engine therefore runs as a task
// on its own heap-allocated stack: the game resumes it once per frame, and
// the engine pauses itself (engine_task_yield) after a short slice of work.
//
// On the device the switch uses setjmp/longjmp plus one instruction to set
// the stack pointer; elsewhere (Simulator, desktop tests) it uses ucontext.
// Only one task exists at a time.

#pragma once

typedef void (*EngineTaskFn)(void *arg);

// Prepare fn(arg) to run on the task stack; it starts on the first resume.
// Returns -1 if a task is already running or the stack can't be allocated.
int engine_task_start(EngineTaskFn fn, void *arg);

// Run the task until it yields or finishes. Returns 1 if it is still
// running (paused), 0 if it has finished (or there is no task).
int engine_task_resume(void);

// From inside the task: pause and return control to engine_task_resume().
void engine_task_yield(void);

// 1 while code is executing on the task stack.
int engine_task_inside(void);

// 1 if a task has started and not finished.
int engine_task_active(void);

// Run fn(arg) on the task stack to completion (it shouldn't yield).
// Returns -1 if a task is already active.
int engine_task_run(EngineTaskFn fn, void *arg);
