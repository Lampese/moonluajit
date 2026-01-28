///|
/// A compiled trace and its execution metadata.
pub struct CompiledTrace {
  start_pc : Int
  exit_pc : Int
  reg_len : Int
  read_regs : Array[Int]
  used_regs : Array[Int]
  code_ptr : Int64
  code_size : Int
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
    IROp::GuardFalse => {
      mark_use(counts, ins.a)
      if ins.a >= 0 && ins.a < guard_use.length() {
        guard_use[ins.a] = true
      }
    }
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
fn build_used_regs(
  trace : Trace,
  max_reg : Int,
  counts : Array[Int],
  guard_use : Array[Bool],
) -> (Array[Bool], Array[Int]) {
  let used_flags = Array::make(max_reg + 1, false)
  for ins in trace.ir {
    match ins.op {
      IROp::LoadK => mark_used(used_flags, ins.a)
      IROp::Move => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b) }
      IROp::Add => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b); mark_used(used_flags, ins.c) }
      IROp::Sub => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b); mark_used(used_flags, ins.c) }
      IROp::Mul => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b); mark_used(used_flags, ins.c) }
      IROp::Div => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b); mark_used(used_flags, ins.c) }
      IROp::Neg => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b) }
      IROp::Eq => {
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(used_flags, ins.a)
        }
        mark_used(used_flags, ins.b)
        mark_used(used_flags, ins.c)
      }
      IROp::Ne => {
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(used_flags, ins.a)
        }
        mark_used(used_flags, ins.b)
        mark_used(used_flags, ins.c)
      }
      IROp::Lt => {
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(used_flags, ins.a)
        }
        mark_used(used_flags, ins.b)
        mark_used(used_flags, ins.c)
      }
      IROp::Le => {
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(used_flags, ins.a)
        }
        mark_used(used_flags, ins.b)
        mark_used(used_flags, ins.c)
      }
      IROp::Gt => {
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(used_flags, ins.a)
        }
        mark_used(used_flags, ins.b)
        mark_used(used_flags, ins.c)
      }
      IROp::Ge => {
        if !(ins.a >= 0 && ins.a < counts.length() && counts[ins.a] == 1 && guard_use[ins.a]) {
          mark_used(used_flags, ins.a)
        }
        mark_used(used_flags, ins.b)
        mark_used(used_flags, ins.c)
      }
      IROp::GuardFalse => ()
      IROp::Return => mark_used(used_flags, ins.a)
      IROp::Not => { mark_used(used_flags, ins.a); mark_used(used_flags, ins.b) }
    }
  }
  let used_regs : Array[Int] = []
  for i in 0..<used_flags.length() {
    if used_flags[i] {
      used_regs.push(i)
    }
  }
  (used_flags, used_regs)
}

///|
fn build_read_regs(counts : Array[Int], guard_use : Array[Bool]) -> Array[Int] {
  let read_regs : Array[Int] = []
  for i in 0..<counts.length() {
    if counts[i] > 0 {
      if guard_use[i] && counts[i] == 1 {
        continue
      }
      read_regs.push(i)
    }
  }
  read_regs
}

///|
fn max_reg_in_trace(trace : Trace) -> Int {
  let mut max_reg = -1
  for ins in trace.ir {
    max_reg = if ins.a > max_reg { ins.a } else { max_reg }
    max_reg = max3(max_reg, ins.b, ins.c)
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
  if trace.ir.length() == 0 {
    return None
  }
  let max_reg = max_reg_in_trace(trace)
  if max_reg < 0 {
    return None
  }
  let (counts, guard_use) = record_usage(trace, max_reg)
  let (_used_flags, used_regs) = build_used_regs(trace, max_reg, counts, guard_use)
  let cmp_kind = Array::make(max_reg + 1, -1)
  let cmp_left = Array::make(max_reg + 1, -1)
  let cmp_right = Array::make(max_reg + 1, -1)
  let mut exit_pc : Int? = None
  let mut guard_count = 0

  for ins in trace.ir {
    match ins.op {
      IROp::Not => return None
      IROp::Return => return None
      IROp::LoadK => {
        let idx = ins.b
        if idx < 0 || idx >= chunk.consts.length() {
          return None
        }
        match chunk.consts[idx] {
          @types.Value::Number(_) => ()
          _ => return None
        }
      }
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        let dest = ins.a
        if dest < 0 || dest >= counts.length() {
          return None
        }
        if counts[dest] != 1 || !guard_use[dest] {
          return None
        }
        match cmp_kind_for(ins.op) {
          Some(kind) => {
            cmp_kind[dest] = kind
            cmp_left[dest] = ins.b
            cmp_right[dest] = ins.c
          }
          None => return None
        }
      }
      IROp::GuardFalse => {
        guard_count = guard_count + 1
        match exit_pc {
          Some(existing) => {
            if existing != ins.b {
              return None
            }
          }
          None => exit_pc = Some(ins.b)
        }
      }
      _ => ()
    }
  }

  if guard_count == 0 {
    return None
  }
  let exit_pc_value = match exit_pc {
    Some(v) => v
    None => return None
  }
  let read_regs = build_read_regs(counts, guard_use)

  let code = match emit_trace_loop(
    trace,
    chunk,
    cmp_kind,
    cmp_left,
    cmp_right,
    exit_pc_value,
  ) {
    Some(buf) => buf
    None => return None
  }
  let ptr = @jit_ffi.c_alloc_exec(code.size)
  if ptr == 0L {
    return None
  }
  let rc = @jit_ffi.c_copy_code(ptr, code.bytes, code.size)
  if rc != 0 {
    @jit_ffi.c_free_exec(ptr)
    return None
  }

  let reg_len = max_reg + 1
  CompiledTrace::{
    start_pc: trace.start_pc,
    exit_pc: exit_pc_value,
    reg_len,
    read_regs,
    used_regs,
    code_ptr: ptr,
    code_size: code.size,
  }
    |> Some
}
