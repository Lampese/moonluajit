///|
/// Trace container for JIT recording.
pub struct Trace {
  start_pc : Int
  ir : Array[IRIns]
}

///|
pub enum TraceReject {
  StartPcOutOfRange
  EndOfCode
  MaxIR
  GuardBackward
  JmpNotBackedge
  Unsupported(String)
} derive(Show)

///|
pub fn TraceReject::label(self : TraceReject) -> String {
  match self {
    TraceReject::StartPcOutOfRange => "start_pc_out_of_range"
    TraceReject::EndOfCode => "end_of_code"
    TraceReject::MaxIR => "max_ir"
    TraceReject::GuardBackward => "guard_backward"
    TraceReject::JmpNotBackedge => "jmp_not_backedge"
    TraceReject::Unsupported(op) => "unsupported:" + op
  }
}

///|
pub fn Trace::new(start_pc : Int) -> Trace {
  { start_pc, ir: [] }
}

///|
fn push_ir(trace : Trace, pc : Int, op : IROp, a : Int, b : Int, c : Int) -> Unit {
  trace.ir.push(IRIns::{ op, a, b, c, d: 0, pc })
}

///|
fn push_ir4(
  trace : Trace,
  pc : Int,
  op : IROp,
  a : Int,
  b : Int,
  c : Int,
  d : Int,
) -> Unit {
  trace.ir.push(IRIns::{ op, a, b, c, d, pc })
}

///|
fn encode_call_count(count : Int, is_tail : Bool) -> Int {
  if is_tail {
    -(count + 1)
  } else {
    count
  }
}

///|
pub fn record_trace_with_reason(
  chunk : @bytecode.Chunk,
  start_pc : Int,
) -> Result[Trace, TraceReject] {
  if start_pc < 0 || start_pc >= chunk.code.length() {
    return Err(TraceReject::StartPcOutOfRange)
  }
  let trace = Trace::new(start_pc)
  let code = chunk.code
  let mut pc = start_pc
  let max_ir = 512
  while pc < code.length() && trace.ir.length() < max_ir {
    match code[pc] {
      @bytecode.Instr::LoadK(dst, k) => {
        if k >= 0 && k < chunk.consts.length() {
          match chunk.consts[k] {
            @types.Value::Number(_) => push_ir(trace, pc, IROp::LoadK, dst, k, 0)
            _ => {
              push_ir(trace, pc, IROp::Exit, 0, pc, 0)
              return Ok(trace)
            }
          }
        } else {
          return Err(TraceReject::Unsupported("LoadK"))
        }
      }
      @bytecode.Instr::Move(dst, src) => push_ir(trace, pc, IROp::Move, dst, src, 0)
      @bytecode.Instr::GetGlobal(_, _) => return Err(TraceReject::Unsupported("GetGlobal"))
      @bytecode.Instr::SetGlobal(_, _) => return Err(TraceReject::Unsupported("SetGlobal"))
      @bytecode.Instr::GetUpvalue(_, _) => return Err(TraceReject::Unsupported("GetUpvalue"))
      @bytecode.Instr::SetUpvalue(_, _) => return Err(TraceReject::Unsupported("SetUpvalue"))
      @bytecode.Instr::Add(dst, a, b) => push_ir(trace, pc, IROp::Add, dst, a, b)
      @bytecode.Instr::Sub(dst, a, b) => push_ir(trace, pc, IROp::Sub, dst, a, b)
      @bytecode.Instr::Mul(dst, a, b) => push_ir(trace, pc, IROp::Mul, dst, a, b)
      @bytecode.Instr::Div(dst, a, b) => push_ir(trace, pc, IROp::Div, dst, a, b)
      @bytecode.Instr::Mod(_, _, _) => return Err(TraceReject::Unsupported("Mod"))
      @bytecode.Instr::Pow(_, _, _) => return Err(TraceReject::Unsupported("Pow"))
      @bytecode.Instr::Concat(_, _, _) => return Err(TraceReject::Unsupported("Concat"))
      @bytecode.Instr::Neg(dst, src) => push_ir(trace, pc, IROp::Neg, dst, src, 0)
      @bytecode.Instr::Not(dst, src) => push_ir(trace, pc, IROp::Not, dst, src, 0)
      @bytecode.Instr::Len(_, _) => return Err(TraceReject::Unsupported("Len"))
      @bytecode.Instr::ToNumber(_, _) => return Err(TraceReject::Unsupported("ToNumber"))
      @bytecode.Instr::NewTable(_) => return Err(TraceReject::Unsupported("NewTable"))
      @bytecode.Instr::GetIndex(_, _, _) => return Err(TraceReject::Unsupported("GetIndex"))
      @bytecode.Instr::SetIndex(_, _, _) => return Err(TraceReject::Unsupported("SetIndex"))
      @bytecode.Instr::GetField(_, _, _) => return Err(TraceReject::Unsupported("GetField"))
      @bytecode.Instr::SetField(_, _, _) => return Err(TraceReject::Unsupported("SetField"))
      @bytecode.Instr::Call(dst, func_reg, arg_start, arg_count) => {
        let mut is_tail = false
        if pc + 1 < code.length() {
          match code[pc + 1] {
            @bytecode.Instr::ReturnLast(_, count) if count == 0 => is_tail = true
            _ => ()
          }
        }
        let encoded = encode_call_count(arg_count, is_tail)
        push_ir4(trace, pc, IROp::Call, dst, func_reg, arg_start, encoded)
      }
      @bytecode.Instr::CallVar(dst, func_reg, arg_start, arg_count) => {
        let mut is_tail = false
        if pc + 1 < code.length() {
          match code[pc + 1] {
            @bytecode.Instr::ReturnLast(_, count) if count == 0 => is_tail = true
            _ => ()
          }
        }
        let encoded = encode_call_count(arg_count, is_tail)
        push_ir4(trace, pc, IROp::CallVar, dst, func_reg, arg_start, encoded)
      }
      @bytecode.Instr::Vararg(_) => {
        push_ir(trace, pc, IROp::Exit, 0, pc, 0)
        return Ok(trace)
      }
      @bytecode.Instr::GetLast(_, _) => {
        push_ir(trace, pc, IROp::Exit, 0, pc, 0)
        return Ok(trace)
      }
      @bytecode.Instr::LastLen(_) => {
        push_ir(trace, pc, IROp::Exit, 0, pc, 0)
        return Ok(trace)
      }
      @bytecode.Instr::AppendLast(_, _) => {
        push_ir(trace, pc, IROp::Exit, 0, pc, 0)
        return Ok(trace)
      }
      @bytecode.Instr::Closure(_, _) => return Err(TraceReject::Unsupported("Closure"))
      @bytecode.Instr::Eq(dst, a, b) => push_ir(trace, pc, IROp::Eq, dst, a, b)
      @bytecode.Instr::Ne(dst, a, b) => push_ir(trace, pc, IROp::Ne, dst, a, b)
      @bytecode.Instr::Lt(dst, a, b) => push_ir(trace, pc, IROp::Lt, dst, a, b)
      @bytecode.Instr::Le(dst, a, b) => push_ir(trace, pc, IROp::Le, dst, a, b)
      @bytecode.Instr::Gt(dst, a, b) => push_ir(trace, pc, IROp::Gt, dst, a, b)
      @bytecode.Instr::Ge(dst, a, b) => push_ir(trace, pc, IROp::Ge, dst, a, b)
      @bytecode.Instr::JmpIfFalse(reg, offset) => {
        let target = pc + 1 + offset
        if target <= pc {
          return Err(TraceReject::GuardBackward)
        }
        push_ir(trace, pc, IROp::GuardFalse, reg, target, 0)
      }
      @bytecode.Instr::Jmp(offset) => {
        let target = pc + 1 + offset
        if offset < 0 && target == start_pc {
          return Ok(trace)
        }
        if target < 0 || target > code.length() {
          return Err(TraceReject::JmpNotBackedge)
        }
        pc = target
        continue
      }
      @bytecode.Instr::Return(reg) => {
        push_ir(trace, pc, IROp::Return, reg, 0, 0)
        return Ok(trace)
      }
      @bytecode.Instr::ReturnMulti(_, _) => return Err(TraceReject::Unsupported("ReturnMulti"))
      @bytecode.Instr::ReturnLast(_, _) => return Err(TraceReject::Unsupported("ReturnLast"))
    }
    pc = pc + 1
  }
  if trace.ir.length() >= max_ir {
    Err(TraceReject::MaxIR)
  } else {
    Err(TraceReject::EndOfCode)
  }
}

///|
pub fn record_trace(chunk : @bytecode.Chunk, start_pc : Int) -> Trace? {
  match record_trace_with_reason(chunk, start_pc) {
    Ok(trace) => Some(trace)
    Err(_) => None
  }
}
