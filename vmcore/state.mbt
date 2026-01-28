///|
/// VM state shared between the interpreter and JIT.
pub struct VMState {
  chunk : @bytecode.Chunk
  regs : Array[@types.Value]
  pc : Int
  varargs : Array[@types.Value]
  upvalues : Array[@types.Value]
}

///|
pub fn VMState::new(chunk : @bytecode.Chunk) -> VMState {
  let regs = Array::make(chunk.max_regs, @types.Value::Nil)
  { chunk, regs, pc: 0, varargs: [], upvalues: [] }
}

///|
pub fn VMState::new_with_varargs(
  chunk : @bytecode.Chunk,
  varargs : Array[@types.Value],
  upvalues : Array[@types.Value],
) -> VMState {
  let regs = Array::make(chunk.max_regs, @types.Value::Nil)
  { chunk, regs, pc: 0, varargs, upvalues }
}
