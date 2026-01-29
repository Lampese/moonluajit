///|
pub suberror VmError {
  TypeError(String)
  RuntimeError(String)
  RuntimeValue(@types.Value)
  TailCall(@types.Value, Array[@types.Value], ValueName?)
  Yield(Array[@types.Value])
} derive(Show)

///|
fn expect_number(value : @types.Value) -> Double raise VmError {
  match value {
    @types.Value::Number(n) => n
    _ => raise VmError::TypeError("expected number")
  }
}

///|
///|
fn expect_table(value : @types.Value) -> @types.Table raise VmError {
  match value {
    @types.Value::Table(table) => table
    _ => raise VmError::TypeError("expected table")
  }
}

///|
fn pop_tail_frames(runtime : Runtime, count : Int) -> Unit {
  let mut remaining = count
  while remaining > 0 {
    runtime.pop_call()
    runtime.pop_env()
    remaining = remaining - 1
  }
}

///|
fn pop_tail_frames_with_hooks(runtime : Runtime, count : Int) -> Unit raise VmError {
  let mut remaining = count
  while remaining > 0 {
    if runtime.hook_enabled("r") {
      let idx = runtime.call_stack.length() - 1
      let event = if runtime.call_stack[idx].tail_call {
        "tail return"
      } else {
        "return"
      }
      let hook_result = runtime.call_hook(event, -1)
      match hook_result {
        Ok(_) => ()
        Err(err) => {
          runtime.record_error_stack()
          runtime.pop_call()
          runtime.pop_env()
          remaining = remaining - 1
          while remaining > 0 {
            runtime.pop_call()
            runtime.pop_env()
            remaining = remaining - 1
          }
          raise enrich_error(runtime, err)
        }
      }
    }
    runtime.pop_call()
    runtime.pop_env()
    remaining = remaining - 1
  }
}

///|
fn exec_chunk(
  runtime : Runtime,
  chunk : @bytecode.Chunk,
  args : Array[@types.Value],
  upvalues : Array[@types.Value],
) -> Array[@types.Value] raise VmError {
  let varargs : Array[@types.Value] = []
  if chunk.is_vararg && args.length() > chunk.param_count {
    for i in chunk.param_count..<args.length() {
      varargs.push(args[i])
    }
  }
  let state = @vmcore.VMState::new_with_varargs(chunk, varargs, upvalues)
  let regs = state.regs
  let limit = if chunk.param_count < args.length() {
    chunk.param_count
  } else {
    args.length()
  }
  for i in 0..<limit {
    regs[i] = args[i]
  }
  runtime.push_gc_frame(state.regs, state.varargs, state.upvalues)
  let result : Result[Array[@types.Value], VmError] =
    try? exec_state_internal(state, runtime)
  runtime.pop_gc_frame()
  match result {
    Ok(values) => values
    Err(err) => raise err
  }
}

///|
fn call_function_internal(
  runtime : Runtime,
  func_value : @types.Value,
  args : Array[@types.Value],
  depth : Int,
  call_name : ValueName?,
) -> Array[@types.Value] raise VmError {
  let mut func_value = func_value
  let mut args = args
  let mut depth = depth
  let mut call_name = call_name
  let mut tail_frames = 0
  while true {
    if depth > max_meta_depth {
      if tail_frames > 0 {
        pop_tail_frames(runtime, tail_frames)
      }
      raise VmError::RuntimeError("loop in call")
    }
    match func_value {
      @types.Value::Function(func_ref) => {
        match Runtime::get_function(runtime, func_ref) {
          Some(FunctionKind::Native(func)) => {
            runtime.push_c_call(func_ref, call_name)
            if runtime.hook_enabled("c") {
              let hook_result = runtime.call_hook("call", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => {
                  runtime.pop_c_call()
                  runtime.record_error_stack()
                  if tail_frames > 0 {
                    pop_tail_frames(runtime, tail_frames)
                  }
                  raise enrich_error(runtime, err)
                }
              }
            }
            let outcome = func(runtime, args)
            match outcome {
              Ok(values) => {
                if runtime.hook_enabled("r") {
                  let hook_result = runtime.call_hook("return", -1)
                  match hook_result {
                    Ok(_) => ()
                    Err(err) => {
                      runtime.pop_c_call()
                      runtime.record_error_stack()
                      if tail_frames > 0 {
                        pop_tail_frames(runtime, tail_frames)
                      }
                      raise enrich_error(runtime, err)
                    }
                  }
                }
                runtime.pop_c_call()
                if tail_frames > 0 {
                  pop_tail_frames_with_hooks(runtime, tail_frames)
                }
                return values
              }
              Err(err) => {
                runtime.pop_c_call()
                runtime.record_error_stack()
                let enriched = enrich_error(runtime, err)
                if tail_frames > 0 {
                  pop_tail_frames(runtime, tail_frames)
                }
                raise enriched
              }
            }
          }
          Some(FunctionKind::Lua(func)) => {
            let limit = if tail_frames > 0 {
              max_tail_call_depth
            } else {
              max_call_depth
            }
            if runtime.call_stack.length() >= limit {
              if tail_frames > 0 {
                pop_tail_frames(runtime, tail_frames)
              }
              raise VmError::RuntimeError("stack overflow")
            }
            runtime.push_env(func_ref, func.env)
            runtime.push_call(call_name, false)
            if runtime.hook_enabled("c") {
              let hook_result = runtime.call_hook("call", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => {
                  runtime.record_error_stack()
                  runtime.pop_call()
                  runtime.pop_env()
                  if tail_frames > 0 {
                    pop_tail_frames(runtime, tail_frames)
                  }
                  raise enrich_error(runtime, err)
                }
              }
            }
            let result : Result[Array[@types.Value], VmError] =
              try? exec_chunk(runtime, func.chunk, args, func.upvalues)
            match result {
              Ok(values) => {
                if runtime.hook_enabled("r") {
                  let idx = runtime.call_stack.length() - 1
                  let event = if runtime.call_stack[idx].tail_call {
                    "tail return"
                  } else {
                    "return"
                  }
                  let hook_result = runtime.call_hook(event, -1)
                  match hook_result {
                    Ok(_) => ()
                    Err(err) => {
                      runtime.record_error_stack()
                      runtime.pop_call()
                      runtime.pop_env()
                      if tail_frames > 0 {
                        pop_tail_frames(runtime, tail_frames)
                      }
                      raise enrich_error(runtime, err)
                    }
                  }
                }
                runtime.pop_call()
                runtime.pop_env()
                if tail_frames > 0 {
                  pop_tail_frames_with_hooks(runtime, tail_frames)
                }
                return values
              }
              Err(err) => {
                match err {
                  VmError::TailCall(next_func, next_args, next_name) => {
                    tail_frames = tail_frames + 1
                    func_value = next_func
                    args = next_args
                    call_name = next_name
                    depth = 0
                    continue
                  }
                  _ => {
                    runtime.record_error_stack()
                    let enriched = enrich_error(runtime, err)
                    runtime.pop_call()
                    runtime.pop_env()
                    if tail_frames > 0 {
                      pop_tail_frames(runtime, tail_frames)
                    }
                    raise enriched
                  }
                }
              }
            }
          }
          None => {
            if tail_frames > 0 {
              pop_tail_frames(runtime, tail_frames)
            }
            raise VmError::RuntimeError("invalid function reference")
          }
        }
      }
      _ => {
        match get_metamethod(runtime, func_value, "__call") {
          Some(meta_value) => {
            let call_args : Array[@types.Value] = [func_value]
            for value in args {
              call_args.push(value)
            }
            func_value = meta_value
            args = call_args
            call_name = None
            depth = depth + 1
            continue
          }
          None => {
            if tail_frames > 0 {
              pop_tail_frames(runtime, tail_frames)
            }
            raise VmError::TypeError(
              format_type_error("attempt to call", func_value, call_name),
            )
          }
        }
      }
    }
  } else {
    []
  }
}

///|
fn call_function_named(
  runtime : Runtime,
  func_value : @types.Value,
  args : Array[@types.Value],
  call_name : ValueName?,
) -> Array[@types.Value] raise VmError {
  call_function_internal(runtime, func_value, args, 0, call_name)
}

///|
fn call_function(
  runtime : Runtime,
  func_value : @types.Value,
  args : Array[@types.Value],
) -> Array[@types.Value] raise VmError {
  call_function_internal(runtime, func_value, args, 0, None)
}

///|
enum JitRegFillError {
  OutOfRange(Int)
  NonNumber(Int)
} derive(Show)

///|
fn fill_jit_regs_with_reason(
  regs : Array[@types.Value],
  jit_regs : FixedArray[Double],
  read_regs : Array[Int],
) -> Result[Unit, JitRegFillError] {
  for reg in read_regs {
    if reg < 0 || reg >= regs.length() || reg >= jit_regs.length() {
      return Err(JitRegFillError::OutOfRange(reg))
    }
    match regs[reg] {
      @types.Value::Number(n) => jit_regs[reg] = n
      @types.Value::String(_) =>
        match coerce_number(regs[reg]) {
          Some(n) => jit_regs[reg] = n
          None => return Err(JitRegFillError::NonNumber(reg))
        }
      _ => return Err(JitRegFillError::NonNumber(reg))
    }
  }
  Ok(())
}

///|
fn sync_jit_regs(
  regs : Array[@types.Value],
  jit_regs : FixedArray[Double],
  write_regs : Array[Int],
) -> Unit {
  for reg in write_regs {
    if reg >= 0 && reg < regs.length() && reg < jit_regs.length() {
      regs[reg] = @types.Value::Number(jit_regs[reg])
    }
  }
}

///|
priv enum TraceResult {
  Return(@types.Value, Array[@types.Value])
  Exit(Int, Array[@types.Value], Array[@types.Value])
}

///|
fn first_result(results : Array[@types.Value]) -> @types.Value {
  if results.length() == 0 {
    @types.Value::Nil
  } else {
    results[0]
  }
}

///|
fn exec_trace(
  trace : @jit.Trace,
  chunk : @bytecode.Chunk,
  regs : Array[@types.Value],
  runtime : Runtime,
  reg_names : Array[ValueName?],
  last_results : Array[@types.Value],
) -> TraceResult raise VmError {
  if trace.ir.length() == 0 {
    return TraceResult::Exit(trace.start_pc, regs.copy(), last_results)
  }
  let mut last_results = last_results
  let consts = chunk.consts
  while true {
    let mut idx = 0
    while idx < trace.ir.length() {
      let ins = trace.ir[idx]
      match ins.op {
        @jit.IROp::LoadK => {
          regs[ins.a] = consts[ins.b]
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Move => {
          regs[ins.a] = regs[ins.b]
          move_reg_name(chunk, reg_names, ins.a, ins.b)
        }
        @jit.IROp::Add => {
          let v = expect_number(regs[ins.b]) + expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Number(v)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Sub => {
          let v = expect_number(regs[ins.b]) - expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Number(v)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Mul => {
          let v = expect_number(regs[ins.b]) * expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Number(v)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Div => {
          let v = expect_number(regs[ins.b]) / expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Number(v)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Neg => {
          let v = -expect_number(regs[ins.b])
          regs[ins.a] = @types.Value::Number(v)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Not => {
          regs[ins.a] = @types.Value::Bool(!@types.Value::is_truthy(regs[ins.b]))
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Eq => {
          regs[ins.a] = @types.Value::Bool(raw_equal(regs[ins.b], regs[ins.c]))
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Ne => {
          regs[ins.a] = @types.Value::Bool(!raw_equal(regs[ins.b], regs[ins.c]))
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Lt => {
          let res = expect_number(regs[ins.b]) < expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Bool(res)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Le => {
          let res = expect_number(regs[ins.b]) <= expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Bool(res)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Gt => {
          let res = expect_number(regs[ins.b]) > expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Bool(res)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Ge => {
          let res = expect_number(regs[ins.b]) >= expect_number(regs[ins.c])
          regs[ins.a] = @types.Value::Bool(res)
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::Call => {
          let encoded = ins.d
          let is_tail = encoded < 0
          let arg_count = if encoded < 0 { -encoded - 1 } else { encoded }
          let mut tail_lua = false
          if is_tail {
            match regs[ins.b] {
              @types.Value::Function(func_ref) =>
                match runtime.get_function(func_ref) {
                  Some(FunctionKind::Lua(_)) => tail_lua = true
                  _ => ()
                }
              _ => ()
            }
          }
          if tail_lua {
            runtime.mark_tail_call()
          }
          let args : Array[@types.Value] = []
          for i in 0..<arg_count {
            let idx = ins.c + i
            if idx >= 0 && idx < regs.length() {
              args.push(regs[idx])
            }
          }
          let call_name = call_name_for_instr(chunk, reg_names, ins.b, ins.pc)
          if tail_lua {
            let is_main =
              runtime.call_stack.length() > 0 &&
              runtime.call_stack[runtime.call_stack.length() - 1].is_main
            if !is_main {
              raise VmError::TailCall(regs[ins.b], args, call_name)
            }
          }
          let results = call_function_named(runtime, regs[ins.b], args, call_name)
          last_results = results
          if last_results.length() == 0 {
            regs[ins.a] = @types.Value::Nil
          } else {
            regs[ins.a] = last_results[0]
          }
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::CallVar => {
          let encoded = ins.d
          let is_tail = encoded < 0
          let arg_count = if encoded < 0 { -encoded - 1 } else { encoded }
          let mut tail_lua = false
          if is_tail {
            match regs[ins.b] {
              @types.Value::Function(func_ref) =>
                match runtime.get_function(func_ref) {
                  Some(FunctionKind::Lua(_)) => tail_lua = true
                  _ => ()
                }
              _ => ()
            }
          }
          if tail_lua {
            runtime.mark_tail_call()
          }
          let args : Array[@types.Value] = []
          for i in 0..<arg_count {
            let idx = ins.c + i
            if idx >= 0 && idx < regs.length() {
              args.push(regs[idx])
            }
          }
          for value in last_results {
            args.push(value)
          }
          let call_name = call_name_for_instr(chunk, reg_names, ins.b, ins.pc)
          if tail_lua {
            let is_main =
              runtime.call_stack.length() > 0 &&
              runtime.call_stack[runtime.call_stack.length() - 1].is_main
            if !is_main {
              raise VmError::TailCall(regs[ins.b], args, call_name)
            }
          }
          let results = call_function_named(runtime, regs[ins.b], args, call_name)
          last_results = results
          if last_results.length() == 0 {
            regs[ins.a] = @types.Value::Nil
          } else {
            regs[ins.a] = last_results[0]
          }
          set_reg_name(chunk, reg_names, ins.a, None)
        }
        @jit.IROp::GuardFalse => {
          if !@types.Value::is_truthy(regs[ins.a]) {
            regs[ins.a] = @types.Value::Nil
            return TraceResult::Exit(ins.b, regs.copy(), last_results)
          }
          regs[ins.a] = @types.Value::Nil
        }
        @jit.IROp::Exit => return TraceResult::Exit(ins.b, regs.copy(), last_results)
        @jit.IROp::Return => return TraceResult::Return(regs[ins.a], last_results)
      }
      idx = idx + 1
    }
  } else {
    TraceResult::Exit(trace.start_pc, regs.copy(), last_results)
  }
}

///|
fn exec_compiled_call(
  compiled : @jit.CompiledTrace,
  call_index : Int,
  chunk : @bytecode.Chunk,
  regs : Array[@types.Value],
  runtime : Runtime,
  reg_names : Array[ValueName?],
  last_results : Array[@types.Value],
) -> (Int, Array[@types.Value]) raise VmError {
  if call_index < 0 || call_index >= compiled.call_sites.length() {
    raise VmError::RuntimeError("compiled call site out of range")
  }
  let site = compiled.call_sites[call_index]
  let func_value = match resolve_call_value(site.func_reg, site.move_fixups, regs) {
    Some(value) => value
    None => @types.Value::Nil
  }
  let mut tail_lua = false
  if site.is_tail {
    match func_value {
      @types.Value::Function(func_ref) =>
        match runtime.get_function(func_ref) {
          Some(FunctionKind::Lua(_)) => tail_lua = true
          _ => ()
        }
      _ => ()
    }
  }
  if tail_lua {
    runtime.mark_tail_call()
  }
  let args : Array[@types.Value] = []
  for i in 0..<site.arg_count {
    let idx = site.arg_start + i
    match resolve_call_value(idx, site.move_fixups, regs) {
      Some(value) => args.push(value)
      None => ()
    }
  }
  if site.is_vararg {
    for value in last_results {
      args.push(value)
    }
  }
  let call_name = call_name_for_instr(chunk, reg_names, site.func_reg, site.pc)
  if tail_lua {
    let is_main =
      runtime.call_stack.length() > 0 &&
      runtime.call_stack[runtime.call_stack.length() - 1].is_main
    if !is_main {
      raise VmError::TailCall(func_value, args, call_name)
    }
  }
  let results = call_function_named(runtime, func_value, args, call_name)
  let last_results = results
  if last_results.length() == 0 {
    regs[site.dst] = @types.Value::Nil
  } else {
    regs[site.dst] = last_results[0]
  }
  set_reg_name(chunk, reg_names, site.dst, None)
  apply_fixups(site.resume_fixups, regs, site.dst)
  (site.pc + 1, last_results)
}

///|
fn resolve_call_value(
  reg : Int,
  fixups : Array[@jit.MoveFixup],
  regs : Array[@types.Value],
) -> @types.Value? {
  let mut src = reg
  for fixup in fixups {
    if fixup.dst == reg {
      src = fixup.src
      break
    }
  }
  if src >= 0 && src < regs.length() {
    Some(regs[src])
  } else {
    None
  }
}

///|
fn apply_fixups(
  fixups : Array[@jit.MoveFixup],
  regs : Array[@types.Value],
  skip_reg : Int,
) -> Unit {
  for fixup in fixups {
    if fixup.dst == skip_reg {
      continue
    }
    let dst = fixup.dst
    let src = fixup.src
    if src >= 0 && src < regs.length() && dst >= 0 && dst < regs.length() {
      regs[dst] = regs[src]
    }
  }
}

///|
fn jit_allowed(runtime : Runtime) -> Bool {
  match runtime.current_coroutine {
    Some(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(state) =>
          match state.hook_value {
            None => true
            Some(_) => state.hook_mask == "" && state.hook_count <= 0
          }
        None =>
          match runtime.hook_value {
            None => true
            Some(_) => runtime.hook_mask == "" && runtime.hook_count <= 0
          }
      }
    }
    None =>
      match runtime.hook_value {
        None => true
        Some(_) => runtime.hook_mask == "" && runtime.hook_count <= 0
      }
  }
}

///|
fn try_exec_compiled_trace_with_reason(
  compiled : @jit.CompiledTrace,
  regs : Array[@types.Value],
  code_len : Int,
) -> Result[Int, JitRegFillError] raise VmError {
  if compiled.reg_len <= 0 || compiled.reg_len > regs.length() {
    return Err(JitRegFillError::OutOfRange(compiled.reg_len))
  }
  let jit_regs = FixedArray::make(compiled.reg_len, 0.0)
  match fill_jit_regs_with_reason(regs, jit_regs, compiled.read_regs) {
    Ok(_) => ()
    Err(err) => return Err(err)
  }
  let exit_pc_i64 = @jit_ffi.c_call_trace_regs(compiled.code_ptr, jit_regs)
  let exit_pc = exit_pc_i64.to_int()
  if exit_pc > code_len {
    raise VmError::RuntimeError("trace exit pc out of range")
  }
  sync_jit_regs(regs, jit_regs, compiled.write_regs)
  apply_fixups(compiled.move_fixups, regs, -1)
  Ok(exit_pc)
}
///|
///|
pub fn exec(chunk : @bytecode.Chunk) -> @types.Value raise VmError {
  let runtime = Runtime::new()
  let state = @vmcore.VMState::new(chunk)
  first_result(exec_state_with_env(state, runtime))
}

///|
pub fn exec_with_jit(
  chunk : @bytecode.Chunk,
  engine : @jit.JitEngine,
) -> @types.Value raise VmError {
  let runtime = Runtime::new()
  match @jit.try_execute(engine, chunk) {
    Some(value) => value
    None => {
      let state = @vmcore.VMState::new(chunk)
      first_result(exec_state_with_env(state, runtime, engine=engine))
    }
  }
}

///|
pub fn exec_with_args(
  chunk : @bytecode.Chunk,
  neg_tokens : Array[String],
  script_path : String?,
  script_args : Array[String],
) -> @types.Value raise VmError {
  let runtime = Runtime::new()
  match script_path {
    Some(path) => runtime.script_dir = dir_for_path(path)
    None => ()
  }
  set_arg_table(runtime, neg_tokens, script_path, script_args)
  let varargs : Array[@types.Value] = []
  for value in script_args {
    varargs.push(@types.Value::String(value))
  }
  let state = @vmcore.VMState::new_with_varargs(chunk, varargs, [])
  match script_path {
    Some(path) =>
      first_result(exec_state_with_env(state, runtime, source_name="@" + path))
    None => first_result(exec_state_with_env(state, runtime))
  }
}

///|
pub fn exec_with_jit_args(
  chunk : @bytecode.Chunk,
  engine : @jit.JitEngine,
  neg_tokens : Array[String],
  script_path : String?,
  script_args : Array[String],
) -> @types.Value raise VmError {
  let runtime = Runtime::new()
  match script_path {
    Some(path) => runtime.script_dir = dir_for_path(path)
    None => ()
  }
  set_arg_table(runtime, neg_tokens, script_path, script_args)
  let varargs : Array[@types.Value] = []
  for value in script_args {
    varargs.push(@types.Value::String(value))
  }
  match @jit.try_execute(engine, chunk) {
    Some(value) => value
    None => {
      let state = @vmcore.VMState::new_with_varargs(chunk, varargs, [])
      match script_path {
        Some(path) =>
          first_result(
            exec_state_with_env(state, runtime, engine=engine, source_name="@" + path),
          )
        None => first_result(exec_state_with_env(state, runtime, engine=engine))
      }
    }
  }
}

///|
pub fn exec_state(state : @vmcore.VMState) -> @types.Value raise VmError {
  let runtime = Runtime::new()
  first_result(exec_state_with_env(state, runtime))
}

///|
fn exec_state_with_env(
  state : @vmcore.VMState,
  runtime : Runtime,
  engine? : @jit.JitEngine,
  source_name? : String,
) -> Array[@types.Value] raise VmError {
  let func_ref = runtime.register_lua(state.chunk)
  match source_name {
    Some(name) => runtime.set_function_debug_source(func_ref, name)
    None => ()
  }
  runtime.push_env(func_ref, runtime.thread_env)
  runtime.push_call(None, true)
  runtime.push_gc_frame(state.regs, state.varargs, state.upvalues)
  let results : Result[Array[@types.Value], VmError] = match engine {
    Some(jit_engine) => try? exec_state_internal(state, runtime, engine=jit_engine)
    None => try? exec_state_internal(state, runtime)
  }
  runtime.pop_gc_frame()
  match results {
    Ok(values) => {
      runtime.pop_call()
      runtime.pop_env()
      flush_stdout_buffer(runtime)
      values
    }
    Err(err) => {
      let enriched = enrich_error(runtime, err)
      runtime.pop_call()
      runtime.pop_env()
      flush_stdout_buffer(runtime)
      raise enriched
    }
  }
}

///|
fn exec_state_internal(
  state : @vmcore.VMState,
  runtime : Runtime,
  engine? : @jit.JitEngine,
) -> Array[@types.Value] raise VmError {
  let chunk = state.chunk
  let code = chunk.code
  let consts = chunk.consts
  let regs = state.regs
  let reg_names = init_reg_names(chunk)
  let mut pc = state.pc
  let mut last_results : Array[@types.Value] = []

  while pc < code.length() {
    runtime.gc_tick()
    let mut jit_handled = false
    match engine {
      Some(jit_engine) => {
        if jit_allowed(runtime) {
          match @jit.JitEngine::get_compiled(jit_engine, chunk.id, pc) {
            Some(compiled) => {
              match try_exec_compiled_trace_with_reason(compiled, regs, code.length()) {
                Ok(exit_pc) => {
                  @jit.JitEngine::record_compiled_exec(jit_engine, chunk.id, pc)
                  if exit_pc < 0 {
                    let call_index = -exit_pc - 1
                    let (next_pc, next_results) =
                      exec_compiled_call(
                        compiled,
                        call_index,
                        chunk,
                        regs,
                        runtime,
                        reg_names,
                        last_results,
                      )
                    last_results = next_results
                    jit_handled = true
                    pc = next_pc
                    continue
                  } else {
                    jit_handled = true
                    pc = exit_pc
                    continue
                  }
                }
                Err(err) => {
                  @jit.JitEngine::record_compiled_bail(jit_engine, chunk.id, pc)
                  let (label, reg) = match err {
                    JitRegFillError::OutOfRange(reg) => ("out_of_range", reg)
                    JitRegFillError::NonNumber(reg) => ("non_number", reg)
                  }
                  let name_text = match reg_name_for_reg(chunk, reg_names, reg) {
                    Some(name) => " name=" + name.to_string()
                    None => ""
                  }
                  let value = if reg >= 0 && reg < regs.length() { regs[reg] } else { @types.Value::Nil }
                  let sample = "reg=" + reg.to_string() + " type=" + value.type_name() + name_text
                  @jit.JitEngine::record_compiled_bail_reason(jit_engine, label)
                  @jit.JitEngine::record_compiled_bail_sample(jit_engine, label + ":" + sample)
                }
              }
            }
            None => ()
          }
          match @jit.JitEngine::get_trace(jit_engine, chunk.id, pc) {
            Some(trace) => {
              @jit.JitEngine::record_trace_exec(jit_engine, chunk.id, pc)
              jit_handled = true
              match exec_trace(trace, state.chunk, regs, runtime, reg_names, last_results) {
                TraceResult::Return(value, results) => {
                  last_results = results
                  @jit.JitEngine::record_trace_return(jit_engine, chunk.id, pc)
                  return [value]
                }
                TraceResult::Exit(exit_pc, snapshot, results) => {
                  last_results = results
                  @jit.JitEngine::record_trace_exit(jit_engine, chunk.id, pc)
                  if exit_pc < 0 || exit_pc > code.length() {
                    raise VmError::RuntimeError("trace exit pc out of range")
                  }
                  let limit = if snapshot.length() < regs.length() {
                    snapshot.length()
                  } else {
                    regs.length()
                  }
                  for i in 0..<limit {
                    regs[i] = snapshot[i]
                  }
                  pc = exit_pc
                  continue
                }
              }
            }
            None => ()
          }
          if !jit_handled {
            @jit.JitEngine::record_interp_fallback(jit_engine, chunk.id, pc)
          }
        } else {
          @jit.JitEngine::record_interp_fallback(jit_engine, chunk.id, pc)
        }
      }
      None => ()
    }
    let instr = code[pc]
    if pc >= 0 && pc < state.chunk.lines.length() {
      runtime.set_current_pc(pc)
      let line = state.chunk.lines[pc]
      runtime.set_current_line(line)
      let hook_result = runtime.hook_tick(line)
      match hook_result {
        Ok(_) => ()
        Err(err) => raise err
      }
    }
    let instr_idx = pc
    pc = pc + 1
    match instr {
      @bytecode.Instr::LoadK(dst, k) => {
        regs[dst] = consts[k]
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Move(dst, src) => {
        regs[dst] = regs[src]
        move_reg_name(chunk, reg_names, dst, src)
      }
      @bytecode.Instr::GetGlobal(dst, name_idx) => {
        match consts[name_idx] {
          @types.Value::String(name) => {
            let env = runtime.current_env()
            regs[dst] =
              get_index_with_meta(
                runtime,
                @types.Value::Table(env),
                @types.Value::String(name),
                0,
                None,
              )
            set_reg_name(chunk, reg_names, dst, Some(ValueName::Global(name)))
          }
          _ => raise VmError::RuntimeError("global name must be string")
        }
      }
      @bytecode.Instr::SetGlobal(src, name_idx) => {
        match consts[name_idx] {
          @types.Value::String(name) => {
            let env = runtime.current_env()
            set_index_with_meta(
              runtime,
              @types.Value::Table(env),
              @types.Value::String(name),
              regs[src],
              0,
              None,
            )
          }
          _ => raise VmError::RuntimeError("global name must be string")
        }
      }
      @bytecode.Instr::GetUpvalue(dst, idx) => {
        if idx < 0 || idx >= state.upvalues.length() {
          raise VmError::RuntimeError("upvalue index out of range")
        }
        match state.upvalues[idx] {
          @types.Value::Table(box) => {
            let key = @types.Value::Number(1.0)
            regs[dst] = box.get(key)
            if idx >= 0 && idx < chunk.upvalue_names.length() {
              set_reg_name(
                chunk,
                reg_names,
                dst,
                Some(ValueName::Upvalue(chunk.upvalue_names[idx])),
              )
            } else {
              set_reg_name(chunk, reg_names, dst, None)
            }
          }
          _ => raise VmError::RuntimeError("upvalue is not a box")
        }
      }
      @bytecode.Instr::SetUpvalue(src, idx) => {
        if idx < 0 || idx >= state.upvalues.length() {
          raise VmError::RuntimeError("upvalue index out of range")
        }
        match state.upvalues[idx] {
          @types.Value::Table(box) => {
            let key = @types.Value::Number(1.0)
            box.set(key, regs[src])
          }
          _ => raise VmError::RuntimeError("upvalue is not a box")
        }
      }
      @bytecode.Instr::Add(dst, a, b) => {
        regs[dst] = binary_arith(
          runtime,
          regs[a],
          regs[b],
          "__add",
          (x, y) => x + y,
          reg_name_for_reg(chunk, reg_names, a),
          reg_name_for_reg(chunk, reg_names, b),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Sub(dst, a, b) => {
        regs[dst] = binary_arith(
          runtime,
          regs[a],
          regs[b],
          "__sub",
          (x, y) => x - y,
          reg_name_for_reg(chunk, reg_names, a),
          reg_name_for_reg(chunk, reg_names, b),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Mul(dst, a, b) => {
        regs[dst] = binary_arith(
          runtime,
          regs[a],
          regs[b],
          "__mul",
          (x, y) => x * y,
          reg_name_for_reg(chunk, reg_names, a),
          reg_name_for_reg(chunk, reg_names, b),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Div(dst, a, b) => {
        regs[dst] = binary_arith(
          runtime,
          regs[a],
          regs[b],
          "__div",
          (x, y) => x / y,
          reg_name_for_reg(chunk, reg_names, a),
          reg_name_for_reg(chunk, reg_names, b),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Mod(dst, a, b) => {
        regs[dst] = binary_arith(
          runtime,
          regs[a],
          regs[b],
          "__mod",
          (x, y) => x - (x / y).floor() * y,
          reg_name_for_reg(chunk, reg_names, a),
          reg_name_for_reg(chunk, reg_names, b),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Pow(dst, a, b) => {
        regs[dst] = binary_arith(
          runtime,
          regs[a],
          regs[b],
          "__pow",
          (x, y) => @math.pow(x, y),
          reg_name_for_reg(chunk, reg_names, a),
          reg_name_for_reg(chunk, reg_names, b),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Concat(dst, a, b) => {
        regs[dst] = concat_values(runtime, regs[a], regs[b])
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Neg(dst, src) => {
        regs[dst] = unary_arith(
          runtime,
          regs[src],
          "__unm",
          (x) => -x,
          reg_name_for_reg(chunk, reg_names, src),
        )
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Not(dst, src) => {
        regs[dst] = @types.Value::Bool(!@types.Value::is_truthy(regs[src]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Len(dst, src) => {
        match regs[src] {
          @types.Value::String(text) => {
            regs[dst] = @types.Value::Number(text.length().to_double())
          }
          @types.Value::Table(table) => {
            regs[dst] = @types.Value::Number(table.len().to_double())
          }
          _ => raise VmError::TypeError("expected string or table")
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::ToNumber(dst, src) => {
        match coerce_number(regs[src]) {
          Some(value) => {
            regs[dst] = @types.Value::Number(value)
            set_reg_name(chunk, reg_names, dst, None)
          }
          None => raise VmError::TypeError("expected number")
        }
      }
      @bytecode.Instr::NewTable(dst) => {
        regs[dst] = @types.Value::Table(@types.Table::new())
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::GetIndex(dst, table_reg, key_reg) => {
        regs[dst] =
          get_index_with_meta(
            runtime,
            regs[table_reg],
            regs[key_reg],
            0,
            reg_name_for_reg(chunk, reg_names, table_reg),
          )
        set_reg_name_for_get_index(
          chunk,
          reg_names,
          dst,
          table_reg,
          regs[key_reg],
        )
      }
      @bytecode.Instr::SetIndex(table_reg, key_reg, value_reg) => {
        set_index_with_meta(
          runtime,
          regs[table_reg],
          regs[key_reg],
          regs[value_reg],
          0,
          reg_name_for_reg(chunk, reg_names, table_reg),
        )
      }
      @bytecode.Instr::GetField(dst, table_reg, name_idx) => {
        match consts[name_idx] {
          @types.Value::String(name) => {
            regs[dst] = get_index_with_meta(
              runtime,
              regs[table_reg],
              @types.Value::String(name),
              0,
              reg_name_for_reg(chunk, reg_names, table_reg),
            )
            set_reg_name(chunk, reg_names, dst, Some(ValueName::Field(name)))
          }
          _ => raise VmError::RuntimeError("field name must be string")
        }
      }
      @bytecode.Instr::SetField(table_reg, name_idx, value_reg) => {
        match consts[name_idx] {
          @types.Value::String(name) => {
            set_index_with_meta(
              runtime,
              regs[table_reg],
              @types.Value::String(name),
              regs[value_reg],
              0,
              reg_name_for_reg(chunk, reg_names, table_reg),
            )
          }
          _ => raise VmError::RuntimeError("field name must be string")
        }
      }
      @bytecode.Instr::Call(dst, func_reg, arg_start, arg_count) => {
        let mut is_tail = false
        if pc >= 0 && pc < code.length() {
          match code[pc] {
            @bytecode.Instr::ReturnLast(_, count) if count == 0 => is_tail = true
            _ => ()
          }
        }
        let tail_lua = if is_tail {
          match regs[func_reg] {
            @types.Value::Function(func_ref) =>
              match runtime.get_function(func_ref) {
                Some(FunctionKind::Lua(_)) => true
                _ => false
              }
            _ => false
          }
        } else {
          false
        }
        if tail_lua {
          runtime.mark_tail_call()
        }
        let args : Array[@types.Value] = []
        for i in 0..<arg_count {
          let idx = arg_start + i
          if idx >= 0 && idx < regs.length() {
            args.push(regs[idx])
          }
        }
        let call_name = call_name_for_instr(chunk, reg_names, func_reg, instr_idx)
        if tail_lua {
          let is_main =
            runtime.call_stack.length() > 0 &&
            runtime.call_stack[runtime.call_stack.length() - 1].is_main
          if !is_main {
            raise VmError::TailCall(regs[func_reg], args, call_name)
          }
        }
        let results = call_function_named(runtime, regs[func_reg], args, call_name)
        last_results = results
        if results.length() == 0 {
          regs[dst] = @types.Value::Nil
        } else {
          regs[dst] = results[0]
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::CallVar(dst, func_reg, arg_start, arg_count) => {
        let mut is_tail = false
        if pc >= 0 && pc < code.length() {
          match code[pc] {
            @bytecode.Instr::ReturnLast(_, count) if count == 0 => is_tail = true
            _ => ()
          }
        }
        let tail_lua = if is_tail {
          match regs[func_reg] {
            @types.Value::Function(func_ref) =>
              match runtime.get_function(func_ref) {
                Some(FunctionKind::Lua(_)) => true
                _ => false
              }
            _ => false
          }
        } else {
          false
        }
        if tail_lua {
          runtime.mark_tail_call()
        }
        let args : Array[@types.Value] = []
        for i in 0..<arg_count {
          let idx = arg_start + i
          if idx >= 0 && idx < regs.length() {
            args.push(regs[idx])
          }
        }
        for value in last_results {
          args.push(value)
        }
        let call_name = call_name_for_instr(chunk, reg_names, func_reg, instr_idx)
        if tail_lua {
          let is_main =
            runtime.call_stack.length() > 0 &&
            runtime.call_stack[runtime.call_stack.length() - 1].is_main
          if !is_main {
            raise VmError::TailCall(regs[func_reg], args, call_name)
          }
        }
        let results = call_function_named(runtime, regs[func_reg], args, call_name)
        last_results = results
        if results.length() == 0 {
          regs[dst] = @types.Value::Nil
        } else {
          regs[dst] = results[0]
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Vararg(dst) => {
        last_results = state.varargs.copy()
        if last_results.length() == 0 {
          regs[dst] = @types.Value::Nil
        } else {
          regs[dst] = last_results[0]
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::GetLast(dst, index) => {
        if index >= 0 && index < last_results.length() {
          regs[dst] = last_results[index]
        } else {
          regs[dst] = @types.Value::Nil
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::LastLen(dst) => {
        regs[dst] = @types.Value::Number(last_results.length().to_double())
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::AppendLast(table_reg, index_reg) => {
        let table = expect_table(regs[table_reg])
        let base = expect_number(regs[index_reg]).to_int()
        let mut idx = base
        for value in last_results {
          table.set(@types.Value::Number(idx.to_double()), value)
          idx = idx + 1
        }
      }
      @bytecode.Instr::Closure(dst, proto_idx) => {
        if proto_idx < 0 || proto_idx >= state.chunk.protos.length() {
          raise VmError::RuntimeError("closure proto out of range")
        }
        let env = runtime.current_env()
        let proto = state.chunk.protos[proto_idx]
        let upvalues : Array[@types.Value] = []
        for desc in proto.upvalues {
          match desc {
            @bytecode.UpvalueDesc::Local(reg) => {
              if reg < 0 || reg >= regs.length() {
                raise VmError::RuntimeError("upvalue local out of range")
              }
              upvalues.push(regs[reg])
            }
            @bytecode.UpvalueDesc::Upvalue(idx) => {
              if idx < 0 || idx >= state.upvalues.length() {
                raise VmError::RuntimeError("upvalue index out of range")
              }
              upvalues.push(state.upvalues[idx])
            }
          }
        }
        let func_ref =
          runtime.register_lua_with_env_and_upvalues(proto, env, upvalues)
        regs[dst] = @types.Value::Function(func_ref)
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Eq(dst, a, b) => {
        regs[dst] = @types.Value::Bool(compare_eq(runtime, regs[a], regs[b]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Ne(dst, a, b) => {
        regs[dst] = @types.Value::Bool(!compare_eq(runtime, regs[a], regs[b]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Lt(dst, a, b) => {
        regs[dst] = @types.Value::Bool(compare_lt(runtime, regs[a], regs[b]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Le(dst, a, b) => {
        regs[dst] = @types.Value::Bool(compare_le(runtime, regs[a], regs[b]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Gt(dst, a, b) => {
        regs[dst] = @types.Value::Bool(compare_lt(runtime, regs[b], regs[a]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Ge(dst, a, b) => {
        regs[dst] = @types.Value::Bool(compare_le(runtime, regs[b], regs[a]))
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Jmp(offset) => {
        let target = pc + offset
        if offset < 0 {
          match engine {
            Some(jit_engine) =>
              if jit_allowed(runtime) {
                @jit.record_backedge(jit_engine, state.chunk, target, regs)
              }
            None => ()
          }
          runtime.reset_hook_last_line()
        }
        pc = target
      }
      @bytecode.Instr::JmpIfFalse(reg, offset) => {
        if !@types.Value::is_truthy(regs[reg]) {
          if offset < 0 {
            runtime.reset_hook_last_line()
          }
          pc = pc + offset
        }
        regs[reg] = @types.Value::Nil
      }
      @bytecode.Instr::Return(reg) => {
        return [regs[reg]]
      }
      @bytecode.Instr::ReturnMulti(start, count) => {
        let results : Array[@types.Value] = []
        for i in 0..<count {
          results.push(regs[start + i])
        }
        return results
      }
      @bytecode.Instr::ReturnLast(start, count) => {
        let results : Array[@types.Value] = []
        for i in 0..<count {
          results.push(regs[start + i])
        }
        for value in last_results {
          results.push(value)
        }
        return results
      }
    }
  }

  raise VmError::RuntimeError("no return executed")
}
