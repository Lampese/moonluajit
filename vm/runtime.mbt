///|
pub type NativeFn = (Runtime, Array[@types.Value]) -> Result[Array[@types.Value], VmError]

///|
pub enum FunctionKind {
  Native(NativeFn)
  Lua(LuaFunction)
}

///|
pub struct LuaFunction {
  chunk : @bytecode.Chunk
  mut env : @types.Table
  upvalues : Array[@types.Value]
}

///|
pub struct CallFrame {
  mut current_line : Int
  name : String?
  namewhat : String
  mut tail_call : Bool
  is_main : Bool
  mut pc : Int
}

///|
pub struct ErrorStackSnapshot {
  frames : Array[CallFrame]
  funcs : Array[@types.FunctionRef]
}

///|
pub struct GcFrame {
  regs : Array[@types.Value]
  varargs : Array[@types.Value]
  upvalues : Array[@types.Value]
}

///|
pub enum IoHandleKind {
  File
  Stdin
  Stdout
  Stderr
  Tmp
}

///|
pub enum IoBufferMode {
  Full
  Line
  No
}

///|
pub struct IoHandle {
  kind : IoHandleKind
  path : String?
  mut buf : String
  mut pos : Int
  mut closed : Bool
  mut buffer_mode : IoBufferMode
  readable : Bool
  writable : Bool
  append : Bool
}

///|
pub struct Runtime {
  globals : @types.Table
  functions : Array[FunctionKind]
  function_sources : Map[Int, String]
  mut rand_state : Int
  type_metatables : Map[String, @types.Table]
  mut env_stack : Array[@types.Table]
  mut func_stack : Array[@types.FunctionRef]
  mut call_stack : Array[CallFrame]
  mut last_error_stack : ErrorStackSnapshot?
  mut script_dir : String?
  registry : @types.Table
  virtual_files : Map[String, String]
  io_output_path : String?
  io_output_buffer : String
  io_input_path : String?
  io_input_buffer : String
  io_input_offset : Int
  mut io_input_handle : @types.Value
  mut io_output_handle : @types.Value
  mut io_error_handle : @types.Value
  io_handles : Map[Int, IoHandle]
  mut io_file_metatable : @types.Table?
  mut stdout_path : String?
  mut stdout_buffer : String
  mut tmpname_counter : Int
  mut thread_env : @types.Table
  mut gc_paused : Bool
  mut gc_bytes : Int
  mut gc_debt : Int
  mut gc_threshold : Int
  mut gc_pause : Int
  mut gc_stepmul : Int
  mut gc_instr_counter : Int
  gc_frames : Array[GcFrame]
  gc_finalized : Map[Int, Bool]
  function_debug_sources : Map[Int, String]
  mut hook_value : @types.Value?
  mut hook_mask : String
  mut hook_count : Int
  mut hook_counter : Int
  mut hook_running : Bool
  mut hook_last_line : Int
  mut current_coroutine : @types.Table?
  coroutines : Map[Int, CoroutineState]
  mut coroutine_metatable : @types.Table?
}

///|
pub fn Runtime::new() -> Runtime {
  Runtime::new_with_virtual_files(Map::new())
}

///|
pub fn Runtime::new_with_virtual_files(virtual_files : Map[String, String]) -> Runtime {
  let globals = @types.Table::new()
  let registry = @types.Table::new()
  let runtime = Runtime::{
    globals,
    functions: [],
    function_sources: Map::new(),
    rand_state: 1,
    type_metatables: Map::new(),
    env_stack: [],
    func_stack: [],
    call_stack: [],
    last_error_stack: None,
    script_dir: None,
    registry,
    virtual_files,
    io_output_path: None,
    io_output_buffer: "",
    io_input_path: None,
    io_input_buffer: "",
    io_input_offset: 0,
    io_input_handle: @types.Value::Nil,
    io_output_handle: @types.Value::Nil,
    io_error_handle: @types.Value::Nil,
    io_handles: Map::new(),
    io_file_metatable: None,
    stdout_path: None,
    stdout_buffer: "",
    tmpname_counter: 0,
    thread_env: globals,
    gc_paused: false,
    gc_bytes: 0,
    gc_debt: 0,
    gc_threshold: 1000,
    gc_pause: 200,
    gc_stepmul: 200,
    gc_instr_counter: 0,
    gc_frames: [],
    gc_finalized: Map::new(),
    function_debug_sources: Map::new(),
    hook_value: None,
    hook_mask: "",
    hook_count: 0,
    hook_counter: 0,
    hook_running: false,
    hook_last_line: -1,
    current_coroutine: None,
    coroutines: Map::new(),
    coroutine_metatable: None,
  }
  install_builtins(runtime)
  runtime
}

///|
pub fn Runtime::register_native(
  self : Runtime,
  name : String,
  func : NativeFn,
) -> @types.FunctionRef {
  let id = self.functions.length()
  self.functions.push(FunctionKind::Native(func))
  let func_ref = @types.FunctionRef::new(id)
  self.globals.set(@types.Value::String(name), @types.Value::Function(func_ref))
  func_ref
}

///|
pub fn Runtime::register_native_value(
  self : Runtime,
  func : NativeFn,
) -> @types.FunctionRef {
  let id = self.functions.length()
  self.functions.push(FunctionKind::Native(func))
  @types.FunctionRef::new(id)
}

///|
pub fn Runtime::register_lua(self : Runtime, chunk : @bytecode.Chunk) -> @types.FunctionRef {
  let id = self.functions.length()
  let func = LuaFunction::{ chunk, env: self.thread_env, upvalues: [] }
  self.functions.push(FunctionKind::Lua(func))
  @types.FunctionRef::new(id)
}

///|
pub fn Runtime::register_lua_with_env(
  self : Runtime,
  chunk : @bytecode.Chunk,
  env : @types.Table,
) -> @types.FunctionRef {
  let id = self.functions.length()
  let func = LuaFunction::{ chunk, env, upvalues: [] }
  self.functions.push(FunctionKind::Lua(func))
  @types.FunctionRef::new(id)
}

///|
pub fn Runtime::register_lua_with_env_and_upvalues(
  self : Runtime,
  chunk : @bytecode.Chunk,
  env : @types.Table,
  upvalues : Array[@types.Value],
) -> @types.FunctionRef {
  let id = self.functions.length()
  let func = LuaFunction::{ chunk, env, upvalues }
  self.functions.push(FunctionKind::Lua(func))
  let func_ref = @types.FunctionRef::new(id)
  match self.current_func_ref() {
    Some(parent) => self.inherit_function_debug_source(parent, func_ref)
    None => ()
  }
  func_ref
}

///|
pub fn Runtime::get_function(self : Runtime, func : @types.FunctionRef) -> FunctionKind? {
  if func.id < 0 || func.id >= self.functions.length() {
    None
  } else {
    Some(self.functions[func.id])
  }
}

///|
fn Runtime::current_func_ref(self : Runtime) -> @types.FunctionRef? {
  if self.func_stack.length() == 0 {
    None
  } else {
    let idx = self.func_stack.length() - 1
    Some(self.func_stack[idx])
  }
}

///|
fn Runtime::set_function_debug_source(
  self : Runtime,
  func_ref : @types.FunctionRef,
  source : String,
) -> Unit {
  self.function_debug_sources.set(func_ref.id, source)
}

///|
fn Runtime::get_function_debug_source(
  self : Runtime,
  func_ref : @types.FunctionRef,
) -> String? {
  match self.function_debug_sources.get(func_ref.id) {
    Some(value) => Some(value)
    None => None
  }
}

///|
fn Runtime::inherit_function_debug_source(
  self : Runtime,
  parent : @types.FunctionRef,
  child : @types.FunctionRef,
) -> Unit {
  match self.function_debug_sources.get(parent.id) {
    Some(source) => self.function_debug_sources.set(child.id, source)
    None => ()
  }
}

///|
fn Runtime::current_env(self : Runtime) -> @types.Table {
  if self.env_stack.length() == 0 {
    self.thread_env
  } else {
    let idx = self.env_stack.length() - 1
    self.env_stack[idx]
  }
}

///|
fn Runtime::push_env(self : Runtime, func_ref : @types.FunctionRef, env : @types.Table) -> Unit {
  self.env_stack.push(env)
  self.func_stack.push(func_ref)
}

///|
fn Runtime::pop_env(self : Runtime) -> Unit {
  self.env_stack.pop() |> ignore
  self.func_stack.pop() |> ignore
}

///|
fn Runtime::push_gc_frame(
  self : Runtime,
  regs : Array[@types.Value],
  varargs : Array[@types.Value],
  upvalues : Array[@types.Value],
) -> Unit {
  self.gc_frames.push(GcFrame::{ regs, varargs, upvalues })
}

///|
fn Runtime::pop_gc_frame(self : Runtime) -> Unit {
  self.gc_frames.pop() |> ignore
}

///|
fn Runtime::push_call(
  self : Runtime,
  call_name : ValueName?,
  is_main : Bool,
) -> Unit {
  let (name, namewhat) = match call_name {
    Some(ValueName::Global(text)) => (Some(text), "global")
    Some(ValueName::Local(text)) => (Some(text), "local")
    Some(ValueName::Upvalue(text)) => (Some(text), "upvalue")
    Some(ValueName::Field(text)) => (Some(text), "field")
    Some(ValueName::Method(text)) => (Some(text), "method")
    None => (None, "")
  }
  self.call_stack.push(CallFrame::{
    current_line: 0,
    name,
    namewhat,
    tail_call: false,
    is_main,
    pc: 0,
  })
}

///|
fn Runtime::pop_call(self : Runtime) -> Unit {
  self.call_stack.pop() |> ignore
  if self.call_stack.length() == 0 {
    return
  }
  let line = self.call_stack[self.call_stack.length() - 1].current_line
  match self.current_coroutine {
    Some(table) => {
      match self.coroutines.get(table.id()) {
        Some(state) => {
          let state = state
          state.hook_last_line = line
          self.coroutines.set(table.id(), state)
        }
        None => ()
      }
    }
    None => {
      self.hook_last_line = line
    }
  }
}

///|
fn Runtime::push_c_call(
  self : Runtime,
  func_ref : @types.FunctionRef,
  call_name : ValueName?,
) -> Unit {
  let (name, namewhat) = match call_name {
    Some(ValueName::Global(text)) => (Some(text), "global")
    Some(ValueName::Local(text)) => (Some(text), "local")
    Some(ValueName::Upvalue(text)) => (Some(text), "upvalue")
    Some(ValueName::Field(text)) => (Some(text), "field")
    Some(ValueName::Method(text)) => (Some(text), "method")
    None => (None, "")
  }
  self.func_stack.push(func_ref)
  self.call_stack.push(CallFrame::{
    current_line: -1,
    name,
    namewhat,
    tail_call: false,
    is_main: false,
    pc: -1,
  })
}

///|
fn Runtime::pop_c_call(self : Runtime) -> Unit {
  self.call_stack.pop() |> ignore
  self.func_stack.pop() |> ignore
}

///|
fn Runtime::record_error_stack(self : Runtime) -> Unit {
  match self.last_error_stack {
    Some(_) => ()
    None => {
      let snapshot = ErrorStackSnapshot::{
        frames: self.call_stack.copy(),
        funcs: self.func_stack.copy(),
      }
      self.last_error_stack = Some(snapshot)
    }
  }
}

///|
fn Runtime::clear_error_stack(self : Runtime) -> Unit {
  self.last_error_stack = None
}

///|
fn Runtime::set_current_line(self : Runtime, line : Int) -> Unit {
  if self.call_stack.length() == 0 {
    return
  }
  let idx = self.call_stack.length() - 1
  self.call_stack[idx].current_line = line
}

///|
fn Runtime::set_current_pc(self : Runtime, pc : Int) -> Unit {
  if self.call_stack.length() == 0 {
    return
  }
  let idx = self.call_stack.length() - 1
  self.call_stack[idx].pc = pc
}

///|
fn Runtime::mark_tail_call(self : Runtime) -> Unit {
  if self.call_stack.length() == 0 {
    return
  }
  let idx = self.call_stack.length() - 1
  self.call_stack[idx].tail_call = true
}

///|
fn Runtime::hook_enabled(self : Runtime, flag : String) -> Bool {
  match self.current_coroutine {
    Some(table) => {
      match self.coroutines.get(table.id()) {
        Some(state) => state.hook_mask.contains(flag)
        None => self.hook_mask.contains(flag)
      }
    }
    None => self.hook_mask.contains(flag)
  }
}

///|
fn scaled_hook_count(count : Int) -> Int {
  if count <= 0 {
    0
  } else {
    count * 9
  }
}

///|
fn Runtime::reset_hook_last_line(self : Runtime) -> Unit {
  match self.current_coroutine {
    Some(table) => {
      match self.coroutines.get(table.id()) {
        Some(state) => {
          let state = state
          state.hook_last_line = -1
          self.coroutines.set(table.id(), state)
        }
        None => ()
      }
    }
    None => self.hook_last_line = -1
  }
}

///|
fn call_hook_for_state(
  runtime : Runtime,
  state : CoroutineState,
  event : String,
  line : Int,
) -> Result[CoroutineState, VmError] {
  let state = state
  match state.hook_value {
    Some(hook) => {
      if state.hook_running {
        return Ok(state)
      }
      state.hook_running = true
      let args : Array[@types.Value] = [@types.Value::String(event)]
      if line >= 0 {
        args.push(@types.Value::Number(line.to_double()))
      }
      let outcome : Result[Array[@types.Value], VmError] =
        try? call_function(runtime, hook, args)
      state.hook_running = false
      match outcome {
        Ok(_) => Ok(state)
        Err(err) => Err(err)
      }
    }
    None => Ok(state)
  }
}

///|
fn hook_tick_for_state(
  runtime : Runtime,
  state : CoroutineState,
  line : Int,
) -> Result[CoroutineState, VmError] {
  let mut state = state
  if state.hook_value is None {
    return Ok(state)
  }
  if state.hook_running {
    return Ok(state)
  }
  if state.hook_mask.contains("l") && line >= 0 && line != state.hook_last_line {
    state.hook_last_line = line
    let outcome = call_hook_for_state(runtime, state, "line", line)
    match outcome {
      Ok(updated) => state = updated
      Err(err) => return Err(err)
    }
  }
  if state.hook_count > 0 {
    state.hook_counter = state.hook_counter - 1
    if state.hook_counter <= 0 {
      state.hook_counter = scaled_hook_count(state.hook_count)
      let outcome = call_hook_for_state(runtime, state, "count", line)
      match outcome {
        Ok(updated) => state = updated
        Err(err) => return Err(err)
      }
    }
  }
  Ok(state)
}

///|
fn Runtime::call_hook(
  self : Runtime,
  event : String,
  line : Int,
) -> Result[Unit, VmError] {
  match self.current_coroutine {
    Some(table) => {
      let co_id = table.id()
      match self.coroutines.get(co_id) {
        Some(state) => {
          let outcome = call_hook_for_state(self, state, event, line)
          match outcome {
            Ok(updated) => {
              self.coroutines.set(co_id, updated)
              Ok(())
            }
            Err(err) => Err(err)
          }
        }
        None => Ok(())
      }
    }
    None => {
      match self.hook_value {
        Some(hook) => {
          if self.hook_running {
            return Ok(())
          }
          self.hook_running = true
          let args : Array[@types.Value] = [@types.Value::String(event)]
          if line >= 0 {
            args.push(@types.Value::Number(line.to_double()))
          }
          let outcome : Result[Array[@types.Value], VmError] =
            try? call_function(self, hook, args)
          self.hook_running = false
          match outcome {
            Ok(_) => Ok(())
            Err(err) => Err(err)
          }
        }
        None => Ok(())
      }
    }
  }
}

///|
fn Runtime::hook_tick(self : Runtime, line : Int) -> Result[Unit, VmError] {
  match self.current_coroutine {
    Some(table) => {
      let co_id = table.id()
      match self.coroutines.get(co_id) {
        Some(state) => {
          let outcome = hook_tick_for_state(self, state, line)
          match outcome {
            Ok(updated) => {
              self.coroutines.set(co_id, updated)
              Ok(())
            }
            Err(err) => Err(err)
          }
        }
        None => Ok(())
      }
    }
    None => {
      if self.hook_value is None {
        return Ok(())
      }
      if self.hook_running {
        return Ok(())
      }
      if self.hook_enabled("l") && line >= 0 && line != self.hook_last_line {
        self.hook_last_line = line
        let outcome = self.call_hook("line", line)
        match outcome {
          Ok(_) => ()
          Err(err) => return Err(err)
        }
      }
      if self.hook_count > 0 {
        self.hook_counter = self.hook_counter - 1
        if self.hook_counter <= 0 {
          self.hook_counter = scaled_hook_count(self.hook_count)
          let outcome = self.call_hook("count", line)
          match outcome {
            Ok(_) => ()
            Err(err) => return Err(err)
          }
        }
      }
      Ok(())
    }
  }
}

///|
fn Runtime::frame_for_level(self : Runtime, level : Int) -> CallFrame? {
  if level < 1 {
    return None
  }
  let len = self.call_stack.length()
  if level > len {
    return None
  }
  let idx = len - level
  Some(self.call_stack[idx])
}

///|
fn Runtime::get_lua_env(self : Runtime, func_ref : @types.FunctionRef) -> @types.Table? {
  match self.get_function(func_ref) {
    Some(FunctionKind::Lua(func)) => Some(func.env)
    _ => None
  }
}

///|
fn Runtime::set_lua_env(
  self : Runtime,
  func_ref : @types.FunctionRef,
  env : @types.Table,
) -> Bool {
  if func_ref.id < 0 || func_ref.id >= self.functions.length() {
    return false
  }
  match self.functions[func_ref.id] {
    FunctionKind::Lua(func) => {
      func.env = env
      true
    }
    _ => false
  }
}

///|
fn Runtime::get_type_metatable(self : Runtime, type_name : String) -> @types.Table? {
  match self.type_metatables.get(type_name) {
    Some(value) => Some(value)
    None => None
  }
}

///|
fn Runtime::set_type_metatable(
  self : Runtime,
  type_name : String,
  metatable : @types.Table?,
) -> Unit {
  match metatable {
    Some(value) => self.type_metatables.set(type_name, value)
    None => self.type_metatables.remove(type_name)
  }
}

///|
fn value_type_name(value : @types.Value) -> String {
  match value {
    @types.Value::Nil => "nil"
    @types.Value::Bool(_) => "boolean"
    @types.Value::Number(_) => "number"
    @types.Value::String(_) => "string"
    @types.Value::Table(table) => {
      match table.get_metatable() {
        Some(metatable) => {
          match metatable.get(@types.Value::String("__thread")) {
            @types.Value::Bool(true) => "thread"
            _ => "table"
          }
        }
        None => "table"
      }
    }
    @types.Value::Function(_) => "function"
    @types.Value::Userdata(_) => "userdata"
  }
}

///|
fn value_to_string(value : @types.Value) -> String {
  match value {
    @types.Value::Nil => "nil"
    @types.Value::Bool(true) => "true"
    @types.Value::Bool(false) => "false"
    @types.Value::Number(n) => n.to_string()
    @types.Value::String(text) => text
    @types.Value::Table(table) => "table:" + table.id().to_string()
    @types.Value::Function(func) => "function:" + func.id.to_string()
    @types.Value::Userdata(userdata) => "userdata:" + userdata.id().to_string()
  }
}

///|
fn format_runtime_message_at_level(
  runtime : Runtime,
  message : String,
  level : Int,
) -> String {
  match runtime.frame_for_level(level) {
    Some(frame) if frame.current_line > 0 => {
      "[string \"chunk\"]:" + frame.current_line.to_string() + ": " + message
    }
    _ => message
  }
}

///|
fn format_runtime_message(runtime : Runtime, message : String) -> String {
  format_runtime_message_at_level(runtime, message, 1)
}

///|
fn enrich_error(runtime : Runtime, err : VmError) -> VmError {
  match err {
    VmError::RuntimeError(text) => {
      if text.contains("[string \"") {
        VmError::RuntimeError(text)
      } else {
        VmError::RuntimeError(format_runtime_message(runtime, text))
      }
    }
    VmError::TypeError(text) => {
      if text.contains("[string \"") {
        VmError::TypeError(text)
      } else {
        VmError::TypeError(format_runtime_message(runtime, text))
      }
    }
    _ => err
  }
}

///|
fn error_value(_runtime : Runtime, err : VmError) -> @types.Value {
  match err {
    VmError::RuntimeValue(value) => value
    VmError::RuntimeError(text) => @types.Value::String(text)
    VmError::TypeError(text) => @types.Value::String(text)
    VmError::TailCall(_, _, _) => @types.Value::String("tail call")
    VmError::Yield(_) => @types.Value::String("yield")
  }
}

///|
fn install_builtins(runtime : Runtime) -> Unit {
  runtime.register_native("print", builtin_print) |> ignore
  runtime.register_native("assert", builtin_assert) |> ignore
  runtime.register_native("type", builtin_type) |> ignore
  runtime.register_native("tostring", builtin_tostring) |> ignore
  runtime.globals.set(@types.Value::String("_VERSION"), @types.Value::String("Lua 5.1"))
  runtime.register_native("load", builtin_load) |> ignore
  runtime.register_native("loadstring", builtin_loadstring) |> ignore
  runtime.register_native("loadfile", builtin_loadfile) |> ignore
  runtime.register_native("dofile", builtin_dofile) |> ignore
  runtime.register_native("collectgarbage", builtin_collectgarbage) |> ignore
  runtime.register_native("gcinfo", builtin_gcinfo) |> ignore
  runtime.register_native("require", builtin_require) |> ignore
  runtime.register_native("next", builtin_next) |> ignore
  runtime.register_native("pairs", builtin_pairs) |> ignore
  let ipairs_ref = runtime.register_native_value(builtin_ipairs_aux)
  runtime.register_native("ipairs", builtin_ipairs(ipairs_ref)) |> ignore
  runtime.register_native("select", builtin_select) |> ignore
  runtime.register_native("unpack", builtin_unpack) |> ignore
  runtime.register_native("tonumber", builtin_tonumber) |> ignore
  runtime.register_native("error", builtin_error) |> ignore
  runtime.register_native("pcall", builtin_pcall) |> ignore
  runtime.register_native("xpcall", builtin_xpcall) |> ignore
  runtime.register_native("getfenv", builtin_getfenv) |> ignore
  runtime.register_native("setfenv", builtin_setfenv) |> ignore
  runtime.register_native("module", builtin_module) |> ignore
  runtime.register_native("getmetatable", builtin_getmetatable) |> ignore
  runtime.register_native("setmetatable", builtin_setmetatable) |> ignore
  runtime.register_native("rawget", builtin_rawget) |> ignore
  runtime.register_native("rawset", builtin_rawset) |> ignore
  runtime.register_native("rawequal", builtin_rawequal) |> ignore
  runtime.register_native("newproxy", builtin_newproxy) |> ignore
  install_table_lib(runtime)
  install_string_lib(runtime)
  install_math_lib(runtime)
  install_os_lib(runtime)
  install_io_lib(runtime)
  install_debug_lib(runtime)
  install_package_lib(runtime)
  install_coroutine_lib(runtime)
}

///|
fn emit_stdout(runtime : Runtime, text : String, newline : Bool) -> Unit {
  match runtime.stdout_path {
    Some(_) => {
      let suffix = if newline { "\n" } else { "" }
      runtime.stdout_buffer = runtime.stdout_buffer + text + suffix
    }
    None => {
      if newline {
        if runtime.stdout_buffer != "" {
          println(runtime.stdout_buffer + text)
          runtime.stdout_buffer = ""
        } else {
          println(text)
        }
      } else {
        runtime.stdout_buffer = runtime.stdout_buffer + text
        if runtime.stdout_buffer.length() >= 1024 {
          println(runtime.stdout_buffer)
          runtime.stdout_buffer = ""
        }
      }
    }
  }
}

///|
fn flush_stdout_buffer(runtime : Runtime) -> Unit {
  match runtime.stdout_path {
    Some(_) => ()
    None => {
      if runtime.stdout_buffer != "" {
        println(runtime.stdout_buffer)
        runtime.stdout_buffer = ""
      }
    }
  }
}

///|
fn builtin_print(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    emit_stdout(runtime, "", true)
    return Ok([@types.Value::Nil])
  }
  let first : Result[String, VmError] =
    try? value_to_string_with_meta(runtime, args[0])
  let mut out = match first {
    Ok(text) => text
    Err(err) => return Err(err)
  }
  for i in 1..<args.length() {
    let part : Result[String, VmError] =
      try? value_to_string_with_meta(runtime, args[i])
    match part {
      Ok(text) => out = out + "\t" + text
      Err(err) => return Err(err)
    }
  }
  emit_stdout(runtime, out, true)
  Ok([@types.Value::Nil])
}

///|
fn builtin_assert(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 || !@types.Value::is_truthy(args[0]) {
    if args.length() > 1 {
      return Err(VmError::RuntimeValue(args[1]))
    }
    return Err(VmError::RuntimeError("assertion failed"))
  }
  Ok(args)
}

///|
fn builtin_type(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    Ok([@types.Value::String("nil")])
  } else {
    Ok([@types.Value::String(value_type_name(args[0]))])
  }
}

///|
fn builtin_tostring(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("value expected"))
  } else {
    let value : Result[@types.Value, VmError] =
      try? value_to_tostring_value(runtime, args[0])
    match value {
      Ok(value) => Ok([value])
      Err(err) => Err(err)
    }
  }
}

///|
fn require_table(value : @types.Value) -> Result[@types.Table, VmError] {
  match value {
    @types.Value::Table(table) => Ok(table)
    _ => Err(VmError::TypeError("expected table"))
  }
}

///|
fn require_number(value : @types.Value) -> Result[Double, VmError] {
  match value {
    @types.Value::Number(n) => Ok(n)
    @types.Value::String(text) => {
      match parse_lua_number(text) {
        Some(value) => Ok(value)
        None => Err(VmError::TypeError("expected number"))
      }
    }
    _ => Err(VmError::TypeError("expected number"))
  }
}

///|
fn require_string(value : @types.Value) -> Result[String, VmError] {
  match value {
    @types.Value::String(text) => Ok(text)
    _ => Err(VmError::TypeError("expected string"))
  }
}

///|
fn dump_marker_prefix() -> String {
  "LJDUMP:"
}

///|
fn is_newline_code(code : Int) -> Bool {
  code == 10 || code == 13
}

///|
fn strip_shebang(source : String) -> String {
  if !source.has_prefix("#") {
    return source
  }
  let len = source.length()
  let mut idx = 0
  while idx < len && !is_newline_code(source.code_unit_at(idx).to_int()) {
    idx = idx + 1
  }
  if idx >= len {
    return ""
  }
  let mut next = idx + 1
  if source.code_unit_at(idx).to_int() == 13 {
    if next < len && source.code_unit_at(next).to_int() == 10 {
      next = next + 1
    }
  }
  let view : Result[StringView, Error] = try? source[next:]
  match view {
    Ok(rest) => rest.to_string()
    Err(_) => ""
  }
}

///|
fn path_is_absolute(path : String) -> Bool {
  path.has_prefix("/")
}

///|
fn join_path(base : String, child : String) -> String {
  if base.has_suffix("/") {
    base + child
  } else {
    base + "/" + child
  }
}

///|
fn dir_for_path(path : String) -> String? {
  let mut idx = path.length()
  while idx > 0 {
    idx = idx - 1
    if path.code_unit_at(idx).to_int() == 47 {
      if idx == 0 {
        return Some("/")
      }
      let view : Result[StringView, Error] = try? path[:idx]
      return match view {
        Ok(text) => Some(text.to_string())
        Err(_) => None
      }
    }
  }
  None
}

///|
fn resolve_script_path(runtime : Runtime, path : String) -> String? {
  if path_is_absolute(path) {
    return None
  }
  match runtime.script_dir {
    Some(dir) => Some(join_path(dir, path))
    None => None
  }
}

///|
fn read_virtual_or_host(runtime : Runtime, path : String) -> Result[String, String] {
  match runtime.virtual_files.get(path) {
    Some(text) => Ok(text)
    None => {
      let content_result : Result[String, @host.HostError] =
        try? @host.read_file_string(path)
      match content_result {
        Ok(content) => Ok(content)
        Err(err) => {
          match resolve_script_path(runtime, path) {
            Some(resolved) => {
              let resolved_result : Result[String, @host.HostError] =
                try? @host.read_file_string(resolved)
              match resolved_result {
                Ok(content) => Ok(content)
                Err(_) => Err(err.to_string())
              }
            }
            None => Err(err.to_string())
          }
        }
      }
    }
  }
}

///|
fn parse_error_token(message : String) -> String? {
  let len = message.length()
  if len == 0 {
    return None
  }
  let mut end = len - 1
  while end >= 0 {
    if message.code_unit_at(end).to_int() == 39 {
      let mut start = end - 1
      while start >= 0 {
        if message.code_unit_at(start).to_int() == 39 {
          let view : Result[StringView, Error] = try? message[(start + 1):end]
          return match view {
            Ok(text) => Some(text.to_string())
            Err(_) => None
          }
        }
        start = start - 1
      }
      return None
    }
    end = end - 1
  }
  None
}

///|
fn string_ends_with(source : String, suffix : String) -> Bool {
  let source_len = source.length()
  let suffix_len = suffix.length()
  if suffix_len == 0 || source_len < suffix_len {
    return false
  }
  let start = source_len - suffix_len
  let view : Result[StringView, Error] = try? source[start:source_len]
  match view {
    Ok(text) => text.to_string() == suffix
    Err(_) => false
  }
}

///|
fn builtin_load(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("load expects a string or reader"))
  }
  let mut chunkname : String? = None
  if args.length() > 1 {
    match args[1] {
      @types.Value::String(name) => chunkname = Some(name)
      @types.Value::Nil => ()
      _ => return Err(VmError::RuntimeError("load chunkname must be a string"))
    }
  }
  match args[0] {
    @types.Value::String(text) => {
      let load_args : Array[@types.Value] = [@types.Value::String(text)]
      match chunkname {
        Some(name) => load_args.push(@types.Value::String(name))
        None => ()
      }
      builtin_loadstring(runtime, load_args)
    }
    @types.Value::Function(_) => {
      let mut source = ""
      let mut reads = 0
      let reader = args[0]
      while true {
        let results : Result[Array[@types.Value], VmError] =
          try? call_function(runtime, reader, [])
        match results {
          Ok(values) => {
            if values.length() == 0 {
              break
            }
            match values[0] {
              @types.Value::Nil => break
              @types.Value::String(text) => {
                if text.length() == 0 {
                  if source.length() == 0 {
                    continue
                  }
                  break
                }
                source = source + text
                reads = reads + 1
                if reads <= 2 {
                  let compiled : Result[@bytecode.Chunk, @bytecode.CompileError] =
                    try? @bytecode.compile(source)
                  match compiled {
                    Ok(_) => ()
                    Err(err) => {
                      let msg = match err {
                        @bytecode.CompileError::Parse(text) => text
                        @bytecode.CompileError::InvalidBreak(text) => text
                      }
                      if msg.contains("<eof>") {
                        ()
                      } else {
                        let token = parse_error_token(msg)
                        let at_end = match token {
                          Some(value) => string_ends_with(source, value)
                          None => false
                        }
                        if !at_end {
                          return Ok([@types.Value::Nil, @types.Value::String(msg)])
                        }
                      }
                    }
                  }
                }
              }
              _ =>
                return Err(VmError::RuntimeError("load reader must return a string"))
            }
          }
          Err(err) => {
            match err {
              VmError::Yield(_) => return Err(err)
              _ => return Ok([@types.Value::Nil, error_value(runtime, err)])
            }
          }
        }
      }
      let load_args : Array[@types.Value] = [@types.Value::String(source)]
      let resolved = match chunkname {
        Some(name) => name
        None => "=(load)"
      }
      load_args.push(@types.Value::String(resolved))
      builtin_loadstring(runtime, load_args)
    }
    _ => Err(VmError::RuntimeError("load expects a string or reader"))
  }
}

///|
fn builtin_loadstring(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("loadstring expects a string"))
  }
  let source = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let mut chunkname : String? = None
  if args.length() > 1 {
    match args[1] {
      @types.Value::String(name) => chunkname = Some(name)
      @types.Value::Nil => ()
      _ => return Err(VmError::RuntimeError("loadstring chunkname must be a string"))
    }
  }
  let marker = dump_marker_prefix()
  if source.has_prefix(marker[:]) {
    let rest_view : Result[StringView, Error] = try? source[marker.length():]
    match rest_view {
      Ok(rest) => {
        if rest.has_prefix("S:") {
          let rest_view2 : Result[StringView, Error] = try? rest[2:]
          match rest_view2 {
            Ok(rest2) => {
              let mut idx = 0
              let len2 = rest2.length()
              while idx < len2 {
                let code = rest2.code_unit_at(idx).to_int()
                if code < 48 || code > 57 {
                  break
                }
                idx = idx + 1
              }
              if idx == 0 || idx >= len2 || rest2.code_unit_at(idx).to_int() != 58 {
                return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
              }
              let len_view : Result[StringView, Error] = try? rest2[0:idx]
              let len_text = match len_view {
                Ok(text) => text.to_string()
                Err(_) => ""
              }
              match parse_decimal_int(len_text) {
                Some(size) => {
                  let start = idx + 1
                  let end = start + size
                  if end > len2 {
                    return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                  }
                  let src_view : Result[StringView, Error] = try? rest2[start:end]
                  match src_view {
                    Ok(src_text) => {
                  let src = src_text.to_string()
                  let mut debug_source : String? = None
                  if end < len2 {
                    let tail_view : Result[StringView, Error] = try? rest2[end:len2]
                    match tail_view {
                      Ok(tail) => {
                        if !tail.has_prefix("N:") {
                          return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                        }
                        let tail_view2 : Result[StringView, Error] = try? tail[2:]
                        match tail_view2 {
                          Ok(tail2) => {
                            let mut j = 0
                            let tail_len = tail2.length()
                            while j < tail_len {
                              let code = tail2.code_unit_at(j).to_int()
                              if code < 48 || code > 57 {
                                break
                              }
                              j = j + 1
                            }
                            if j == 0 || j >= tail_len || tail2.code_unit_at(j).to_int() != 58 {
                              return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                            }
                            let len_view : Result[StringView, Error] = try? tail2[0:j]
                            let len_text = match len_view {
                              Ok(text) => text.to_string()
                              Err(_) => ""
                            }
                            match parse_decimal_int(len_text) {
                              Some(name_len) => {
                                let name_start = j + 1
                                let name_end = name_start + name_len
                                if name_end > tail_len {
                                  return Ok([
                                    @types.Value::Nil,
                                    @types.Value::String("invalid dump"),
                                  ])
                                }
                                let name_view : Result[StringView, Error] =
                                  try? tail2[name_start:name_end]
                                match name_view {
                                  Ok(name_text) => {
                                    if name_end != tail_len {
                                      return Ok([
                                        @types.Value::Nil,
                                        @types.Value::String("invalid dump"),
                                      ])
                                    }
                                    debug_source = Some(name_text.to_string())
                                  }
                                  Err(_) =>
                                    return Ok([
                                      @types.Value::Nil,
                                      @types.Value::String("invalid dump"),
                                    ])
                                }
                              }
                              None =>
                                return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                            }
                          }
                          Err(_) => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                        }
                      }
                      Err(_) => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                    }
                  }
                  let compiled : Result[@bytecode.Chunk, @bytecode.CompileError] =
                    try? @bytecode.compile(src)
                      match compiled {
                        Ok(chunk) => {
                          let func_ref = runtime.register_lua(chunk)
                          runtime.function_sources.set(func_ref.id, src)
                          let resolved_debug_source = match debug_source {
                            Some(name) => name
                            None =>
                              match chunkname {
                                Some(name) => name
                                None => src
                              }
                          }
                          runtime.set_function_debug_source(func_ref, resolved_debug_source)
                          return Ok([@types.Value::Function(func_ref)])
                        }
                        Err(err) => {
                          let msg = match err {
                            @bytecode.CompileError::Parse(text) => text
                            @bytecode.CompileError::InvalidBreak(text) => text
                          }
                          return Ok([@types.Value::Nil, @types.Value::String(msg)])
                        }
                      }
                    }
                    Err(_) => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
                  }
                }
                None => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
              }
            }
            Err(_) => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
          }
        }
        match parse_decimal_int(rest.to_string()) {
          Some(id) => {
            let func_ref = @types.FunctionRef::new(id)
            match runtime.get_function(func_ref) {
              Some(FunctionKind::Lua(func)) => {
                let upvalues : Array[@types.Value] = []
                let count = func.chunk.upvalues.length()
                for _ in 0..<count {
                  let box = @types.Table::new()
                  box.set(@types.Value::Number(1.0), @types.Value::Nil)
                  upvalues.push(@types.Value::Table(box))
                }
                let new_ref =
                  runtime.register_lua_with_env_and_upvalues(
                    func.chunk,
                    runtime.thread_env,
                    upvalues,
                  )
                runtime.set_function_debug_source(
                  new_ref,
                  resolve_function_source(runtime, func_ref),
                )
                return Ok([@types.Value::Function(new_ref)])
              }
              _ => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
            }
          }
          None => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
        }
      }
      Err(_) => return Ok([@types.Value::Nil, @types.Value::String("invalid dump")])
    }
  }
  let compiled : Result[@bytecode.Chunk, @bytecode.CompileError] =
    try? @bytecode.compile(source)
  match compiled {
    Ok(chunk) => {
      let func_ref = runtime.register_lua(chunk)
      runtime.function_sources.set(func_ref.id, source)
      let debug_source = match chunkname {
        Some(name) => name
        None => source
      }
      runtime.set_function_debug_source(func_ref, debug_source)
      Ok([@types.Value::Function(func_ref)])
    }
    Err(err) => {
      let msg = match err {
        @bytecode.CompileError::Parse(text) => text
        @bytecode.CompileError::InvalidBreak(text) => text
      }
      Ok([@types.Value::Nil, @types.Value::String(msg)])
    }
  }
}

///|
fn builtin_loadfile(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("loadfile expects a path"))
  }
  let path = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  match read_virtual_or_host(runtime, path) {
    Ok(content) => {
      let stripped = strip_shebang(content)
      builtin_loadstring(
        runtime,
        [@types.Value::String(stripped), @types.Value::String("@" + path)],
      )
    }
    Err(err) => Ok([@types.Value::Nil, @types.Value::String(err)])
  }
}

///|
fn builtin_dofile(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let load_result = builtin_loadfile(runtime, args)
  match load_result {
    Ok(values) => {
      if values.length() == 0 {
        return Ok([])
      }
      match values[0] {
        @types.Value::Function(func_ref) => {
          let results : Result[Array[@types.Value], VmError] =
            try? call_function(runtime, @types.Value::Function(func_ref), [])
          match results {
            Ok(values) => Ok(values)
            Err(err) => Err(err)
          }
        }
        _ => Err(VmError::RuntimeError("dofile failed"))
      }
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_collectgarbage(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let option = if args.length() > 0 {
    match require_string(args[0]) {
      Ok(text) => Some(text)
      Err(err) => return Err(err)
    }
  } else {
    None
  }
  match option {
    None => {
      let outcome = gc_collect(runtime, true)
      match outcome {
        Ok(_) => {
          runtime.gc_paused = false
          Ok([@types.Value::Number(runtime.gc_bytes.to_double())])
        }
        Err(err) => Err(err)
      }
    }
    Some(text) => {
      match text {
        "collect" => {
          let outcome = gc_collect(runtime, true)
          match outcome {
            Ok(_) => {
              runtime.gc_paused = false
              Ok([@types.Value::Number(runtime.gc_bytes.to_double())])
            }
            Err(err) => Err(err)
          }
        }
        "stop" => {
          runtime.gc_paused = true
          Ok([@types.Value::Bool(true)])
        }
        "restart" => {
          runtime.gc_paused = false
          let _ = gc_collect(runtime, false)
          Ok([@types.Value::Bool(true)])
        }
        "count" => {
          gc_update_allocations(runtime)
          Ok([@types.Value::Number(runtime.gc_bytes.to_double())])
        }
        "step" => {
          let step = if args.length() > 1 {
            match require_number(args[1]) {
              Ok(value) => value.to_int()
              Err(err) => return Err(err)
            }
          } else {
            0
          }
          let done : Result[Bool, VmError] =
            gc_step(runtime, step, true, true)
          match done {
            Ok(value) => Ok([@types.Value::Bool(value)])
            Err(err) => Err(err)
          }
        }
        "setpause" => {
          let next = if args.length() > 1 {
            match require_number(args[1]) {
              Ok(value) => value.to_int()
              Err(err) => return Err(err)
            }
          } else {
            runtime.gc_pause
          }
          let prev = runtime.gc_pause
          runtime.gc_pause = next
          Ok([@types.Value::Number(prev.to_double())])
        }
        "setstepmul" => {
          let next = if args.length() > 1 {
            match require_number(args[1]) {
              Ok(value) => value.to_int()
              Err(err) => return Err(err)
            }
          } else {
            runtime.gc_stepmul
          }
          let prev = runtime.gc_stepmul
          runtime.gc_stepmul = next
          Ok([@types.Value::Number(prev.to_double())])
        }
        _ => Err(VmError::RuntimeError("invalid option"))
      }
    }
  }
}

///|
fn builtin_gcinfo(
  runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  gc_update_allocations(runtime)
  Ok([@types.Value::Number(runtime.gc_bytes.to_double())])
}

///|
fn gc_update_allocations(runtime : Runtime) -> Unit {
  let delta = @types.gc_take_allocations()
  if delta > 0 {
    runtime.gc_bytes = runtime.gc_bytes + delta
  }
}

///|
///|
fn Runtime::gc_tick(self : Runtime) -> Unit {
  self.gc_instr_counter = self.gc_instr_counter + 1
  if self.gc_instr_counter < 10000 {
    return
  }
  self.gc_instr_counter = 0
  if self.gc_paused {
    return
  }
  gc_update_allocations(self)
  let outcome = gc_collect_internal(self, false, false)
  match outcome {
    Ok(_) => ()
    Err(_) => ()
  }
}

///|
fn gc_step(
  runtime : Runtime,
  step : Int,
  raise_errors : Bool,
  run_finalizers : Bool,
) -> Result[Bool, VmError] {
  gc_update_allocations(runtime)
  if runtime.gc_debt <= 0 {
    runtime.gc_debt = if runtime.gc_bytes > 0 { runtime.gc_bytes } else { 1 }
  }
  let work = if step > 0 { step } else { 1 }
  runtime.gc_debt = runtime.gc_debt - work
  if runtime.gc_debt <= 0 {
    let outcome : Result[Unit, VmError] =
      gc_collect_internal(runtime, raise_errors, run_finalizers)
    match outcome {
      Ok(_) => {
        runtime.gc_debt = 0
        return Ok(true)
      }
      Err(err) => return Err(err)
    }
  }
  Ok(false)
}

///|
fn is_collectable(value : @types.Value) -> Bool {
  match value {
    @types.Value::Table(_)
    | @types.Value::Userdata(_)
    | @types.Value::Function(_) => true
    _ => false
  }
}

///|
fn is_marked_value(
  value : @types.Value,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
) -> Bool {
  match value {
    @types.Value::Table(table) =>
      marked_tables.get(table.id()) is Some(_)
    @types.Value::Userdata(userdata) =>
      marked_userdatas.get(userdata.id()) is Some(_)
    @types.Value::Function(func) =>
      marked_functions.get(func.id) is Some(_)
    _ => true
  }
}

///|
fn mark_id(map : Map[Int, Bool], id : Int) -> Bool {
  match map.get(id) {
    Some(_) => false
    None => {
      map.set(id, true)
      true
    }
  }
}

///|
fn gc_mark_value(
  value : @types.Value,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
  stack : Array[@types.Value],
) -> Unit {
  match value {
    @types.Value::Table(table) => {
      if mark_id(marked_tables, table.id()) {
        stack.push(value)
      }
    }
    @types.Value::Userdata(userdata) => {
      if mark_id(marked_userdatas, userdata.id()) {
        stack.push(value)
      }
    }
    @types.Value::Function(func_ref) => {
      if mark_id(marked_functions, func_ref.id) {
        stack.push(value)
      }
    }
    _ => ()
  }
}

///|
fn table_weak_mode(table : @types.Table) -> (Bool, Bool) {
  match table.get_metatable() {
    Some(metatable) => {
      match metatable.get(@types.Value::String("__mode")) {
        @types.Value::String(text) => (text.contains("k"), text.contains("v"))
        _ => (false, false)
      }
    }
    None => (false, false)
  }
}

///|
fn gc_mark_table(
  table : @types.Table,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
  stack : Array[@types.Value],
) -> Unit {
  match table.get_metatable() {
    Some(metatable) =>
      gc_mark_value(
        @types.Value::Table(metatable),
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    None => ()
  }
  let (weak_keys, weak_values) = table_weak_mode(table)
  if weak_keys && weak_values {
    return
  }
  let pairs = table.all_pairs()
  for pair in pairs {
    let (key, value) = pair
    if !weak_keys {
      gc_mark_value(
        key,
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
    if !weak_values {
      gc_mark_value(
        value,
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
  }
}

///|
fn gc_mark_userdata(
  userdata : @types.Userdata,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
  stack : Array[@types.Value],
) -> Unit {
  match userdata.get_metatable() {
    Some(metatable) =>
      gc_mark_value(
        @types.Value::Table(metatable),
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    None => ()
  }
}

///|
fn gc_mark_function(
  runtime : Runtime,
  func_ref : @types.FunctionRef,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
  stack : Array[@types.Value],
) -> Unit {
  match Runtime::get_function(runtime, func_ref) {
    Some(FunctionKind::Lua(func)) => {
      gc_mark_value(
        @types.Value::Table(func.env),
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
      for upvalue in func.upvalues {
        gc_mark_value(
          upvalue,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      }
    }
    _ => ()
  }
}

///|
fn gc_mark_roots(
  runtime : Runtime,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
  stack : Array[@types.Value],
) -> Unit {
  gc_mark_value(
    @types.Value::Table(runtime.globals),
    marked_tables,
    marked_userdatas,
    marked_functions,
    stack,
  )
  gc_mark_value(
    @types.Value::Table(runtime.thread_env),
    marked_tables,
    marked_userdatas,
    marked_functions,
    stack,
  )
  match runtime.current_coroutine {
    Some(table) =>
      gc_mark_value(
        @types.Value::Table(table),
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    None => ()
  }
  for env in runtime.env_stack {
    gc_mark_value(
      @types.Value::Table(env),
      marked_tables,
      marked_userdatas,
      marked_functions,
      stack,
    )
  }
  for func_ref in runtime.func_stack {
    gc_mark_value(
      @types.Value::Function(func_ref),
      marked_tables,
      marked_userdatas,
      marked_functions,
      stack,
    )
  }
  gc_mark_value(
    runtime.io_input_handle,
    marked_tables,
    marked_userdatas,
    marked_functions,
    stack,
  )
  gc_mark_value(
    runtime.io_output_handle,
    marked_tables,
    marked_userdatas,
    marked_functions,
    stack,
  )
  gc_mark_value(
    runtime.io_error_handle,
    marked_tables,
    marked_userdatas,
    marked_functions,
    stack,
  )
  for _, table in runtime.type_metatables {
    gc_mark_value(
      @types.Value::Table(table),
      marked_tables,
      marked_userdatas,
      marked_functions,
      stack,
    )
  }
  for frame in runtime.gc_frames {
    for value in frame.regs {
      gc_mark_value(
        value,
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
    for value in frame.varargs {
      gc_mark_value(
        value,
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
    for value in frame.upvalues {
      gc_mark_value(
        value,
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
  }
}

///|
fn gc_sweep_weak_table(
  table : @types.Table,
  weak_keys : Bool,
  weak_values : Bool,
  marked_tables : Map[Int, Bool],
  marked_userdatas : Map[Int, Bool],
  marked_functions : Map[Int, Bool],
  pending_finalizers : Map[Int, Bool],
) -> Unit {
  let pairs = table.all_pairs()
  for pair in pairs {
    let (key, value) = pair
    let mut remove = false
    if weak_keys && is_collectable(key) {
      match key {
        @types.Value::Userdata(userdata) => {
          if pending_finalizers.get(userdata.id()) is None {
            if !is_marked_value(
              key,
              marked_tables,
              marked_userdatas,
              marked_functions,
            ) {
              remove = true
            }
          }
        }
        _ => {
          if !is_marked_value(
            key,
            marked_tables,
            marked_userdatas,
            marked_functions,
          ) {
            remove = true
          }
        }
      }
    }
    if weak_values && is_collectable(value) {
      if !is_marked_value(value, marked_tables, marked_userdatas, marked_functions) {
        remove = true
      }
    }
    if remove {
      table.set(key, @types.Value::Nil)
    }
  }
}

///|
fn map_count(map : Map[Int, Bool]) -> Int {
  let mut count = 0
  for _, _ in map {
    count = count + 1
  }
  count
}

///|
fn run_userdata_finalizer(
  runtime : Runtime,
  userdata : @types.Userdata,
  raise_errors : Bool,
) -> Result[Unit, VmError] {
  let meta_value = get_metamethod(
    runtime,
    @types.Value::Userdata(userdata),
    "__gc",
  )
  match meta_value {
    Some(@types.Value::Function(func_ref)) => {
      let results : Result[Array[@types.Value], VmError] =
        try? call_function(runtime, @types.Value::Function(func_ref), [@types.Value::Userdata(userdata)])
      match results {
        Ok(_) => Ok(())
        Err(err) => if raise_errors { Err(err) } else { Ok(()) }
      }
    }
    _ => Ok(())
  }
}

///|
fn gc_collect(runtime : Runtime, raise_errors : Bool) -> Result[Unit, VmError] {
  gc_collect_internal(runtime, raise_errors, true)
}

///|
fn gc_collect_internal(
  runtime : Runtime,
  raise_errors : Bool,
  run_finalizers : Bool,
) -> Result[Unit, VmError] {
  gc_update_allocations(runtime)
  let marked_tables : Map[Int, Bool] = Map::new()
  let marked_userdatas : Map[Int, Bool] = Map::new()
  let marked_functions : Map[Int, Bool] = Map::new()
  let stack : Array[@types.Value] = []
  gc_mark_roots(
    runtime,
    marked_tables,
    marked_userdatas,
    marked_functions,
    stack,
  )
  while stack.length() > 0 {
    let idx = stack.length() - 1
    let value = stack[idx]
    stack.pop() |> ignore
    match value {
      @types.Value::Table(table) =>
        gc_mark_table(
          table,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      @types.Value::Userdata(userdata) =>
        gc_mark_userdata(
          userdata,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      @types.Value::Function(func_ref) =>
        gc_mark_function(
          runtime,
          func_ref,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      _ => ()
    }
  }

  for co_id, state in runtime.coroutines {
    if marked_tables.get(co_id) is None {
      continue
    }
    gc_mark_value(
      @types.Value::Table(state.thread_env),
      marked_tables,
      marked_userdatas,
      marked_functions,
      stack,
    )
    for env in state.env_stack {
      gc_mark_value(
        @types.Value::Table(env),
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
    for func_ref in state.func_stack {
      gc_mark_value(
        @types.Value::Function(func_ref),
        marked_tables,
        marked_userdatas,
        marked_functions,
        stack,
      )
    }
    for frame in state.frames {
      for value in frame.state.regs {
        gc_mark_value(
          value,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      }
      for value in frame.state.varargs {
        gc_mark_value(
          value,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      }
      for value in frame.state.upvalues {
        gc_mark_value(
          value,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      }
    }
  }

  while stack.length() > 0 {
    let idx = stack.length() - 1
    let value = stack[idx]
    stack.pop() |> ignore
    match value {
      @types.Value::Table(table) =>
        gc_mark_table(
          table,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      @types.Value::Userdata(userdata) =>
        gc_mark_userdata(
          userdata,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      @types.Value::Function(func_ref) =>
        gc_mark_function(
          runtime,
          func_ref,
          marked_tables,
          marked_userdatas,
          marked_functions,
          stack,
        )
      _ => ()
    }
  }

  let finalizable : Array[@types.Userdata] = []
  let pending_finalizers : Map[Int, Bool] = Map::new()
  for userdata in @types.gc_all_userdatas() {
    if marked_userdatas.get(userdata.id()) is Some(_) {
      continue
    }
    if runtime.gc_finalized.get(userdata.id()) is Some(_) {
      continue
    }
    let meta_value = get_metamethod(
      runtime,
      @types.Value::Userdata(userdata),
      "__gc",
    )
    match meta_value {
      Some(@types.Value::Function(_)) => {
        finalizable.push(userdata)
        pending_finalizers.set(userdata.id(), true)
      }
      _ => ()
    }
  }

  for table in @types.gc_all_tables() {
    let (weak_keys, weak_values) = table_weak_mode(table)
    if weak_keys || weak_values {
      gc_sweep_weak_table(
        table,
        weak_keys,
        weak_values,
        marked_tables,
        marked_userdatas,
        marked_functions,
        pending_finalizers,
      )
    }
  }

  if run_finalizers {
    let mut finalize_idx = finalizable.length()
    while finalize_idx > 0 {
      finalize_idx = finalize_idx - 1
      let userdata = finalizable[finalize_idx]
      let outcome = run_userdata_finalizer(runtime, userdata, raise_errors)
      runtime.gc_finalized.set(userdata.id(), true)
      marked_userdatas.set(userdata.id(), true)
      match outcome {
        Ok(_) => ()
        Err(err) => return Err(err)
      }
    }
  } else {
    for userdata in finalizable {
      marked_userdatas.set(userdata.id(), true)
    }
  }
  let live_count =
    map_count(marked_tables) +
    map_count(marked_userdatas) +
    map_count(marked_functions)
  runtime.gc_bytes = live_count
  let pause = if runtime.gc_pause > 0 { runtime.gc_pause } else { 100 }
  runtime.gc_threshold = (live_count * pause) / 100
  if runtime.gc_threshold <= 0 {
    runtime.gc_threshold = 1
  }
  Ok(())
}

///|
fn get_package_table(runtime : Runtime) -> @types.Table? {
  match runtime.registry.get(@types.Value::String("_PACKAGE")) {
    @types.Value::Table(table) => Some(table)
    _ => {
      match runtime.globals.get(@types.Value::String("package")) {
        @types.Value::Table(table) => Some(table)
        _ => None
      }
    }
  }
}

///|
fn builtin_require(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("require expects a module name"))
  }
  let name = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let package_table = match get_package_table(runtime) {
    Some(table) => table
    None => return Err(VmError::RuntimeError("package not initialized"))
  }
  let loaded = match package_table.get(@types.Value::String("loaded")) {
    @types.Value::Table(table) => table
    _ => return Err(VmError::RuntimeError("package.loaded missing"))
  }
  let cached = loaded.get(@types.Value::String(name))
  match cached {
    @types.Value::Bool(false) => ()
    @types.Value::Nil => ()
    _ => return Ok([cached])
  }
  let preload = match package_table.get(@types.Value::String("preload")) {
    @types.Value::Table(table) => table
    _ => @types.Table::new()
  }
  let loader = preload.get(@types.Value::String(name))
  match loader {
    @types.Value::Function(func_ref) => {
      loaded.set(@types.Value::String(name), @types.Value::Bool(true))
      let results : Result[Array[@types.Value], VmError] =
        try? call_function(
          runtime,
          @types.Value::Function(func_ref),
          [@types.Value::String(name)],
        )
      match results {
        Ok(values) => {
          let value = if values.length() == 0 || values[0] is @types.Value::Nil {
            let cached = loaded.get(@types.Value::String(name))
            if cached is @types.Value::Nil {
              @types.Value::Bool(true)
            } else {
              cached
            }
          } else {
            values[0]
          }
          loaded.set(@types.Value::String(name), value)
          return Ok([value])
        }
        Err(err) => return Err(err)
      }
    }
    _ => ()
  }
  let module_path = name.replace_all(old=".", new="/")
  let path_value = package_table.get(@types.Value::String("path"))
  let path = match path_value {
    @types.Value::String(text) => text
    _ => ""
  }
  let cpath_value = package_table.get(@types.Value::String("cpath"))
  let cpath = match cpath_value {
    @types.Value::String(text) => text
    _ => ""
  }
  let errors : Array[String] = []
  for template in path.split(";") {
    let pattern = template.to_string()
    if pattern.length() == 0 {
      continue
    }
    let filename = pattern.replace_all(old="?", new=module_path)
    let mut content_opt : String? = None
    match runtime.virtual_files.get(filename) {
      Some(text) => content_opt = Some(text)
      None => {
        let content_result : Result[String, @host.HostError] =
          try? @host.read_file_string(filename)
        match content_result {
          Ok(content) => content_opt = Some(content)
          Err(_) => errors.push(filename)
        }
      }
    }
    match content_opt {
      Some(content) => {
        let load_result = builtin_loadstring(runtime, [@types.Value::String(content)])
        match load_result {
          Ok(values) => {
            match values {
              [@types.Value::Function(func_ref), ..] => {
                loaded.set(@types.Value::String(name), @types.Value::Bool(true))
                let results : Result[Array[@types.Value], VmError] =
                  try? call_function(
                    runtime,
                    @types.Value::Function(func_ref),
                    [@types.Value::String(name)],
                  )
                match results {
                  Ok(values) => {
                    let value = if values.length() == 0 || values[0] is @types.Value::Nil {
                      let cached = loaded.get(@types.Value::String(name))
                      if cached is @types.Value::Nil {
                        @types.Value::Bool(true)
                      } else {
                        cached
                      }
                    } else {
                      values[0]
                    }
                    loaded.set(@types.Value::String(name), value)
                    return Ok([value])
                  }
                  Err(err) => return Err(err)
                }
              }
              _ => return Ok(values)
            }
          }
          Err(err) => return Err(err)
        }
      }
      None => ()
    }
  }
  for template in cpath.split(";") {
    let pattern = template.to_string()
    if pattern.length() == 0 {
      continue
    }
    let filename = pattern.replace_all(old="?", new=module_path)
    errors.push(filename)
  }
  let mut message = "module '" + name + "' not found:"
  for entry in errors {
    message = message + "\n" + entry
  }
  Err(VmError::RuntimeError(message))
}

///|
fn builtin_next(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("next expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let key = if args.length() > 1 { args[1] } else { @types.Value::Nil }
  match table.next_pair(key) {
    Some((next_key, value)) => Ok([next_key, value])
    None => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_pairs(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("pairs expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let next_value = runtime.globals.get(@types.Value::String("next"))
  Ok([next_value, @types.Value::Table(table), @types.Value::Nil])
}

///|
fn builtin_ipairs_aux(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Ok([@types.Value::Nil])
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let index = match require_number(args[1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let next_idx = index + 1
  let value = table.get(@types.Value::Number(next_idx.to_double()))
  if value is @types.Value::Nil {
    Ok([@types.Value::Nil])
  } else {
    Ok([@types.Value::Number(next_idx.to_double()), value])
  }
}

///|
fn builtin_ipairs(ipairs_ref : @types.FunctionRef) -> NativeFn {
  fn (_runtime : Runtime, args : Array[@types.Value]) -> Result[Array[@types.Value], VmError] {
    if args.length() == 0 {
      return Err(VmError::RuntimeError("ipairs expects a table"))
    }
    let table = match require_table(args[0]) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
    Ok([
      @types.Value::Function(ipairs_ref),
      @types.Value::Table(table),
      @types.Value::Number(0.0),
    ])
  }
}

///|
fn builtin_select(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("select expects an index"))
  }
  match args[0] {
    @types.Value::String(text) if text == "#" => {
      let count = args.length() - 1
      Ok([@types.Value::Number(count.to_double())])
    }
    @types.Value::Number(n) => {
      let total = args.length() - 1
      let mut idx = n.to_int()
      if idx == 0 {
        return Err(VmError::RuntimeError("select index out of range"))
      }
      if idx < 0 {
        idx = total + idx + 1
      }
      if idx < 1 || idx > total {
        return Ok([])
      }
      let results : Array[@types.Value] = []
      for i in idx..=total {
        results.push(args[i])
      }
      Ok(results)
    }
    _ => Err(VmError::RuntimeError("select expects number or '#'"))
  }
}

///|
fn builtin_unpack(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("unpack expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let start = if args.length() > 1 {
    match args[1] {
      @types.Value::Nil => 1
      _ => {
        match require_number(args[1]) {
          Ok(value) => value.to_int()
          Err(err) => return Err(err)
        }
      }
    }
  } else {
    1
  }
  let end_idx = if args.length() > 2 {
    match args[2] {
      @types.Value::Nil => table.len()
      _ => {
        match require_number(args[2]) {
          Ok(value) => value.to_int()
          Err(err) => return Err(err)
        }
      }
    }
  } else {
    table.len()
  }
  let results : Array[@types.Value] = []
  if end_idx < start {
    return Ok(results)
  }
  for i in start..=end_idx {
    results.push(table.get(@types.Value::Number(i.to_double())))
  }
  Ok(results)
}

///|
fn builtin_tonumber(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("value expected"))
  }
  match args[0] {
    @types.Value::Number(n) => Ok([@types.Value::Number(n)])
    @types.Value::String(text) => {
      if args.length() > 1 {
        let base = match require_number(args[1]) {
          Ok(value) => value.to_int()
          Err(err) => return Err(err)
        }
        if base < 2 || base > 36 {
          return Err(VmError::RuntimeError("base out of range"))
        }
        match parse_lua_int_base(text, base) {
          Some(value) => Ok([@types.Value::Number(value)])
          None => Ok([@types.Value::Nil])
        }
      } else {
        match parse_lua_number(text) {
          Some(value) => Ok([@types.Value::Number(value)])
          None => Ok([@types.Value::Nil])
        }
      }
    }
    _ => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_error(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeValue(@types.Value::Nil))
  }
  let value = args[0]
  let mut level = 1
  if args.length() > 1 {
    match args[1] {
      @types.Value::Number(n) => level = n.to_int()
      _ => ()
    }
  }
  if level <= 0 {
    return Err(VmError::RuntimeValue(value))
  }
  match value {
    @types.Value::String(text) =>
      Err(VmError::RuntimeError(format_runtime_message_at_level(
        runtime,
        text,
        level + 1,
      )))
    _ => Err(VmError::RuntimeValue(value))
  }
}

///|
fn builtin_pcall(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::Bool(false), @types.Value::String("pcall expects a function")])
  }
  runtime.clear_error_stack()
  let func_value = args[0]
  let call_args : Array[@types.Value] = []
  if args.length() > 1 {
    for i in 1..<args.length() {
      call_args.push(args[i])
    }
  }
  let outcome : Result[Array[@types.Value], VmError] =
    try? call_function(runtime, func_value, call_args)
  match outcome {
    Ok(values) => {
      let results : Array[@types.Value] = [@types.Value::Bool(true)]
      for value in values {
        results.push(value)
      }
      Ok(results)
    }
    Err(err) => {
      match err {
        VmError::Yield(_) => Err(err)
        _ => {
          let results = [@types.Value::Bool(false), error_value(runtime, err)]
          runtime.clear_error_stack()
          Ok(results)
        }
      }
    }
  }
}

///|
fn builtin_xpcall(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("xpcall expects function and handler"))
  }
  runtime.clear_error_stack()
  let func_value = args[0]
  let handler = args[1]
  let call_args : Array[@types.Value] = []
  if args.length() > 2 {
    for i in 2..<args.length() {
      call_args.push(args[i])
    }
  }
  let outcome : Result[Array[@types.Value], VmError] =
    try? call_function(runtime, func_value, call_args)
  match outcome {
    Ok(values) => {
      let results : Array[@types.Value] = [@types.Value::Bool(true)]
      for value in values {
        results.push(value)
      }
      Ok(results)
    }
    Err(err) => {
      match err {
        VmError::Yield(_) => return Err(err)
        _ => ()
      }
      let handler_args : Array[@types.Value] = [error_value(runtime, err)]
      let handled : Result[Array[@types.Value], VmError] =
        try? call_function(runtime, handler, handler_args)
      match handled {
        Ok(values) => {
          let results : Array[@types.Value] = [@types.Value::Bool(false)]
          for value in values {
            results.push(value)
          }
          runtime.clear_error_stack()
          Ok(results)
        }
        Err(handler_err) => {
          match handler_err {
            VmError::Yield(_) => Err(handler_err)
            _ => {
              runtime.clear_error_stack()
              Ok([
                @types.Value::Bool(false),
                @types.Value::String("error in error handling"),
              ])
            }
          }
        }
      }
    }
  }
}

///|
fn builtin_coroutine_yield(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  match runtime.current_coroutine {
    Some(_) => Err(VmError::Yield(args))
    None => Ok(args)
  }
}

///|
fn builtin_thread_tostring(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::String("thread")])
  }
  match args[0] {
    @types.Value::Table(table) =>
      Ok([@types.Value::String("thread:" + table.id().to_string())])
    _ => Ok([@types.Value::String("thread")])
  }
}

///|
fn ensure_coroutine_metatable(runtime : Runtime) -> @types.Table {
  match runtime.coroutine_metatable {
    Some(table) => table
    None => {
      let table = @types.Table::new()
      let tostring_ref = runtime.register_native_value(builtin_thread_tostring)
      table.set(@types.Value::String("__thread"), @types.Value::Bool(true))
      table.set(@types.Value::String("__tostring"), @types.Value::Function(tostring_ref))
      runtime.coroutine_metatable = Some(table)
      table
    }
  }
}

///|
fn get_coroutine_state(
  runtime : Runtime,
  value : @types.Value,
) -> Result[(@types.Table, CoroutineState), VmError] {
  match value {
    @types.Value::Table(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(state) => Ok((table, state))
        None => Err(VmError::TypeError("coroutine expected"))
      }
    }
    _ => Err(VmError::TypeError("coroutine expected"))
  }
}

///|
fn resume_coroutine(
  runtime : Runtime,
  table : @types.Table,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  runtime.clear_error_stack()
  let co_id = table.id()
  let state = match runtime.coroutines.get(co_id) {
    Some(value) => value
    None => return Err(VmError::TypeError("coroutine expected"))
  }
  if state.status == CoroutineStatus::Dead {
    return Ok([
      @types.Value::Bool(false),
      @types.Value::String("cannot resume dead coroutine"),
    ])
  }
  if state.status == CoroutineStatus::Running {
    return Ok([
      @types.Value::Bool(false),
      @types.Value::String("cannot resume running coroutine"),
    ])
  }
  match runtime.current_coroutine {
    Some(current) if current.id() == co_id =>
      return Ok([
        @types.Value::Bool(false),
        @types.Value::String("cannot resume running coroutine"),
      ])
    _ => ()
  }
  state.status = CoroutineStatus::Running
  state.last_yield_from = None
  runtime.coroutines.set(co_id, state)

  let saved_env_stack = runtime.env_stack
  let saved_func_stack = runtime.func_stack
  let saved_call_stack = runtime.call_stack
  let saved_thread_env = runtime.thread_env
  let saved_current = runtime.current_coroutine

  runtime.env_stack = state.env_stack
  runtime.func_stack = state.func_stack
  runtime.call_stack = state.call_stack
  runtime.thread_env = state.thread_env
  runtime.current_coroutine = Some(table)

  let result : Result[ThreadOutcome, VmError] = if state.frames.length() == 0 {
    match state.func_value {
      @types.Value::Function(func_ref) => {
        match Runtime::get_function(runtime, func_ref) {
          Some(FunctionKind::Native(func)) => {
            let outcome = func(runtime, args)
            match outcome {
              Ok(values) => Ok(ThreadOutcome::Return(values))
              Err(err) => Err(err)
            }
          }
          Some(FunctionKind::Lua(func)) => {
            push_lua_frame(runtime, state.frames, func_ref, func, args, None)
            let hook_result = if runtime.hook_enabled("c") {
              runtime.call_hook("call", -1)
            } else {
              Ok(())
            }
            match hook_result {
              Ok(_) => try? exec_thread(runtime, state.frames, [])
              Err(err) => {
                state.frames.pop() |> ignore
                runtime.pop_call()
                runtime.pop_env()
                Err(err)
              }
            }
          }
          None => Err(VmError::RuntimeError("invalid function reference"))
        }
      }
      _ => Err(VmError::TypeError("coroutine expected"))
    }
  } else {
    try? exec_thread(runtime, state.frames, args)
  }

  match runtime.coroutines.get(co_id) {
    Some(updated) => {
      state.hook_value = updated.hook_value
      state.hook_mask = updated.hook_mask
      state.hook_count = updated.hook_count
      state.hook_counter = updated.hook_counter
      state.hook_running = updated.hook_running
      state.hook_last_line = updated.hook_last_line
      state.last_yield_from = updated.last_yield_from
    }
    None => ()
  }

  state.env_stack = runtime.env_stack
  state.func_stack = runtime.func_stack
  state.call_stack = runtime.call_stack
  state.thread_env = runtime.thread_env

  runtime.env_stack = saved_env_stack
  runtime.func_stack = saved_func_stack
  runtime.call_stack = saved_call_stack
  runtime.thread_env = saved_thread_env
  runtime.current_coroutine = saved_current

  match result {
    Ok(ThreadOutcome::Yield(values)) => {
      state.status = CoroutineStatus::Suspended
      state.last_error_stack = None
      runtime.coroutines.set(co_id, state)
      let results : Array[@types.Value] = [@types.Value::Bool(true)]
      for value in values {
        results.push(value)
      }
      runtime.clear_error_stack()
      Ok(results)
    }
    Ok(ThreadOutcome::Return(values)) => {
      state.status = CoroutineStatus::Dead
      state.frames = []
      state.last_error_stack = None
      runtime.coroutines.set(co_id, state)
      let results : Array[@types.Value] = [@types.Value::Bool(true)]
      for value in values {
        results.push(value)
      }
      runtime.clear_error_stack()
      Ok(results)
    }
    Err(err) => {
      state.status = CoroutineStatus::Dead
      state.frames = []
      runtime.record_error_stack()
      state.last_error_stack = match runtime.last_error_stack {
        Some(snapshot) => Some(ErrorStackSnapshot::{
          frames: snapshot.frames.copy(),
          funcs: snapshot.funcs.copy(),
        })
        None => None
      }
      runtime.coroutines.set(co_id, state)
      runtime.clear_error_stack()
      Ok([@types.Value::Bool(false), error_value(runtime, err)])
    }
  }
}

///|
fn builtin_coroutine_create(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("coroutine.create expects a function"))
  }
  match args[0] {
    @types.Value::Function(_) => ()
    _ => return Err(VmError::RuntimeError("coroutine.create expects a function"))
  }
  let table = @types.Table::new()
  let mt = ensure_coroutine_metatable(runtime)
  table.set_metatable(Some(mt))
  let state = CoroutineState::{
    func_value: args[0],
    status: CoroutineStatus::Suspended,
    frames: [],
    env_stack: [],
    func_stack: [],
    call_stack: [],
    thread_env: runtime.thread_env,
    hook_value: None,
    hook_mask: "",
    hook_count: 0,
    hook_counter: 0,
    hook_running: false,
    hook_last_line: -1,
    last_yield_from: None,
    last_error_stack: None,
  }
  runtime.coroutines.set(table.id(), state)
  Ok([@types.Value::Table(table)])
}

///|
fn builtin_coroutine_resume(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("coroutine.resume expects a coroutine"))
  }
  let (table, _) = match get_coroutine_state(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let call_args : Array[@types.Value] = []
  if args.length() > 1 {
    for i in 1..<args.length() {
      call_args.push(args[i])
    }
  }
  resume_coroutine(runtime, table, call_args)
}

///|
fn builtin_coroutine_status(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("coroutine.status expects a coroutine"))
  }
  let (_, state) = match get_coroutine_state(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let status = match state.status {
    CoroutineStatus::Suspended => "suspended"
    CoroutineStatus::Running => "running"
    CoroutineStatus::Dead => "dead"
  }
  Ok([@types.Value::String(status)])
}

///|
fn builtin_coroutine_running(
  runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  match runtime.current_coroutine {
    Some(table) => Ok([@types.Value::Table(table)])
    None => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_coroutine_wrap(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let created = builtin_coroutine_create(runtime, args)
  let table = match created {
    Ok([@types.Value::Table(table), ..]) => table
    Ok(_) => return Err(VmError::RuntimeError("coroutine.wrap failed"))
    Err(err) => return Err(err)
  }
  let wrapped = fn (runtime : Runtime, args : Array[@types.Value]) -> Result[Array[@types.Value], VmError] {
    let results = resume_coroutine(runtime, table, args)
    match results {
      Ok(values) => {
        match values {
          [@types.Value::Bool(true), ..] => {
            let rest : Array[@types.Value] = []
            for i in 1..<values.length() {
              rest.push(values[i])
            }
            Ok(rest)
          }
          [@types.Value::Bool(false), err, ..] => Err(VmError::RuntimeValue(err))
          _ => Ok([])
        }
      }
      Err(err) => Err(err)
    }
  }
  let func_ref = runtime.register_native_value(wrapped)
  Ok([@types.Value::Function(func_ref)])
}

///|
fn env_for_level(runtime : Runtime, level : Int) -> @types.Table? {
  if level == 0 {
    return Some(runtime.thread_env)
  }
  if level < 0 {
    return None
  }
  let stack_level = level + 1
  let len = runtime.call_stack.length()
  if stack_level > len {
    return None
  }
  let idx = len - stack_level
  if runtime.call_stack[idx].tail_call {
    return None
  }
  let func_ref = runtime.func_stack[idx]
  match runtime.get_function(func_ref) {
    Some(FunctionKind::Lua(_)) => {
      let lua_idx = match lua_frame_index_for_call_index(runtime, runtime.func_stack, idx) {
        Some(value) => value
        None => return None
      }
      if lua_idx < 0 || lua_idx >= runtime.env_stack.length() {
        None
      } else {
        Some(runtime.env_stack[lua_idx])
      }
    }
    _ => None
  }
}

///|
fn set_env_for_level(runtime : Runtime, level : Int, env : @types.Table) -> Bool {
  if level == 0 {
    runtime.thread_env = env
    return true
  }
  if level < 0 {
    return false
  }
  let stack_level = level + 1
  let len = runtime.call_stack.length()
  if stack_level > len {
    return false
  }
  let idx = len - stack_level
  if runtime.call_stack[idx].tail_call {
    return false
  }
  let func_ref = runtime.func_stack[idx]
  match runtime.get_function(func_ref) {
    Some(FunctionKind::Lua(_)) => {
      let lua_idx = match lua_frame_index_for_call_index(runtime, runtime.func_stack, idx) {
        Some(value) => value
        None => return false
      }
      if lua_idx < 0 || lua_idx >= runtime.env_stack.length() {
        false
      } else {
        runtime.env_stack[lua_idx] = env
        runtime.set_lua_env(func_ref, env)
      }
    }
    _ => false
  }
}

///|
fn builtin_getfenv(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    match env_for_level(runtime, 1) {
      Some(env) => return Ok([@types.Value::Table(env)])
      None => return Err(VmError::RuntimeError("invalid stack level"))
    }
  }
  match args[0] {
    @types.Value::Nil => {
      match env_for_level(runtime, 1) {
        Some(env) => Ok([@types.Value::Table(env)])
        None => Err(VmError::RuntimeError("invalid stack level"))
      }
    }
    @types.Value::Number(n) => {
      let raw = n.to_int()
      let level = if raw > 0 { raw } else { raw }
      match env_for_level(runtime, level) {
        Some(env) => Ok([@types.Value::Table(env)])
        None => Err(VmError::RuntimeError("invalid stack level"))
      }
    }
    @types.Value::Function(func_ref) => {
      match runtime.get_lua_env(func_ref) {
        Some(env) => Ok([@types.Value::Table(env)])
        None => Ok([@types.Value::Table(runtime.thread_env)])
      }
    }
    @types.Value::Table(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(state) => Ok([@types.Value::Table(state.thread_env)])
        None => Err(VmError::RuntimeError("getfenv expects function or level"))
      }
    }
    _ => Err(VmError::RuntimeError("getfenv expects function or level"))
  }
}

///|
fn builtin_setfenv(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("setfenv expects function or level"))
  }
  let env = match require_table(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  match args[0] {
    @types.Value::Number(n) => {
      let raw = n.to_int()
      let level = if raw > 0 { raw } else { raw }
      if !set_env_for_level(runtime, level, env) {
        return Err(VmError::RuntimeError("invalid stack level"))
      }
      if raw == 0 {
        return Ok([args[0]])
      }
      let stack_level = level + 1
      let len = runtime.call_stack.length()
      if stack_level > len {
        return Err(VmError::RuntimeError("invalid stack level"))
      }
      let idx = len - stack_level
      if runtime.call_stack[idx].tail_call {
        return Err(VmError::RuntimeError("invalid stack level"))
      }
      let func_ref = runtime.func_stack[idx]
      match runtime.get_function(func_ref) {
        Some(FunctionKind::Lua(_)) => Ok([@types.Value::Function(func_ref)])
        _ => Err(VmError::RuntimeError("invalid stack level"))
      }
    }
    @types.Value::Function(func_ref) => {
      if runtime.set_lua_env(func_ref, env) {
        let mut env_idx = -1
        let mut i = 0
        while i < runtime.func_stack.length() {
          let target = runtime.func_stack[i]
          match runtime.get_function(target) {
            Some(FunctionKind::Lua(_)) => env_idx = env_idx + 1
            _ => ()
          }
          if target.id == func_ref.id {
            if env_idx >= 0 && env_idx < runtime.env_stack.length() {
              runtime.env_stack[env_idx] = env
            }
            break
          }
          i = i + 1
        }
        Ok([args[0]])
      } else {
        Err(VmError::RuntimeError("setfenv expects a Lua function"))
      }
    }
    @types.Value::Table(table) => {
      let co_id = table.id()
      match runtime.coroutines.get(co_id) {
        Some(state) => {
          state.thread_env = env
          runtime.coroutines.set(co_id, state)
          match runtime.current_coroutine {
            Some(current) if current.id() == co_id => runtime.thread_env = env
            _ => ()
          }
          Ok([args[0]])
        }
        None => Err(VmError::RuntimeError("setfenv expects function or level"))
      }
    }
    _ => Err(VmError::RuntimeError("setfenv expects function or level"))
  }
}

///|
fn ensure_module_table(
  root : @types.Table,
  name : String,
) -> Result[@types.Table, VmError] {
  let parts : Array[String] = []
  for part in name.split(".") {
    parts.push(part.to_string())
  }
  let mut current = root
  for part in parts {
    let value = current.get(@types.Value::String(part))
    match value {
      @types.Value::Table(table) => {
        current = table
      }
      @types.Value::Nil => {
        let table = @types.Table::new()
        current.set(@types.Value::String(part), @types.Value::Table(table))
        current = table
      }
      _ => return Err(VmError::RuntimeError("module name conflicts with non-table"))
    }
  }
  Ok(current)
}

///|
fn module_package_prefix(name : String) -> String {
  let parts : Array[String] = []
  for part in name.split(".") {
    parts.push(part.to_string())
  }
  if parts.length() <= 1 {
    return ""
  }
  let mut prefix = ""
  let last = parts.length() - 1
  let mut idx = 0
  while idx < last {
    if idx > 0 {
      prefix = prefix + "."
    }
    prefix = prefix + parts[idx]
    idx = idx + 1
  }
  prefix + "."
}

///|
fn builtin_module(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("module expects a name"))
  }
  let name = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let module_table = match ensure_module_table(runtime.thread_env, name) {
    Ok(table) => table
    Err(err) => return Err(err)
  }
  module_table.set(@types.Value::String("_M"), @types.Value::Table(module_table))
  module_table.set(@types.Value::String("_NAME"), @types.Value::String(name))
  module_table.set(
    @types.Value::String("_PACKAGE"),
    @types.Value::String(module_package_prefix(name)),
  )

  let package_table = match get_package_table(runtime) {
    Some(table) => table
    None => @types.Table::new()
  }
  match package_table.get(@types.Value::String("loaded")) {
    @types.Value::Table(loaded) => {
      loaded.set(@types.Value::String(name), @types.Value::Table(module_table))
    }
    _ => ()
  }

  for i in 1..<args.length() {
    let func_value = args[i]
    let results : Result[Array[@types.Value], VmError] =
      try? call_function(runtime, func_value, [@types.Value::Table(module_table)])
    match results {
      Ok(_) => ()
      Err(err) => return Err(err)
    }
  }
  if !set_env_for_level(runtime, 1, module_table) {
    return Err(VmError::RuntimeError("invalid stack level"))
  }
  Ok([@types.Value::Table(module_table)])
}

///|
fn builtin_package_seeall(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("package.seeall expects a module"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let metatable = @types.Table::new()
  metatable.set(
    @types.Value::String("__index"),
    @types.Value::Table(runtime.thread_env),
  )
  table.set_metatable(Some(metatable))
  Ok([@types.Value::Nil])
}

///|
fn builtin_package_loadlib(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("package.loadlib expects path and init"))
  }
  let path = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let content_result : Result[Bytes, @host.HostError] =
    try? @host.read_file_bytes(path)
  let exists = match content_result {
    Ok(_) => true
    Err(_) => false
  }
  if !exists {
    return Ok([
      @types.Value::Nil,
      @types.Value::String("open failed: " + path),
      @types.Value::String("open"),
    ])
  }
  Ok([
    @types.Value::Nil,
    @types.Value::String("dynamic library loading not supported"),
    @types.Value::String("init"),
  ])
}

///|
fn parse_metatable_arg(value : @types.Value) -> Result[@types.Table?, VmError] {
  match value {
    @types.Value::Nil => Ok(None)
    @types.Value::Table(table) => Ok(Some(table))
    _ => Err(VmError::RuntimeError("metatable must be a table or nil"))
  }
}

///|
fn protected_metatable_value(metatable : @types.Table) -> @types.Value? {
  let value = metatable.get(@types.Value::String("__metatable"))
  if value is @types.Value::Nil {
    None
  } else {
    Some(value)
  }
}

///|
fn builtin_getmetatable(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("getmetatable expects a value"))
  }
  match get_value_metatable(runtime, args[0]) {
    Some(metatable) => {
      match protected_metatable_value(metatable) {
        Some(value) => Ok([value])
        None => Ok([@types.Value::Table(metatable)])
      }
    }
    None => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_setmetatable(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("setmetatable expects table and metatable"))
  }
  let target = args[0]
  let metatable = match parse_metatable_arg(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  match target {
    @types.Value::Table(table) => {
      match table.get_metatable() {
        Some(existing) => {
          if protected_metatable_value(existing) is Some(_) {
            return Err(VmError::RuntimeError("cannot change a protected metatable"))
          }
        }
        None => ()
      }
      table.set_metatable(metatable)
      Ok([target])
    }
    _ => Err(VmError::RuntimeError("setmetatable expects a table"))
  }
}

///|
fn builtin_rawget(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("rawget expects table and key"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([table.get(args[1])])
}

///|
fn builtin_rawset(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 3 {
    return Err(VmError::RuntimeError("rawset expects table, key, value"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  table.set(args[1], args[2])
  Ok([@types.Value::Table(table)])
}

///|
fn builtin_rawequal(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("rawequal expects two values"))
  }
  Ok([@types.Value::Bool(raw_equal(args[0], args[1]))])
}

///|
fn builtin_newproxy(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::Userdata(@types.Userdata::new())])
  }
  match args[0] {
    @types.Value::Nil => Ok([@types.Value::Userdata(@types.Userdata::new())])
    @types.Value::Bool(false) =>
      Ok([@types.Value::Userdata(@types.Userdata::new())])
    @types.Value::Bool(true) => {
      let metatable = @types.Table::new()
      let userdata = @types.Userdata::new_with_metatable(Some(metatable))
      Ok([@types.Value::Userdata(userdata)])
    }
    @types.Value::Userdata(existing) => {
      let userdata = @types.Userdata::new_with_metatable(existing.get_metatable())
      Ok([@types.Value::Userdata(userdata)])
    }
    _ => Err(VmError::RuntimeError("bad argument to newproxy"))
  }
}

///|
fn builtin_debug_getmetatable(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("debug.getmetatable expects a value"))
  }
  match get_value_metatable(runtime, args[0]) {
    Some(metatable) => Ok([@types.Value::Table(metatable)])
    None => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_debug_setmetatable(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("debug.setmetatable expects value and metatable"))
  }
  let metatable = match parse_metatable_arg(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  set_value_metatable(runtime, args[0], metatable)
  Ok([args[0]])
}

///|
///|
let short_src_limit : Int = 60

///|
fn slice_range(text : String, start : Int, end : Int) -> String {
  let len = text.length()
  let s = if start < 0 { 0 } else if start > len { len } else { start }
  let e = if end < s { s } else if end > len { len } else { end }
  if e <= s {
    ""
  } else {
    substring_range(text, s, e)
  }
}

///|
fn first_newline_index(text : String) -> Int? {
  let len = text.length()
  let mut i = 0
  while i < len {
    let code = text.code_unit_at(i).to_int()
    if code == 10 || code == 13 {
      return Some(i)
    }
    i = i + 1
  }
  None
}

///|
fn short_src_for_source(source : String) -> String {
  if source.has_prefix("=") {
    let text = slice_range(source, 1, source.length())
    return truncate_string(text, Some(short_src_limit))
  }
  if source.has_prefix("@") {
    let text = slice_range(source, 1, source.length())
    if text.length() <= short_src_limit {
      return text
    }
    let tail_len = short_src_limit - 3
    if tail_len <= 0 {
      return "..."
    }
    let start = text.length() - tail_len
    return "..." + slice_range(text, start, text.length())
  }
  let line_end = match first_newline_index(source) {
    Some(idx) => idx
    None => source.length()
  }
  let line = slice_range(source, 0, line_end)
  let prefix = "[string \""
  let suffix = "\"]"
  let max_content = short_src_limit - prefix.length() - suffix.length()
  let mut content = ""
  if max_content <= 0 {
    content = ""
  } else if line.length() == 0 && source.length() > 0 {
    content = "..."
  } else if line.length() > max_content {
    let head_len = if max_content > 3 { max_content - 3 } else { 0 }
    if head_len > 0 {
      content = slice_range(line, 0, head_len) + "..."
    } else {
      content = "..."
    }
  } else {
    content = line
  }
  prefix + content + suffix
}

///|
fn resolve_function_source(
  runtime : Runtime,
  func_ref : @types.FunctionRef,
) -> String {
  match runtime.get_function_debug_source(func_ref) {
    Some(value) => value
    None => {
      match runtime.function_sources.get(func_ref.id) {
        Some(source) => source
        None => "=(unknown)"
      }
    }
  }
}

///|
fn build_activelines(chunk : @bytecode.Chunk) -> @types.Table {
  let table = @types.Table::new()
  for line in chunk.lines {
    if line > 0 {
      table.set(@types.Value::Number(line.to_double()), @types.Value::Bool(true))
    }
  }
  table
}

///|
fn frame_for_level_in(call_stack : Array[CallFrame], level : Int) -> CallFrame? {
  if level < 1 {
    return None
  }
  let len = call_stack.length()
  if level > len {
    return None
  }
  let idx = len - level
  Some(call_stack[idx])
}

///|
fn func_ref_for_level(
  func_stack : Array[@types.FunctionRef],
  level : Int,
) -> @types.FunctionRef? {
  if level < 1 {
    return None
  }
  let len = func_stack.length()
  if level > len {
    return None
  }
  let idx = len - level
  Some(func_stack[idx])
}

fn call_index_for_lua_level_in(
  runtime : Runtime,
  call_stack : Array[CallFrame],
  func_stack : Array[@types.FunctionRef],
  level : Int,
) -> Int? {
  if level < 1 {
    return None
  }
  let mut count = 0
  let mut idx = call_stack.length()
  while idx > 0 {
    idx = idx - 1
    let func_ref = func_stack[idx]
    match runtime.get_function(func_ref) {
      Some(FunctionKind::Lua(_)) => {
        count = count + 1
        if count == level {
          return Some(idx)
        }
      }
      _ => ()
    }
  }
  None
}

///|
fn lua_frame_index_for_call_index(
  runtime : Runtime,
  func_stack : Array[@types.FunctionRef],
  call_index : Int,
) -> Int? {
  if call_index < 0 || call_index >= func_stack.length() {
    return None
  }
  let mut lua_idx = -1
  let mut i = 0
  while i <= call_index {
    let func_ref = func_stack[i]
    match runtime.get_function(func_ref) {
      Some(FunctionKind::Lua(_)) => lua_idx = lua_idx + 1
      _ => ()
    }
    i = i + 1
  }
  if lua_idx < 0 {
    None
  } else {
    Some(lua_idx)
  }
}

fn gc_frame_index_for_call_index(
  runtime : Runtime,
  func_stack : Array[@types.FunctionRef],
  call_stack : Array[CallFrame],
  call_index : Int,
) -> Int? {
  if call_index < 0 || call_index >= func_stack.length() || call_index >= call_stack.length() {
    return None
  }
  let mut lua_idx = -1
  let mut gc_idx = -1
  let mut lua_count = 0
  let mut gc_count = 0
  let mut i = 0
  while i < func_stack.length() && i < call_stack.length() {
    let func_ref = func_stack[i]
    match runtime.get_function(func_ref) {
      Some(FunctionKind::Lua(_)) => {
        lua_count = lua_count + 1
        if i <= call_index {
          lua_idx = lua_idx + 1
        }
        if !call_stack[i].tail_call {
          gc_count = gc_count + 1
          if i <= call_index {
            gc_idx = gc_idx + 1
          }
        }
      }
      _ => ()
    }
    i = i + 1
  }
  if lua_idx < 0 && gc_idx < 0 {
    None
  } else {
    let gc_len = runtime.gc_frames.length()
    if gc_len == gc_count {
      if gc_idx < 0 { None } else { Some(gc_idx) }
    } else if gc_len == lua_count {
      if lua_idx < 0 { None } else { Some(lua_idx) }
    } else {
      if gc_idx >= 0 && gc_idx < gc_len {
        Some(gc_idx)
      } else if lua_idx >= 0 && lua_idx < gc_len {
        Some(lua_idx)
      } else {
        None
      }
    }
  }
}

fn instr_use_defs(instr : @bytecode.Instr) -> (Array[Int], Array[Int]) {
  let uses : Array[Int] = []
  let defs : Array[Int] = []
  match instr {
    @bytecode.Instr::LoadK(dst, _) => defs.push(dst)
    @bytecode.Instr::Move(dst, src) => { uses.push(src); defs.push(dst) }
    @bytecode.Instr::GetGlobal(dst, _) => defs.push(dst)
    @bytecode.Instr::SetGlobal(src, _) => uses.push(src)
    @bytecode.Instr::GetUpvalue(dst, _) => defs.push(dst)
    @bytecode.Instr::SetUpvalue(src, _) => uses.push(src)
    @bytecode.Instr::Add(dst, a, b)
    | @bytecode.Instr::Sub(dst, a, b)
    | @bytecode.Instr::Mul(dst, a, b)
    | @bytecode.Instr::Div(dst, a, b)
    | @bytecode.Instr::Mod(dst, a, b)
    | @bytecode.Instr::Pow(dst, a, b)
    | @bytecode.Instr::Concat(dst, a, b)
    | @bytecode.Instr::Eq(dst, a, b)
    | @bytecode.Instr::Ne(dst, a, b)
    | @bytecode.Instr::Lt(dst, a, b)
    | @bytecode.Instr::Le(dst, a, b)
    | @bytecode.Instr::Gt(dst, a, b)
    | @bytecode.Instr::Ge(dst, a, b) => {
      uses.push(a)
      uses.push(b)
      defs.push(dst)
    }
    @bytecode.Instr::Neg(dst, src)
    | @bytecode.Instr::Not(dst, src)
    | @bytecode.Instr::Len(dst, src)
    | @bytecode.Instr::ToNumber(dst, src) => {
      uses.push(src)
      defs.push(dst)
    }
    @bytecode.Instr::NewTable(dst) => defs.push(dst)
    @bytecode.Instr::GetIndex(dst, table_reg, key_reg) => {
      uses.push(table_reg)
      uses.push(key_reg)
      defs.push(dst)
    }
    @bytecode.Instr::SetIndex(table_reg, key_reg, value_reg) => {
      uses.push(table_reg)
      uses.push(key_reg)
      uses.push(value_reg)
    }
    @bytecode.Instr::GetField(dst, table_reg, _) => {
      uses.push(table_reg)
      defs.push(dst)
    }
    @bytecode.Instr::SetField(table_reg, _, value_reg) => {
      uses.push(table_reg)
      uses.push(value_reg)
    }
    @bytecode.Instr::Call(dst, func_reg, arg_start, arg_count)
    | @bytecode.Instr::CallVar(dst, func_reg, arg_start, arg_count) => {
      uses.push(func_reg)
      let mut i = 0
      while i < arg_count {
        uses.push(arg_start + i)
        i = i + 1
      }
      defs.push(dst)
    }
    @bytecode.Instr::Vararg(dst) => defs.push(dst)
    @bytecode.Instr::GetLast(dst, _) => defs.push(dst)
    @bytecode.Instr::LastLen(dst) => defs.push(dst)
    @bytecode.Instr::AppendLast(table_reg, index_reg) => {
      uses.push(table_reg)
      uses.push(index_reg)
    }
    @bytecode.Instr::Closure(dst, _) => defs.push(dst)
    @bytecode.Instr::Jmp(_) => ()
    @bytecode.Instr::JmpIfFalse(reg, _) => {
      uses.push(reg)
      defs.push(reg)
    }
    @bytecode.Instr::Return(reg) => uses.push(reg)
    @bytecode.Instr::ReturnMulti(start, count)
    | @bytecode.Instr::ReturnLast(start, count) => {
      let mut i = 0
      while i < count {
        uses.push(start + i)
        i = i + 1
      }
    }
  }
  (uses, defs)
}

fn instr_successors(code : Array[@bytecode.Instr], idx : Int) -> Array[Int] {
  let len = code.length()
  if idx < 0 || idx >= len {
    return []
  }
  let succs : Array[Int] = []
  let next = idx + 1
  match code[idx] {
    @bytecode.Instr::Jmp(offset) => {
      let target = next + offset
      if target >= 0 && target < len {
        succs.push(target)
      }
    }
    @bytecode.Instr::JmpIfFalse(_, offset) => {
      if next < len {
        succs.push(next)
      }
      let target = next + offset
      if target >= 0 && target < len {
        succs.push(target)
      }
    }
    @bytecode.Instr::Return(_)
    | @bytecode.Instr::ReturnMulti(_, _)
    | @bytecode.Instr::ReturnLast(_, _) => ()
    _ => {
      if next < len {
        succs.push(next)
      }
    }
  }
  succs
}

fn bool_array_eq(left : Array[Bool], right : Array[Bool]) -> Bool {
  if left.length() != right.length() {
    return false
  }
  let mut i = 0
  while i < left.length() {
    if left[i] != right[i] {
      return false
    }
    i = i + 1
  }
  true
}

fn compute_live_out(
  chunk : @bytecode.Chunk,
) -> (Array[Array[Bool]], Array[Array[Int]]) {
  let code = chunk.code
  let code_len = code.length()
  let max_regs = chunk.max_regs
  let uses : Array[Array[Int]] = []
  let defs : Array[Array[Int]] = []
  let succs : Array[Array[Int]] = []
  for i in 0..<code_len {
    let (use_regs, def_regs) = instr_use_defs(code[i])
    uses.push(use_regs)
    defs.push(def_regs)
    succs.push(instr_successors(code, i))
  }
  let live_in : Array[Array[Bool]] = []
  let live_out : Array[Array[Bool]] = []
  for _ in 0..<code_len {
    live_in.push(Array::make(max_regs, false))
    live_out.push(Array::make(max_regs, false))
  }
  let mut changed = true
  while changed {
    changed = false
    let mut idx = code_len
    while idx > 0 {
      idx = idx - 1
      let out = Array::make(max_regs, false)
      for succ in succs[idx] {
        if succ >= 0 && succ < code_len {
          let succ_in = live_in[succ]
          let mut reg = 0
          while reg < max_regs {
            if succ_in[reg] && !out[reg] {
              out[reg] = true
            }
            reg = reg + 1
          }
        }
      }
      let inn = Array::make(max_regs, false)
      let mut reg = 0
      while reg < max_regs {
        inn[reg] = out[reg]
        reg = reg + 1
      }
      for def_reg in defs[idx] {
        if def_reg >= 0 && def_reg < max_regs {
          inn[def_reg] = false
        }
      }
      for use_reg in uses[idx] {
        if use_reg >= 0 && use_reg < max_regs {
          inn[use_reg] = true
        }
      }
      if !bool_array_eq(out, live_out[idx]) {
        live_out[idx] = out
        changed = true
      }
      if !bool_array_eq(inn, live_in[idx]) {
        live_in[idx] = inn
        changed = true
      }
    }
  }
  (live_out, defs)
}

fn live_temporaries(
  chunk : @bytecode.Chunk,
  pc : Int,
  active : Array[@bytecode.LocalDebug],
) -> Array[Int] {
  let code_len = chunk.code.length()
  if pc < 0 || pc >= code_len {
    return []
  }
  let max_regs = chunk.max_regs
  let (live_out, defs) = compute_live_out(chunk)
  let active_regs : Array[Bool] = Array::make(max_regs, false)
  for info in active {
    if info.reg >= 0 && info.reg < max_regs {
      active_regs[info.reg] = true
    }
  }
  let defined_before : Array[Bool] = Array::make(max_regs, false)
  let mut i = 0
  while i < pc {
    for reg in defs[i] {
      if reg >= 0 && reg < max_regs {
        defined_before[reg] = true
      }
    }
    i = i + 1
  }
  let def_now : Array[Bool] = Array::make(max_regs, false)
  for reg in defs[pc] {
    if reg >= 0 && reg < max_regs {
      def_now[reg] = true
    }
  }
  let live = live_out[pc]
  let temps : Array[Int] = []
  let mut reg = 0
  while reg < max_regs {
    if live[reg] && defined_before[reg] && !active_regs[reg] && !def_now[reg] {
      temps.push(reg)
    }
    reg = reg + 1
  }
  temps
}

///|
fn current_line_for_hook(call_stack : Array[CallFrame]) -> Int {
  let mut idx = call_stack.length() - 1
  while idx >= 0 {
    let line = call_stack[idx].current_line
    if line >= 0 {
      return line
    }
    idx = idx - 1
  }
  -1
}

///|
fn builtin_debug_getinfo(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("debug.getinfo expects a level or function"))
  }
  let mut call_stack = runtime.call_stack
  let mut func_stack = runtime.func_stack
  let mut arg_idx = 0
  match args[0] {
    @types.Value::Table(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(state) => {
          call_stack = state.call_stack
          func_stack = state.func_stack
          arg_idx = 1
        }
        None => ()
      }
    }
    _ => ()
  }
  if arg_idx >= args.length() {
    return Err(VmError::RuntimeError("debug.getinfo expects a level or function"))
  }
  let level_offset = if arg_idx == 0 { 1 } else { 0 }
  let what = if args.length() > arg_idx + 1 {
    match args[arg_idx + 1] {
      @types.Value::String(text) => text
      _ => "flnSu"
    }
  } else {
    "flnSu"
  }
  let want_name = what.contains("n")
  let want_source = what.contains("S")
  let want_func = what.contains("f")
  let want_line = what.contains("l")
  let want_up = what.contains("u")
  let want_lines = what.contains("L")
  let info = @types.Table::new()
  match args[arg_idx] {
    @types.Value::Number(n) => {
      let level = n.to_int() + level_offset
      match frame_for_level_in(call_stack, level) {
        Some(frame) => {
          let func_ref = func_ref_for_level(func_stack, level)
          let mut func_kind : FunctionKind? = None
          if !frame.tail_call {
            match func_ref {
              Some(func_value) => func_kind = runtime.get_function(func_value)
              None => ()
            }
          }
          if want_name {
            info.set(
              @types.Value::String("namewhat"),
              @types.Value::String(frame.namewhat),
            )
            match frame.name {
              Some(name) =>
                info.set(@types.Value::String("name"), @types.Value::String(name))
              None => ()
            }
          }
          if want_line {
            let line = if frame.tail_call { -1 } else { frame.current_line }
            info.set(
              @types.Value::String("currentline"),
              @types.Value::Number(line.to_double()),
            )
          }
          if want_func {
            match func_ref {
              Some(func_value) if !frame.tail_call =>
                info.set(@types.Value::String("func"), @types.Value::Function(func_value))
              _ => info.set(@types.Value::String("func"), @types.Value::Nil)
            }
          }
          if want_up {
            let nups = match func_kind {
              Some(FunctionKind::Lua(func)) => func.upvalues.length()
              _ => 0
            }
            info.set(
              @types.Value::String("nups"),
              @types.Value::Number(nups.to_double()),
            )
          }
          if want_source {
            if frame.tail_call {
              info.set(@types.Value::String("what"), @types.Value::String("tail"))
              info.set(
                @types.Value::String("source"),
                @types.Value::String("=(tail call)"),
              )
              info.set(
                @types.Value::String("short_src"),
                @types.Value::String("(tail call)"),
              )
              info.set(
                @types.Value::String("linedefined"),
                @types.Value::Number(-1.0),
              )
              info.set(
                @types.Value::String("lastlinedefined"),
                @types.Value::Number(-1.0),
              )
              if want_lines {
                info.set(
                  @types.Value::String("activelines"),
                  @types.Value::Table(@types.Table::new()),
                )
              }
            } else {
              match func_kind {
                Some(FunctionKind::Native(_)) => {
                  info.set(@types.Value::String("what"), @types.Value::String("C"))
                  info.set(
                    @types.Value::String("source"),
                    @types.Value::String("=[C]"),
                  )
                  info.set(
                    @types.Value::String("short_src"),
                    @types.Value::String("[C]"),
                  )
                  info.set(
                    @types.Value::String("linedefined"),
                    @types.Value::Number(-1.0),
                  )
                  info.set(
                    @types.Value::String("lastlinedefined"),
                    @types.Value::Number(-1.0),
                  )
                  if want_lines {
                    info.set(
                      @types.Value::String("activelines"),
                      @types.Value::Table(@types.Table::new()),
                    )
                  }
                }
                Some(FunctionKind::Lua(func)) => {
                  let source = match func_ref {
                    Some(func_value) => resolve_function_source(runtime, func_value)
                    None => "=(unknown)"
                  }
                  info.set(
                    @types.Value::String("source"),
                    @types.Value::String(source),
                  )
                  info.set(
                    @types.Value::String("short_src"),
                    @types.Value::String(short_src_for_source(source)),
                  )
                  info.set(
                    @types.Value::String("linedefined"),
                    @types.Value::Number(func.chunk.line_defined.to_double()),
                  )
                  info.set(
                    @types.Value::String("lastlinedefined"),
                    @types.Value::Number(func.chunk.last_line_defined.to_double()),
                  )
                  let what_value =
                    if frame.is_main || func.chunk.line_defined == 0 { "main" } else { "Lua" }
                  info.set(@types.Value::String("what"), @types.Value::String(what_value))
                  if want_lines {
                    info.set(
                      @types.Value::String("activelines"),
                      @types.Value::Table(build_activelines(func.chunk)),
                    )
                  }
                }
                None => {
                  let what_value = if frame.is_main { "main" } else { "Lua" }
                  info.set(@types.Value::String("what"), @types.Value::String(what_value))
                }
              }
            }
          }
          Ok([@types.Value::Table(info)])
        }
        None => Ok([@types.Value::Nil])
      }
    }
    @types.Value::Function(func_ref) => {
      match runtime.get_function(func_ref) {
        Some(FunctionKind::Lua(func)) => {
          if want_name {
            info.set(@types.Value::String("namewhat"), @types.Value::String(""))
          }
          if want_func {
            info.set(@types.Value::String("func"), @types.Value::Function(func_ref))
          }
          if want_line {
            info.set(@types.Value::String("currentline"), @types.Value::Number(-1.0))
          }
          if want_up {
            info.set(
              @types.Value::String("nups"),
              @types.Value::Number(func.upvalues.length().to_double()),
            )
          }
          if want_source {
            let source = resolve_function_source(runtime, func_ref)
            let what_value = if func.chunk.line_defined == 0 { "main" } else { "Lua" }
            info.set(@types.Value::String("what"), @types.Value::String(what_value))
            info.set(
              @types.Value::String("source"),
              @types.Value::String(source),
            )
            info.set(
              @types.Value::String("short_src"),
              @types.Value::String(short_src_for_source(source)),
            )
            info.set(
              @types.Value::String("linedefined"),
              @types.Value::Number(func.chunk.line_defined.to_double()),
            )
            info.set(
              @types.Value::String("lastlinedefined"),
              @types.Value::Number(func.chunk.last_line_defined.to_double()),
            )
            if want_lines {
              info.set(
                @types.Value::String("activelines"),
                @types.Value::Table(build_activelines(func.chunk)),
              )
            }
          }
          Ok([@types.Value::Table(info)])
        }
        Some(FunctionKind::Native(_)) => {
          if want_name {
            info.set(@types.Value::String("namewhat"), @types.Value::String(""))
          }
          if want_func {
            info.set(@types.Value::String("func"), @types.Value::Function(func_ref))
          }
          if want_line {
            info.set(@types.Value::String("currentline"), @types.Value::Number(-1.0))
          }
          if want_up {
            info.set(@types.Value::String("nups"), @types.Value::Number(0.0))
          }
          if want_source {
            info.set(@types.Value::String("what"), @types.Value::String("C"))
            info.set(
              @types.Value::String("source"),
              @types.Value::String("=[C]"),
            )
            info.set(
              @types.Value::String("short_src"),
              @types.Value::String("[C]"),
            )
            info.set(
              @types.Value::String("linedefined"),
              @types.Value::Number(-1.0),
            )
            info.set(
              @types.Value::String("lastlinedefined"),
              @types.Value::Number(-1.0),
            )
            if want_lines {
              info.set(
                @types.Value::String("activelines"),
                @types.Value::Table(@types.Table::new()),
              )
            }
          }
          Ok([@types.Value::Table(info)])
        }
        None => Ok([@types.Value::Nil])
      }
    }
    _ => Err(VmError::RuntimeError("debug.getinfo expects a level or function"))
  }
}

///|
fn builtin_debug_sethook(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    match runtime.current_coroutine {
      Some(table) => {
        match runtime.coroutines.get(table.id()) {
          Some(state) => {
            let state = state
            let running = state.hook_running
            state.hook_value = None
            state.hook_mask = ""
            state.hook_count = 0
            state.hook_counter = 0
            state.hook_running = running
            state.hook_last_line = -1
            runtime.coroutines.set(table.id(), state)
          }
          None => ()
        }
      }
      None => {
        let running = runtime.hook_running
        runtime.hook_value = None
        runtime.hook_mask = ""
        runtime.hook_count = 0
        runtime.hook_counter = 0
        runtime.hook_running = running
        runtime.hook_last_line = -1
      }
    }
    return Ok([])
  }
  let mut arg_idx = 0
  let mut co_id : Int? = None
  match args[0] {
    @types.Value::Table(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(_) => {
          co_id = Some(table.id())
          arg_idx = 1
        }
        None => ()
      }
    }
    _ => ()
  }
  if arg_idx >= args.length() {
    return Err(VmError::RuntimeError("debug.sethook expects a hook"))
  }
  let hook_value = match args[arg_idx] {
    @types.Value::Nil => None
    @types.Value::Function(_) => Some(args[arg_idx])
    _ => return Err(VmError::RuntimeError("debug.sethook expects a function or nil"))
  }
  let mut mask = ""
  if args.length() > arg_idx + 1 {
    match require_string(args[arg_idx + 1]) {
      Ok(text) => mask = text
      Err(err) => return Err(err)
    }
  }
  let mut count = 0
  if args.length() > arg_idx + 2 {
    match require_number(args[arg_idx + 2]) {
      Ok(n) => count = n.to_int()
      Err(err) => return Err(err)
    }
  }
  if count < 0 {
    count = 0
  }
  if hook_value is None {
    mask = ""
    count = 0
  }
  let mut hook_last_line = -1
  match co_id {
    Some(id) => {
      match runtime.current_coroutine {
        Some(current) if current.id() == id =>
          hook_last_line = current_line_for_hook(runtime.call_stack)
        _ => ()
      }
    }
    None => {
      hook_last_line = current_line_for_hook(runtime.call_stack)
    }
  }
  match co_id {
    Some(id) => {
      match runtime.coroutines.get(id) {
        Some(state) => {
          let state = state
          let running = state.hook_running
          state.hook_value = hook_value
          state.hook_mask = mask
          state.hook_count = count
          state.hook_counter = scaled_hook_count(count)
          state.hook_running = running
          state.hook_last_line = hook_last_line
          runtime.coroutines.set(id, state)
        }
        None => ()
      }
    }
    None => {
      let running = runtime.hook_running
      runtime.hook_value = hook_value
      runtime.hook_mask = mask
      runtime.hook_count = count
      runtime.hook_counter = scaled_hook_count(count)
      runtime.hook_running = running
      runtime.hook_last_line = hook_last_line
    }
  }
  Ok([])
}

///|
fn builtin_debug_gethook(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let mut arg_idx = 0
  let mut co_id : Int? = None
  if args.length() > 0 {
    match args[0] {
      @types.Value::Table(table) => {
        match runtime.coroutines.get(table.id()) {
          Some(_) => {
            co_id = Some(table.id())
            arg_idx = 1
          }
          None => ()
        }
      }
      _ => ()
    }
  }
  if arg_idx > 0 && arg_idx < args.length() {
    return Err(VmError::RuntimeError("debug.gethook expects a coroutine or no args"))
  }
  match co_id {
    Some(id) => {
      match runtime.coroutines.get(id) {
        Some(state) => {
          match state.hook_value {
            Some(value) =>
              Ok([
                value,
                @types.Value::String(state.hook_mask),
                @types.Value::Number(state.hook_count.to_double()),
              ])
            None => Ok([@types.Value::Nil])
          }
        }
        None => Ok([@types.Value::Nil])
      }
    }
    None => {
      match runtime.hook_value {
        Some(value) =>
          Ok([
            value,
            @types.Value::String(runtime.hook_mask),
            @types.Value::Number(runtime.hook_count.to_double()),
          ])
        None => Ok([@types.Value::Nil])
      }
    }
  }
}

///|
fn builtin_debug_getlocal(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("debug.getlocal expects level and index"))
  }
  let mut arg_idx = 0
  let mut call_stack = runtime.call_stack
  let mut func_stack = runtime.func_stack
  let mut co_frames : Array[ThreadFrame]? = None
  match args[0] {
    @types.Value::Table(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(state) => {
          call_stack = state.call_stack
          func_stack = state.func_stack
          co_frames = Some(state.frames)
          arg_idx = 1
        }
        None => ()
      }
    }
    _ => ()
  }
  if co_frames is None {
    match runtime.current_coroutine {
      Some(current) => {
        match runtime.coroutines.get(current.id()) {
          Some(state) => co_frames = Some(state.frames)
          None => ()
        }
      }
      None => ()
    }
  }
  if arg_idx + 1 >= args.length() {
    return Err(VmError::RuntimeError("debug.getlocal expects level and index"))
  }
  let level = match require_number(args[arg_idx]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let index = match require_number(args[arg_idx + 1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  if index <= 0 {
    return Ok([@types.Value::Nil])
  }
  if arg_idx == 0 && level == 0 {
    let temp_idx = index - 1
    if temp_idx < 0 || temp_idx >= args.length() {
      return Ok([@types.Value::Nil])
    }
    return Ok([
      @types.Value::String("(*temporary)"),
      args[temp_idx],
    ])
  }
  if level < 1 {
    return Ok([@types.Value::Nil])
  }
  let call_idx = match call_index_for_lua_level_in(runtime, call_stack, func_stack, level) {
    Some(value) => value
    None => return Ok([@types.Value::Nil])
  }
  let frame = call_stack[call_idx]
  if frame.tail_call {
    return Ok([@types.Value::Nil])
  }
  let func_ref = func_stack[call_idx]
  let func = match runtime.get_function(func_ref) {
    Some(FunctionKind::Lua(func)) => func
    _ => return Ok([@types.Value::Nil])
  }
  let lua_idx = match lua_frame_index_for_call_index(runtime, func_stack, call_idx) {
    Some(idx) => idx
    None => return Ok([@types.Value::Nil])
  }
  let mut frame_idx = lua_idx
  let regs = match co_frames {
    Some(frames) => {
      if lua_idx < 0 || lua_idx >= frames.length() {
        return Ok([@types.Value::Nil])
      }
      frames[lua_idx].state.regs
    }
    None => {
      let idx = match gc_frame_index_for_call_index(runtime, func_stack, call_stack, call_idx) {
        Some(fixed) => fixed
        None => return Ok([@types.Value::Nil])
      }
      frame_idx = idx
      if idx < 0 || idx >= runtime.gc_frames.length() {
        return Ok([@types.Value::Nil])
      }
      runtime.gc_frames[idx].regs
    }
  }
  let pc = frame.pc
  if pc < 0 {
    return Ok([@types.Value::Nil])
  }
  let active : Array[@bytecode.LocalDebug] = []
  for info in func.chunk.locals {
    if info.start_pc <= pc && pc < info.end_pc {
      active.push(info)
    }
  }
  let mut reg_idx = -1
  let mut name = "(*temporary)"
  if index <= active.length() {
    let entry = active[index - 1]
    reg_idx = entry.reg
    name = entry.name
  } else {
    let temp_index = index - active.length()
    let temps = live_temporaries(func.chunk, pc, active)
    if temp_index <= 0 || temp_index > temps.length() {
      return Ok([@types.Value::Nil])
    }
    reg_idx = temps[temp_index - 1]
  }
  if reg_idx < 0 || reg_idx >= regs.length() {
    return Ok([@types.Value::Nil])
  }
  let value = if is_boxed_local(func.chunk, reg_idx) {
    match regs[reg_idx] {
      @types.Value::Table(table) =>
        table.get(@types.Value::Number(1.0))
      _ => regs[reg_idx]
    }
  } else {
    regs[reg_idx]
  }
  if name == "arg" && func.chunk.is_vararg && value is @types.Value::Nil {
    let varargs = match co_frames {
      Some(frames) => frames[frame_idx].state.varargs
      None => runtime.gc_frames[frame_idx].varargs
    }
    let table = @types.Table::new()
    let mut idx = 1
    for entry in varargs {
      table.set(@types.Value::Number(idx.to_double()), entry)
      idx = idx + 1
    }
    table.set(
      @types.Value::String("n"),
      @types.Value::Number(varargs.length().to_double()),
    )
    return Ok([@types.Value::String(name), @types.Value::Table(table)])
  }
  Ok([@types.Value::String(name), value])
}

///|
fn builtin_debug_setlocal(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 3 {
    return Err(VmError::RuntimeError("debug.setlocal expects level, index, value"))
  }
  let mut arg_idx = 0
  let mut call_stack = runtime.call_stack
  let mut func_stack = runtime.func_stack
  let mut co_frames : Array[ThreadFrame]? = None
  match args[0] {
    @types.Value::Table(table) => {
      match runtime.coroutines.get(table.id()) {
        Some(state) => {
          call_stack = state.call_stack
          func_stack = state.func_stack
          co_frames = Some(state.frames)
          arg_idx = 1
        }
        None => ()
      }
    }
    _ => ()
  }
  if co_frames is None {
    match runtime.current_coroutine {
      Some(current) => {
        match runtime.coroutines.get(current.id()) {
          Some(state) => co_frames = Some(state.frames)
          None => ()
        }
      }
      None => ()
    }
  }
  if arg_idx + 2 >= args.length() {
    return Err(VmError::RuntimeError("debug.setlocal expects level, index, value"))
  }
  let level = match require_number(args[arg_idx]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let index = match require_number(args[arg_idx + 1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let new_value = args[arg_idx + 2]
  if index <= 0 {
    return Ok([@types.Value::Nil])
  }
  if level < 1 {
    return Ok([@types.Value::Nil])
  }
  let call_idx = match call_index_for_lua_level_in(runtime, call_stack, func_stack, level) {
    Some(value) => value
    None => return Ok([@types.Value::Nil])
  }
  let frame = call_stack[call_idx]
  if frame.tail_call {
    return Ok([@types.Value::Nil])
  }
  let func_ref = func_stack[call_idx]
  let func = match runtime.get_function(func_ref) {
    Some(FunctionKind::Lua(func)) => func
    _ => return Ok([@types.Value::Nil])
  }
  let lua_idx = match lua_frame_index_for_call_index(runtime, func_stack, call_idx) {
    Some(idx) => idx
    None => return Ok([@types.Value::Nil])
  }
  let regs = match co_frames {
    Some(frames) => {
      if lua_idx < 0 || lua_idx >= frames.length() {
        return Ok([@types.Value::Nil])
      }
      frames[lua_idx].state.regs
    }
    None => {
      let idx = match gc_frame_index_for_call_index(runtime, func_stack, call_stack, call_idx) {
        Some(fixed) => fixed
        None => return Ok([@types.Value::Nil])
      }
      if idx < 0 || idx >= runtime.gc_frames.length() {
        return Ok([@types.Value::Nil])
      }
      runtime.gc_frames[idx].regs
    }
  }
  let pc = frame.pc
  if pc < 0 {
    return Ok([@types.Value::Nil])
  }
  let active : Array[@bytecode.LocalDebug] = []
  for info in func.chunk.locals {
    if info.start_pc <= pc && pc < info.end_pc {
      active.push(info)
    }
  }
  let mut reg_idx = -1
  let mut name = "(*temporary)"
  if index <= active.length() {
    let entry = active[index - 1]
    reg_idx = entry.reg
    name = entry.name
  } else {
    let temp_index = index - active.length()
    let temps = live_temporaries(func.chunk, pc, active)
    if temp_index <= 0 || temp_index > temps.length() {
      return Ok([@types.Value::Nil])
    }
    reg_idx = temps[temp_index - 1]
  }
  if reg_idx < 0 || reg_idx >= regs.length() {
    return Ok([@types.Value::Nil])
  }
  if is_boxed_local(func.chunk, reg_idx) {
    match regs[reg_idx] {
      @types.Value::Table(table) => {
        table.set(@types.Value::Number(1.0), new_value)
      }
      _ => regs[reg_idx] = new_value
    }
  } else {
    regs[reg_idx] = new_value
  }
  Ok([@types.Value::String(name)])
}

///|
///|
fn lua_upvalue_index(func : LuaFunction, index : Int) -> Int? {
  if index <= 0 {
    return None
  }
  let idx = index - 1
  if idx < 0 || idx >= func.chunk.upvalue_names.length() {
    None
  } else {
    Some(idx)
  }
}

///|
fn builtin_debug_getupvalue(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("debug.getupvalue expects function and index"))
  }
  let func_ref = match args[0] {
    @types.Value::Function(func_ref) => func_ref
    _ => return Err(VmError::RuntimeError("debug.getupvalue expects a function"))
  }
  let index = match require_number(args[1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  if index <= 0 {
    return Ok([@types.Value::Nil])
  }
  match runtime.get_function(func_ref) {
    Some(FunctionKind::Lua(func)) => {
      let idx = match lua_upvalue_index(func, index) {
        Some(value) => value
        None => return Ok([@types.Value::Nil])
      }
      if idx < 0 || idx >= func.upvalues.length() || idx >= func.chunk.upvalue_names.length() {
        return Ok([@types.Value::Nil])
      }
      let name = func.chunk.upvalue_names[idx]
      let value = match func.upvalues[idx] {
        @types.Value::Table(box) => box.get(@types.Value::Number(1.0))
        _ => func.upvalues[idx]
      }
      Ok([@types.Value::String(name), value])
    }
    _ => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_debug_setupvalue(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 3 {
    return Err(VmError::RuntimeError("debug.setupvalue expects function, index, value"))
  }
  let func_ref = match args[0] {
    @types.Value::Function(func_ref) => func_ref
    _ => return Err(VmError::RuntimeError("debug.setupvalue expects a function"))
  }
  let index = match require_number(args[1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let new_value = args[2]
  if index <= 0 {
    return Ok([@types.Value::Nil])
  }
  if func_ref.id < 0 || func_ref.id >= runtime.functions.length() {
    return Ok([@types.Value::Nil])
  }
  match runtime.functions[func_ref.id] {
    FunctionKind::Lua(func) => {
      let idx = match lua_upvalue_index(func, index) {
        Some(value) => value
        None => return Ok([@types.Value::Nil])
      }
      if idx < 0 || idx >= func.upvalues.length() || idx >= func.chunk.upvalue_names.length() {
        return Ok([@types.Value::Nil])
      }
      match func.upvalues[idx] {
        @types.Value::Table(box) => {
          box.set(@types.Value::Number(1.0), new_value)
        }
        _ => func.upvalues[idx] = new_value
      }
      let name = func.chunk.upvalue_names[idx]
      Ok([@types.Value::String(name)])
    }
    _ => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_debug_getregistry(
  runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  Ok([@types.Value::Table(runtime.registry)])
}

///|
fn builtin_debug_traceback(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let mut arg_idx = 0
  let mut call_stack = runtime.call_stack
  let mut func_stack = runtime.func_stack
  let mut last_yield : String? = None
  let mut use_thread = false
  let mut thread_is_current = false
  if args.length() > 0 {
    match args[0] {
      @types.Value::Table(table) => {
        match runtime.coroutines.get(table.id()) {
          Some(state) => {
            use_thread = true
            match runtime.current_coroutine {
              Some(current) if current.id() == table.id() => {
                thread_is_current = true
                call_stack = runtime.call_stack
                func_stack = runtime.func_stack
                last_yield = None
              }
              _ => {
                call_stack = state.call_stack
                func_stack = state.func_stack
                last_yield = state.last_yield_from
                match state.last_error_stack {
                  Some(snapshot) => {
                    call_stack = snapshot.frames
                    func_stack = snapshot.funcs
                  }
                  None => ()
                }
              }
            }
            arg_idx = 1
          }
          None => ()
        }
      }
      _ => ()
    }
  }
  match runtime.last_error_stack {
    Some(snapshot) if !use_thread || thread_is_current => {
      call_stack = snapshot.frames
      func_stack = snapshot.funcs
    }
    _ => ()
  }
  if arg_idx < args.length() {
    match args[arg_idx] {
      @types.Value::String(_) => ()
      @types.Value::Nil => ()
      _ => return Ok([args[arg_idx]])
    }
  }
  let mut message = ""
  let mut has_message = false
  if args.length() > arg_idx {
    match args[arg_idx] {
      @types.Value::String(text) => {
        message = text
        has_message = true
        arg_idx = arg_idx + 1
      }
      @types.Value::Nil => {
        arg_idx = arg_idx + 1
      }
      _ => {
        arg_idx = arg_idx + 1
      }
    }
  }
  let mut skip = if use_thread && !thread_is_current { 0 } else { 1 }
  if args.length() > arg_idx {
    match args[arg_idx] {
      @types.Value::Number(n) => {
        let raw = n.to_int()
        skip = if raw < 0 { 0 } else { raw }
      }
      _ => ()
    }
  }
  let mut out = ""
  if has_message && message.length() > 0 {
    out = message
    out = out + "\n"
  }
  out = out + "stack traceback:"
  match last_yield {
    Some(name) => {
      out = out + "\n\t[C]: in function '" + name + "'"
    }
    None => ()
  }
  let mut idx = call_stack.length() - 1 - skip
  while idx >= 0 {
    let frame = call_stack[idx]
    let func_ref = func_stack[idx]
    let line = if frame.current_line > 0 { frame.current_line } else { 0 }
    let mut line_text = ""
    if frame.tail_call {
      line_text = "\t(...tail call...)"
    } else {
      match runtime.get_function(func_ref) {
        Some(FunctionKind::Native(_)) => {
          match frame.name {
            Some(name) => line_text = "\t[C]: in function '" + name + "'"
            None => line_text = "\t[C]: in ?"
          }
        }
        Some(FunctionKind::Lua(func)) => {
          let source = resolve_function_source(runtime, func_ref)
          let short_src = short_src_for_source(source)
          if frame.is_main {
            line_text =
              "\t" + short_src + ":" + line.to_string() + ": in main chunk"
          } else {
            match frame.name {
              Some(name) =>
                line_text =
                  "\t" + short_src + ":" + line.to_string() + ": in function '" + name + "'"
              None => {
                let line_def = func.chunk.line_defined
                line_text =
                  "\t" +
                  short_src +
                  ":" +
                  line.to_string() +
                  ": in function <" +
                  short_src +
                  ":" +
                  line_def.to_string() +
                  ">"
              }
            }
          }
        }
        None => line_text = "\t[unknown]"
      }
    }
    out = out + "\n" + line_text
    idx = idx - 1
  }
  Ok([@types.Value::String(out)])
}

///|
fn install_debug_lib(runtime : Runtime) -> Unit {
  let table = @types.Table::new()
  let get_ref = runtime.register_native_value(builtin_debug_getmetatable)
  let set_ref = runtime.register_native_value(builtin_debug_setmetatable)
  let getfenv_ref = runtime.register_native_value(builtin_getfenv)
  let setfenv_ref = runtime.register_native_value(builtin_setfenv)
  let info_ref = runtime.register_native_value(builtin_debug_getinfo)
  let sethook_ref = runtime.register_native_value(builtin_debug_sethook)
  let gethook_ref = runtime.register_native_value(builtin_debug_gethook)
  let getlocal_ref = runtime.register_native_value(builtin_debug_getlocal)
  let setlocal_ref = runtime.register_native_value(builtin_debug_setlocal)
  let getupvalue_ref = runtime.register_native_value(builtin_debug_getupvalue)
  let setupvalue_ref = runtime.register_native_value(builtin_debug_setupvalue)
  let getregistry_ref = runtime.register_native_value(builtin_debug_getregistry)
  let traceback_ref = runtime.register_native_value(builtin_debug_traceback)
  table.set(@types.Value::String("getmetatable"), @types.Value::Function(get_ref))
  table.set(@types.Value::String("setmetatable"), @types.Value::Function(set_ref))
  table.set(@types.Value::String("getfenv"), @types.Value::Function(getfenv_ref))
  table.set(@types.Value::String("setfenv"), @types.Value::Function(setfenv_ref))
  table.set(@types.Value::String("getinfo"), @types.Value::Function(info_ref))
  table.set(@types.Value::String("sethook"), @types.Value::Function(sethook_ref))
  table.set(@types.Value::String("gethook"), @types.Value::Function(gethook_ref))
  table.set(@types.Value::String("getlocal"), @types.Value::Function(getlocal_ref))
  table.set(@types.Value::String("setlocal"), @types.Value::Function(setlocal_ref))
  table.set(@types.Value::String("getupvalue"), @types.Value::Function(getupvalue_ref))
  table.set(@types.Value::String("setupvalue"), @types.Value::Function(setupvalue_ref))
  table.set(@types.Value::String("getregistry"), @types.Value::Function(getregistry_ref))
  table.set(@types.Value::String("traceback"), @types.Value::Function(traceback_ref))
  runtime.globals.set(@types.Value::String("debug"), @types.Value::Table(table))
}

///|
fn install_table_lib(runtime : Runtime) -> Unit {
  let table = @types.Table::new()
  let getn_ref = runtime.register_native_value(builtin_table_getn)
  let insert_ref = runtime.register_native_value(builtin_table_insert)
  let remove_ref = runtime.register_native_value(builtin_table_remove)
  let concat_ref = runtime.register_native_value(builtin_table_concat)
  let sort_ref = runtime.register_native_value(builtin_table_sort)
  let maxn_ref = runtime.register_native_value(builtin_table_maxn)
  let foreach_ref = runtime.register_native_value(builtin_table_foreach)
  let foreachi_ref = runtime.register_native_value(builtin_table_foreachi)
  table.set(@types.Value::String("getn"), @types.Value::Function(getn_ref))
  table.set(@types.Value::String("insert"), @types.Value::Function(insert_ref))
  table.set(@types.Value::String("remove"), @types.Value::Function(remove_ref))
  table.set(@types.Value::String("concat"), @types.Value::Function(concat_ref))
  table.set(@types.Value::String("sort"), @types.Value::Function(sort_ref))
  table.set(@types.Value::String("maxn"), @types.Value::Function(maxn_ref))
  table.set(@types.Value::String("foreach"), @types.Value::Function(foreach_ref))
  table.set(@types.Value::String("foreachi"), @types.Value::Function(foreachi_ref))
  runtime.globals.set(@types.Value::String("table"), @types.Value::Table(table))
}

///|
fn builtin_table_getn(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("table.getn expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(table.len().to_double())])
}

///|
fn builtin_table_insert(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("table.insert expects a table and value"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let len = table.len()
  let (pos, value) = if args.length() == 2 {
    (len + 1, args[1])
  } else {
    let idx = match require_number(args[1]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
    (idx, args[2])
  }
  let mut i = len + 1
  while i > pos {
    let prev = table.get(@types.Value::Number((i - 1).to_double()))
    table.set(@types.Value::Number(i.to_double()), prev)
    i = i - 1
  }
  table.set(@types.Value::Number(pos.to_double()), value)
  Ok([@types.Value::Nil])
}

///|
fn builtin_table_remove(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("table.remove expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let len = table.len()
  if len == 0 {
    return Ok([@types.Value::Nil])
  }
  let pos = if args.length() > 1 {
    match require_number(args[1]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    len
  }
  if pos < 1 || pos > len {
    return Ok([@types.Value::Nil])
  }
  let removed = table.get(@types.Value::Number(pos.to_double()))
  let mut i = pos
  while i < len {
    let next = table.get(@types.Value::Number((i + 1).to_double()))
    table.set(@types.Value::Number(i.to_double()), next)
    i = i + 1
  }
  table.set(@types.Value::Number(len.to_double()), @types.Value::Nil)
  Ok([removed])
}

///|
fn table_value_to_string(value : @types.Value) -> Result[String, VmError] {
  match value {
    @types.Value::String(text) => Ok(text)
    @types.Value::Number(n) => Ok(n.to_string())
    _ => Err(VmError::RuntimeError("invalid value for table.concat"))
  }
}

///|
fn builtin_table_concat(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("table.concat expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let sep = if args.length() > 1 {
    match require_string(args[1]) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
  } else {
    ""
  }
  let start = if args.length() > 2 {
    match require_number(args[2]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    1
  }
  let end_idx = if args.length() > 3 {
    match require_number(args[3]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    table.len()
  }
  if end_idx < start {
    return Ok([@types.Value::String("")])
  }
  let sb = StringBuilder::new()
  let mut first = true
  for i in start..=end_idx {
    let value = table.get(@types.Value::Number(i.to_double()))
    let text = match table_value_to_string(value) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
    if first {
      first = false
    } else {
      sb.write_string(sep)
    }
    sb.write_string(text)
  }
  Ok([@types.Value::String(sb.to_string())])
}

///|
fn builtin_table_maxn(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("table.maxn expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let mut max_val = 0.0
  let mut key : @types.Value = @types.Value::Nil
  while true {
    match table.next_pair(key) {
      Some((next_key, _)) => {
        if next_key is @types.Value::Number(n) && n > max_val {
          max_val = n
        }
        key = next_key
      }
      None => break
    }
  }
  Ok([@types.Value::Number(max_val)])
}

///|
fn builtin_table_foreach(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("table.foreach expects table and function"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let func = match args[1] {
    @types.Value::Function(func_ref) => @types.Value::Function(func_ref)
    _ => return Err(VmError::RuntimeError("table.foreach expects a function"))
  }
  let mut key : @types.Value = @types.Value::Nil
  while true {
    match table.next_pair(key) {
      Some((next_key, value)) => {
        let results : Result[Array[@types.Value], VmError] =
          try? call_function(runtime, func, [next_key, value])
        match results {
          Ok(values) => {
            if values.length() > 0 && !(values[0] is @types.Value::Nil) {
              return Ok([values[0]])
            }
          }
          Err(err) => return Err(err)
        }
        key = next_key
      }
      None => break
    }
  }
  Ok([@types.Value::Nil])
}

///|
fn builtin_table_foreachi(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("table.foreachi expects table and function"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let func = match args[1] {
    @types.Value::Function(func_ref) => @types.Value::Function(func_ref)
    _ => return Err(VmError::RuntimeError("table.foreachi expects a function"))
  }
  let len = table.len()
  for i in 1..=len {
    let value = table.get(@types.Value::Number(i.to_double()))
    let results : Result[Array[@types.Value], VmError] =
      try? call_function(
        runtime,
        func,
        [@types.Value::Number(i.to_double()), value],
      )
    match results {
      Ok(values) => {
        if values.length() > 0 && !(values[0] is @types.Value::Nil) {
          return Ok([values[0]])
        }
      }
      Err(err) => return Err(err)
    }
  }
  Ok([@types.Value::Nil])
}

///|
fn table_sort_compare(
  runtime : Runtime,
  comp : @types.Value?,
  left : @types.Value,
  right : @types.Value,
) -> Result[Bool, VmError] {
  match comp {
    Some(@types.Value::Function(func_ref)) => {
      let results : Result[Array[@types.Value], VmError] =
        try? call_function(runtime, @types.Value::Function(func_ref), [left, right])
      match results {
        Ok(values) =>
          if values.length() == 0 { Ok(false) } else { Ok(@types.Value::is_truthy(values[0])) }
        Err(err) => Err(err)
      }
    }
    Some(_) => Err(VmError::RuntimeError("table.sort expects a function"))
    None => {
      let result : Result[Bool, VmError] = try? compare_lt(runtime, left, right)
      result
    }
  }
}

///|
fn table_sort_range(
  runtime : Runtime,
  values : Array[@types.Value],
  lo : Int,
  hi : Int,
  comp : @types.Value?,
) -> Result[Unit, VmError] {
  if lo >= hi {
    return Ok(())
  }
  let pivot = values[(lo + hi) / 2]
  let mut i = lo
  let mut j = hi
  while i <= j {
    while i <= hi {
      let less = match table_sort_compare(runtime, comp, values[i], pivot) {
        Ok(value) => value
        Err(err) => return Err(err)
      }
      if !less {
        break
      }
      i = i + 1
    }
    while j >= lo {
      let less = match table_sort_compare(runtime, comp, pivot, values[j]) {
        Ok(value) => value
        Err(err) => return Err(err)
      }
      if !less {
        break
      }
      j = j - 1
    }
    if i <= j {
      let tmp = values[i]
      values[i] = values[j]
      values[j] = tmp
      i = i + 1
      j = j - 1
    }
  }
  if lo < j {
    let res = table_sort_range(runtime, values, lo, j, comp)
    match res {
      Ok(_) => ()
      Err(err) => return Err(err)
    }
  }
  if i < hi {
    let res = table_sort_range(runtime, values, i, hi, comp)
    match res {
      Ok(_) => ()
      Err(err) => return Err(err)
    }
  }
  Ok(())
}

///|
fn builtin_table_sort(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("table.sort expects a table"))
  }
  let table = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let comp =
    if args.length() > 1 && !(args[1] is @types.Value::Nil) {
      Some(args[1])
    } else {
      None
    }
  let len = table.len()
  if len <= 1 {
    return Ok([@types.Value::Nil])
  }
  let values : Array[@types.Value] = []
  for i in 1..=len {
    values.push(table.get(@types.Value::Number(i.to_double())))
  }
  let res = table_sort_range(runtime, values, 0, len - 1, comp)
  match res {
    Ok(_) => ()
    Err(err) => return Err(err)
  }
  for i in 0..<len {
    table.set(@types.Value::Number((i + 1).to_double()), values[i])
  }
  Ok([@types.Value::Nil])
}

///|
fn install_package_lib(runtime : Runtime) -> Unit {
  let pkg_table = @types.Table::new()
  let seeall_ref = runtime.register_native_value(builtin_package_seeall)
  let loadlib_ref = runtime.register_native_value(builtin_package_loadlib)
  pkg_table.set(@types.Value::String("path"), @types.Value::String("./?.lua"))
  pkg_table.set(@types.Value::String("cpath"), @types.Value::String(""))
  let loaded = @types.Table::new()
  let preload = @types.Table::new()
  pkg_table.set(@types.Value::String("loaded"), @types.Value::Table(loaded))
  pkg_table.set(@types.Value::String("preload"), @types.Value::Table(preload))
  pkg_table.set(@types.Value::String("seeall"), @types.Value::Function(seeall_ref))
  pkg_table.set(@types.Value::String("loadlib"), @types.Value::Function(loadlib_ref))
  runtime.registry.set(@types.Value::String("_PACKAGE"), @types.Value::Table(pkg_table))
  runtime.registry.set(@types.Value::String("_LOADED"), @types.Value::Table(loaded))
  runtime.registry.set(@types.Value::String("_PRELOAD"), @types.Value::Table(preload))
  runtime.globals.set(@types.Value::String("package"), @types.Value::Table(pkg_table))
  runtime.globals.set(@types.Value::String("_G"), @types.Value::Table(runtime.globals))
  let coroutine_value = runtime.globals.get(@types.Value::String("coroutine"))
  if coroutine_value is @types.Value::Nil {
    let co_table = @types.Table::new()
    runtime.globals.set(@types.Value::String("coroutine"), @types.Value::Table(co_table))
  }
  let lib_names = ["string", "table", "math", "io", "os", "debug", "coroutine"]
  for name in lib_names {
    let value = runtime.globals.get(@types.Value::String(name))
    if !(value is @types.Value::Nil) {
      loaded.set(@types.Value::String(name), value)
    }
  }
}

///|
fn install_coroutine_lib(runtime : Runtime) -> Unit {
  let table = match runtime.globals.get(@types.Value::String("coroutine")) {
    @types.Value::Table(value) => value
    _ => @types.Table::new()
  }
  let create_ref = runtime.register_native_value(builtin_coroutine_create)
  let resume_ref = runtime.register_native_value(builtin_coroutine_resume)
  let running_ref = runtime.register_native_value(builtin_coroutine_running)
  let status_ref = runtime.register_native_value(builtin_coroutine_status)
  let wrap_ref = runtime.register_native_value(builtin_coroutine_wrap)
  let yield_ref = runtime.register_native_value(builtin_coroutine_yield)
  table.set(@types.Value::String("create"), @types.Value::Function(create_ref))
  table.set(@types.Value::String("resume"), @types.Value::Function(resume_ref))
  table.set(@types.Value::String("running"), @types.Value::Function(running_ref))
  table.set(@types.Value::String("status"), @types.Value::Function(status_ref))
  table.set(@types.Value::String("wrap"), @types.Value::Function(wrap_ref))
  table.set(@types.Value::String("yield"), @types.Value::Function(yield_ref))
  ignore(ensure_coroutine_metatable(runtime))
  runtime.globals.set(@types.Value::String("coroutine"), @types.Value::Table(table))
}

///|
fn install_string_lib(runtime : Runtime) -> Unit {
  let table = @types.Table::new()
  let len_ref = runtime.register_native_value(builtin_string_len)
  let byte_ref = runtime.register_native_value(builtin_string_byte)
  let char_ref = runtime.register_native_value(builtin_string_char)
  let sub_ref = runtime.register_native_value(builtin_string_sub)
  let find_ref = runtime.register_native_value(builtin_string_find)
  let match_ref = runtime.register_native_value(builtin_string_match)
  let gmatch_ref = runtime.register_native_value(builtin_string_gmatch)
  let gsub_ref = runtime.register_native_value(builtin_string_gsub)
  let format_ref = runtime.register_native_value(builtin_string_format)
  let dump_ref = runtime.register_native_value(builtin_string_dump)
  let rep_ref = runtime.register_native_value(builtin_string_rep)
  let lower_ref = runtime.register_native_value(builtin_string_lower)
  let upper_ref = runtime.register_native_value(builtin_string_upper)
  let rev_ref = runtime.register_native_value(builtin_string_reverse)
  table.set(@types.Value::String("len"), @types.Value::Function(len_ref))
  table.set(@types.Value::String("byte"), @types.Value::Function(byte_ref))
  table.set(@types.Value::String("char"), @types.Value::Function(char_ref))
  table.set(@types.Value::String("sub"), @types.Value::Function(sub_ref))
  table.set(@types.Value::String("find"), @types.Value::Function(find_ref))
  table.set(@types.Value::String("match"), @types.Value::Function(match_ref))
  table.set(@types.Value::String("gmatch"), @types.Value::Function(gmatch_ref))
  table.set(@types.Value::String("gfind"), @types.Value::Function(gmatch_ref))
  table.set(@types.Value::String("gsub"), @types.Value::Function(gsub_ref))
  table.set(@types.Value::String("format"), @types.Value::Function(format_ref))
  table.set(@types.Value::String("dump"), @types.Value::Function(dump_ref))
  table.set(@types.Value::String("rep"), @types.Value::Function(rep_ref))
  table.set(@types.Value::String("lower"), @types.Value::Function(lower_ref))
  table.set(@types.Value::String("upper"), @types.Value::Function(upper_ref))
  table.set(@types.Value::String("reverse"), @types.Value::Function(rev_ref))
  runtime.globals.set(@types.Value::String("string"), @types.Value::Table(table))
  let meta = @types.Table::new()
  meta.set(@types.Value::String("__index"), @types.Value::Table(table))
  runtime.set_type_metatable("string", Some(meta))
}

///|
fn install_math_lib(runtime : Runtime) -> Unit {
  let table = @types.Table::new()
  let abs_ref = runtime.register_native_value(builtin_math_abs)
  let max_ref = runtime.register_native_value(builtin_math_max)
  let min_ref = runtime.register_native_value(builtin_math_min)
  let floor_ref = runtime.register_native_value(builtin_math_floor)
  let ceil_ref = runtime.register_native_value(builtin_math_ceil)
  let sin_ref = runtime.register_native_value(builtin_math_sin)
  let cos_ref = runtime.register_native_value(builtin_math_cos)
  let tan_ref = runtime.register_native_value(builtin_math_tan)
  let asin_ref = runtime.register_native_value(builtin_math_asin)
  let acos_ref = runtime.register_native_value(builtin_math_acos)
  let atan_ref = runtime.register_native_value(builtin_math_atan)
  let atan2_ref = runtime.register_native_value(builtin_math_atan2)
  let deg_ref = runtime.register_native_value(builtin_math_deg)
  let rad_ref = runtime.register_native_value(builtin_math_rad)
  let sqrt_ref = runtime.register_native_value(builtin_math_sqrt)
  let log_ref = runtime.register_native_value(builtin_math_log)
  let log10_ref = runtime.register_native_value(builtin_math_log10)
  let exp_ref = runtime.register_native_value(builtin_math_exp)
  let modf_ref = runtime.register_native_value(builtin_math_modf)
  let frexp_ref = runtime.register_native_value(builtin_math_frexp)
  let ldexp_ref = runtime.register_native_value(builtin_math_ldexp)
  let sinh_ref = runtime.register_native_value(builtin_math_sinh)
  let cosh_ref = runtime.register_native_value(builtin_math_cosh)
  let tanh_ref = runtime.register_native_value(builtin_math_tanh)
  let pow_ref = runtime.register_native_value(builtin_math_pow)
  let mod_ref = runtime.register_native_value(builtin_math_mod)
  let random_ref = runtime.register_native_value(builtin_math_random)
  let randomseed_ref = runtime.register_native_value(builtin_math_randomseed)
  table.set(@types.Value::String("abs"), @types.Value::Function(abs_ref))
  table.set(@types.Value::String("max"), @types.Value::Function(max_ref))
  table.set(@types.Value::String("min"), @types.Value::Function(min_ref))
  table.set(@types.Value::String("floor"), @types.Value::Function(floor_ref))
  table.set(@types.Value::String("ceil"), @types.Value::Function(ceil_ref))
  table.set(@types.Value::String("sin"), @types.Value::Function(sin_ref))
  table.set(@types.Value::String("cos"), @types.Value::Function(cos_ref))
  table.set(@types.Value::String("tan"), @types.Value::Function(tan_ref))
  table.set(@types.Value::String("asin"), @types.Value::Function(asin_ref))
  table.set(@types.Value::String("acos"), @types.Value::Function(acos_ref))
  table.set(@types.Value::String("atan"), @types.Value::Function(atan_ref))
  table.set(@types.Value::String("atan2"), @types.Value::Function(atan2_ref))
  table.set(@types.Value::String("deg"), @types.Value::Function(deg_ref))
  table.set(@types.Value::String("rad"), @types.Value::Function(rad_ref))
  table.set(@types.Value::String("sqrt"), @types.Value::Function(sqrt_ref))
  table.set(@types.Value::String("log"), @types.Value::Function(log_ref))
  table.set(@types.Value::String("log10"), @types.Value::Function(log10_ref))
  table.set(@types.Value::String("exp"), @types.Value::Function(exp_ref))
  table.set(@types.Value::String("modf"), @types.Value::Function(modf_ref))
  table.set(@types.Value::String("frexp"), @types.Value::Function(frexp_ref))
  table.set(@types.Value::String("ldexp"), @types.Value::Function(ldexp_ref))
  table.set(@types.Value::String("sinh"), @types.Value::Function(sinh_ref))
  table.set(@types.Value::String("cosh"), @types.Value::Function(cosh_ref))
  table.set(@types.Value::String("tanh"), @types.Value::Function(tanh_ref))
  table.set(@types.Value::String("pow"), @types.Value::Function(pow_ref))
  table.set(@types.Value::String("mod"), @types.Value::Function(mod_ref))
  table.set(@types.Value::String("random"), @types.Value::Function(random_ref))
  table.set(@types.Value::String("randomseed"), @types.Value::Function(randomseed_ref))
  table.set(@types.Value::String("pi"), @types.Value::Number(@math.PI))
  table.set(@types.Value::String("huge"), @types.Value::Number(@double.infinity))
  runtime.globals.set(@types.Value::String("math"), @types.Value::Table(table))
}

///|
fn install_os_lib(runtime : Runtime) -> Unit {
  let table = @types.Table::new()
  let time_ref = runtime.register_native_value(builtin_os_time)
  let date_ref = runtime.register_native_value(builtin_os_date)
  let difftime_ref = runtime.register_native_value(builtin_os_difftime)
  let clock_ref = runtime.register_native_value(builtin_os_clock)
  let setlocale_ref = runtime.register_native_value(builtin_os_setlocale)
  let remove_ref = runtime.register_native_value(builtin_os_remove)
  let rename_ref = runtime.register_native_value(builtin_os_rename)
  let execute_ref = runtime.register_native_value(builtin_os_execute)
  let tmpname_ref = runtime.register_native_value(builtin_os_tmpname)
  table.set(@types.Value::String("time"), @types.Value::Function(time_ref))
  table.set(@types.Value::String("date"), @types.Value::Function(date_ref))
  table.set(@types.Value::String("difftime"), @types.Value::Function(difftime_ref))
  table.set(@types.Value::String("clock"), @types.Value::Function(clock_ref))
  table.set(@types.Value::String("setlocale"), @types.Value::Function(setlocale_ref))
  table.set(@types.Value::String("remove"), @types.Value::Function(remove_ref))
  table.set(@types.Value::String("rename"), @types.Value::Function(rename_ref))
  table.set(@types.Value::String("execute"), @types.Value::Function(execute_ref))
  table.set(@types.Value::String("tmpname"), @types.Value::Function(tmpname_ref))
  runtime.globals.set(@types.Value::String("os"), @types.Value::Table(table))
}

///|
fn install_io_lib(runtime : Runtime) -> Unit {
  let table = @types.Table::new()
  let write_ref = runtime.register_native_value(builtin_io_write)
  let output_ref = runtime.register_native_value(builtin_io_output)
  let close_ref = runtime.register_native_value(builtin_io_close)
  let input_ref = runtime.register_native_value(builtin_io_input)
  let read_ref = runtime.register_native_value(builtin_io_read)
  let open_ref = runtime.register_native_value(builtin_io_open)
  let type_ref = runtime.register_native_value(builtin_io_type)
  let lines_ref = runtime.register_native_value(builtin_io_lines)
  let flush_ref = runtime.register_native_value(builtin_io_flush)
  let tmpfile_ref = runtime.register_native_value(builtin_io_tmpfile)
  table.set(@types.Value::String("write"), @types.Value::Function(write_ref))
  table.set(@types.Value::String("output"), @types.Value::Function(output_ref))
  table.set(@types.Value::String("close"), @types.Value::Function(close_ref))
  table.set(@types.Value::String("input"), @types.Value::Function(input_ref))
  table.set(@types.Value::String("read"), @types.Value::Function(read_ref))
  table.set(@types.Value::String("open"), @types.Value::Function(open_ref))
  table.set(@types.Value::String("type"), @types.Value::Function(type_ref))
  table.set(@types.Value::String("lines"), @types.Value::Function(lines_ref))
  table.set(@types.Value::String("flush"), @types.Value::Function(flush_ref))
  table.set(@types.Value::String("tmpfile"), @types.Value::Function(tmpfile_ref))
  let stdin =
    create_io_handle(runtime, IoHandleKind::Stdin, None, "", true, false, false)
  let stdout =
    create_io_handle(runtime, IoHandleKind::Stdout, None, "", false, true, false)
  let stderr =
    create_io_handle(runtime, IoHandleKind::Stderr, None, "", false, true, false)
  table.set(@types.Value::String("stdin"), stdin)
  table.set(@types.Value::String("stdout"), stdout)
  table.set(@types.Value::String("stderr"), stderr)
  runtime.io_input_handle = stdin
  runtime.io_output_handle = stdout
  runtime.io_error_handle = stderr
  runtime.globals.set(@types.Value::String("io"), @types.Value::Table(table))
}

///|
fn builtin_string_len(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.len expects a string"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(text.length().to_double())])
}

///|
fn normalize_find_start(idx : Int, len : Int) -> Int {
  let mut value = idx
  if value < 0 {
    value = len + value + 1
  }
  if value < 1 {
    value = 1
  }
  if value > len + 1 {
    value = len + 1
  }
  value
}

///|
fn adjust_byte_index(idx : Int, len : Int) -> Int {
  if idx < 0 {
    len + idx + 1
  } else {
    idx
  }
}

///|
fn builtin_string_byte(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.byte expects a string"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let len = text.length()
  let start_raw = if args.length() > 1 {
    match require_number(args[1]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    1
  }
  let end_raw = if args.length() > 2 {
    match require_number(args[2]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    start_raw
  }
  let mut start = adjust_byte_index(start_raw, len)
  let mut end = adjust_byte_index(end_raw, len)
  if start < 1 {
    start = 1
  }
  if end > len {
    end = len
  }
  if start > end || start > len || end < 1 {
    return Ok([])
  }
  let chars = text.to_array()
  let out : Array[@types.Value] = []
  for i in start..=end {
    let code = chars[i - 1].to_int()
    out.push(@types.Value::Number(code.to_double()))
  }
  Ok(out)
}

///|
fn builtin_string_char(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::String("")])
  }
  let sb = StringBuilder::new()
  for arg in args {
    let value = match require_number(arg) {
      Ok(v) => v.to_int()
      Err(err) => return Err(err)
    }
    if value < 0 || value > 255 {
      return Err(VmError::RuntimeError("invalid byte"))
    }
    sb.write_char(value.unsafe_to_char())
  }
  Ok([@types.Value::String(sb.to_string())])
}

///|
fn normalize_start_index(idx : Int, len : Int) -> Int {
  let mut value = idx
  if value < 0 {
    value = len + value + 1
  }
  if value < 1 { 1 } else { value }
}

///|
fn normalize_end_index(idx : Int, len : Int) -> Int {
  let mut value = idx
  if value < 0 {
    value = len + value + 1
  }
  if value > len { len } else { value }
}

///|
fn builtin_string_sub(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("string.sub expects a string and index"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let len = text.length()
  let start = match require_number(args[1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let end_idx = if args.length() > 2 {
    match require_number(args[2]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    len
  }
  let sidx = normalize_start_index(start, len)
  let eidx = normalize_end_index(end_idx, len)
  if sidx > eidx {
    return Ok([@types.Value::String("")])
  }
  let slice_view : Result[StringView, Error] = try? text[(sidx - 1):eidx]
  match slice_view {
    Ok(view) => Ok([@types.Value::String(view.to_string())])
    Err(_) => Err(VmError::RuntimeError("string.sub failed"))
  }
}

///|
fn plain_find(text : String, pat : String, start : Int) -> (Int, Int)? {
  let hay = text.to_array()
  let needle = pat.to_array()
  let hay_len = hay.length()
  let needle_len = needle.length()
  if needle_len == 0 {
    let idx = start - 1
    return Some((idx, idx))
  }
  let mut idx = start - 1
  if idx < 0 {
    idx = 0
  }
  if idx + needle_len > hay_len {
    return None
  }
  let limit = hay_len - needle_len
  while idx <= limit {
    let mut ok = true
    let mut j = 0
    while j < needle_len {
      if hay[idx + j] != needle[j] {
        ok = false
        break
      }
      j = j + 1
    }
    if ok {
      return Some((idx, idx + needle_len))
    }
    idx = idx + 1
  }
  None
}

///|
fn match_capture_values(
  subject : String,
  result : MatchResult,
) -> Array[@types.Value] {
  if result.captures.length() == 0 {
    [@types.Value::String(substring_range(subject, result.start, result.end))]
  } else {
    let out : Array[@types.Value] = []
    for cap in result.captures {
      out.push(capture_to_value(subject, cap))
    }
    out
  }
}

///|
fn replacement_value_to_string(
  value : @types.Value,
) -> Result[String, VmError] {
  match value {
    @types.Value::String(text) => Ok(text)
    @types.Value::Number(n) => Ok(n.to_string())
    _ => Err(VmError::RuntimeError("invalid replacement"))
  }
}

///|
fn expand_replacement(
  subject : String,
  result : MatchResult,
  repl : String,
) -> Result[String, VmError] {
  let sb = StringBuilder::new()
  let chars = repl.to_array()
  let mut i = 0
  let has_caps = result.captures.length() > 0
  while i < chars.length() {
    let c = chars[i]
    if c != '%' {
      sb.write_char(c)
      i = i + 1
      continue
    }
    if i + 1 >= chars.length() {
      sb.write_char('%')
      break
    }
    let next = chars[i + 1]
    if next == '%' {
      sb.write_char('%')
      i = i + 2
      continue
    }
    if next.is_ascii_digit() {
      let idx = next.to_int() - '0'.to_int()
      let text =
        if idx == 0 {
          substring_range(subject, result.start, result.end)
        } else if has_caps {
          if idx > result.captures.length() {
            return Err(VmError::RuntimeError("invalid capture index"))
          }
          capture_to_string(subject, result.captures[idx - 1])
        } else {
          substring_range(subject, result.start, result.end)
        }
      sb.write_string(text)
      i = i + 2
      continue
    }
    sb.write_char(next)
    i = i + 2
  }
  Ok(sb.to_string())
}

///|
fn builtin_string_find(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("string.find expects string and pattern"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let pat = match require_string(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let start_raw = if args.length() > 2 {
    match require_number(args[2]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    1
  }
  let start = normalize_find_start(start_raw, text.length())
  let plain =
    args.length() > 3 && @types.Value::is_truthy(args[3])
  if plain {
    match plain_find(text, pat, start) {
      Some((s0, e0)) =>
        Ok([
          @types.Value::Number((s0 + 1).to_double()),
          @types.Value::Number(e0.to_double()),
        ])
      None => Ok([@types.Value::Nil])
    }
  } else {
    let result = pattern_search(text, pat, start)
    match result {
      Ok(Some(match_result)) => {
        let out : Array[@types.Value] = [
          @types.Value::Number((match_result.start + 1).to_double()),
          @types.Value::Number(match_result.end.to_double()),
        ]
        for cap in match_result.captures {
          out.push(capture_to_value(text, cap))
        }
        Ok(out)
      }
      Ok(None) => Ok([@types.Value::Nil])
      Err(err) => Err(err)
    }
  }
}

///|
fn builtin_string_match(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("string.match expects string and pattern"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let pat = match require_string(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let start_raw = if args.length() > 2 {
    match require_number(args[2]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    1
  }
  let start = normalize_find_start(start_raw, text.length())
  let result = pattern_search(text, pat, start)
  match result {
    Ok(Some(match_result)) => Ok(match_capture_values(text, match_result))
    Ok(None) => Ok([@types.Value::Nil])
    Err(err) => Err(err)
  }
}

///|
fn builtin_string_gmatch(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("string.gmatch expects string and pattern"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let pat = match require_string(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let text_len = text.length()
  let mut pos = 1
  let func = fn (_runtime : Runtime, _args : Array[@types.Value]) -> Result[Array[@types.Value], VmError] {
    if pos > text_len + 1 {
      return Ok([@types.Value::Nil])
    }
    let result = pattern_search(text, pat, pos)
    match result {
      Ok(Some(match_result)) => {
        let values = match_capture_values(text, match_result)
        if match_result.start == match_result.end {
          pos = match_result.end + 2
        } else {
          pos = match_result.end + 1
        }
        Ok(values)
      }
      Ok(None) => Ok([@types.Value::Nil])
      Err(err) => Err(err)
    }
  }
  let func_ref = runtime.register_native_value(func)
  Ok([@types.Value::Function(func_ref)])
}

///|
fn builtin_string_gsub(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 3 {
    return Err(VmError::RuntimeError("string.gsub expects string, pattern, repl"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let pat = match require_string(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let repl_value = args[2]
  let limit = if args.length() > 3 {
    match require_number(args[3]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    -1
  }
  let mut count = 0
  let mut pos = 1
  let sb = StringBuilder::new()
  let text_len = text.length()
  while pos <= text_len + 1 {
    if limit >= 0 && count >= limit {
      sb.write_string(substring_range(text, pos - 1, text_len))
      break
    }
    let result = pattern_search(text, pat, pos)
    match result {
      Ok(Some(match_result)) => {
        sb.write_string(substring_range(text, pos - 1, match_result.start))
        let replacement = match repl_value {
          @types.Value::String(repl) =>
            match expand_replacement(text, match_result, repl) {
              Ok(value) => value
              Err(err) => return Err(err)
            }
          @types.Value::Function(func_ref) => {
            let values = match_capture_values(text, match_result)
            let results : Result[Array[@types.Value], VmError] =
              try? call_function(runtime, @types.Value::Function(func_ref), values)
            match results {
              Ok(values) => {
                let is_empty = values.length() == 0
                let is_nil =
                  values.length() > 0 && values[0] is @types.Value::Nil
                let is_false =
                  values.length() > 0 && values[0] is @types.Value::Bool(false)
                if is_empty || is_nil || is_false {
                  substring_range(text, match_result.start, match_result.end)
                } else {
                  match replacement_value_to_string(values[0]) {
                    Ok(value) => value
                    Err(err) => return Err(err)
                  }
                }
              }
              Err(err) => return Err(err)
            }
          }
          @types.Value::Table(table) => {
            let key =
              if match_result.captures.length() == 0 {
                @types.Value::String(substring_range(text, match_result.start, match_result.end))
              } else {
                capture_to_value(text, match_result.captures[0])
              }
            let value_result : Result[@types.Value, VmError] =
              try? get_index_with_meta(
                runtime,
                @types.Value::Table(table),
                key,
                0,
                None,
              )
            let value = match value_result {
              Ok(value) => value
              Err(err) => return Err(err)
            }
            if value is @types.Value::Nil || value is @types.Value::Bool(false) {
              substring_range(text, match_result.start, match_result.end)
            } else {
              match replacement_value_to_string(value) {
                Ok(value) => value
                Err(err) => return Err(err)
              }
            }
          }
          _ => return Err(VmError::RuntimeError("invalid replacement"))
        }
        sb.write_string(replacement)
        count = count + 1
        if match_result.start == match_result.end {
          if match_result.end < text_len {
            sb.write_string(substring_range(text, match_result.end, match_result.end + 1))
          }
          pos = match_result.end + 2
        } else {
          pos = match_result.end + 1
        }
      }
      Ok(None) => {
        sb.write_string(substring_range(text, pos - 1, text_len))
        break
      }
      Err(err) => return Err(err)
    }
  }
  Ok([
    @types.Value::String(sb.to_string()),
    @types.Value::Number(count.to_double()),
  ])
}

///|
fn decimal_triplet(value : Int) -> String {
  let mut v = value
  if v < 0 {
    v = 0
  }
  let hundreds = v / 100
  let tens = (v / 10) % 10
  let ones = v % 10
  let sb = StringBuilder::new()
  sb.write_char('\\')
  sb.write_char(('0'.to_int() + hundreds).unsafe_to_char())
  sb.write_char(('0'.to_int() + tens).unsafe_to_char())
  sb.write_char(('0'.to_int() + ones).unsafe_to_char())
  sb.to_string()
}

///|
fn quote_string(text : String) -> String {
  let sb = StringBuilder::new()
  sb.write_char('"')
  let chars = text.to_array()
  for c in chars {
    if c == '"' || c == '\\' || c == '\n' {
      sb.write_char('\\')
      sb.write_char(c)
    } else if c == '\r' {
      sb.write_string("\\r")
    } else if c.to_int() == 0 {
      sb.write_string(decimal_triplet(0))
    } else {
      sb.write_char(c)
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
fn format_int_value(value : Double, base : Int, upper : Bool) -> String {
  let mut v = value.trunc().to_int()
  let mut sign = ""
  if v < 0 {
    sign = "-"
    v = -v
  }
  if v == 0 {
    return sign + "0"
  }
  let digits =
    if upper {
      "0123456789ABCDEF".to_array()
    } else {
      "0123456789abcdef".to_array()
    }
  let buf : Array[Char] = []
  let mut rem = v
  while rem > 0 {
    let d = rem % base
    buf.push(digits[d])
    rem = rem / base
  }
  let sb = StringBuilder::new()
  sb.write_string(sign)
  let mut i = buf.length() - 1
  while i >= 0 {
    sb.write_char(buf[i])
    i = i - 1
  }
  sb.to_string()
}

///|
fn split_raw_float(raw : String) -> (String, Int) {
  let chars = raw.to_array()
  let mut exp_idx = -1
  let mut i = 0
  while i < chars.length() {
    if chars[i] == 'e' || chars[i] == 'E' {
      exp_idx = i
      break
    }
    i = i + 1
  }
  let (mantissa, exp) =
    if exp_idx >= 0 {
      let left = substring_range(raw, 0, exp_idx)
      let exp_str = substring_range(raw, exp_idx + 1, chars.length())
      let exp_chars = exp_str.to_array()
      let mut exp_sign = 1
      let mut idx = 0
      if idx < exp_chars.length() {
        if exp_chars[idx] == '-' {
          exp_sign = -1
          idx = idx + 1
        } else if exp_chars[idx] == '+' {
          idx = idx + 1
        }
      }
      let mut exp_val = 0
      while idx < exp_chars.length() && exp_chars[idx].is_ascii_digit() {
        exp_val = exp_val * 10 + (exp_chars[idx].to_int() - '0'.to_int())
        idx = idx + 1
      }
      (left, exp_val * exp_sign)
    } else {
      (raw, 0)
    }
  let mchars = mantissa.to_array()
  let sb = StringBuilder::new()
  let mut dot_pos = -1
  let mut digit_count = 0
  for c in mchars {
    if c == '.' {
      dot_pos = digit_count
    } else if c.is_ascii_digit() {
      sb.write_char(c)
      digit_count = digit_count + 1
    }
  }
  let digits = sb.to_string()
  let pos =
    if dot_pos >= 0 {
      dot_pos + exp
    } else {
      digits.length() + exp
    }
  (digits, pos)
}

///|
fn format_float_fixed(value : Double, precision : Int) -> String {
  let mut sign = ""
  let mut abs_val = value
  if abs_val < 0.0 {
    sign = "-"
    abs_val = -abs_val
  }
  let raw = abs_val.to_string()
  let (digits, dec_pos) = split_raw_float(raw)
  let digits_len = digits.length()
  let mut int_part = ""
  let mut frac_part = ""
  if digits_len == 0 {
    int_part = "0"
    frac_part = ""
  } else if dec_pos <= 0 {
    int_part = "0"
    let zeros = String::make(-dec_pos, '0')
    frac_part = zeros + digits
  } else if dec_pos >= digits_len {
    let zeros = String::make(dec_pos - digits_len, '0')
    int_part = digits + zeros
    frac_part = ""
  } else {
    int_part = substring_range(digits, 0, dec_pos)
    frac_part = substring_range(digits, dec_pos, digits_len)
  }
  if precision < 0 {
    return sign + int_part
  }
  if precision == 0 {
    return sign + int_part
  }
  if frac_part.length() < precision {
    let zeros = String::make(precision - frac_part.length(), '0')
    frac_part = frac_part + zeros
  } else if frac_part.length() > precision {
    frac_part = substring_range(frac_part, 0, precision)
  }
  sign + int_part + "." + frac_part
}

///|
fn truncate_string(text : String, precision : Int?) -> String {
  match precision {
    Some(p) =>
      if p < text.length() {
        substring_range(text, 0, p)
      } else {
        text
      }
    None => text
  }
}

///|
fn apply_width(
  text : String,
  width : Int?,
  left : Bool,
  zero : Bool,
) -> String {
  match width {
    Some(w) => {
      if w <= text.length() {
        text
      } else {
        let pad_len = w - text.length()
        let pad_char = if zero && !left { '0' } else { ' ' }
        let pad = String::make(pad_len, pad_char)
        if left {
          text + pad
        } else if pad_char == '0' && text.has_prefix("-"[:]) {
          let rest = substring_range(text, 1, text.length())
          "-" + pad + rest
        } else {
          pad + text
        }
      }
    }
    None => text
  }
}

///|
fn builtin_string_format(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.format expects a format string"))
  }
  let fmt = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let chars = fmt.to_array()
  let sb = StringBuilder::new()
  let mut arg_idx = 1
  let mut i = 0
  while i < chars.length() {
    if chars[i] != '%' {
      sb.write_char(chars[i])
      i = i + 1
      continue
    }
    if i + 1 < chars.length() && chars[i + 1] == '%' {
      sb.write_char('%')
      i = i + 2
      continue
    }
    i = i + 1
    let mut left = false
    let mut zero = false
    while i < chars.length() {
      if chars[i] == '-' {
        left = true
        i = i + 1
        continue
      }
      if chars[i] == '0' {
        zero = true
        i = i + 1
        continue
      }
      break
    }
    let mut width : Int? = None
    let mut width_val = 0
    let mut has_width = false
    while i < chars.length() && chars[i].is_ascii_digit() {
      width_val = width_val * 10 + (chars[i].to_int() - '0'.to_int())
      has_width = true
      i = i + 1
    }
    if has_width {
      width = Some(width_val)
    }
    let mut precision : Int? = None
    if i < chars.length() && chars[i] == '.' {
      i = i + 1
      let mut prec_val = 0
      let mut has_prec = false
      while i < chars.length() && chars[i].is_ascii_digit() {
        prec_val = prec_val * 10 + (chars[i].to_int() - '0'.to_int())
        has_prec = true
        i = i + 1
      }
      precision = Some(if has_prec { prec_val } else { 0 })
    }
    if i >= chars.length() {
      break
    }
    let spec = chars[i]
    i = i + 1
    if arg_idx >= args.length() {
      return Err(VmError::RuntimeError("missing format argument"))
    }
    let piece =
      match spec {
        's' => {
          let text = truncate_string(value_to_string(args[arg_idx]), precision)
          arg_idx = arg_idx + 1
          apply_width(text, width, left, false)
        }
        'q' => {
          let text = value_to_string(args[arg_idx])
          arg_idx = arg_idx + 1
          apply_width(quote_string(text), width, left, false)
        }
        'c' => {
          let n = match require_number(args[arg_idx]) {
            Ok(value) => value.to_int()
            Err(err) => return Err(err)
          }
          if n < 0 || n > 255 {
            return Err(VmError::RuntimeError("invalid char"))
          }
          arg_idx = arg_idx + 1
          apply_width(String::make(1, n.unsafe_to_char()), width, left, false)
        }
        'd' | 'i' => {
          let n = match require_number(args[arg_idx]) {
            Ok(value) => value
            Err(err) => return Err(err)
          }
          arg_idx = arg_idx + 1
          apply_width(format_int_value(n, 10, false), width, left, zero)
        }
        'x' => {
          let n = match require_number(args[arg_idx]) {
            Ok(value) => value
            Err(err) => return Err(err)
          }
          arg_idx = arg_idx + 1
          apply_width(format_int_value(n, 16, false), width, left, zero)
        }
        'X' => {
          let n = match require_number(args[arg_idx]) {
            Ok(value) => value
            Err(err) => return Err(err)
          }
          arg_idx = arg_idx + 1
          apply_width(format_int_value(n, 16, true), width, left, zero)
        }
        'f' => {
          let n = match require_number(args[arg_idx]) {
            Ok(value) => value
            Err(err) => return Err(err)
          }
          arg_idx = arg_idx + 1
          let prec = match precision {
            Some(p) => p
            None => 6
          }
          apply_width(format_float_fixed(n, prec), width, left, zero)
        }
        _ => {
          let text = "%" + spec.to_string()
          apply_width(text, width, left, zero)
        }
      }
    sb.write_string(piece)
  }
  Ok([@types.Value::String(sb.to_string())])
}

///|
fn builtin_string_dump(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.dump expects a function"))
  }
  match args[0] {
    @types.Value::Function(func_ref) => {
      let marker = match runtime.function_sources.get(func_ref.id) {
        Some(source) => {
          let mut payload =
            dump_marker_prefix() +
            "S:" +
            source.length().to_string() +
            ":" +
            source
          match runtime.get_function_debug_source(func_ref) {
            Some(debug_source) => {
              payload =
                payload +
                "N:" +
                debug_source.length().to_string() +
                ":" +
                debug_source
            }
            None => ()
          }
          payload
        }
        None => dump_marker_prefix() + func_ref.id.to_string()
      }
      Ok([@types.Value::String(marker)])
    }
    _ => Err(VmError::RuntimeError("string.dump expects a function"))
  }
}

///|
fn builtin_string_rep(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("string.rep expects string and count"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let count = match require_number(args[1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  let sb = StringBuilder::new()
  for _ in 0..<count {
    sb.write_string(text)
  }
  Ok([@types.Value::String(sb.to_string())])
}

///|
fn builtin_string_lower(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.lower expects a string"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::String(text.to_lower())])
}

///|
fn builtin_string_upper(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.upper expects a string"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::String(text.to_upper())])
}

///|
fn builtin_string_reverse(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("string.reverse expects a string"))
  }
  let text = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::String(text.rev())])
}

///|
fn builtin_math_abs(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.abs expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(n.abs())])
}

///|
fn builtin_math_max(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.max expects values"))
  }
  let mut max_val = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  for i in 1..<args.length() {
    let n = match require_number(args[i]) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
    if n > max_val {
      max_val = n
    }
  }
  Ok([@types.Value::Number(max_val)])
}

///|
fn builtin_math_min(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.min expects values"))
  }
  let mut min_val = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  for i in 1..<args.length() {
    let n = match require_number(args[i]) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
    if n < min_val {
      min_val = n
    }
  }
  Ok([@types.Value::Number(min_val)])
}

///|
fn builtin_math_floor(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.floor expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(n.floor())])
}

///|
fn builtin_math_ceil(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.ceil expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(n.ceil())])
}

///|
fn builtin_math_sin(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("bad argument #1 to 'sin' (number expected)"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(_) =>
      return Err(VmError::RuntimeError("bad argument #1 to 'sin' (number expected)"))
  }
  Ok([@types.Value::Number(@math.sin(n))])
}

///|
fn builtin_math_cos(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.cos expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.cos(n))])
}

///|
fn builtin_math_tan(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.tan expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.tan(n))])
}

///|
fn builtin_math_asin(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.asin expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.asin(n))])
}

///|
fn builtin_math_acos(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.acos expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.acos(n))])
}

///|
fn builtin_math_atan(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.atan expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.atan(n))])
}

///|
fn builtin_math_atan2(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("math.atan2 expects two numbers"))
  }
  let y = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let x = match require_number(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.atan2(y, x))])
}

///|
fn builtin_math_deg(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.deg expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(n * 180.0 / @math.PI)])
}

///|
fn builtin_math_rad(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.rad expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(n * @math.PI / 180.0)])
}

///|
fn builtin_math_sqrt(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.sqrt expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(n.sqrt())])
}

///|
fn builtin_math_log(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.log expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  if args.length() > 1 {
    let base = match require_number(args[1]) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
    Ok([@types.Value::Number(@math.ln(n) / @math.ln(base))])
  } else {
    Ok([@types.Value::Number(@math.ln(n))])
  }
}

///|
fn builtin_math_log10(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.log10 expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.log10(n))])
}

///|
fn builtin_math_exp(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.exp expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.exp(n))])
}

///|
fn builtin_math_modf(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.modf expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let int_part = n.trunc()
  let frac = n - int_part
  Ok([
    @types.Value::Number(int_part),
    @types.Value::Number(frac),
  ])
}

///|
fn builtin_math_frexp(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.frexp expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  if n == 0.0 {
    return Ok([@types.Value::Number(0.0), @types.Value::Number(0.0)])
  }
  let abs_val = n.abs()
  let exp = @math.log2(abs_val).floor().to_int() + 1
  let mant = n / @math.pow(2.0, exp.to_double())
  Ok([
    @types.Value::Number(mant),
    @types.Value::Number(exp.to_double()),
  ])
}

///|
fn builtin_math_ldexp(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("math.ldexp expects two numbers"))
  }
  let m = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let e = match require_number(args[1]) {
    Ok(value) => value.to_int()
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.scalbn(m, e))])
}

///|
fn builtin_math_sinh(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.sinh expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.sinh(n))])
}

///|
fn builtin_math_cosh(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.cosh expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.cosh(n))])
}

///|
fn builtin_math_tanh(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("math.tanh expects a number"))
  }
  let n = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.tanh(n))])
}

///|
fn builtin_math_pow(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("math.pow expects two numbers"))
  }
  let a = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let b = match require_number(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(@math.pow(a, b))])
}

///|
fn builtin_math_mod(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("math.mod expects two numbers"))
  }
  let a = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let b = match require_number(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(a.mod(b))])
}

///|
fn builtin_math_randomseed(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let seed = if args.length() > 0 {
    match require_number(args[0]) {
      Ok(value) => value.to_int()
      Err(err) => return Err(err)
    }
  } else {
    1
  }
  runtime.rand_state = seed
  Ok([@types.Value::Number(seed.to_double())])
}

///|
fn next_rand(runtime : Runtime) -> Int {
  let state = runtime.rand_state.to_int64()
  let next = (state * 1103515245L + 12345L) % 2147483647L
  let value = next.to_int()
  runtime.rand_state = value
  value
}

///|
fn builtin_math_random(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let value = next_rand(runtime)
  if args.length() == 0 {
    let result = value.to_double() / 2147483647.0
    return Ok([@types.Value::Number(result)])
  }
  let low = if args.length() == 1 {
    1
  } else {
    match require_number(args[0]) {
      Ok(v) => v.to_int()
      Err(err) => return Err(err)
    }
  }
  let high = match require_number(args[args.length() - 1]) {
    Ok(v) => v.to_int()
    Err(err) => return Err(err)
  }
  if high < low {
    return Err(VmError::RuntimeError("math.random interval is empty"))
  }
  let span = high - low + 1
  let result = low + (value % span)
  Ok([@types.Value::Number(result.to_double())])
}

///|
priv enum ExecAction {
  Eval(String)
  Load(String)
}

///|
fn load_function_from_source(
  runtime : Runtime,
  source : String,
) -> Result[@types.FunctionRef, String] {
  let load_result = builtin_loadstring(runtime, [@types.Value::String(source)])
  match load_result {
    Ok(values) => {
      if values.length() == 0 {
        return Err("loadstring failed")
      }
      match values[0] {
        @types.Value::Function(func_ref) => Ok(func_ref)
        @types.Value::Nil => {
          let msg = if values.length() > 1 {
            match values[1] {
              @types.Value::String(text) => text
              _ => "loadstring failed"
            }
          } else {
            "loadstring failed"
          }
          Err(msg)
        }
        _ => Err("loadstring failed")
      }
    }
    Err(err) => Err(err.to_string())
  }
}

///|
fn try_exec_source(
  runtime : Runtime,
  source : String,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], String] {
  match load_function_from_source(runtime, source) {
    Ok(func_ref) => {
      let results : Result[Array[@types.Value], VmError] =
        try? call_function(runtime, @types.Value::Function(func_ref), args)
      match results {
        Ok(values) => Ok(values)
        Err(err) => Err(err.to_string())
      }
    }
    Err(msg) => Err(msg)
  }
}

///|
fn is_incomplete_error(message : String) -> Bool {
  message.contains("<eof>")
}

///|
fn strip_trailing_cr(line : String) -> String {
  let len = line.length()
  if len == 0 {
    return line
  }
  if line.code_unit_at(len - 1).to_int() != 13 {
    return line
  }
  let view : Result[StringView, Error] = try? line[0:len - 1]
  match view {
    Ok(part) => part.to_string()
    Err(_) => line
  }
}

///|
fn rewrite_equals_chunk(source : String) -> (String, Bool) {
  let len = source.length()
  let mut idx = 0
  while idx < len {
    let code = source.code_unit_at(idx).to_int()
    if code != 32 && code != 9 && code != 10 && code != 13 {
      break
    }
    idx = idx + 1
  }
  if idx < len && source.code_unit_at(idx).to_int() == 61 {
    let prefix_view : Result[StringView, Error] = try? source[0:idx]
    let rest_view : Result[StringView, Error] = try? source[idx + 1:]
    let prefix = match prefix_view {
      Ok(text) => text.to_string()
      Err(_) => ""
    }
    let rest = match rest_view {
      Ok(text) => text.to_string()
      Err(_) => ""
    }
    (prefix + "return " + rest, true)
  } else {
    (source, false)
  }
}

///|
fn run_interactive(
  runtime : Runtime,
  input : String,
  prompt : String,
  prompt2 : String,
) -> Bool {
  let mut buffer = ""
  let mut had_error = false
  let lines : Array[String] = []
  for line in input.split("\n") {
    lines.push(line.to_string())
  }
  let total = lines.length()
  for idx, line in lines {
    let cleaned = strip_trailing_cr(line)
    if buffer == "" {
      emit_stdout(runtime, prompt, false)
    } else {
      emit_stdout(runtime, prompt2, false)
    }
    buffer = buffer + cleaned + "\n"
    let (candidate, is_expr) = rewrite_equals_chunk(buffer)
    match try_exec_source(runtime, candidate, []) {
      Ok(values) => {
        if is_expr && values.length() > 0 {
          builtin_print(runtime, values) |> ignore
        }
        buffer = ""
      }
      Err(msg) => {
        let has_more = idx + 1 < total
        if is_incomplete_error(msg) || has_more {
          continue
        }
        had_error = true
        break
      }
    }
  }
  if buffer != "" {
    let (candidate, _) = rewrite_equals_chunk(buffer)
    match try_exec_source(runtime, candidate, []) {
      Ok(_) => ()
      Err(_) => had_error = true
    }
  }
  emit_stdout(runtime, "", true)
  !had_error
}

///|
fn tokenize_command(command : String) -> Array[String] {
  let tokens : Array[String] = []
  let mut current = ""
  let mut in_quote = false
  let mut quote_code = 0
  let len = command.length()
  let mut i = 0
  while i < len {
    let code = command.code_unit_at(i).to_int()
    let ch = code.unsafe_to_char()
    if in_quote {
      if code == quote_code {
        in_quote = false
      } else {
        current = current + "\{ch}"
      }
      i = i + 1
      continue
    }
    if code == 34 || code == 39 {
      in_quote = true
      quote_code = code
      i = i + 1
      continue
    }
    if ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' {
      if current != "" {
        tokens.push(current)
        current = ""
      }
      i = i + 1
      continue
    }
    if ch == '>' || ch == '<' {
      if current != "" {
        tokens.push(current)
        current = ""
      }
      tokens.push("\{ch}")
      i = i + 1
      continue
    }
    current = current + "\{ch}"
    i = i + 1
  }
  if current != "" {
    tokens.push(current)
  }
  tokens
}

///|
fn set_arg_table(
  runtime : Runtime,
  neg_tokens : Array[String],
  script_path : String?,
  script_args : Array[String],
) -> Unit {
  let table = @types.Table::new()
  let count = neg_tokens.length()
  for i in 0..<count {
    let idx = -(count - i)
    table.set(@types.Value::Number(idx.to_double()), @types.Value::String(neg_tokens[i]))
  }
  match script_path {
    Some(path) => {
      table.set(@types.Value::Number(0.0), @types.Value::String(path))
      for i in 0..<script_args.length() {
        table.set(
          @types.Value::Number((i + 1).to_double()),
          @types.Value::String(script_args[i]),
        )
      }
      update_package_path(runtime, path)
    }
    None => ()
  }
  runtime.globals.set(@types.Value::String("arg"), @types.Value::Table(table))
}

///|
fn dirname(path : String) -> String {
  let parts : Array[String] = []
  for part in path.split("/") {
    parts.push(part.to_string())
  }
  if parts.length() <= 1 {
    return "."
  }
  let last = parts.length() - 1
  let mut dir = ""
  let mut idx = 0
  while idx < last {
    let part = parts[idx]
    if part == "" {
      dir = "/"
    } else if dir == "" || dir == "/" {
      dir = dir + part
    } else {
      dir = dir + "/" + part
    }
    idx = idx + 1
  }
  if dir == "" {
    "."
  } else {
    dir
  }
}

///|
fn package_path_prefix(dir : String) -> String {
  if dir == "/" {
    "/?.lua;/?/init.lua;"
  } else {
    dir + "/?.lua;" + dir + "/?/init.lua;"
  }
}

///|
fn update_package_path(runtime : Runtime, script_path : String) -> Unit {
  let dir = dirname(script_path)
  let prefix = package_path_prefix(dir)
  match get_package_table(runtime) {
    Some(table) => {
      let current = match table.get(@types.Value::String("path")) {
        @types.Value::String(text) => text
        _ => ""
      }
      table.set(
        @types.Value::String("path"),
        @types.Value::String(prefix + current),
      )
    }
    None => ()
  }
}

///|
fn run_load_action(runtime : Runtime, name : String) -> Bool {
  match read_virtual_or_host(runtime, name) {
    Ok(content) => {
      let stripped = strip_shebang(content)
      match try_exec_source(runtime, stripped, []) {
        Ok(_) => true
        Err(_) => false
      }
    }
    Err(_) => {
      let require_value = runtime.globals.get(@types.Value::String("require"))
      match require_value {
        @types.Value::Function(_) => {
          let result : Result[Array[@types.Value], VmError] =
            try? call_function(runtime, require_value, [@types.Value::String(name)])
          match result {
            Ok(_) => true
            Err(_) => false
          }
        }
        _ => false
      }
    }
  }
}

///|
fn flush_io_output(runtime : Runtime) -> Unit {
  let handle_value = runtime.io_output_handle
  match io_handle_lookup(runtime, handle_value) {
    Some((_, handle)) => {
      if handle.closed {
        return
      }
      if handle.writable {
        match handle.path {
          Some(path) => runtime.virtual_files.set(path, handle.buf)
          None => ()
        }
      }
    }
    None => ()
  }
}

///|
fn builtin_os_tmpname(
  runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let mut counter = runtime.tmpname_counter
  while true {
    counter = counter + 1
    let name = "tmp_" + counter.to_string()
    match runtime.virtual_files.get(name) {
      Some(_) => ()
      None => {
        runtime.tmpname_counter = counter
        return Ok([@types.Value::String(name)])
      }
    }
  }
  Ok([@types.Value::Nil])
}

///|
fn builtin_os_execute(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 || args[0] is @types.Value::Nil {
    return Ok([@types.Value::Number(1.0)])
  }
  let command = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let tokens = tokenize_command(command)
  if tokens.length() == 0 {
    return Ok([@types.Value::Number(1.0)])
  }
  let actions : Array[ExecAction] = []
  let neg_tokens : Array[String] = [tokens[0]]
  let mut script_path : String? = None
  let script_args : Array[String] = []
  let mut stdin_path : String? = None
  let mut stdout_path : String? = None
  let mut interactive = false
  let mut version_flag = false
  let mut end_of_options = false
  let mut arg_mode = false
  let mut idx = 1
  while idx < tokens.length() {
    let tok = tokens[idx]
    if tok == ">" {
      if idx + 1 >= tokens.length() {
        return Ok([@types.Value::Number(1.0)])
      }
      stdout_path = Some(tokens[idx + 1])
      idx = idx + 2
      continue
    }
    if tok == "<" {
      if idx + 1 >= tokens.length() {
        return Ok([@types.Value::Number(1.0)])
      }
      stdin_path = Some(tokens[idx + 1])
      idx = idx + 2
      continue
    }
    if !arg_mode {
      if !end_of_options {
        if tok == "--" {
          neg_tokens.push(tok)
          end_of_options = true
          idx = idx + 1
          continue
        }
        if tok == "-i" {
          neg_tokens.push(tok)
          interactive = true
          idx = idx + 1
          continue
        }
        if tok == "-v" {
          neg_tokens.push(tok)
          version_flag = true
          idx = idx + 1
          continue
        }
        if tok == "-h" || tok == "-f" {
          neg_tokens.push(tok)
          return Ok([@types.Value::Number(1.0)])
        }
        if tok == "-e" {
          if idx + 1 >= tokens.length() {
            return Ok([@types.Value::Number(1.0)])
          }
          let chunk = tokens[idx + 1]
          neg_tokens.push(tok)
          neg_tokens.push(chunk)
          actions.push(ExecAction::Eval(chunk))
          idx = idx + 2
          continue
        }
        if tok.has_prefix("-e") {
          if tok.length() == 2 {
            return Ok([@types.Value::Number(1.0)])
          }
          let view : Result[StringView, Error] = try? tok[2:]
          let chunk = match view {
            Ok(text) => text.to_string()
            Err(_) => ""
          }
          neg_tokens.push(tok)
          actions.push(ExecAction::Eval(chunk))
          idx = idx + 1
          continue
        }
        if tok == "-l" {
          if idx + 1 >= tokens.length() {
            return Ok([@types.Value::Number(1.0)])
          }
          let name = tokens[idx + 1]
          neg_tokens.push(tok)
          neg_tokens.push(name)
          actions.push(ExecAction::Load(name))
          idx = idx + 2
          continue
        }
        if tok.has_prefix("-l") {
          if tok.length() == 2 {
            return Ok([@types.Value::Number(1.0)])
          }
          let view : Result[StringView, Error] = try? tok[2:]
          let name = match view {
            Ok(text) => text.to_string()
            Err(_) => ""
          }
          neg_tokens.push(tok)
          actions.push(ExecAction::Load(name))
          idx = idx + 1
          continue
        }
        if tok == "-" {
          script_path = Some(tok)
          arg_mode = true
          idx = idx + 1
          continue
        }
        if tok.has_prefix("-") {
          neg_tokens.push(tok)
          return Ok([@types.Value::Number(1.0)])
        }
      }
      script_path = Some(tok)
      arg_mode = true
      idx = idx + 1
      continue
    }
    script_args.push(tok)
    idx = idx + 1
  }
  let child = Runtime::new_with_virtual_files(runtime.virtual_files)
  match stdout_path {
    Some(path) => {
      child.stdout_path = Some(path)
      child.stdout_buffer = ""
    }
    None => ()
  }
  child.globals.set(@types.Value::String("arg"), @types.Value::Nil)
  for action in actions {
    let ok = match action {
      ExecAction::Eval(chunk) => {
        match try_exec_source(child, chunk, []) {
          Ok(_) => true
          Err(_) => false
        }
      }
      ExecAction::Load(name) => run_load_action(child, name)
    }
    if !ok {
      return Ok([@types.Value::Number(1.0)])
    }
  }
  if version_flag {
    emit_stdout(child, "Lua 5.1", true)
  }
  let arg_values : Array[@types.Value] = []
  for value in script_args {
    arg_values.push(@types.Value::String(value))
  }
  match script_path {
    Some(path) => {
      set_arg_table(child, neg_tokens, Some(path), script_args)
      let input_source = if path == "-" {
        match stdin_path {
          Some(input_path) => {
            match read_virtual_or_host(child, input_path) {
              Ok(content) => content
              Err(_) => return Ok([@types.Value::Number(1.0)])
            }
          }
          None => ""
        }
      } else {
        match read_virtual_or_host(child, path) {
          Ok(content) => content
          Err(_) => return Ok([@types.Value::Number(1.0)])
        }
      }
      let stripped = strip_shebang(input_source)
      let prompt_value = child.globals.get(@types.Value::String("_PROMPT"))
      let prompt = match prompt_value {
        @types.Value::String(text) => text
        _ => "> "
      }
      let prompt2_value = child.globals.get(@types.Value::String("_PROMPT2"))
      let prompt2 = match prompt2_value {
        @types.Value::String(text) => text
        _ => ">> "
      }
      let ok = if interactive {
        run_interactive(child, stripped, prompt, prompt2)
      } else {
        match try_exec_source(child, stripped, arg_values) {
          Ok(_) => true
          Err(_) => false
        }
      }
      if !ok {
        return Ok([@types.Value::Number(1.0)])
      }
    }
    None => {
      if interactive {
        let input_source = match stdin_path {
          Some(input_path) => {
            match read_virtual_or_host(child, input_path) {
              Ok(content) => content
              Err(_) => return Ok([@types.Value::Number(1.0)])
            }
          }
          None => ""
        }
        let prompt_value = child.globals.get(@types.Value::String("_PROMPT"))
        let prompt = match prompt_value {
          @types.Value::String(text) => text
          _ => "> "
        }
        let prompt2_value = child.globals.get(@types.Value::String("_PROMPT2"))
        let prompt2 = match prompt2_value {
          @types.Value::String(text) => text
          _ => ">> "
        }
        if !run_interactive(child, input_source, prompt, prompt2) {
          return Ok([@types.Value::Number(1.0)])
        }
      }
    }
  }
  flush_io_output(child)
  flush_stdout_buffer(child)
  match stdout_path {
    Some(path) => child.virtual_files.set(path, child.stdout_buffer)
    None => ()
  }
  Ok([@types.Value::Number(0.0)])
}

///|
fn is_leap_year(year : Int) -> Bool {
  if year % 4 != 0 {
    false
  } else if year % 100 != 0 {
    true
  } else {
    year % 400 == 0
  }
}

///|
fn days_in_year(year : Int) -> Int {
  if is_leap_year(year) { 366 } else { 365 }
}

///|
fn days_in_month(year : Int, month : Int) -> Int {
  match month {
    1 | 3 | 5 | 7 | 8 | 10 | 12 => 31
    4 | 6 | 9 | 11 => 30
    2 => if is_leap_year(year) { 29 } else { 28 }
    _ => 30
  }
}

///|
fn positive_mod(value : Int, modulus : Int) -> Int {
  let mut rem = value % modulus
  if rem < 0 {
    rem = rem + modulus
  }
  rem
}

///|
fn days_from_epoch(year : Int, month : Int, day : Int) -> Int {
  let mut days = 0
  if year >= 1970 {
    let mut y = 1970
    while y < year {
      days = days + days_in_year(y)
      y = y + 1
    }
  } else {
    let mut y = year
    while y < 1970 {
      days = days - days_in_year(y)
      y = y + 1
    }
  }
  let mut m = 1
  while m < month {
    days = days + days_in_month(year, m)
    m = m + 1
  }
  days + day - 1
}

///|
fn date_from_seconds(
  seconds : Int,
) -> (Int, Int, Int, Int, Int, Int, Int, Int) {
  let mut days = seconds / 86400
  let mut rem = seconds % 86400
  if rem < 0 {
    rem = rem + 86400
    days = days - 1
  }
  let hour = rem / 3600
  rem = rem % 3600
  let min = rem / 60
  let sec = rem % 60
  let mut year = 1970
  let mut day_of_year = days
  if day_of_year >= 0 {
    while true {
      let year_days = days_in_year(year)
      if day_of_year < year_days {
        break
      }
      day_of_year = day_of_year - year_days
      year = year + 1
    }
  } else {
    while day_of_year < 0 {
      year = year - 1
      day_of_year = day_of_year + days_in_year(year)
    }
  }
  let yday = day_of_year + 1
  let mut month = 1
  while true {
    let mdays = days_in_month(year, month)
    if day_of_year < mdays {
      break
    }
    day_of_year = day_of_year - mdays
    month = month + 1
  }
  let day = day_of_year + 1
  let wday = positive_mod(days + 4, 7) + 1
  (year, month, day, hour, min, sec, wday, yday)
}

///|
fn pad_int(value : Int, width : Int) -> String {
  let text = value.to_string()
  let len = text.length()
  if len >= width {
    text
  } else {
    let sb = StringBuilder::new()
    for _ in 0..<(width - len) {
      sb.write_char('0')
    }
    sb.write_string(text)
    sb.to_string()
  }
}

///|
fn format_date(
  format : String,
  year : Int,
  month : Int,
  day : Int,
  hour : Int,
  min : Int,
  sec : Int,
  wday : Int,
  yday : Int,
) -> String {
  let sb = StringBuilder::new()
  let chars = format.to_array()
  let mut i = 0
  while i < chars.length() {
    let ch = chars[i]
    if ch == '%' {
      if i + 1 >= chars.length() {
        sb.write_char('%')
        i = i + 1
        continue
      }
      let spec = chars[i + 1]
      match spec {
        'Y' => sb.write_string(pad_int(year, 4))
        'm' => sb.write_string(pad_int(month, 2))
        'd' => sb.write_string(pad_int(day, 2))
        'H' => sb.write_string(pad_int(hour, 2))
        'M' => sb.write_string(pad_int(min, 2))
        'S' => sb.write_string(pad_int(sec, 2))
        'w' => sb.write_string((wday - 1).to_string())
        'j' => sb.write_string(pad_int(yday, 3))
        '%' => sb.write_char('%')
        _ => {
          sb.write_char('%')
          sb.write_char(spec)
        }
      }
      i = i + 2
    } else {
      sb.write_char(ch)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
fn builtin_os_time(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 || args[0] is @types.Value::Nil {
    return Ok([@types.Value::Number(0.0)])
  }
  match args[0] {
    @types.Value::Table(table) => {
      let year = match table.get(@types.Value::String("year")) {
        @types.Value::Number(n) => n.to_int()
        _ => return Err(VmError::RuntimeError("os.time expects year"))
      }
      let month = match table.get(@types.Value::String("month")) {
        @types.Value::Number(n) => n.to_int()
        _ => return Err(VmError::RuntimeError("os.time expects month"))
      }
      let day = match table.get(@types.Value::String("day")) {
        @types.Value::Number(n) => n.to_int()
        _ => return Err(VmError::RuntimeError("os.time expects day"))
      }
      let hour = match table.get(@types.Value::String("hour")) {
        @types.Value::Number(n) => n.to_int()
        _ => 0
      }
      let min = match table.get(@types.Value::String("min")) {
        @types.Value::Number(n) => n.to_int()
        _ => 0
      }
      let sec = match table.get(@types.Value::String("sec")) {
        @types.Value::Number(n) => n.to_int()
        _ => 0
      }
      let days = days_from_epoch(year, month, day)
      let total = days * 86400 + hour * 3600 + min * 60 + sec
      Ok([@types.Value::Number(total.to_double())])
    }
    _ => Err(VmError::RuntimeError("os.time expects a table or nil"))
  }
}

///|
fn builtin_os_date(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let mut format = if args.length() > 0 {
    match args[0] {
      @types.Value::String(text) => text
      @types.Value::Nil => "%c"
      _ => return Err(VmError::RuntimeError("os.date expects a format string"))
    }
  } else {
    "%c"
  }
  if format.has_prefix("!") {
    format = slice_range(format, 1, format.length())
  }
  let mut seconds = 0
  if args.length() > 1 && !(args[1] is @types.Value::Nil) {
    match require_number(args[1]) {
      Ok(value) => seconds = value.to_int()
      Err(err) => return Err(err)
    }
  }
  let (year, month, day, hour, min, sec, wday, yday) = date_from_seconds(seconds)
  if format == "*t" {
    let table = @types.Table::new()
    table.set(@types.Value::String("year"), @types.Value::Number(year.to_double()))
    table.set(@types.Value::String("month"), @types.Value::Number(month.to_double()))
    table.set(@types.Value::String("day"), @types.Value::Number(day.to_double()))
    table.set(@types.Value::String("hour"), @types.Value::Number(hour.to_double()))
    table.set(@types.Value::String("min"), @types.Value::Number(min.to_double()))
    table.set(@types.Value::String("sec"), @types.Value::Number(sec.to_double()))
    table.set(@types.Value::String("wday"), @types.Value::Number(wday.to_double()))
    table.set(@types.Value::String("yday"), @types.Value::Number(yday.to_double()))
    table.set(@types.Value::String("isdst"), @types.Value::Bool(false))
    return Ok([@types.Value::Table(table)])
  }
  let text = format_date(format, year, month, day, hour, min, sec, wday, yday)
  Ok([@types.Value::String(text)])
}

///|
fn builtin_os_difftime(
  _runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("os.difftime expects two numbers"))
  }
  let t1 = match require_number(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let t2 = match require_number(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  Ok([@types.Value::Number(t1 - t2)])
}

///|
fn builtin_os_clock(
  _runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  Ok([@types.Value::Number(0.0)])
}

///|
fn builtin_os_setlocale(
  _runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if _args.length() == 0 {
    return Ok([@types.Value::String("C")])
  }
  if _args[0] is @types.Value::Nil {
    return Ok([@types.Value::String("C")])
  }
  let locale = match require_string(_args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  if locale == "C" || locale == "POSIX" {
    Ok([@types.Value::String("C")])
  } else {
    Ok([@types.Value::Nil])
  }
}

///|
fn builtin_os_remove(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("os.remove expects a filename"))
  }
  let path = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  match runtime.virtual_files.get(path) {
    Some(_) => {
      runtime.virtual_files.remove(path)
      Ok([@types.Value::Bool(true)])
    }
    None =>
      Ok([
        @types.Value::Nil,
        @types.Value::String("cannot remove file"),
        @types.Value::Number(2.0),
      ])
  }
}

///|
fn builtin_os_rename(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("os.rename expects two filenames"))
  }
  let from_path = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let to_path = match require_string(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  match runtime.virtual_files.get(from_path) {
    Some(content) => {
      runtime.virtual_files.remove(from_path)
      runtime.virtual_files.set(to_path, content)
      Ok([@types.Value::Bool(true)])
    }
    None =>
      Ok([
        @types.Value::Nil,
        @types.Value::String("cannot rename file"),
        @types.Value::Number(2.0),
      ])
  }
}

///|
fn io_error_tuple(message : String, code : Int) -> Array[@types.Value] {
  [
    @types.Value::Nil,
    @types.Value::String(message),
    @types.Value::Number(code.to_double()),
  ]
}

///|
fn is_digit_code(code : Int) -> Bool {
  code >= 48 && code <= 57
}

///|
fn is_space_code(code : Int) -> Bool {
  code == 9 || code == 10 || code == 11 || code == 12 || code == 13 || code == 32
}

///|
fn ensure_io_file_metatable(runtime : Runtime) -> @types.Table {
  match runtime.io_file_metatable {
    Some(table) => table
    None => {
      let table = @types.Table::new()
      let read_ref = runtime.register_native_value(builtin_file_read)
      let write_ref = runtime.register_native_value(builtin_file_write)
      let seek_ref = runtime.register_native_value(builtin_file_seek)
      let close_ref = runtime.register_native_value(builtin_file_close)
      let lines_ref = runtime.register_native_value(builtin_file_lines)
      let flush_ref = runtime.register_native_value(builtin_file_flush)
      let setvbuf_ref = runtime.register_native_value(builtin_file_setvbuf)
      let tostring_ref = runtime.register_native_value(builtin_file_tostring)
      let gc_ref = runtime.register_native_value(builtin_file_gc)
      table.set(@types.Value::String("read"), @types.Value::Function(read_ref))
      table.set(@types.Value::String("write"), @types.Value::Function(write_ref))
      table.set(@types.Value::String("seek"), @types.Value::Function(seek_ref))
      table.set(@types.Value::String("close"), @types.Value::Function(close_ref))
      table.set(@types.Value::String("lines"), @types.Value::Function(lines_ref))
      table.set(@types.Value::String("flush"), @types.Value::Function(flush_ref))
      table.set(@types.Value::String("setvbuf"), @types.Value::Function(setvbuf_ref))
      table.set(@types.Value::String("__index"), @types.Value::Table(table))
      table.set(@types.Value::String("__tostring"), @types.Value::Function(tostring_ref))
      table.set(@types.Value::String("__gc"), @types.Value::Function(gc_ref))
      table.set(@types.Value::String("__metatable"), @types.Value::String("FILE*"))
      runtime.io_file_metatable = Some(table)
      table
    }
  }
}

///|
fn io_handle_lookup(
  runtime : Runtime,
  value : @types.Value,
) -> (Int, IoHandle)? {
  match value {
    @types.Value::Userdata(userdata) => {
      match runtime.io_handles.get(userdata.id()) {
        Some(handle) => Some((userdata.id(), handle))
        None => None
      }
    }
    _ => None
  }
}

///|
fn require_io_handle(
  runtime : Runtime,
  value : @types.Value,
) -> Result[(Int, IoHandle), VmError] {
  match io_handle_lookup(runtime, value) {
    Some(pair) => Ok(pair)
    None => Err(VmError::RuntimeError("file handle expected"))
  }
}

///|
fn create_io_handle(
  runtime : Runtime,
  kind : IoHandleKind,
  path : String?,
  buf : String,
  readable : Bool,
  writable : Bool,
  append : Bool,
) -> @types.Value {
  let metatable = ensure_io_file_metatable(runtime)
  let userdata = @types.Userdata::new_with_metatable(Some(metatable))
  let mut pos = 0
  if append {
    pos = buf.length()
  }
  let handle = IoHandle::{
    kind,
    path,
    buf,
    pos,
    closed: false,
    buffer_mode: IoBufferMode::Full,
    readable,
    writable,
    append,
  }
  runtime.io_handles.set(userdata.id(), handle)
  @types.Value::Userdata(userdata)
}

///|
fn io_handle_read_line(buf : String, pos : Int) -> (String?, Int) {
  let len = buf.length()
  if pos >= len {
    return (None, pos)
  }
  let mut idx = pos
  while idx < len && !is_newline_code(buf.code_unit_at(idx).to_int()) {
    idx = idx + 1
  }
  let line_view : Result[StringView, Error] = try? buf[pos:idx]
  let mut next = idx
  if idx < len {
    let code = buf.code_unit_at(idx).to_int()
    next = idx + 1
    if code == 13 && next < len && buf.code_unit_at(next).to_int() == 10 {
      next = next + 1
    }
  }
  match line_view {
    Ok(line) => (Some(line.to_string()), next)
    Err(_) => (Some(""), next)
  }
}

///|
fn io_handle_read_number(buf : String, pos : Int) -> (Double?, Int) {
  let len = buf.length()
  let mut idx = pos
  while idx < len && is_space_code(buf.code_unit_at(idx).to_int()) {
    idx = idx + 1
  }
  let start = idx
  if idx < len {
    let code = buf.code_unit_at(idx).to_int()
    if code == 43 || code == 45 {
      idx = idx + 1
    }
  }
  let mut has_digit = false
  let mut seen_dot = false
  while idx < len {
    let code = buf.code_unit_at(idx).to_int()
    if is_digit_code(code) {
      has_digit = true
      idx = idx + 1
      continue
    }
    if code == 46 && !seen_dot {
      seen_dot = true
      idx = idx + 1
      continue
    }
    break
  }
  if !has_digit {
    return (None, start)
  }
  if idx < len {
    let code = buf.code_unit_at(idx).to_int()
    if code == 69 || code == 101 {
      let exp_start = idx
      idx = idx + 1
      if idx < len {
        let sign = buf.code_unit_at(idx).to_int()
        if sign == 43 || sign == 45 {
          idx = idx + 1
        }
      }
      let exp_digits_start = idx
      while idx < len && is_digit_code(buf.code_unit_at(idx).to_int()) {
        idx = idx + 1
      }
      if exp_digits_start == idx {
        idx = exp_start
      }
    }
  }
  let text = substring_range(buf, start, idx)
  match parse_lua_number(text) {
    Some(value) => (Some(value), idx)
    None => (None, start)
  }
}

///|
fn io_handle_read_format(
  runtime : Runtime,
  handle : IoHandle,
  fmt : @types.Value,
) -> (IoHandle, @types.Value?) raise VmError {
  let current = handle
  if current.readable && !current.writable {
    match current.path {
      Some(path) => {
        match runtime.virtual_files.get(path) {
          Some(content) => current.buf = content
          None => current.buf = ""
        }
      }
      None => ()
    }
  }
  if !current.readable {
    return (current, None)
  }
  let buf = current.buf
  let len = buf.length()
  let mut pos = current.pos
  if pos < 0 {
    pos = 0
  }
  if pos > len {
    pos = len
  }
  current.pos = pos
  match fmt {
    @types.Value::String(text) => {
      match text {
        "*a" | "*all" => {
          let view : Result[StringView, Error] = try? buf[pos:]
          current.pos = len
          match view {
            Ok(rest) => (current, Some(@types.Value::String(rest.to_string())))
            Err(_) => (current, Some(@types.Value::String("")))
          }
        }
        "*l" => {
          let (line_opt, next) = io_handle_read_line(buf, pos)
          current.pos = next
          match line_opt {
            Some(line) => (current, Some(@types.Value::String(line)))
            None => (current, None)
          }
        }
        "*n" => {
          let (num_opt, next) = io_handle_read_number(buf, pos)
          current.pos = next
          match num_opt {
            Some(num) => (current, Some(@types.Value::Number(num)))
            None => (current, None)
          }
        }
        _ => raise VmError::RuntimeError("invalid read format")
      }
    }
    @types.Value::Number(count) => {
      let want = count.to_int()
      if want <= 0 {
        if pos >= len {
          return (current, None)
        }
        return (current, Some(@types.Value::String("")))
      }
      if pos >= len {
        return (current, None)
      }
      let mut end = pos + want
      if end > len {
        end = len
      }
      let view : Result[StringView, Error] = try? buf[pos:end]
      current.pos = end
      match view {
        Ok(part) => (current, Some(@types.Value::String(part.to_string())))
        Err(_) => (current, Some(@types.Value::String("")))
      }
    }
    _ => raise VmError::RuntimeError("invalid read format")
  }
}

///|
fn io_handle_read_values(
  runtime : Runtime,
  handle : IoHandle,
  formats : Array[@types.Value],
) -> (IoHandle, Array[@types.Value]) raise VmError {
  let mut current = handle
  let results : Array[@types.Value] = []
  let mut fmts = formats
  if fmts.length() == 0 {
    fmts = [@types.Value::String("*l")]
  }
  for fmt in fmts {
    let (next_handle, value_opt) = io_handle_read_format(runtime, current, fmt)
    current = next_handle
    match value_opt {
      Some(value) => results.push(value)
      None => {
        results.push(@types.Value::Nil)
        break
      }
    }
  }
  (current, results)
}

///|
fn io_handle_write_data(
  runtime : Runtime,
  handle : IoHandle,
  data : String,
) -> (IoHandle, Array[@types.Value]) raise VmError {
  let current = handle
  if current.closed {
    raise VmError::RuntimeError("file is closed")
  }
  if !current.writable {
    return (current, io_error_tuple("file is not writable", 9))
  }
  match current.kind {
    IoHandleKind::Stdout | IoHandleKind::Stderr => {
      emit_stdout(runtime, data, false)
      (current, [@types.Value::Bool(true)])
    }
    _ => {
      let buf = current.buf
      let len = buf.length()
      let mut pos = current.pos
      if current.append {
        pos = len
      }
      if pos < 0 {
        pos = 0
      }
      if pos > len {
        pos = len
      }
      let before = if pos == 0 {
        ""
      } else {
        substring_range(buf, 0, pos)
      }
      let out_len = data.length()
      let after_start = pos + out_len
      let after = if after_start < len {
        substring_range(buf, after_start, len)
      } else {
        ""
      }
      current.buf = before + data + after
      current.pos = pos + out_len
      match current.buffer_mode {
        IoBufferMode::No => {
          match current.path {
            Some(path) => runtime.virtual_files.set(path, current.buf)
            None => ()
          }
        }
        IoBufferMode::Line => {
          if data.contains("\n") {
            match current.path {
              Some(path) => runtime.virtual_files.set(path, current.buf)
              None => ()
            }
          }
        }
        IoBufferMode::Full => ()
      }
      (current, [@types.Value::Bool(true)])
    }
  }
}

///|
fn io_handle_seek_internal(
  handle : IoHandle,
  whence : String,
  offset : Int,
) -> (IoHandle, Array[@types.Value]) raise VmError {
  let current = handle
  if current.closed {
    raise VmError::RuntimeError("file is closed")
  }
  match current.kind {
    IoHandleKind::File | IoHandleKind::Tmp => ()
    _ => raise VmError::RuntimeError("invalid seek")
  }
  let buf = current.buf
  let len = buf.length()
  let cur = current.pos
  let mut pos = match whence {
    "set" => offset
    "cur" => cur + offset
    "end" => len + offset
    _ => raise VmError::RuntimeError("invalid seek mode")
  }
  if pos < 0 {
    pos = 0
  }
  if pos > len {
    pos = len
  }
  current.pos = pos
  (current, [@types.Value::Number(pos.to_double())])
}

///|
fn io_handle_flush_internal(
  runtime : Runtime,
  handle : IoHandle,
) -> (IoHandle, Array[@types.Value]) raise VmError {
  let current = handle
  if current.closed {
    raise VmError::RuntimeError("file is closed")
  }
  if current.writable {
    match current.path {
      Some(path) => runtime.virtual_files.set(path, current.buf)
      None => ()
    }
  }
  (current, [@types.Value::Bool(true)])
}

///|
fn io_handle_close_internal(
  runtime : Runtime,
  handle : IoHandle,
  error_on_closed : Bool,
) -> (IoHandle, Array[@types.Value]) raise VmError {
  let current = handle
  if current.closed {
    if error_on_closed {
      raise VmError::RuntimeError("file is closed")
    }
    return (current, [@types.Value::Bool(true)])
  }
  current.closed = true
  if current.writable {
    match current.path {
      Some(path) => runtime.virtual_files.set(path, current.buf)
      None => ()
    }
  }
  (current, [@types.Value::Bool(true)])
}

///|
fn io_open_mode(
  mode_value : @types.Value,
) -> Result[(Bool, Bool, Bool, Bool), VmError] {
  let mode = match mode_value {
    @types.Value::String(text) => text
    @types.Value::Nil => "r"
    _ => return Err(VmError::RuntimeError("invalid mode"))
  }
  if mode.length() == 0 {
    return Err(VmError::RuntimeError("invalid mode"))
  }
  let mut readable = false
  let mut writable = false
  let mut append = false
  let mut truncate = false
  let mut has_base = false
  for ch in mode.to_array() {
    match ch {
      'r' => {
        readable = true
        has_base = true
      }
      'w' => {
        writable = true
        truncate = true
        has_base = true
      }
      'a' => {
        writable = true
        append = true
        has_base = true
      }
      '+' => {
        readable = true
        writable = true
      }
      'b' => ()
      _ => return Err(VmError::RuntimeError("invalid mode"))
    }
  }
  if !has_base {
    return Err(VmError::RuntimeError("invalid mode"))
  }
  Ok((readable, writable, append, truncate))
}

///|
fn builtin_file_tostring(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::String("file")])
  }
  match io_handle_lookup(runtime, args[0]) {
    Some((_, handle)) => {
      let text = if handle.closed { "file (closed)" } else { "file (open)" }
      Ok([@types.Value::String(text)])
    }
    None => Ok([@types.Value::String("file")])
  }
}

///|
fn builtin_file_gc(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::Nil])
  }
  match io_handle_lookup(runtime, args[0]) {
    Some((id, handle)) => {
      let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
        try? io_handle_close_internal(runtime, handle, false)
      match outcome {
        Ok((closed_handle, _)) => runtime.io_handles.set(id, closed_handle)
        Err(_) => ()
      }
      Ok([@types.Value::Nil])
    }
    None => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_file_write(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let (id, handle) = match require_io_handle(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  if args.length() == 1 {
    return Ok([@types.Value::Bool(true)])
  }
  let mut out = value_to_string(args[1])
  for i in 2..<args.length() {
    out = out + value_to_string(args[i])
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_write_data(runtime, handle, out)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_file_read(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let (id, handle) = match require_io_handle(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  if handle.closed {
    return Err(VmError::RuntimeError("file is closed"))
  }
  let formats : Array[@types.Value] = []
  if args.length() > 1 {
    for i in 1..<args.length() {
      formats.push(args[i])
    }
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_read_values(runtime, handle, formats)
  match outcome {
    Ok((updated, results)) => {
      runtime.io_handles.set(id, updated)
      Ok(results)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_file_seek(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let (id, handle) = match require_io_handle(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let mut whence = "cur"
  let mut offset = 0
  if args.length() > 1 {
    match args[1] {
      @types.Value::String(text) => whence = text
      _ => return Err(VmError::RuntimeError("invalid seek mode"))
    }
  }
  if args.length() > 2 {
    match require_number(args[2]) {
      Ok(value) => offset = value.to_int()
      Err(err) => return Err(err)
    }
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_seek_internal(handle, whence, offset)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_file_close(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let (id, handle) = match require_io_handle(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_close_internal(runtime, handle, true)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_file_flush(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let (id, handle) = match require_io_handle(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_flush_internal(runtime, handle)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_file_setvbuf(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() < 2 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let (id, handle) = match require_io_handle(runtime, args[0]) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let mode = match require_string(args[1]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let handle = handle
  match mode {
    "no" => handle.buffer_mode = IoBufferMode::No
    "full" => handle.buffer_mode = IoBufferMode::Full
    "line" => handle.buffer_mode = IoBufferMode::Line
    _ => return Err(VmError::RuntimeError("invalid buffer mode"))
  }
  runtime.io_handles.set(id, handle)
  Ok([@types.Value::Bool(true)])
}

///|
fn make_line_iterator(
  runtime : Runtime,
  handle_value : @types.Value,
  auto_close : Bool,
) -> @types.Value {
  let table = @types.Table::new()
  table.set(@types.Value::String("handle"), handle_value)
  table.set(@types.Value::String("auto_close"), @types.Value::Bool(auto_close))
  table.set(@types.Value::String("done"), @types.Value::Bool(false))
  let meta = @types.Table::new()
  let call_ref = runtime.register_native_value(builtin_line_iterator_call)
  meta.set(@types.Value::String("__call"), @types.Value::Function(call_ref))
  table.set_metatable(Some(meta))
  @types.Value::Table(table)
}

///|
fn builtin_line_iterator_call(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("iterator expected"))
  }
  let iter = match require_table(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  let done = match iter.get(@types.Value::String("done")) {
    @types.Value::Bool(value) => value
    _ => false
  }
  if done {
    return Err(VmError::RuntimeError("file is closed"))
  }
  let handle_value = iter.get(@types.Value::String("handle"))
  let auto_close = match iter.get(@types.Value::String("auto_close")) {
    @types.Value::Bool(value) => value
    _ => false
  }
  let (id, handle) = match require_io_handle(runtime, handle_value) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  if handle.closed {
    iter.set(@types.Value::String("done"), @types.Value::Bool(true))
    return Err(VmError::RuntimeError("file is closed"))
  }
  let read_outcome : Result[(IoHandle, @types.Value?), VmError] =
    try? io_handle_read_format(runtime, handle, @types.Value::String("*l"))
  match read_outcome {
    Ok((updated, value_opt)) => {
      runtime.io_handles.set(id, updated)
      match value_opt {
        Some(value) => Ok([value])
        None => {
          iter.set(@types.Value::String("done"), @types.Value::Bool(true))
          if auto_close {
            let close_outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
              try? io_handle_close_internal(runtime, updated, false)
            match close_outcome {
              Ok((closed, _)) => runtime.io_handles.set(id, closed)
              Err(_) => ()
            }
          }
          Ok([@types.Value::Nil])
        }
      }
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_file_lines(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("file handle expected"))
  }
  let handle_value = args[0]
  let _ = match require_io_handle(runtime, handle_value) {
    Ok(_) => ()
    Err(err) => return Err(err)
  }
  Ok([make_line_iterator(runtime, handle_value, false)])
}

///|
fn builtin_io_write(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let handle_value = runtime.io_output_handle
  if handle_value is @types.Value::Nil {
    return Err(VmError::RuntimeError("no output file"))
  }
  let (id, handle) = match require_io_handle(runtime, handle_value) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  if args.length() == 0 {
    if handle.closed {
      return Err(VmError::RuntimeError("file is closed"))
    }
    return Ok([@types.Value::Bool(true)])
  }
  let mut out = value_to_string(args[0])
  for i in 1..<args.length() {
    out = out + value_to_string(args[i])
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_write_data(runtime, handle, out)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_io_read(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let handle_value = runtime.io_input_handle
  if handle_value is @types.Value::Nil {
    return Err(VmError::RuntimeError("no input file"))
  }
  let (id, handle) = match require_io_handle(runtime, handle_value) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  if handle.closed {
    return Err(VmError::RuntimeError("file is closed"))
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_read_values(runtime, handle, args)
  match outcome {
    Ok((updated, results)) => {
      runtime.io_handles.set(id, updated)
      Ok(results)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_io_close(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let handle_value = if args.length() > 0 && !(args[0] is @types.Value::Nil) {
    args[0]
  } else {
    runtime.io_output_handle
  }
  if handle_value is @types.Value::Nil {
    return Err(VmError::RuntimeError("no output file"))
  }
  let (id, handle) = match require_io_handle(runtime, handle_value) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_close_internal(runtime, handle, true)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_io_flush(
  runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let handle_value = runtime.io_output_handle
  if handle_value is @types.Value::Nil {
    return Err(VmError::RuntimeError("no output file"))
  }
  let (id, handle) = match require_io_handle(runtime, handle_value) {
    Ok(pair) => pair
    Err(err) => return Err(err)
  }
  let outcome : Result[(IoHandle, Array[@types.Value]), VmError] =
    try? io_handle_flush_internal(runtime, handle)
  match outcome {
    Ok((updated, result)) => {
      runtime.io_handles.set(id, updated)
      Ok(result)
    }
    Err(err) => Err(err)
  }
}

///|
fn builtin_io_type(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([@types.Value::Nil])
  }
  match io_handle_lookup(runtime, args[0]) {
    Some((_, handle)) => {
      let name = if handle.closed { "closed file" } else { "file" }
      Ok([@types.Value::String(name)])
    }
    None => Ok([@types.Value::Nil])
  }
}

///|
fn builtin_io_open(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Err(VmError::RuntimeError("io.open expects a filename"))
  }
  let path = match require_string(args[0]) {
    Ok(value) => value
    Err(err) => return Err(err)
  }
  if path.has_prefix("/") {
    return Ok(io_error_tuple("cannot open file", 13))
  }
  let mode_value = if args.length() > 1 { args[1] } else { @types.Value::Nil }
  let (readable, writable, append, truncate) = match io_open_mode(mode_value) {
    Ok(value) => value
    Err(_) => return Ok(io_error_tuple("invalid mode", 22))
  }
  let mut buf = ""
  let mut exists = false
  match runtime.virtual_files.get(path) {
    Some(content) => {
      buf = content
      exists = true
    }
    None => ()
  }
  let create = truncate || append || (writable && !readable)
  if !exists && !create {
    return Ok(io_error_tuple("cannot open file", 2))
  }
  if truncate {
    buf = ""
  }
  if writable {
    if truncate || !exists {
      runtime.virtual_files.set(path, buf)
    }
  }
  let handle =
    create_io_handle(runtime, IoHandleKind::File, Some(path), buf, readable, writable, append)
  Ok([handle])
}

///|
fn builtin_io_input(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([runtime.io_input_handle])
  }
  match args[0] {
    @types.Value::String(path) => {
      let opened = builtin_io_open(runtime, [@types.Value::String(path), @types.Value::String("r")])
      match opened {
        Ok(values) => {
          if values.length() == 0 || values[0] is @types.Value::Nil {
            return Ok(values)
          }
          runtime.io_input_handle = values[0]
          Ok([runtime.io_input_handle])
        }
        Err(err) => Err(err)
      }
    }
    _ => {
      let (id, handle) = match require_io_handle(runtime, args[0]) {
        Ok(pair) => pair
        Err(err) => return Err(err)
      }
      if handle.closed {
        return Err(VmError::RuntimeError("file is closed"))
      }
      runtime.io_handles.set(id, handle)
      runtime.io_input_handle = args[0]
      Ok([runtime.io_input_handle])
    }
  }
}

///|
fn builtin_io_output(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([runtime.io_output_handle])
  }
  match args[0] {
    @types.Value::String(path) => {
      let opened = builtin_io_open(runtime, [@types.Value::String(path), @types.Value::String("w")])
      match opened {
        Ok(values) => {
          if values.length() == 0 || values[0] is @types.Value::Nil {
            return Ok(values)
          }
          runtime.io_output_handle = values[0]
          Ok([runtime.io_output_handle])
        }
        Err(err) => Err(err)
      }
    }
    _ => {
      let (id, handle) = match require_io_handle(runtime, args[0]) {
        Ok(pair) => pair
        Err(err) => return Err(err)
      }
      if handle.closed {
        return Err(VmError::RuntimeError("file is closed"))
      }
      runtime.io_handles.set(id, handle)
      runtime.io_output_handle = args[0]
      Ok([runtime.io_output_handle])
    }
  }
}

///|
fn builtin_io_lines(
  runtime : Runtime,
  args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  if args.length() == 0 {
    return Ok([make_line_iterator(runtime, runtime.io_input_handle, false)])
  }
  match args[0] {
    @types.Value::String(path) => {
      let opened = builtin_io_open(runtime, [@types.Value::String(path), @types.Value::String("r")])
      match opened {
        Ok(values) => {
          if values.length() == 0 || values[0] is @types.Value::Nil {
            return Ok(values)
          }
          Ok([make_line_iterator(runtime, values[0], true)])
        }
        Err(err) => Err(err)
      }
    }
    _ => {
      let _ = match require_io_handle(runtime, args[0]) {
        Ok(_) => ()
        Err(err) => return Err(err)
      }
      Ok([make_line_iterator(runtime, args[0], false)])
    }
  }
}

///|
fn builtin_io_tmpfile(
  runtime : Runtime,
  _args : Array[@types.Value],
) -> Result[Array[@types.Value], VmError] {
  let handle =
    create_io_handle(runtime, IoHandleKind::Tmp, None, "", true, true, false)
  Ok([handle])
}

///|
