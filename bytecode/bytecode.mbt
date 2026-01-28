///|
/// Bytecode instructions for the interpreter and JIT.
pub enum Instr {
  LoadK(Int, Int)
  Move(Int, Int)
  GetGlobal(Int, Int)
  SetGlobal(Int, Int)
  GetUpvalue(Int, Int)
  SetUpvalue(Int, Int)
  Add(Int, Int, Int)
  Sub(Int, Int, Int)
  Mul(Int, Int, Int)
  Div(Int, Int, Int)
  Mod(Int, Int, Int)
  Pow(Int, Int, Int)
  Concat(Int, Int, Int)
  Neg(Int, Int)
  Not(Int, Int)
  Len(Int, Int)
  ToNumber(Int, Int)
  NewTable(Int)
  GetIndex(Int, Int, Int)
  SetIndex(Int, Int, Int)
  GetField(Int, Int, Int)
  SetField(Int, Int, Int)
  Call(Int, Int, Int, Int)
  CallVar(Int, Int, Int, Int)
  Vararg(Int)
  GetLast(Int, Int)
  LastLen(Int)
  AppendLast(Int, Int)
  Closure(Int, Int)
  Eq(Int, Int, Int)
  Ne(Int, Int, Int)
  Lt(Int, Int, Int)
  Le(Int, Int, Int)
  Gt(Int, Int, Int)
  Ge(Int, Int, Int)
  Jmp(Int)
  JmpIfFalse(Int, Int)
  Return(Int)
  ReturnMulti(Int, Int)
  ReturnLast(Int, Int)
} derive(Show)

///|
pub enum UpvalueDesc {
  Local(Int)
  Upvalue(Int)
} derive(Show)

///|
pub enum CallInfo {
  Method(String)
} derive(Show, Eq)

///|
pub struct LocalDebug {
  name : String
  reg : Int
  start_pc : Int
  mut end_pc : Int
}

///|
pub struct Chunk {
  id : Int
  code : Array[Instr]
  lines : Array[Int]
  consts : Array[@types.Value]
  max_regs : Int
  protos : Array[Chunk]
  upvalues : Array[UpvalueDesc]
  local_names : Array[String?]
  boxed_locals : Array[Bool]
  locals : Array[LocalDebug]
  upvalue_names : Array[String]
  call_info : Array[CallInfo?]
  param_count : Int
  is_vararg : Bool
  line_defined : Int
  last_line_defined : Int
}
