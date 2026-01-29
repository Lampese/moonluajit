///|
/// A compiled trace and its execution metadata.
pub struct CompiledTrace {
  start_pc : Int
  exit_pc : Int
  reg_len : Int
  read_regs : Array[Int]
  write_regs : Array[Int]
  call_sites : Array[CallSite]
  move_fixups : Array[MoveFixup]
  code_ptr : Int64
  code_size : Int
}

///|
pub struct CallSite {
  pc : Int
  dst : Int
  func_reg : Int
  arg_start : Int
  arg_count : Int
  is_vararg : Bool
  is_tail : Bool
  move_fixups : Array[MoveFixup]
  resume_fixups : Array[MoveFixup]
}

///|
pub struct MoveFixup {
  dst : Int
  src : Int
}

///|
pub enum CompileReject {
  EmptyTrace
  NoRegisters
  NonNumberReadReg
  Unsupported(String)
  NonNumberConst
  BadCmpDest(Int)
  CmpDestNotGuard(Int, Int, Bool)
  GuardMissing
  ExitMissing
  EmitFailed
  ExecAllocFailed
  ExecCopyFailed
} derive(Show)

///|
pub fn CompileReject::label(self : CompileReject) -> String {
  match self {
    CompileReject::EmptyTrace => "empty_trace"
    CompileReject::NoRegisters => "no_registers"
    CompileReject::NonNumberReadReg => "non_number_read_reg"
    CompileReject::Unsupported(op) => "unsupported:" + op
    CompileReject::NonNumberConst => "non_number_const"
    CompileReject::BadCmpDest(_) => "bad_cmp_dest"
    CompileReject::CmpDestNotGuard(_, _, _) => "cmp_dest_not_guard"
    CompileReject::GuardMissing => "guard_missing"
    CompileReject::ExitMissing => "exit_missing"
    CompileReject::EmitFailed => "emit_failed"
    CompileReject::ExecAllocFailed => "exec_alloc_failed"
    CompileReject::ExecCopyFailed => "exec_copy_failed"
  }
}

///|
fn mark_used(flags : Array[Bool], reg : Int) -> Unit {
  if reg >= 0 && reg < flags.length() {
    flags[reg] = true
  }
}

///|
fn mark_use(counts : Array[Int], reg : Int) -> Unit {
  if reg >= 0 && reg < counts.length() {
    counts[reg] = counts[reg] + 1
  }
}

///|
fn max3(a : Int, b : Int, c : Int) -> Int {
  let ab = if a > b { a } else { b }
  if ab > c { ab } else { c }
}

///|
fn op_reads(ins : IRIns, counts : Array[Int], guard_use : Array[Bool]) -> Unit {
  match ins.op {
    IROp::LoadK => ()
    IROp::Move => mark_use(counts, ins.b)
    IROp::Add => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Sub => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Mul => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Div => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Neg => mark_use(counts, ins.b)
    IROp::Not => mark_use(counts, ins.b)
    IROp::Eq => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Ne => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Lt => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Le => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Gt => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Ge => { mark_use(counts, ins.b); mark_use(counts, ins.c) }
    IROp::Call | IROp::CallVar => ()
    IROp::GuardFalse => {
      mark_use(counts, ins.a)
      if ins.a >= 0 && ins.a < guard_use.length() {
        guard_use[ins.a] = true
      }
    }
    IROp::Exit => ()
    IROp::Return => mark_use(counts, ins.a)
  }
}

///|
fn record_usage(trace : Trace, max_reg : Int) -> (Array[Int], Array[Bool]) {
  let counts = Array::make(max_reg + 1, 0)
  let guard_use = Array::make(max_reg + 1, false)
  for ins in trace.ir {
    op_reads(ins, counts, guard_use)
  }
  (counts, guard_use)
}

///|
fn build_write_regs(
  trace : Trace,
  max_reg : Int,
  counts : Array[Int],
  guard_use : Array[Bool],
  read_regs : Array[Int],
) -> (Array[Bool], Array[Int]) {
  let write_flags = Array::make(max_reg + 1, false)
  let numeric = Array::make(max_reg + 1, false)
  for reg in read_regs {
    if reg >= 0 && reg < numeric.length() {
      numeric[reg] = true
    }
  }
  for ins in trace.ir {
    match ins.op {
      IROp::LoadK => {
        mark_used(numeric, ins.a)
        mark_used(write_flags, ins.a)
      }
      IROp::Move => {
        let mut is_numeric = false
        if ins.b >= 0 && ins.b < numeric.length() {
          is_numeric = numeric[ins.b]
        }
        if ins.a >= 0 && ins.a < numeric.length() {
          numeric[ins.a] = is_numeric
          if is_numeric {
            write_flags[ins.a] = true
          }
        }
      }
      IROp::Add | IROp::Sub | IROp::Mul | IROp::Div => {
        mark_used(numeric, ins.a)
        mark_used(write_flags, ins.a)
      }
      IROp::Neg | IROp::Not => {
        mark_used(numeric, ins.a)
        mark_used(write_flags, ins.a)
      }
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        mark_used(numeric, ins.a)
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(write_flags, ins.a)
        }
      }
      IROp::Call | IROp::CallVar => {
        clear_if_in_range(numeric, ins.a)
      }
      IROp::GuardFalse => ()
      IROp::Exit => ()
      IROp::Return => {
        mark_used(numeric, ins.a)
        mark_used(write_flags, ins.a)
      }
    }
  }
  let write_regs : Array[Int] = []
  for i in 0..<write_flags.length() {
    if write_flags[i] {
      write_regs.push(i)
    }
  }
  (write_flags, write_regs)
}

///|
fn mark_read_before_write(
  read_flags : Array[Bool],
  defined : Array[Bool],
  reg : Int,
) -> Unit {
  if reg >= 0 && reg < read_flags.length() && !defined[reg] {
    read_flags[reg] = true
  }
}

///|
fn clear_if_in_range(flags : Array[Bool], reg : Int) -> Unit {
  if reg >= 0 && reg < flags.length() {
    flags[reg] = false
  }
}

///|
fn clear_move_def(last_move_src : Array[Int], reg : Int) -> Unit {
  if reg >= 0 && reg < last_move_src.length() {
    last_move_src[reg] = -1
  }
}

///|
fn build_call_move_fixups(
  last_move_src : Array[Int],
  func_reg : Int,
  arg_start : Int,
  arg_count : Int,
) -> Array[MoveFixup] {
  let fixups : Array[MoveFixup] = []
  match resolve_move_chain(last_move_src, func_reg) {
    Some(src) => fixups.push(MoveFixup::{ dst: func_reg, src })
    None => ()
  }
  for i in 0..<arg_count {
    let reg = arg_start + i
    if reg == func_reg {
      continue
    }
    match resolve_move_chain(last_move_src, reg) {
      Some(src) => fixups.push(MoveFixup::{ dst: reg, src })
      None => ()
    }
  }
  fixups
}

///|
fn add_resume_fixup(
  fixups : Array[MoveFixup],
  last_move_src : Array[Int],
  write_flags : Array[Bool],
  reg : Int,
) -> Unit {
  if reg < 0 || reg >= last_move_src.length() {
    return
  }
  if reg < write_flags.length() && write_flags[reg] {
    return
  }
  match resolve_move_chain(last_move_src, reg) {
    Some(src) => {
      if src == reg {
        return
      }
      for item in fixups {
        if item.dst == reg {
          return
        }
      }
      fixups.push(MoveFixup::{ dst: reg, src })
    }
    None => ()
  }
}

///|
fn build_resume_fixups_after_call(
  chunk : @bytecode.Chunk,
  pc : Int,
  last_move_src : Array[Int],
  write_flags : Array[Bool],
) -> Array[MoveFixup] {
  if pc + 1 < 0 || pc + 1 >= chunk.code.length() {
    return []
  }
  let fixups : Array[MoveFixup] = []
  match chunk.code[pc + 1] {
    @bytecode.Instr::Call(_, func_reg, arg_start, arg_count)
    | @bytecode.Instr::CallVar(_, func_reg, arg_start, arg_count) => {
      add_resume_fixup(fixups, last_move_src, write_flags, func_reg)
      for i in 0..<arg_count {
        add_resume_fixup(fixups, last_move_src, write_flags, arg_start + i)
      }
    }
    _ => ()
  }
  fixups
}

///|
fn build_trace_move_fixups(
  last_move_src : Array[Int],
  write_flags : Array[Bool],
) -> Array[MoveFixup] {
  let fixups : Array[MoveFixup] = []
  for reg in 0..<last_move_src.length() {
    if reg < write_flags.length() && write_flags[reg] {
      continue
    }
    match resolve_move_chain(last_move_src, reg) {
      Some(src) => {
        if src != reg {
          fixups.push(MoveFixup::{ dst: reg, src })
        }
      }
      None => ()
    }
  }
  fixups
}

///|
fn resolve_move_chain(last_move_src : Array[Int], reg : Int) -> Int? {
  if reg < 0 || reg >= last_move_src.length() {
    return None
  }
  let mut cur = reg
  let visited = Array::make(last_move_src.length(), false)
  let mut steps = 0
  while steps <= last_move_src.length() {
    if visited[cur] {
      return None
    }
    visited[cur] = true
    let next = last_move_src[cur]
    if next < 0 || next == cur || next >= last_move_src.length() {
      break
    }
    cur = next
    steps = steps + 1
  }
  if cur != reg {
    Some(cur)
  } else {
    None
  }
}

///|
fn record_reads_before_write(
  ins : IRIns,
  ins_index : Int,
  read_flags : Array[Bool],
  defined : Array[Bool],
  move_src_needed : Array[Bool],
) -> Unit {
  match ins.op {
    IROp::LoadK => ()
    IROp::Move => {
      if ins_index >= 0 && ins_index < move_src_needed.length() && move_src_needed[ins_index] {
        mark_read_before_write(read_flags, defined, ins.b)
      }
    }
    IROp::Add => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Sub => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Mul => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Div => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Neg => mark_read_before_write(read_flags, defined, ins.b)
    IROp::Not => mark_read_before_write(read_flags, defined, ins.b)
    IROp::Eq => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Ne => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Lt => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Le => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Gt => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Ge => {
      mark_read_before_write(read_flags, defined, ins.b)
      mark_read_before_write(read_flags, defined, ins.c)
    }
    IROp::Call | IROp::CallVar => ()
    IROp::GuardFalse => mark_read_before_write(read_flags, defined, ins.a)
    IROp::Exit => ()
    IROp::Return => mark_read_before_write(read_flags, defined, ins.a)
  }
}

///|
fn record_writes(defined : Array[Bool], ins : IRIns) -> Unit {
  match ins.op {
    IROp::LoadK => mark_used(defined, ins.a)
    IROp::Move => mark_used(defined, ins.a)
    IROp::Add => mark_used(defined, ins.a)
    IROp::Sub => mark_used(defined, ins.a)
    IROp::Mul => mark_used(defined, ins.a)
    IROp::Div => mark_used(defined, ins.a)
    IROp::Neg => mark_used(defined, ins.a)
    IROp::Not => mark_used(defined, ins.a)
    IROp::Eq => mark_used(defined, ins.a)
    IROp::Ne => mark_used(defined, ins.a)
    IROp::Lt => mark_used(defined, ins.a)
    IROp::Le => mark_used(defined, ins.a)
    IROp::Gt => mark_used(defined, ins.a)
    IROp::Ge => mark_used(defined, ins.a)
    IROp::Call | IROp::CallVar => mark_used(defined, ins.a)
    IROp::GuardFalse => ()
    IROp::Exit => ()
    IROp::Return => ()
  }
}

///|
fn compute_move_src_needed(trace : Trace, max_reg : Int) -> Array[Bool] {
  let needed = Array::make(max_reg + 1, false)
  let move_src_needed = Array::make(trace.ir.length(), false)
  let mut i = trace.ir.length()
  while i > 0 {
    i = i - 1
    let ins = trace.ir[i]
    match ins.op {
      IROp::Move => {
        if ins.a >= 0 && ins.a < needed.length() && needed[ins.a] {
          move_src_needed[i] = true
          needed[ins.a] = false
          mark_used(needed, ins.b)
        }
      }
      IROp::Add | IROp::Sub | IROp::Mul | IROp::Div => {
        mark_used(needed, ins.b)
        mark_used(needed, ins.c)
        clear_if_in_range(needed, ins.a)
      }
      IROp::Neg | IROp::Not => {
        mark_used(needed, ins.b)
        clear_if_in_range(needed, ins.a)
      }
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        mark_used(needed, ins.b)
        mark_used(needed, ins.c)
        clear_if_in_range(needed, ins.a)
      }
      IROp::GuardFalse => mark_used(needed, ins.a)
      IROp::Return => mark_used(needed, ins.a)
      IROp::LoadK => clear_if_in_range(needed, ins.a)
      IROp::Call | IROp::CallVar => clear_if_in_range(needed, ins.a)
      IROp::Exit => ()
    }
  }
  move_src_needed
}

///|
fn build_read_regs(trace : Trace, max_reg : Int) -> Array[Int] {
  let read_flags = Array::make(max_reg + 1, false)
  let defined = Array::make(max_reg + 1, false)
  let move_src_needed = compute_move_src_needed(trace, max_reg)
  let mut idx = 0
  for ins in trace.ir {
    record_reads_before_write(ins, idx, read_flags, defined, move_src_needed)
    record_writes(defined, ins)
    idx = idx + 1
  }
  let read_regs : Array[Int] = []
  for i in 0..<read_flags.length() {
    if read_flags[i] {
      read_regs.push(i)
    }
  }
  read_regs
}

///|
fn read_regs_for_trace(trace : Trace) -> Array[Int] {
  let max_reg = max_reg_in_trace(trace)
  if max_reg < 0 {
    return []
  }
  build_read_regs(trace, max_reg)
}

///|
fn max_reg_in_trace(trace : Trace) -> Int {
  let mut max_reg = -1
  for ins in trace.ir {
    match ins.op {
      IROp::LoadK => max_reg = if ins.a > max_reg { ins.a } else { max_reg }
      IROp::Move => {
        max_reg = if ins.a > max_reg { ins.a } else { max_reg }
        max_reg = if ins.b > max_reg { ins.b } else { max_reg }
      }
      IROp::Add | IROp::Sub | IROp::Mul | IROp::Div | IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        max_reg = max3(max_reg, ins.a, ins.b)
        max_reg = if ins.c > max_reg { ins.c } else { max_reg }
      }
      IROp::Neg | IROp::Not => {
        max_reg = if ins.a > max_reg { ins.a } else { max_reg }
        max_reg = if ins.b > max_reg { ins.b } else { max_reg }
      }
      IROp::GuardFalse => {
        max_reg = if ins.a > max_reg { ins.a } else { max_reg }
      }
      IROp::Call | IROp::CallVar => {
        max_reg = max3(max_reg, ins.a, ins.b)
        let encoded = ins.d
        let arg_count = if encoded < 0 { -encoded - 1 } else { encoded }
        if arg_count > 0 {
          let last_arg = ins.c + arg_count - 1
          max_reg = if last_arg > max_reg { last_arg } else { max_reg }
        }
      }
      IROp::Exit => ()
      IROp::Return => {
        max_reg = if ins.a > max_reg { ins.a } else { max_reg }
      }
    }
  }
  max_reg
}

///|
fn cmp_kind_for(op : IROp) -> Int? {
  match op {
    IROp::Eq => Some(0)
    IROp::Ne => Some(1)
    IROp::Lt => Some(2)
    IROp::Le => Some(3)
    IROp::Gt => Some(4)
    IROp::Ge => Some(5)
    _ => None
  }
}

///|
pub fn try_compile_trace(trace : Trace, chunk : @bytecode.Chunk) -> CompiledTrace? {
  match try_compile_trace_with_reason(trace, chunk) {
    Ok(compiled) => Some(compiled)
    Err(_) => None
  }
}

///|
pub fn try_compile_trace_with_reason(
  trace : Trace,
  chunk : @bytecode.Chunk,
) -> Result[CompiledTrace, CompileReject] {
  if trace.ir.length() == 0 {
    return Err(CompileReject::EmptyTrace)
  }
  let max_reg = max_reg_in_trace(trace)
  if max_reg < 0 {
    return Err(CompileReject::NoRegisters)
  }
  let read_regs = build_read_regs(trace, max_reg)
  let (counts, guard_use) = record_usage(trace, max_reg)
  let (write_flags, write_regs) =
    build_write_regs(trace, max_reg, counts, guard_use, read_regs)
  let cmp_kind = Array::make(max_reg + 1, -1)
  let cmp_left = Array::make(max_reg + 1, -1)
  let cmp_right = Array::make(max_reg + 1, -1)
  let cmp_alias = Array::make(max_reg + 1, -1)
  let mut exit_pc : Int? = None
  let mut guard_count = 0
  let call_sites : Array[CallSite] = []
  let last_move_src = Array::make(max_reg + 1, -1)

  for ins in trace.ir {
    match ins.op {
      IROp::Move => {
        let dst = ins.a
        if dst >= 0 && dst < counts.length() && guard_use[dst] && counts[dst] == 1 {
          let src = ins.b
          if src >= 0 && src < cmp_alias.length() {
            cmp_alias[src] = dst
          }
        }
      }
      _ => ()
    }
  }

  for ins in trace.ir {
    match ins.op {
      IROp::Not => return Err(CompileReject::Unsupported("Not"))
      IROp::Return => return Err(CompileReject::Unsupported("Return"))
      IROp::LoadK => {
        let idx = ins.b
        if idx < 0 || idx >= chunk.consts.length() {
          return Err(CompileReject::NonNumberConst)
        }
        match chunk.consts[idx] {
          @types.Value::Number(_) => ()
          _ => return Err(CompileReject::NonNumberConst)
        }
      }
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        let dest = ins.a
        if dest < 0 || dest >= counts.length() {
          return Err(CompileReject::BadCmpDest(dest))
        }
        let mut guard_dest = -1
        if counts[dest] == 1 && guard_use[dest] {
          guard_dest = dest
        } else if dest >= 0 && dest < cmp_alias.length() && cmp_alias[dest] >= 0 {
          guard_dest = cmp_alias[dest]
        } else {
          return Err(CompileReject::CmpDestNotGuard(dest, counts[dest], guard_use[dest]))
        }
        match cmp_kind_for(ins.op) {
          Some(kind) => {
            if guard_dest < 0 || guard_dest >= cmp_kind.length() {
              return Err(CompileReject::BadCmpDest(dest))
            }
            if cmp_kind[guard_dest] != -1 {
              return Err(CompileReject::CmpDestNotGuard(dest, counts[dest], guard_use[dest]))
            }
            cmp_kind[guard_dest] = kind
            cmp_left[guard_dest] = ins.b
            cmp_right[guard_dest] = ins.c
          }
          None => return Err(CompileReject::BadCmpDest(dest))
        }
      }
      IROp::GuardFalse => {
        guard_count = guard_count + 1
        if exit_pc is None {
          exit_pc = Some(ins.b)
        }
      }
      IROp::Exit => {
        if exit_pc is None {
          exit_pc = Some(ins.b)
        }
      }
      IROp::Call => {
        if exit_pc is None {
          exit_pc = Some(ins.pc)
        }
        let encoded = ins.d
        let is_tail = encoded < 0
        let arg_count = if encoded < 0 { -encoded - 1 } else { encoded }
        let move_fixups =
          build_call_move_fixups(last_move_src, ins.b, ins.c, arg_count)
        let resume_fixups =
          build_resume_fixups_after_call(chunk, ins.pc, last_move_src, write_flags)
        call_sites.push(CallSite::{
          pc: ins.pc,
          dst: ins.a,
          func_reg: ins.b,
          arg_start: ins.c,
          arg_count,
          is_vararg: false,
          is_tail,
          move_fixups,
          resume_fixups,
        })
      }
      IROp::CallVar => {
        if exit_pc is None {
          exit_pc = Some(ins.pc)
        }
        let encoded = ins.d
        let is_tail = encoded < 0
        let arg_count = if encoded < 0 { -encoded - 1 } else { encoded }
        let move_fixups =
          build_call_move_fixups(last_move_src, ins.b, ins.c, arg_count)
        let resume_fixups =
          build_resume_fixups_after_call(chunk, ins.pc, last_move_src, write_flags)
        call_sites.push(CallSite::{
          pc: ins.pc,
          dst: ins.a,
          func_reg: ins.b,
          arg_start: ins.c,
          arg_count,
          is_vararg: true,
          is_tail,
          move_fixups,
          resume_fixups,
        })
      }
      _ => ()
    }

    match ins.op {
      IROp::Move => {
        if ins.a >= 0 && ins.a < last_move_src.length() {
          last_move_src[ins.a] = ins.b
        }
      }
      IROp::LoadK
      | IROp::Add
      | IROp::Sub
      | IROp::Mul
      | IROp::Div
      | IROp::Neg
      | IROp::Not
      | IROp::Eq
      | IROp::Ne
      | IROp::Lt
      | IROp::Le
      | IROp::Gt
      | IROp::Ge
      | IROp::Call
      | IROp::CallVar =>
        clear_move_def(last_move_src, ins.a)
      _ => ()
    }
  }

  if guard_count == 0 {
    return Err(CompileReject::GuardMissing)
  }
  let exit_pc_value = match exit_pc {
    Some(v) => v
    None => return Err(CompileReject::ExitMissing)
  }
  let code = match emit_trace_loop(trace, chunk, cmp_kind, cmp_left, cmp_right) {
    Some(buf) => buf
    None => return Err(CompileReject::EmitFailed)
  }
  let ptr = @jit_ffi.c_alloc_exec(code.size)
  if ptr == 0L {
    return Err(CompileReject::ExecAllocFailed)
  }
  let rc = @jit_ffi.c_copy_code(ptr, code.bytes, code.size)
  if rc != 0 {
    @jit_ffi.c_free_exec(ptr)
    return Err(CompileReject::ExecCopyFailed)
  }

  let reg_len = max_reg + 1
  let move_fixups = build_trace_move_fixups(last_move_src, write_flags)
  Ok(CompiledTrace::{
    start_pc: trace.start_pc,
    exit_pc: exit_pc_value,
    reg_len,
    read_regs,
    write_regs,
    call_sites,
    move_fixups,
    code_ptr: ptr,
    code_size: code.size,
  })
}
