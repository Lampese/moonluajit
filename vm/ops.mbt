///|
let max_meta_depth : Int = 100
let max_call_depth : Int = 2000
let max_tail_call_depth : Int = 40000

///|
enum ValueName {
  Global(String)
  Local(String)
  Upvalue(String)
  Field(String)
  Method(String)
} derive(Show, Eq)

///|
fn format_value_name(name : ValueName) -> String {
  match name {
    ValueName::Global(name) => "global '" + name + "'"
    ValueName::Local(name) => "local '" + name + "'"
    ValueName::Upvalue(name) => "upvalue '" + name + "'"
    ValueName::Field(name) => "field '" + name + "'"
    ValueName::Method(name) => "method '" + name + "'"
  }
}

///|
fn format_type_error(
  action : String,
  value : @types.Value,
  name : ValueName?,
) -> String {
  let type_text = match value {
    @types.Value::Nil => "no"
    _ => value.type_name()
  }
  match name {
    Some(info) =>
      action + " " + format_value_name(info) + " (a " + type_text + " value)"
    None => action + " a " + type_text + " value"
  }
}

///|
fn local_name_for_reg(chunk : @bytecode.Chunk, reg : Int) -> String? {
  if reg < 0 || reg >= chunk.local_names.length() {
    return None
  }
  chunk.local_names[reg]
}

///|
fn is_boxed_local(chunk : @bytecode.Chunk, reg : Int) -> Bool {
  if reg < 0 || reg >= chunk.boxed_locals.length() {
    return false
  }
  chunk.boxed_locals[reg]
}

///|
fn reg_name_for_reg(
  chunk : @bytecode.Chunk,
  reg_names : Array[ValueName?],
  reg : Int,
) -> ValueName? {
  match local_name_for_reg(chunk, reg) {
    Some(name) => Some(ValueName::Local(name))
    None => {
      if reg < 0 || reg >= reg_names.length() {
        None
      } else {
        reg_names[reg]
      }
    }
  }
}

///|
fn set_reg_name(
  chunk : @bytecode.Chunk,
  reg_names : Array[ValueName?],
  reg : Int,
  name : ValueName?,
) -> Unit {
  if reg < 0 || reg >= reg_names.length() {
    return
  }
  match local_name_for_reg(chunk, reg) {
    Some(local_name) => reg_names[reg] = Some(ValueName::Local(local_name))
    None => reg_names[reg] = name
  }
}

///|
fn move_reg_name(
  chunk : @bytecode.Chunk,
  reg_names : Array[ValueName?],
  dst : Int,
  src : Int,
) -> Unit {
  if dst < 0 || dst >= reg_names.length() {
    return
  }
  match local_name_for_reg(chunk, dst) {
    Some(local_name) => reg_names[dst] = Some(ValueName::Local(local_name))
    None => {
      match local_name_for_reg(chunk, src) {
        Some(local_name) => reg_names[dst] = Some(ValueName::Local(local_name))
        None => reg_names[dst] = None
      }
    }
  }
}

///|
fn set_reg_name_for_get_index(
  chunk : @bytecode.Chunk,
  reg_names : Array[ValueName?],
  dst : Int,
  table_reg : Int,
  key : @types.Value,
) -> Unit {
  if dst < 0 || dst >= reg_names.length() {
    return
  }
  match local_name_for_reg(chunk, dst) {
    Some(local_name) => reg_names[dst] = Some(ValueName::Local(local_name))
    None => {
      if is_boxed_local(chunk, table_reg) {
        match key {
          @types.Value::Number(n) if n == 1.0 => {
            match local_name_for_reg(chunk, table_reg) {
              Some(local_name) => {
                reg_names[dst] = Some(ValueName::Local(local_name))
                return
              }
              None => ()
            }
          }
          _ => ()
        }
      }
      reg_names[dst] = None
    }
  }
}

///|
fn init_reg_names(chunk : @bytecode.Chunk) -> Array[ValueName?] {
  let reg_names : Array[ValueName?] = Array::make(chunk.max_regs, None)
  let limit = if chunk.local_names.length() < reg_names.length() {
    chunk.local_names.length()
  } else {
    reg_names.length()
  }
  for i in 0..<limit {
    match chunk.local_names[i] {
      Some(name) => reg_names[i] = Some(ValueName::Local(name))
      None => ()
    }
  }
  reg_names
}

///|
fn call_name_for_instr(
  chunk : @bytecode.Chunk,
  reg_names : Array[ValueName?],
  func_reg : Int,
  instr_idx : Int,
) -> ValueName? {
  if instr_idx >= 0 && instr_idx < chunk.call_info.length() {
    match chunk.call_info[instr_idx] {
      Some(@bytecode.CallInfo::Method(name)) => return Some(ValueName::Method(name))
      None => ()
    }
  }
  reg_name_for_reg(chunk, reg_names, func_reg)
}

///|
fn coerce_number(value : @types.Value) -> Double? {
  match value {
    @types.Value::Number(n) => Some(n)
    @types.Value::String(text) => {
      parse_lua_number(text)
    }
    _ => None
  }
}

///|
fn raw_equal(a : @types.Value, b : @types.Value) -> Bool {
  match (a, b) {
    (@types.Value::Nil, @types.Value::Nil) => true
    (@types.Value::Bool(x), @types.Value::Bool(y)) => x == y
    (@types.Value::Number(x), @types.Value::Number(y)) => x == y
    (@types.Value::String(x), @types.Value::String(y)) => x == y
    (@types.Value::Function(x), @types.Value::Function(y)) => x.id == y.id
    (@types.Value::Table(x), @types.Value::Table(y)) => x.id() == y.id()
    (@types.Value::Userdata(x), @types.Value::Userdata(y)) => x.id() == y.id()
    _ => false
  }
}

///|
fn compare_string_bytes(a : String, b : String) -> Int {
  let a_chars = a.to_array()
  let b_chars = b.to_array()
  let a_len = a_chars.length()
  let b_len = b_chars.length()
  let min_len = if a_len < b_len { a_len } else { b_len }
  let mut i = 0
  while i < min_len {
    let av = a_chars[i].to_int()
    let bv = b_chars[i].to_int()
    if av < bv {
      return -1
    }
    if av > bv {
      return 1
    }
    i = i + 1
  }
  if a_len < b_len {
    -1
  } else if a_len > b_len {
    1
  } else {
    0
  }
}

///|
fn get_value_metatable(runtime : Runtime, value : @types.Value) -> @types.Table? {
  match value {
    @types.Value::Table(table) => table.get_metatable()
    @types.Value::Userdata(userdata) => userdata.get_metatable()
    _ => runtime.get_type_metatable(value.type_name())
  }
}

///|
fn set_value_metatable(
  runtime : Runtime,
  value : @types.Value,
  metatable : @types.Table?,
) -> Unit {
  match value {
    @types.Value::Table(table) => table.set_metatable(metatable)
    @types.Value::Userdata(userdata) => userdata.set_metatable(metatable)
    _ => runtime.set_type_metatable(value.type_name(), metatable)
  }
}

///|
fn get_metamethod(
  runtime : Runtime,
  value : @types.Value,
  name : String,
) -> @types.Value? {
  match get_value_metatable(runtime, value) {
    Some(metatable) => {
      let key = @types.Value::String(name)
      let meta_value = metatable.get(key)
      if meta_value is @types.Value::Nil {
        None
      } else {
        Some(meta_value)
      }
    }
    None => None
  }
}

///|
fn call_metamethod_first(
  runtime : Runtime,
  meta_value : @types.Value,
  args : Array[@types.Value],
) -> @types.Value raise VmError {
  let results = call_function(runtime, meta_value, args)
  if results.length() == 0 {
    @types.Value::Nil
  } else {
    results[0]
  }
}

///|
fn get_index_with_meta(
  runtime : Runtime,
  target : @types.Value,
  key : @types.Value,
  depth : Int,
  target_name : ValueName?,
) -> @types.Value raise VmError {
  if depth > max_meta_depth {
    raise VmError::RuntimeError("loop in gettable")
  }
  match target {
    @types.Value::Table(table) => {
      let value = table.get(key)
      if !(value is @types.Value::Nil) {
        return value
      }
      match get_metamethod(runtime, target, "__index") {
        Some(meta_value) => {
          match meta_value {
            @types.Value::Table(table) =>
              get_index_with_meta(
                runtime,
                @types.Value::Table(table),
                key,
                depth + 1,
                None,
              )
            _ => call_metamethod_first(runtime, meta_value, [target, key])
          }
        }
        None => @types.Value::Nil
      }
    }
    _ => {
      match get_metamethod(runtime, target, "__index") {
        Some(meta_value) => {
          match meta_value {
            @types.Value::Table(table) =>
              get_index_with_meta(
                runtime,
                @types.Value::Table(table),
                key,
                depth + 1,
                None,
              )
            _ => call_metamethod_first(runtime, meta_value, [target, key])
          }
        }
        None =>
          raise VmError::TypeError(
            format_type_error("attempt to index", target, target_name),
          )
      }
    }
  }
}

///|
fn set_index_with_meta(
  runtime : Runtime,
  target : @types.Value,
  key : @types.Value,
  value : @types.Value,
  depth : Int,
  target_name : ValueName?,
) -> Unit raise VmError {
  if depth > max_meta_depth {
    raise VmError::RuntimeError("loop in settable")
  }
  match key {
    @types.Value::Number(n) if n != n =>
      raise VmError::RuntimeError("table index is NaN")
    _ => ()
  }
  match target {
    @types.Value::Table(table) => {
      let existing = table.get(key)
      let meta_value = get_metamethod(runtime, target, "__newindex")
      if !(existing is @types.Value::Nil) || meta_value is None {
        table.set(key, value)
        return
      }
      match meta_value {
        Some(@types.Value::Table(meta_table)) => {
          set_index_with_meta(
            runtime,
            @types.Value::Table(meta_table),
            key,
            value,
            depth + 1,
            None,
          )
        }
        Some(meta_fn) => {
          call_function(runtime, meta_fn, [target, key, value]) |> ignore
        }
        None => table.set(key, value)
      }
    }
    _ => {
      match get_metamethod(runtime, target, "__newindex") {
        Some(@types.Value::Table(meta_table)) => {
          set_index_with_meta(
            runtime,
            @types.Value::Table(meta_table),
            key,
            value,
            depth + 1,
            None,
          )
        }
        Some(meta_fn) => {
          call_function(runtime, meta_fn, [target, key, value]) |> ignore
        }
        None =>
          raise VmError::TypeError(
            format_type_error("attempt to index", target, target_name),
          )
      }
    }
  }
}

///|
fn binary_arith(
  runtime : Runtime,
  left : @types.Value,
  right : @types.Value,
  meta_name : String,
  op : (Double, Double) -> Double,
  left_name : ValueName?,
  right_name : ValueName?,
) -> @types.Value raise VmError {
  let left_num = coerce_number(left)
  let right_num = coerce_number(right)
  match (left_num, right_num) {
    (Some(lhs), Some(rhs)) => @types.Value::Number(op(lhs, rhs))
    _ => {
      let meta_value =
        match get_metamethod(runtime, left, meta_name) {
          Some(value) => Some(value)
          None => get_metamethod(runtime, right, meta_name)
        }
      match meta_value {
        Some(value) => call_metamethod_first(runtime, value, [left, right])
        None => {
          let err_value = if left_num is None { left } else { right }
          let err_name = if left_num is None { left_name } else { right_name }
          raise VmError::TypeError(
            format_type_error("attempt to perform arithmetic on", err_value, err_name),
          )
        }
      }
    }
  }
}

///|
fn unary_arith(
  runtime : Runtime,
  value : @types.Value,
  meta_name : String,
  op : (Double) -> Double,
  value_name : ValueName?,
) -> @types.Value raise VmError {
  match coerce_number(value) {
    Some(num) => @types.Value::Number(op(num))
    None => {
      match get_metamethod(runtime, value, meta_name) {
        Some(meta_value) => call_metamethod_first(runtime, meta_value, [value])
        None =>
          raise VmError::TypeError(
            format_type_error("attempt to perform arithmetic on", value, value_name),
          )
      }
    }
  }
}

let max_string_length = 100000000

///|
fn concat_text(a : String, b : String) -> String raise VmError {
  let total = a.length().to_double() + b.length().to_double()
  if total > max_string_length.to_double() {
    raise VmError::RuntimeError("string length overflow")
  }
  a + b
}

///|
fn concat_values(
  runtime : Runtime,
  left : @types.Value,
  right : @types.Value,
) -> @types.Value raise VmError {
  match (left, right) {
    (@types.Value::String(a), @types.Value::String(b)) =>
      @types.Value::String(concat_text(a, b))
    (@types.Value::Number(a), @types.Value::String(b)) => {
      let left_text = a.to_string()
      @types.Value::String(concat_text(left_text, b))
    }
    (@types.Value::String(a), @types.Value::Number(b)) => {
      let right_text = b.to_string()
      @types.Value::String(concat_text(a, right_text))
    }
    (@types.Value::Number(a), @types.Value::Number(b)) => {
      let left_text = a.to_string()
      let right_text = b.to_string()
      @types.Value::String(concat_text(left_text, right_text))
    }
    _ => {
      let meta_value =
        match get_metamethod(runtime, left, "__concat") {
          Some(value) => Some(value)
          None => get_metamethod(runtime, right, "__concat")
        }
      match meta_value {
        Some(value) => call_metamethod_first(runtime, value, [left, right])
        None =>
          raise VmError::TypeError(
            "attempt to concatenate a " + left.type_name() + " value",
          )
      }
    }
  }
}

///|
fn compare_eq(
  runtime : Runtime,
  left : @types.Value,
  right : @types.Value,
) -> Bool raise VmError {
  if raw_equal(left, right) {
    return true
  }
  match (left, right) {
    (@types.Value::Table(_), @types.Value::Table(_))
    | (@types.Value::Userdata(_), @types.Value::Userdata(_)) => {
      let mm_left = get_metamethod(runtime, left, "__eq")
      let mm_right = get_metamethod(runtime, right, "__eq")
      match (mm_left, mm_right) {
        (Some(a), Some(b)) if raw_equal(a, b) => {
          let result = call_metamethod_first(runtime, a, [left, right])
          @types.Value::is_truthy(result)
        }
        _ => false
      }
    }
    _ => false
  }
}

///|
fn compare_lt(
  runtime : Runtime,
  left : @types.Value,
  right : @types.Value,
) -> Bool raise VmError {
  match (left, right) {
    (@types.Value::Number(a), @types.Value::Number(b)) => a < b
    (@types.Value::String(a), @types.Value::String(b)) =>
      compare_string_bytes(a, b) < 0
    _ => {
      let mm_left = get_metamethod(runtime, left, "__lt")
      let mm_right = get_metamethod(runtime, right, "__lt")
      match (mm_left, mm_right) {
        (Some(a), Some(b)) if raw_equal(a, b) => {
          let result = call_metamethod_first(runtime, a, [left, right])
          @types.Value::is_truthy(result)
        }
        _ => raise VmError::TypeError(
          "attempt to compare " + left.type_name() + " with " + right.type_name(),
        )
      }
    }
  }
}

///|
fn compare_le(
  runtime : Runtime,
  left : @types.Value,
  right : @types.Value,
) -> Bool raise VmError {
  match (left, right) {
    (@types.Value::Number(a), @types.Value::Number(b)) => a <= b
    (@types.Value::String(a), @types.Value::String(b)) =>
      compare_string_bytes(a, b) <= 0
    _ => {
      let mm_left = get_metamethod(runtime, left, "__le")
      let mm_right = get_metamethod(runtime, right, "__le")
      match (mm_left, mm_right) {
        (Some(a), Some(b)) if raw_equal(a, b) => {
          let result = call_metamethod_first(runtime, a, [left, right])
          @types.Value::is_truthy(result)
        }
        _ => {
          let lt_left = get_metamethod(runtime, left, "__lt")
          let lt_right = get_metamethod(runtime, right, "__lt")
          match (lt_left, lt_right) {
            (Some(a), Some(b)) if raw_equal(a, b) => {
              let result =
                call_metamethod_first(runtime, a, [right, left])
              !@types.Value::is_truthy(result)
            }
            _ => raise VmError::TypeError(
              "attempt to compare " + left.type_name() + " with " + right.type_name(),
            )
          }
        }
      }
    }
  }
}

///|
fn value_to_string_with_meta(
  runtime : Runtime,
  value : @types.Value,
) -> String raise VmError {
  match get_metamethod(runtime, value, "__tostring") {
    Some(meta_value) => {
      let result = call_metamethod_first(runtime, meta_value, [value])
      match result {
        @types.Value::String(text) => text
        _ => raise VmError::TypeError("tostring must return a string")
      }
    }
    None => value_to_string(value)
  }
}

///|
fn value_to_tostring_value(
  runtime : Runtime,
  value : @types.Value,
) -> @types.Value raise VmError {
  match get_metamethod(runtime, value, "__tostring") {
    Some(meta_value) => call_metamethod_first(runtime, meta_value, [value])
    None => @types.Value::String(value_to_string(value))
  }
}
