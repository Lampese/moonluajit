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
  mut trace_exec_total : Int
  mut trace_exit_total : Int
  mut trace_return_total : Int
  mut compiled_exec_total : Int
  mut compiled_bail_total : Int
  mut fallback_total : Int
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
    trace_exec_total: 0,
    trace_exit_total: 0,
    trace_return_total: 0,
    compiled_exec_total: 0,
    compiled_bail_total: 0,
    fallback_total: 0,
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
  out = out + "trace_exec=" + self.trace_exec_total.to_string()
  out = out + " trace_exit=" + self.trace_exit_total.to_string()
  out = out + " trace_return=" + self.trace_return_total.to_string() + "\n"
  out = out + "compiled_exec=" + self.compiled_exec_total.to_string()
  out = out + " compiled_bail=" + self.compiled_bail_total.to_string() + "\n"
  out = out + "interp_fallback=" + self.fallback_total.to_string() + "\n"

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
  match record_trace(chunk, start_pc) {
    Some(trace) => {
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
      match try_compile_trace(trace, chunk) {
        Some(compiled) => {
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
          }
        }
        None => ()
      }
    }
    None => ()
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
