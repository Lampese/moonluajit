///|
/// Trace container for JIT recording.
pub struct Trace {
  start_pc : Int
  ir : Array[IRIns]
}

///|
pub fn Trace::new(start_pc : Int) -> Trace {
  { start_pc, ir: [] }
}

///|
fn push_ir(trace : Trace, op : IROp, a : Int, b : Int, c : Int) -> Unit {
  trace.ir.push(IRIns::{ op, a, b, c })
}

///|
pub fn record_trace(chunk : @bytecode.Chunk, start_pc : Int) -> Trace? {
  if start_pc < 0 || start_pc >= chunk.code.length() {
    return None
  }
  let trace = Trace::new(start_pc)
  let code = chunk.code
  let mut pc = start_pc
  let max_ir = 512
  while pc < code.length() && trace.ir.length() < max_ir {
    match code[pc] {
      @bytecode.Instr::LoadK(dst, k) => push_ir(trace, IROp::LoadK, dst, k, 0)
      @bytecode.Instr::Move(dst, src) => push_ir(trace, IROp::Move, dst, src, 0)
      @bytecode.Instr::GetGlobal(_, _) => return None
      @bytecode.Instr::SetGlobal(_, _) => return None
      @bytecode.Instr::GetUpvalue(_, _) => return None
      @bytecode.Instr::SetUpvalue(_, _) => return None
      @bytecode.Instr::Add(dst, a, b) => push_ir(trace, IROp::Add, dst, a, b)
      @bytecode.Instr::Sub(dst, a, b) => push_ir(trace, IROp::Sub, dst, a, b)
      @bytecode.Instr::Mul(dst, a, b) => push_ir(trace, IROp::Mul, dst, a, b)
      @bytecode.Instr::Div(dst, a, b) => push_ir(trace, IROp::Div, dst, a, b)
      @bytecode.Instr::Mod(_, _, _) => return None
      @bytecode.Instr::Pow(_, _, _) => return None
      @bytecode.Instr::Concat(_, _, _) => return None
      @bytecode.Instr::Neg(dst, src) => push_ir(trace, IROp::Neg, dst, src, 0)
      @bytecode.Instr::Not(dst, src) => push_ir(trace, IROp::Not, dst, src, 0)
      @bytecode.Instr::Len(_, _) => return None
      @bytecode.Instr::ToNumber(_, _) => return None
      @bytecode.Instr::NewTable(_) => return None
      @bytecode.Instr::GetIndex(_, _, _) => return None
      @bytecode.Instr::SetIndex(_, _, _) => return None
      @bytecode.Instr::GetField(_, _, _) => return None
      @bytecode.Instr::SetField(_, _, _) => return None
      @bytecode.Instr::Call(_, _, _, _) => return None
      @bytecode.Instr::CallVar(_, _, _, _) => return None
      @bytecode.Instr::Vararg(_) => return None
      @bytecode.Instr::GetLast(_, _) => return None
      @bytecode.Instr::LastLen(_) => return None
      @bytecode.Instr::AppendLast(_, _) => return None
      @bytecode.Instr::Closure(_, _) => return None
      @bytecode.Instr::Eq(dst, a, b) => push_ir(trace, IROp::Eq, dst, a, b)
      @bytecode.Instr::Ne(dst, a, b) => push_ir(trace, IROp::Ne, dst, a, b)
      @bytecode.Instr::Lt(dst, a, b) => push_ir(trace, IROp::Lt, dst, a, b)
      @bytecode.Instr::Le(dst, a, b) => push_ir(trace, IROp::Le, dst, a, b)
      @bytecode.Instr::Gt(dst, a, b) => push_ir(trace, IROp::Gt, dst, a, b)
      @bytecode.Instr::Ge(dst, a, b) => push_ir(trace, IROp::Ge, dst, a, b)
      @bytecode.Instr::JmpIfFalse(reg, offset) => {
        let target = pc + 1 + offset
        if target <= pc {
          return None
        }
        push_ir(trace, IROp::GuardFalse, reg, target, 0)
      }
      @bytecode.Instr::Jmp(offset) => {
        let target = pc + 1 + offset
        if offset < 0 && target == start_pc {
          return Some(trace)
        }
        return None
      }
      @bytecode.Instr::Return(reg) => {
        push_ir(trace, IROp::Return, reg, 0, 0)
        return Some(trace)
      }
      @bytecode.Instr::ReturnMulti(_, _) => return None
      @bytecode.Instr::ReturnLast(_, _) => return None
    }
    pc = pc + 1
  }
  None
}
