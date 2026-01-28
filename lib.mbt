///|
/// Public entry points for MoonLuaJIT.
pub fn version() -> String {
  "0.0.1"
}

///|
pub suberror LuaError {
  Parse(String)
  Compile(String)
  Runtime(String)
} derive(Show)

///|
pub fn eval(source : String) -> @types.Value raise LuaError {
  let chunk = @bytecode.compile(source) catch {
    e => {
      match e {
        @bytecode.CompileError::Parse(msg) => raise LuaError::Parse(msg)
        _ => raise LuaError::Compile(e.to_string())
      }
    }
  }
  @vm.exec(chunk) catch {
    e => raise LuaError::Runtime(e.to_string())
  }
}

///|
pub fn eval_with_jit(source : String, enable_jit : Bool) -> @types.Value raise LuaError {
  let chunk = @bytecode.compile(source) catch {
    e => {
      match e {
        @bytecode.CompileError::Parse(msg) => raise LuaError::Parse(msg)
        _ => raise LuaError::Compile(e.to_string())
      }
    }
  }
  let engine = @jit.JitEngine::new(enable_jit)
  @vm.exec_with_jit(chunk, engine) catch {
    e => raise LuaError::Runtime(e.to_string())
  }
}

///|
pub fn eval_with_jit_args(
  source : String,
  enable_jit : Bool,
  neg_tokens : Array[String],
  script_path : String?,
  script_args : Array[String],
) -> @types.Value raise LuaError {
  let chunk = @bytecode.compile(source) catch {
    e => {
      match e {
        @bytecode.CompileError::Parse(msg) => raise LuaError::Parse(msg)
        _ => raise LuaError::Compile(e.to_string())
      }
    }
  }
  let engine = @jit.JitEngine::new(enable_jit)
  @vm.exec_with_jit_args(chunk, engine, neg_tokens, script_path, script_args) catch {
    e => raise LuaError::Runtime(e.to_string())
  }
}

///|
pub fn eval_with_jit_args_with_engine(
  source : String,
  enable_jit : Bool,
  neg_tokens : Array[String],
  script_path : String?,
  script_args : Array[String],
  stats_enabled : Bool,
) -> (@types.Value, @jit.JitEngine) raise LuaError {
  let chunk = @bytecode.compile(source) catch {
    e => {
      match e {
        @bytecode.CompileError::Parse(msg) => raise LuaError::Parse(msg)
        _ => raise LuaError::Compile(e.to_string())
      }
    }
  }
  let engine = @jit.JitEngine::new(enable_jit)
  if stats_enabled {
    @jit.JitEngine::set_stats_enabled(engine, true)
  }
  let value =
    @vm.exec_with_jit_args(chunk, engine, neg_tokens, script_path, script_args) catch {
      e => raise LuaError::Runtime(e.to_string())
    }
  (value, engine)
}
