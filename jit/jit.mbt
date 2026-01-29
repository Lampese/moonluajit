///|
/// Minimal JIT engine; currently compiles constant returns.
pub struct JitEngine {
  enabled : Bool
  mut stats_enabled : Bool
  hot_threshold : Int
  hot_counts : Map[Int, Map[Int, Int]]
  traces : Map[Int, Map[Int, Trace]]
  compiled : Map[Int, Map[Int, CompiledTrace]]
  mut trace_total : Int
  mut compiled_total : Int
  mut trace_reject_total : Int
  mut compile_reject_total : Int
  mut trace_exec_total : Int
  mut trace_exit_total : Int
  mut trace_return_total : Int
  mut compiled_exec_total : Int
  mut compiled_bail_total : Int
  mut fallback_total : Int
  trace_reject_counts : Map[String, Int]
  compile_reject_counts : Map[String, Int]
  compiled_bail_reasons : Map[String, Int]
  mut compiled_bail_sample : String?
  mut compiled_read_regs_sample : String?
  mut compile_reject_sample : String?
  trace_exec_counts : Map[Int, Map[Int, Int]]
  trace_exit_counts : Map[Int, Map[Int, Int]]
  compiled_exec_counts : Map[Int, Map[Int, Int]]
  compiled_bail_counts : Map[Int, Map[Int, Int]]
  fallback_counts : Map[Int, Map[Int, Int]]
}

///|
fn clamp_threshold(threshold : Int) -> Int {
  if threshold < 1 {
    1
  } else {
    threshold
  }
}

///|
fn new_engine(enabled : Bool, hot_threshold : Int) -> JitEngine {
  JitEngine::{
    enabled,
    stats_enabled: false,
    hot_threshold: clamp_threshold(hot_threshold),
    hot_counts: Map::new(),
    traces: Map::new(),
    compiled: Map::new(),
    trace_total: 0,
    compiled_total: 0,
    trace_reject_total: 0,
    compile_reject_total: 0,
    trace_exec_total: 0,
    trace_exit_total: 0,
    trace_return_total: 0,
    compiled_exec_total: 0,
    compiled_bail_total: 0,
    fallback_total: 0,
    trace_reject_counts: Map::new(),
    compile_reject_counts: Map::new(),
    compiled_bail_reasons: Map::new(),
    compiled_bail_sample: None,
    compiled_read_regs_sample: None,
    compile_reject_sample: None,
    trace_exec_counts: Map::new(),
    trace_exit_counts: Map::new(),
    compiled_exec_counts: Map::new(),
    compiled_bail_counts: Map::new(),
    fallback_counts: Map::new(),
  }
}

///|
pub fn JitEngine::new(enabled : Bool) -> JitEngine {
  new_engine(enabled, 3)
}

///|
pub fn JitEngine::new_with_threshold(enabled : Bool, hot_threshold : Int) -> JitEngine {
  new_engine(enabled, hot_threshold)
}

///|
pub fn JitEngine::set_stats_enabled(self : JitEngine, enabled : Bool) -> Unit {
  self.stats_enabled = enabled
}

///|
pub fn JitEngine::stats_enabled(self : JitEngine) -> Bool {
  self.stats_enabled
}

///|
pub fn JitEngine::trace_count(self : JitEngine) -> Int {
  self.trace_total
}

///|
pub fn JitEngine::has_trace(self : JitEngine, chunk_id : Int, start_pc : Int) -> Bool {
  match self.traces.get(chunk_id) {
    Some(map) => map.contains(start_pc)
    None => false
  }
}

///|
pub fn JitEngine::compiled_count(self : JitEngine) -> Int {
  self.compiled_total
}

///|
pub fn JitEngine::trace_reject_count(self : JitEngine) -> Int {
  self.trace_reject_total
}

///|
pub fn JitEngine::compile_reject_count(self : JitEngine) -> Int {
  self.compile_reject_total
}

///|
pub fn JitEngine::trace_exec_count(self : JitEngine) -> Int {
  self.trace_exec_total
}

///|
pub fn JitEngine::compiled_exec_count(self : JitEngine) -> Int {
  self.compiled_exec_total
}

///|
pub fn JitEngine::compiled_bail_count(self : JitEngine) -> Int {
  self.compiled_bail_total
}

///|
pub fn JitEngine::fallback_count(self : JitEngine) -> Int {
  self.fallback_total
}

///|
pub fn JitEngine::trace_len(self : JitEngine, chunk_id : Int, start_pc : Int) -> Int? {
  match self.traces.get(chunk_id) {
    Some(map) =>
      match map.get(start_pc) {
        Some(trace) => Some(trace.ir.length())
        None => None
      }
    None => None
  }
}

///|
pub fn JitEngine::get_trace(self : JitEngine, chunk_id : Int, start_pc : Int) -> Trace? {
  match self.traces.get(chunk_id) {
    Some(map) => map.get(start_pc)
    None => None
  }
}

///|
pub fn JitEngine::get_compiled(
  self : JitEngine,
  chunk_id : Int,
  start_pc : Int,
) -> CompiledTrace? {
  match self.compiled.get(chunk_id) {
    Some(map) => map.get(start_pc)
    None => None
  }
}

///|
fn bump_count(
  counts : Map[Int, Map[Int, Int]],
  chunk_id : Int,
  pc : Int,
) -> Unit {
  let inner = match counts.get(chunk_id) {
    Some(map) => map
    None => {
      let map : Map[Int, Int] = Map::new()
      counts.set(chunk_id, map)
      map
    }
  }
  let next = match inner.get(pc) {
    Some(count) => count + 1
    None => 1
  }
  inner.set(pc, next)
}

///|
fn get_count(
  counts : Map[Int, Map[Int, Int]],
  chunk_id : Int,
  pc : Int,
) -> Int {
  match counts.get(chunk_id) {
    Some(map) =>
      match map.get(pc) {
        Some(count) => count
        None => 0
      }
    None => 0
  }
}

///|
fn flatten_counts(counts : Map[Int, Map[Int, Int]]) -> Array[(Int, Int, Int)] {
  let out : Array[(Int, Int, Int)] = []
  for chunk_id, inner in counts {
    for pc, count in inner {
      out.push((chunk_id, pc, count))
    }
  }
  out
}

///|
fn bump_reason(counts : Map[String, Int], label : String) -> Unit {
  let next = match counts.get(label) {
    Some(count) => count + 1
    None => 1
  }
  counts.set(label, next)
}

///|
fn format_reg_list(regs : Array[Int]) -> String {
  let mut out = "["
  let mut first = true
  for reg in regs {
    if !first {
      out = out + ","
    }
    first = false
    out = out + reg.to_string()
  }
  out + "]"
}

///|
pub fn JitEngine::record_trace_reject(self : JitEngine, reason : TraceReject) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.trace_reject_total = self.trace_reject_total + 1
  let label = TraceReject::label(reason)
  bump_reason(self.trace_reject_counts, label)
}

///|
pub fn JitEngine::record_compile_reject(self : JitEngine, reason : CompileReject) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.compile_reject_total = self.compile_reject_total + 1
  let label = CompileReject::label(reason)
  bump_reason(self.compile_reject_counts, label)
  match reason {
    CompileReject::BadCmpDest(reg) => {
      JitEngine::record_compile_reject_sample(
        self,
        "bad_cmp_dest:reg=" + reg.to_string(),
      )
    }
    _ => ()
  }
}

///|
fn ir_op_label(op : IROp) -> String {
  match op {
    IROp::LoadK => "LoadK"
    IROp::Move => "Move"
    IROp::Add => "Add"
    IROp::Sub => "Sub"
    IROp::Mul => "Mul"
    IROp::Div => "Div"
    IROp::Neg => "Neg"
    IROp::Not => "Not"
    IROp::Eq => "Eq"
    IROp::Ne => "Ne"
    IROp::Lt => "Lt"
    IROp::Le => "Le"
    IROp::Gt => "Gt"
    IROp::Ge => "Ge"
    IROp::Call => "Call"
    IROp::CallVar => "CallVar"
    IROp::GuardFalse => "GuardFalse"
    IROp::Exit => "Exit"
    IROp::Return => "Return"
  }
}

///|
fn cmp_not_guard_sample(trace : Trace) -> String? {
  let max_reg = max_reg_in_trace(trace)
  if max_reg < 0 {
    return None
  }
  let (counts, guard_use) = record_usage(trace, max_reg)
  let len = trace.ir.length()
  for i in 0..<len {
    let ins = trace.ir[i]
    match ins.op {
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        let dest = ins.a
        if dest < 0 || dest >= counts.length() {
          let op_name = ir_op_label(ins.op)
          return Some("cmp_dest_not_guard:op=" + op_name + " pc=" + ins.pc.to_string() + " reg=" + dest.to_string() + " count=out_of_range guard=false")
        }
        if counts[dest] != 1 || !guard_use[dest] {
          let op_name = ir_op_label(ins.op)
          let mut move_hint = ""
          let mut move_dest = -1
          let mut j = i + 1
          let limit = if len - j > 3 { j + 3 } else { len }
          while j < limit {
            let next = trace.ir[j]
            match next.op {
              IROp::Move if next.b == dest => {
                move_dest = next.a
                move_hint =
                  " move_to=reg" +
                  next.a.to_string() +
                  " pc=" +
                  next.pc.to_string()
                break
              }
              _ => ()
            }
            j = j + 1
          }
          return Some(
            "cmp_dest_not_guard:op=" +
            op_name +
            " pc=" +
            ins.pc.to_string() +
            " reg=" +
            dest.to_string() +
            " count=" +
            counts[dest].to_string() +
            " guard=" +
            guard_use[dest].to_string() +
            move_hint +
            (if move_dest >= 0 && move_dest < counts.length() {
              " move_count=" +
              counts[move_dest].to_string() +
              " move_guard=" +
              guard_use[move_dest].to_string()
            } else {
              ""
            }),
          )
        }
      }
      _ => ()
    }
  }
  None
}

///|
pub fn JitEngine::record_compile_reject_sample(
  self : JitEngine,
  sample : String,
) -> Unit {
  if !self.stats_enabled {
    return
  }
  match self.compile_reject_sample {
    Some(_) => ()
    None => self.compile_reject_sample = Some(sample)
  }
}

///|
pub fn JitEngine::record_trace_exec(self : JitEngine, chunk_id : Int, pc : Int) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.trace_exec_total = self.trace_exec_total + 1
  bump_count(self.trace_exec_counts, chunk_id, pc)
}

///|
pub fn JitEngine::record_trace_exit(self : JitEngine, chunk_id : Int, pc : Int) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.trace_exit_total = self.trace_exit_total + 1
  bump_count(self.trace_exit_counts, chunk_id, pc)
}

///|
pub fn JitEngine::record_trace_return(self : JitEngine, _chunk_id : Int, _pc : Int) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.trace_return_total = self.trace_return_total + 1
}

///|
pub fn JitEngine::record_compiled_exec(
  self : JitEngine,
  chunk_id : Int,
  pc : Int,
) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.compiled_exec_total = self.compiled_exec_total + 1
  bump_count(self.compiled_exec_counts, chunk_id, pc)
}

///|
pub fn JitEngine::record_compiled_bail(
  self : JitEngine,
  chunk_id : Int,
  pc : Int,
) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.compiled_bail_total = self.compiled_bail_total + 1
  bump_count(self.compiled_bail_counts, chunk_id, pc)
}

///|
pub fn JitEngine::record_compiled_bail_reason(self : JitEngine, label : String) -> Unit {
  if !self.stats_enabled {
    return
  }
  bump_reason(self.compiled_bail_reasons, label)
}

///|
pub fn JitEngine::record_compiled_bail_sample(self : JitEngine, sample : String) -> Unit {
  if !self.stats_enabled {
    return
  }
  match self.compiled_bail_sample {
    Some(_) => ()
    None => self.compiled_bail_sample = Some(sample)
  }
}

///|
pub fn JitEngine::record_compiled_read_regs(self : JitEngine, regs : Array[Int]) -> Unit {
  if !self.stats_enabled {
    return
  }
  match self.compiled_read_regs_sample {
    Some(_) => ()
    None => {
      self.compiled_read_regs_sample = Some(format_reg_list(regs))
    }
  }
}

///|
fn non_number_read_reg_sample(
  read_regs : Array[Int],
  regs : Array[@types.Value],
) -> (Int, String)? {
  for reg in read_regs {
    if reg < 0 || reg >= regs.length() {
      return Some((reg, "reg=" + reg.to_string() + " type=out_of_range"))
    }
    match regs[reg] {
      @types.Value::Number(_) => ()
      _ => {
        let value = regs[reg]
        return Some((reg, "reg=" + reg.to_string() + " type=" + value.type_name()))
      }
    }
  }
  None
}

///|
fn first_read_hint(trace : Trace, reg : Int) -> String? {
  for ins in trace.ir {
    match ins.op {
      IROp::Move if ins.b == reg =>
        return Some(" first_read=Move pc=" + ins.pc.to_string() + " slot=b")
      IROp::Add | IROp::Sub | IROp::Mul | IROp::Div => {
        if ins.b == reg {
          return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=b")
        }
        if ins.c == reg {
          return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=c")
        }
      }
      IROp::Neg | IROp::Not if ins.b == reg =>
        return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=b")
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => {
        if ins.b == reg {
          return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=b")
        }
        if ins.c == reg {
          return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=c")
        }
      }
      IROp::GuardFalse if ins.a == reg =>
        return Some(" first_read=GuardFalse pc=" + ins.pc.to_string() + " slot=a")
      IROp::Return if ins.a == reg =>
        return Some(" first_read=Return pc=" + ins.pc.to_string() + " slot=a")
      IROp::Call | IROp::CallVar => {
        if ins.b == reg {
          return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=b")
        }
        let encoded = ins.d
        let arg_count = if encoded < 0 { -encoded - 1 } else { encoded }
        if arg_count > 0 {
          for i in 0..<arg_count {
            if ins.c + i == reg {
              return Some(" first_read=" + ir_op_label(ins.op) + " pc=" + ins.pc.to_string() + " slot=arg")
            }
          }
        }
      }
      _ => ()
    }
  }
  None
}

///|
pub fn JitEngine::record_interp_fallback(
  self : JitEngine,
  chunk_id : Int,
  pc : Int,
) -> Unit {
  if !self.stats_enabled {
    return
  }
  self.fallback_total = self.fallback_total + 1
  bump_count(self.fallback_counts, chunk_id, pc)
}

///|
pub fn JitEngine::stats_report(self : JitEngine, top : Int) -> String {
  if !self.stats_enabled {
    return "jit stats disabled"
  }
  let mut out = ""
  out = out + "jit stats\n"
  out = out + "traces=" + self.trace_total.to_string()
  out = out + " compiled=" + self.compiled_total.to_string() + "\n"
  out = out + "trace_reject=" + self.trace_reject_total.to_string() + "\n"
  out = out + "compile_reject=" + self.compile_reject_total.to_string() + "\n"
  out = out + "trace_exec=" + self.trace_exec_total.to_string()
  out = out + " trace_exit=" + self.trace_exit_total.to_string()
  out = out + " trace_return=" + self.trace_return_total.to_string() + "\n"
  out = out + "compiled_exec=" + self.compiled_exec_total.to_string()
  out = out + " compiled_bail=" + self.compiled_bail_total.to_string() + "\n"
  out = out + "interp_fallback=" + self.fallback_total.to_string() + "\n"

  let rejects = self.trace_reject_counts.to_array()
  rejects.sort_by(fn(a, b) {
    if a.1 == b.1 {
      0
    } else {
      b.1 - a.1
    }
  })
  let reject_limit = if top <= 0 || top > rejects.length() { rejects.length() } else { top }
  out = out + "trace reject reasons (top " + reject_limit.to_string() + ")\n"
  for i in 0..<reject_limit {
    let entry = rejects[i]
    out = out + "- " + entry.0 + "=" + entry.1.to_string() + "\n"
  }

  let comp_rejects = self.compile_reject_counts.to_array()
  comp_rejects.sort_by(fn(a, b) {
    if a.1 == b.1 {
      0
    } else {
      b.1 - a.1
    }
  })
  let comp_limit =
    if top <= 0 || top > comp_rejects.length() { comp_rejects.length() } else { top }
  out = out + "compile reject reasons (top " + comp_limit.to_string() + ")\n"
  for i in 0..<comp_limit {
    let entry = comp_rejects[i]
    out = out + "- " + entry.0 + "=" + entry.1.to_string() + "\n"
  }
  match self.compile_reject_sample {
    Some(sample) => out = out + "compile reject sample: " + sample + "\n"
    None => ()
  }

  let bail_reasons = self.compiled_bail_reasons.to_array()
  bail_reasons.sort_by(fn(a, b) {
    if a.1 == b.1 {
      0
    } else {
      b.1 - a.1
    }
  })
  let bail_limit =
    if top <= 0 || top > bail_reasons.length() { bail_reasons.length() } else { top }
  out = out + "compiled bail reasons (top " + bail_limit.to_string() + ")\n"
  for i in 0..<bail_limit {
    let entry = bail_reasons[i]
    out = out + "- " + entry.0 + "=" + entry.1.to_string() + "\n"
  }
  match self.compiled_bail_sample {
    Some(sample) => out = out + "compiled bail sample: " + sample + "\n"
    None => ()
  }
  match self.compiled_read_regs_sample {
    Some(sample) => out = out + "compiled read_regs sample: " + sample + "\n"
    None => ()
  }

  let hot = flatten_counts(self.hot_counts)
  hot.sort_by(fn(a, b) {
    if a.2 == b.2 {
      if a.0 == b.0 {
        a.1 - b.1
      } else {
        a.0 - b.0
      }
    } else {
      b.2 - a.2
    }
  })
  let limit = if top <= 0 || top > hot.length() { hot.length() } else { top }
  out = out + "hot paths (top " + limit.to_string() + ")\n"
  for i in 0..<limit {
    let entry = hot[i]
    let chunk_id = entry.0
    let pc = entry.1
    let hot_count = entry.2
    let has_trace = self.has_trace(chunk_id, pc)
    let has_compiled = match self.get_compiled(chunk_id, pc) { Some(_) => true; None => false }
    let trace_exec = get_count(self.trace_exec_counts, chunk_id, pc)
    let trace_exit = get_count(self.trace_exit_counts, chunk_id, pc)
    let compiled_exec = get_count(self.compiled_exec_counts, chunk_id, pc)
    let compiled_bail = get_count(self.compiled_bail_counts, chunk_id, pc)
    let fallback = get_count(self.fallback_counts, chunk_id, pc)
    let line = "- chunk " + chunk_id.to_string() + " pc " + pc.to_string() + " hot=" + hot_count.to_string() + " trace=" + (if has_trace { "y" } else { "n" }) + " compiled=" + (if has_compiled { "y" } else { "n" }) + " compiled_exec=" + compiled_exec.to_string() + " compiled_bail=" + compiled_bail.to_string() + " trace_exec=" + trace_exec.to_string() + " trace_exit=" + trace_exit.to_string() + " fallback=" + fallback.to_string()
    out = out + line + "\n"
  }
  out
}

///|
pub fn record_backedge(
  engine : JitEngine,
  chunk : @bytecode.Chunk,
  start_pc : Int,
  regs : Array[@types.Value],
) -> Unit {
  let chunk_id = chunk.id
  match engine.traces.get(chunk_id) {
    Some(map) if map.contains(start_pc) => return
    _ => ()
  }
  if !engine.enabled {
    return
  }
  let hot_map = match engine.hot_counts.get(chunk_id) {
    Some(map) => map
    None => {
      let map : Map[Int, Int] = Map::new()
      engine.hot_counts.set(chunk_id, map)
      map
    }
  }
  let next_count = match hot_map.get(start_pc) {
    Some(count) => count + 1
    None => 1
  }
  hot_map.set(start_pc, next_count)
  if next_count < engine.hot_threshold {
    return
  }
  match record_trace_with_reason(chunk, start_pc) {
    Ok(trace) => {
      let trace_map = match engine.traces.get(chunk_id) {
        Some(map) => map
        None => {
          let map : Map[Int, Trace] = Map::new()
          engine.traces.set(chunk_id, map)
          map
        }
      }
      if !trace_map.contains(start_pc) {
        trace_map.set(start_pc, trace)
        engine.trace_total = engine.trace_total + 1
      }
      let read_regs = read_regs_for_trace(trace)
      let cmp_sample = cmp_not_guard_sample(trace)
      match non_number_read_reg_sample(read_regs, regs) {
        Some((reg, sample)) => {
          JitEngine::record_compile_reject(engine, CompileReject::NonNumberReadReg)
          let list = format_reg_list(read_regs)
          let hint = match first_read_hint(trace, reg) {
            Some(text) => text
            None => ""
          }
          JitEngine::record_compile_reject_sample(
            engine,
            "non_number_read_reg:" + sample + " read_regs=" + list + hint,
          )
        }
        None => {
          match try_compile_trace_with_reason(trace, chunk) {
            Ok(compiled) => {
            let compiled_map = match engine.compiled.get(chunk_id) {
              Some(map) => map
              None => {
                let map : Map[Int, CompiledTrace] = Map::new()
                engine.compiled.set(chunk_id, map)
                map
              }
            }
            if !compiled_map.contains(start_pc) {
              compiled_map.set(start_pc, compiled)
              engine.compiled_total = engine.compiled_total + 1
              JitEngine::record_compiled_read_regs(engine, compiled.read_regs)
            }
            }
          Err(reason) => {
            match reason {
              CompileReject::CmpDestNotGuard(_, _, _) =>
                match cmp_sample {
                  Some(sample) =>
                    JitEngine::record_compile_reject_sample(engine, sample)
                  None => ()
                }
              _ => ()
            }
            JitEngine::record_compile_reject(engine, reason)
          }
          }
        }
      }
    }
    Err(reason) => JitEngine::record_trace_reject(engine, reason)
  }
}

///|
pub fn try_execute(engine : JitEngine, chunk : @bytecode.Chunk) -> @types.Value? {
  if !engine.enabled {
    return None
  }
  match chunk.code {
    [@bytecode.Instr::LoadK(reg, idx), @bytecode.Instr::Return(ret_reg)] => {
      if reg != ret_reg {
        return None
      }
      match chunk.consts[idx] {
        @types.Value::Number(n) => {
          let bits = n.reinterpret_as_int64()
          let code = emit_return_bits(bits)
          let ptr = @jit_ffi.c_alloc_exec(code.size)
          if ptr == 0L {
            return None
          }
          let rc = @jit_ffi.c_copy_code(ptr, code.bytes, code.size)
          if rc != 0 {
            @jit_ffi.c_free_exec(ptr)
            return None
          }
          let result_bits = @jit_ffi.c_call_trace(ptr, 0L)
          @jit_ffi.c_free_exec(ptr)
          Some(@types.Value::Number(result_bits.reinterpret_as_double()))
        }
        _ => None
      }
    }
    _ => None
  }
}
