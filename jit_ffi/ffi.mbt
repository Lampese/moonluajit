///|
/// Minimal FFI for executable memory and calling generated code.
pub extern "c" fn c_alloc_exec(size : Int) -> Int64 = "moonluajit_alloc_exec"

///|
/// Copy machine code into executable memory.
#borrow(code)
pub extern "c" fn c_copy_code(
  dest : Int64,
  code : FixedArray[Byte],
  size : Int,
) -> Int = "moonluajit_copy_code"

///|
pub extern "c" fn c_free_exec(ptr : Int64) -> Unit = "moonluajit_free_exec"

///|
/// Call a generated trace function with a single Int64 argument.
pub extern "c" fn c_call_trace(fn_ptr : Int64, arg : Int64) -> Int64 = "moonluajit_call_trace"

///|
/// Call a generated trace function with a register file pointer.
#borrow(regs)
pub extern "c" fn c_call_trace_regs(
  fn_ptr : Int64,
  regs : FixedArray[Double],
) -> Int64 = "moonluajit_call_trace_regs"
