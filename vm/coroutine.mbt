///|
pub enum CoroutineStatus {
  Suspended
  Running
  Dead
} derive(Show, Eq)

///|
pub struct ReturnTarget {
  dst : Int
}

///|
pub struct ThreadFrame {
  state : @vmcore.VMState
  func_ref : @types.FunctionRef
  env : @types.Table
  reg_names : Array[ValueName?]
  mut last_results : Array[@types.Value]
  mut pending_call : ReturnTarget?
  mut resume_pending : ReturnTarget?
  mut pc : Int
}

///|
pub struct CoroutineState {
  func_value : @types.Value
  mut status : CoroutineStatus
  mut frames : Array[ThreadFrame]
  mut env_stack : Array[@types.Table]
  mut func_stack : Array[@types.FunctionRef]
  mut call_stack : Array[CallFrame]
  mut thread_env : @types.Table
  mut hook_value : @types.Value?
  mut hook_mask : String
  mut hook_count : Int
  mut hook_counter : Int
  mut hook_running : Bool
  mut hook_last_line : Int
  mut last_yield_from : String?
  mut last_error_stack : ErrorStackSnapshot?
}

///|
pub enum ThreadOutcome {
  Yield(Array[@types.Value])
  Return(Array[@types.Value])
} derive(Show)

///|
priv enum CallTarget {
  Native(@types.FunctionRef, NativeFn)
  Lua(@types.FunctionRef, LuaFunction)
}

///|
fn apply_call_results(
  frame : ThreadFrame,
  dst : Int,
  values : Array[@types.Value],
) -> Unit {
  frame.last_results = values
  if values.length() == 0 {
    frame.state.regs[dst] = @types.Value::Nil
  } else {
    frame.state.regs[dst] = values[0]
  }
}

///|
fn inject_resume_values(
  runtime : Runtime,
  frame : ThreadFrame,
  resume_values : Array[@types.Value],
) -> Bool raise VmError {
  match frame.resume_pending {
    Some(pending) => {
      if runtime.call_stack.length() > 0 {
        let idx = runtime.call_stack.length() - 1
        let func_ref = runtime.func_stack[idx]
        match runtime.get_function(func_ref) {
          Some(FunctionKind::Native(_)) => {
            if runtime.hook_enabled("r") {
              let hook_result = runtime.call_hook("return", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => raise err
              }
            }
            runtime.pop_c_call()
          }
          _ => ()
        }
      }
      apply_call_results(frame, pending.dst, resume_values)
      set_reg_name(frame.state.chunk, frame.reg_names, pending.dst, None)
      frame.resume_pending = None
      true
    }
    None => false
  }
}

///|
fn build_call_args(
  frame : ThreadFrame,
  arg_start : Int,
  arg_count : Int,
  include_last : Bool,
) -> Array[@types.Value] {
  let regs = frame.state.regs
  let args : Array[@types.Value] = []
  for i in 0..<arg_count {
    args.push(regs[arg_start + i])
  }
  if include_last {
    for value in frame.last_results {
      args.push(value)
    }
  }
  args
}

///|
fn resolve_call_target(
  runtime : Runtime,
  func_value : @types.Value,
  args : Array[@types.Value],
  depth : Int,
  call_name : ValueName?,
) -> (CallTarget, Array[@types.Value]) raise VmError {
  if depth > max_meta_depth {
    raise VmError::RuntimeError("loop in call")
  }
  match func_value {
    @types.Value::Function(func_ref) => {
      match Runtime::get_function(runtime, func_ref) {
        Some(FunctionKind::Native(func)) =>
          (CallTarget::Native(func_ref, func), args)
        Some(FunctionKind::Lua(func)) =>
          (CallTarget::Lua(func_ref, func), args)
        None => raise VmError::RuntimeError("invalid function reference")
      }
    }
    _ => {
      match get_metamethod(runtime, func_value, "__call") {
        Some(meta_value) => {
          let call_args : Array[@types.Value] = [func_value]
          for value in args {
            call_args.push(value)
          }
          resolve_call_target(runtime, meta_value, call_args, depth + 1, None)
        }
        None =>
          raise VmError::TypeError(
            format_type_error("attempt to call", func_value, call_name),
          )
      }
    }
  }
}

///|
fn push_lua_frame(
  runtime : Runtime,
  frames : Array[ThreadFrame],
  func_ref : @types.FunctionRef,
  func : LuaFunction,
  args : Array[@types.Value],
  call_name : ValueName?,
) -> Unit {
  let chunk = func.chunk
  let varargs : Array[@types.Value] = []
  if chunk.is_vararg && args.length() > chunk.param_count {
    for i in chunk.param_count..<args.length() {
      varargs.push(args[i])
    }
  }
  let state = @vmcore.VMState::new_with_varargs(chunk, varargs, func.upvalues)
  let regs = state.regs
  let limit = if chunk.param_count < args.length() {
    chunk.param_count
  } else {
    args.length()
  }
  for i in 0..<limit {
    regs[i] = args[i]
  }
  let reg_names = init_reg_names(chunk)
  runtime.push_env(func_ref, func.env)
  runtime.push_call(call_name, false)
  frames.push(ThreadFrame::{
    state,
    func_ref,
    env: func.env,
    reg_names,
    last_results: [],
    pending_call: None,
    resume_pending: None,
    pc: state.pc,
  })
}

///|
pub fn exec_thread(
  runtime : Runtime,
  frames : Array[ThreadFrame],
  resume_values : Array[@types.Value],
) -> ThreadOutcome raise VmError {
  let mut resume_values = resume_values
  if frames.length() > 0 {
    let top = frames[frames.length() - 1]
    if inject_resume_values(runtime, top, resume_values) {
      resume_values = []
    }
  }
  while frames.length() > 0 {
    let idx = frames.length() - 1
    let frame = frames[idx]
    if inject_resume_values(runtime, frame, resume_values) {
      resume_values = []
    }
    runtime.gc_tick()
    let state = frame.state
    let chunk = state.chunk
    let code = chunk.code
    let pc = frame.pc
    if pc < 0 || pc >= code.length() {
      raise VmError::RuntimeError("trace exit pc out of range")
    }
    if pc >= 0 && pc < chunk.lines.length() {
      runtime.set_current_pc(pc)
      let line = chunk.lines[pc]
      runtime.set_current_line(line)
      let hook_result = runtime.hook_tick(line)
      match hook_result {
        Ok(_) => ()
        Err(err) => raise err
      }
    }
    let instr = code[pc]
    let instr_idx = pc
    frame.pc = pc + 1
    let regs = state.regs
    let reg_names = frame.reg_names
    let consts = chunk.consts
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
            box.set(@types.Value::Number(1.0), regs[src])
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
        regs[dst] = get_index_with_meta(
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
            regs[dst] =
              get_index_with_meta(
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
        if frame.pc >= 0 && frame.pc < code.length() {
          match code[frame.pc] {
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
        let args = build_call_args(frame, arg_start, arg_count, false)
        let call_name = call_name_for_instr(chunk, reg_names, func_reg, instr_idx)
        let (target, call_args) =
          resolve_call_target(runtime, regs[func_reg], args, 0, call_name)
        match target {
          CallTarget::Native(func_ref, func) => {
            runtime.push_c_call(func_ref, call_name)
            if runtime.hook_enabled("c") {
              let hook_result = runtime.call_hook("call", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => {
                  runtime.pop_c_call()
                  raise err
                }
              }
            }
            let outcome = func(runtime, call_args)
            match outcome {
              Ok(values) => {
                if runtime.hook_enabled("r") {
                  let hook_result = runtime.call_hook("return", -1)
                  match hook_result {
                    Ok(_) => ()
                    Err(err) => {
                      runtime.pop_c_call()
                      raise err
                    }
                  }
                }
                runtime.pop_c_call()
                apply_call_results(frame, dst, values)
              }
              Err(err) => {
                match err {
                  VmError::Yield(values) => {
                    frame.resume_pending = Some(ReturnTarget::{ dst })
                    if runtime.call_stack.length() > 0 {
                      let idx = runtime.call_stack.length() - 1
                      let func_ref = runtime.func_stack[idx]
                      match runtime.get_function(func_ref) {
                        Some(FunctionKind::Native(_)) => runtime.pop_c_call()
                        _ => ()
                      }
                    }
                    match runtime.current_coroutine {
                      Some(current) => {
                        match runtime.coroutines.get(current.id()) {
                          Some(state) => {
                            let state = state
                            state.last_yield_from = Some("yield")
                            runtime.coroutines.set(current.id(), state)
                          }
                          None => ()
                        }
                      }
                      None => ()
                    }
                    return ThreadOutcome::Yield(values)
                  }
                  _ => {
                    runtime.record_error_stack()
                    runtime.pop_c_call()
                    raise err
                  }
                }
              }
            }
          }
          CallTarget::Lua(func_ref, func) => {
            frame.pending_call = Some(ReturnTarget::{ dst })
            push_lua_frame(runtime, frames, func_ref, func, call_args, call_name)
            if runtime.hook_enabled("c") {
              let hook_result = runtime.call_hook("call", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => {
                  frames.pop() |> ignore
                  runtime.pop_call()
                  runtime.pop_env()
                  raise err
                }
              }
            }
          }
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::CallVar(dst, func_reg, arg_start, arg_count) => {
        let mut is_tail = false
        if frame.pc >= 0 && frame.pc < code.length() {
          match code[frame.pc] {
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
        let args = build_call_args(frame, arg_start, arg_count, true)
        let call_name = call_name_for_instr(chunk, reg_names, func_reg, instr_idx)
        let (target, call_args) =
          resolve_call_target(runtime, regs[func_reg], args, 0, call_name)
        match target {
          CallTarget::Native(func_ref, func) => {
            runtime.push_c_call(func_ref, call_name)
            if runtime.hook_enabled("c") {
              let hook_result = runtime.call_hook("call", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => {
                  runtime.pop_c_call()
                  raise err
                }
              }
            }
            let outcome = func(runtime, call_args)
            match outcome {
              Ok(values) => {
                if runtime.hook_enabled("r") {
                  let hook_result = runtime.call_hook("return", -1)
                  match hook_result {
                    Ok(_) => ()
                    Err(err) => {
                      runtime.pop_c_call()
                      raise err
                    }
                  }
                }
                runtime.pop_c_call()
                apply_call_results(frame, dst, values)
              }
              Err(err) => {
                match err {
                  VmError::Yield(values) => {
                    frame.resume_pending = Some(ReturnTarget::{ dst })
                    if runtime.call_stack.length() > 0 {
                      let idx = runtime.call_stack.length() - 1
                      let func_ref = runtime.func_stack[idx]
                      match runtime.get_function(func_ref) {
                        Some(FunctionKind::Native(_)) => runtime.pop_c_call()
                        _ => ()
                      }
                    }
                    match runtime.current_coroutine {
                      Some(current) => {
                        match runtime.coroutines.get(current.id()) {
                          Some(state) => {
                            let state = state
                            state.last_yield_from = Some("yield")
                            runtime.coroutines.set(current.id(), state)
                          }
                          None => ()
                        }
                      }
                      None => ()
                    }
                    return ThreadOutcome::Yield(values)
                  }
                  _ => {
                    runtime.record_error_stack()
                    runtime.pop_c_call()
                    raise err
                  }
                }
              }
            }
          }
          CallTarget::Lua(func_ref, func) => {
            frame.pending_call = Some(ReturnTarget::{ dst })
            push_lua_frame(runtime, frames, func_ref, func, call_args, call_name)
            if runtime.hook_enabled("c") {
              let hook_result = runtime.call_hook("call", -1)
              match hook_result {
                Ok(_) => ()
                Err(err) => {
                  frames.pop() |> ignore
                  runtime.pop_call()
                  runtime.pop_env()
                  raise err
                }
              }
            }
          }
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::Vararg(dst) => {
        frame.last_results = state.varargs.copy()
        if frame.last_results.length() == 0 {
          regs[dst] = @types.Value::Nil
        } else {
          regs[dst] = frame.last_results[0]
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::GetLast(dst, index) => {
        if index >= 0 && index < frame.last_results.length() {
          regs[dst] = frame.last_results[index]
        } else {
          regs[dst] = @types.Value::Nil
        }
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::LastLen(dst) => {
        regs[dst] = @types.Value::Number(frame.last_results.length().to_double())
        set_reg_name(chunk, reg_names, dst, None)
      }
      @bytecode.Instr::AppendLast(table_reg, index_reg) => {
        let table = expect_table(regs[table_reg])
        let base = expect_number(regs[index_reg]).to_int()
        let mut idx = base
        for value in frame.last_results {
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
        if offset < 0 {
          runtime.reset_hook_last_line()
        }
        frame.pc = frame.pc + offset
      }
      @bytecode.Instr::JmpIfFalse(reg, offset) => {
        if !@types.Value::is_truthy(regs[reg]) {
          if offset < 0 {
            runtime.reset_hook_last_line()
          }
          frame.pc = frame.pc + offset
        }
        regs[reg] = @types.Value::Nil
      }
      @bytecode.Instr::Return(reg) => {
        let results : Array[@types.Value] = [regs[reg]]
        if runtime.hook_enabled("r") && runtime.call_stack.length() > 0 {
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
              frames.pop() |> ignore
              runtime.pop_call()
              runtime.pop_env()
              raise err
            }
          }
        }
        frames.pop() |> ignore
        runtime.pop_call()
        runtime.pop_env()
        if frames.length() == 0 {
          return ThreadOutcome::Return(results)
        }
        let caller = frames[frames.length() - 1]
        match caller.pending_call {
          Some(pending) => {
            apply_call_results(caller, pending.dst, results)
            set_reg_name(caller.state.chunk, caller.reg_names, pending.dst, None)
            caller.pending_call = None
          }
          None => ()
        }
      }
      @bytecode.Instr::ReturnMulti(start, count) => {
        let results : Array[@types.Value] = []
        for i in 0..<count {
          results.push(regs[start + i])
        }
        if runtime.hook_enabled("r") && runtime.call_stack.length() > 0 {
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
              frames.pop() |> ignore
              runtime.pop_call()
              runtime.pop_env()
              raise err
            }
          }
        }
        frames.pop() |> ignore
        runtime.pop_call()
        runtime.pop_env()
        if frames.length() == 0 {
          return ThreadOutcome::Return(results)
        }
        let caller = frames[frames.length() - 1]
        match caller.pending_call {
          Some(pending) => {
            apply_call_results(caller, pending.dst, results)
            set_reg_name(caller.state.chunk, caller.reg_names, pending.dst, None)
            caller.pending_call = None
          }
          None => ()
        }
      }
      @bytecode.Instr::ReturnLast(start, count) => {
        let results : Array[@types.Value] = []
        for i in 0..<count {
          results.push(regs[start + i])
        }
        for value in frame.last_results {
          results.push(value)
        }
        if runtime.hook_enabled("r") && runtime.call_stack.length() > 0 {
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
              frames.pop() |> ignore
              runtime.pop_call()
              runtime.pop_env()
              raise err
            }
          }
        }
        frames.pop() |> ignore
        runtime.pop_call()
        runtime.pop_env()
        if frames.length() == 0 {
          return ThreadOutcome::Return(results)
        }
        let caller = frames[frames.length() - 1]
        match caller.pending_call {
          Some(pending) => {
            apply_call_results(caller, pending.dst, results)
            set_reg_name(caller.state.chunk, caller.reg_names, pending.dst, None)
            caller.pending_call = None
          }
          None => ()
        }
      }
    }
  }
  ThreadOutcome::Return([])
}
