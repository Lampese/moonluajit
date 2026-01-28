// Call stub for executing generated code.
#include <stdint.h>

typedef int64_t (*trace_fn_t)(int64_t);
typedef int64_t (*trace_regs_fn_t)(double *);

int64_t moonluajit_call_trace(int64_t fn_ptr, int64_t arg) {
  trace_fn_t fn = (trace_fn_t)(uintptr_t)fn_ptr;
  return fn(arg);
}

int64_t moonluajit_call_trace_regs(int64_t fn_ptr, double *regs) {
  trace_regs_fn_t fn = (trace_regs_fn_t)(uintptr_t)fn_ptr;
  return fn(regs);
}
