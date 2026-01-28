///|
pub suberror CompileError {
  Parse(String)
  InvalidBreak(String)
} derive(Show)

///|
priv struct ChunkIdGen {
  mut next : Int
}

let chunk_id_gen : ChunkIdGen = ChunkIdGen::{ next: 1 }

///|
fn next_chunk_id() -> Int {
  let id = chunk_id_gen.next
  chunk_id_gen.next = id + 1
  id
}

///|
priv struct LocalEntry {
  name : String
  prev : Int?
  debug_idx : Int
}

///|
priv enum LValueRef {
  Local(String)
  Upvalue(Int)
  Global(Int)
  Field(Int, Int)
  Index(Int, Int)
}

///|
priv struct Compiler {
  code : Array[Instr]
  lines : Array[Int]
  consts : Array[@types.Value]
  protos : Array[Chunk]
  locals : Map[String, Int]
  local_names : Map[Int, String]
  boxed_locals : Map[Int, Bool]
  local_debugs : Array[LocalDebug]
  upvalues : Map[String, Int]
  upvalue_descs : Array[UpvalueDesc]
  upvalue_names : Array[String]
  captured_locals : Map[String, Bool]
  local_stack : Array[LocalEntry]
  scope_markers : Array[Int]
  break_stack : Array[Array[Int]]
  parent : Compiler?
  call_info : Array[CallInfo?]
  mut next_reg : Int
  mut max_reg : Int
  mut param_count : Int
  mut is_vararg : Bool
  mut current_line : Int
  mut line_defined : Int
  mut end_line : Int
}

///|
fn Compiler::new(captured_locals : Map[String, Bool], parent : Compiler?) -> Compiler {
  {
    code: [],
    lines: [],
    consts: [],
    protos: [],
    locals: Map::new(),
    local_names: Map::new(),
    boxed_locals: Map::new(),
    local_debugs: [],
    upvalues: Map::new(),
    upvalue_descs: [],
    upvalue_names: [],
    captured_locals,
    local_stack: [],
    scope_markers: [0],
    break_stack: [],
    parent,
    call_info: [],
    next_reg: 0,
    max_reg: 0,
    param_count: 0,
    is_vararg: false,
    current_line: 1,
    line_defined: 0,
    end_line: 0,
  }
}

///|
fn Compiler::new_with_params(
  params : Array[String],
  is_vararg : Bool,
  captured_locals : Map[String, Bool],
  parent : Compiler?,
) -> Compiler {
  let compiler = Compiler::new(captured_locals, parent)
  compiler.param_count = params.length()
  compiler.is_vararg = is_vararg
  for name in params {
    compiler.declare_local(name) |> ignore
  }
  compiler
}

///|
fn Compiler::alloc_reg(self : Compiler) -> Int {
  let reg = self.next_reg
  self.next_reg = self.next_reg + 1
  if self.next_reg > self.max_reg {
    self.max_reg = self.next_reg
  }
  reg
}

///|
fn Compiler::alloc_regs(self : Compiler, count : Int) -> Int {
  let start = self.next_reg
  for _ in 0..<count {
    self.alloc_reg() |> ignore
  }
  start
}

///|
fn Compiler::begin_scope(self : Compiler) -> Unit {
  self.scope_markers.push(self.local_stack.length())
}

///|
fn Compiler::end_scope(self : Compiler) -> Unit {
  if self.scope_markers.length() <= 1 {
    return
  }
  let marker = self.scope_markers.unsafe_pop()
  while self.local_stack.length() > marker {
    let entry = self.local_stack.unsafe_pop()
    if entry.debug_idx >= 0 && entry.debug_idx < self.local_debugs.length() {
      self.local_debugs[entry.debug_idx].end_pc = self.code.length()
    }
    match entry.prev {
      Some(prev_reg) => self.locals.set(entry.name, prev_reg)
      None => self.locals.remove(entry.name)
    }
  }
}

///|
fn Compiler::declare_local(self : Compiler, name : String) -> Int {
  let prev = self.locals.get(name)
  let reg = self.alloc_reg()
  self.locals.set(name, reg)
  self.local_names.set(reg, name)
  let debug_idx = self.local_debugs.length()
  self.local_debugs.push(LocalDebug::{
    name,
    reg,
    start_pc: self.code.length(),
    end_pc: -1,
  })
  if self.is_boxed_local(name) {
    self.boxed_locals.set(reg, true)
  }
  self.local_stack.push(LocalEntry::{ name, prev, debug_idx })
  reg
}

///|
fn Compiler::is_boxed_local(self : Compiler, name : String) -> Bool {
  match self.captured_locals.get(name) {
    Some(_) => true
    None => false
  }
}

///|
fn Compiler::emit_box_set(self : Compiler, box_reg : Int, value_reg : Int) -> Unit {
  let key_reg = self.alloc_reg()
  let key_idx = self.add_const(@types.Value::Number(1.0))
  self.emit(Instr::LoadK(key_reg, key_idx)) |> ignore
  self.emit(Instr::SetIndex(box_reg, key_reg, value_reg)) |> ignore
}

///|
fn Compiler::emit_box_get(self : Compiler, box_reg : Int) -> Int {
  let key_reg = self.alloc_reg()
  let key_idx = self.add_const(@types.Value::Number(1.0))
  self.emit(Instr::LoadK(key_reg, key_idx)) |> ignore
  let dst = self.alloc_reg()
  self.emit(Instr::GetIndex(dst, box_reg, key_reg)) |> ignore
  dst
}

///|
fn Compiler::emit_set_local(self : Compiler, name : String, value_reg : Int) -> Unit {
  match self.locals.get(name) {
    Some(reg) =>
      if self.is_boxed_local(name) {
        self.emit_box_set(reg, value_reg)
      } else if reg != value_reg {
        self.emit(Instr::Move(reg, value_reg)) |> ignore
      }
    None => ()
  }
}

///|
fn Compiler::emit_get_local(self : Compiler, name : String) -> Int {
  match self.locals.get(name) {
    Some(reg) =>
      if self.is_boxed_local(name) {
        self.emit_box_get(reg)
      } else {
        let dst = self.alloc_reg()
        self.emit(Instr::Move(dst, reg)) |> ignore
        dst
      }
    None => {
      let dst = self.alloc_reg()
      let nil_idx = self.add_const(@types.Value::Nil)
      self.emit(Instr::LoadK(dst, nil_idx)) |> ignore
      dst
    }
  }
}

///|
fn Compiler::resolve_upvalue(self : Compiler, name : String) -> Int? {
  match self.upvalues.get(name) {
    Some(idx) => Some(idx)
    None => {
      match self.parent {
        Some(parent) => {
          match parent.locals.get(name) {
            Some(reg) => {
              let idx = self.upvalue_descs.length()
              self.upvalue_descs.push(UpvalueDesc::Local(reg))
              self.upvalue_names.push(name)
              self.upvalues.set(name, idx)
              Some(idx)
            }
            None => {
              match parent.resolve_upvalue(name) {
                Some(parent_idx) => {
                  let idx = self.upvalue_descs.length()
                  self.upvalue_descs.push(UpvalueDesc::Upvalue(parent_idx))
                  self.upvalue_names.push(name)
                  self.upvalues.set(name, idx)
                  Some(idx)
                }
                None => None
              }
            }
          }
        }
        None => None
      }
    }
  }
}

///|
fn Compiler::emit_box_param(self : Compiler, reg : Int) -> Unit {
  let temp = self.alloc_reg()
  self.emit(Instr::Move(temp, reg)) |> ignore
  self.emit(Instr::NewTable(reg)) |> ignore
  self.emit_box_set(reg, temp)
}

///|
fn Compiler::emit_boxed_params(
  self : Compiler,
  params : Array[String],
) -> Unit {
  for name in params {
    if self.is_boxed_local(name) {
      match self.locals.get(name) {
        Some(reg) => self.emit_box_param(reg)
        None => ()
      }
    }
  }
}

///|
fn Compiler::add_const(self : Compiler, value : @types.Value) -> Int {
  let idx = self.consts.length()
  self.consts.push(value)
  idx
}

///|
fn Compiler::nil_const_idx(self : Compiler) -> Int {
  let mut idx = 0
  while idx < self.consts.length() {
    match self.consts[idx] {
      @types.Value::Nil => return idx
      _ => ()
    }
    idx = idx + 1
  }
  self.add_const(@types.Value::Nil)
}

///|
fn Compiler::clear_temp_regs(self : Compiler, start_reg : Int) -> Unit {
  if start_reg >= self.next_reg {
    return
  }
  let local_regs : Map[Int, Bool] = Map::new()
  for _, reg in self.locals {
    local_regs.set(reg, true)
  }
  let nil_idx = self.nil_const_idx()
  let prev_line = self.current_line
  self.current_line = -1
  let mut reg = start_reg
  while reg < self.next_reg {
    if local_regs.get(reg) is None {
      self.emit(Instr::LoadK(reg, nil_idx)) |> ignore
    }
    reg = reg + 1
  }
  self.current_line = prev_line
}

///|
fn Compiler::add_proto(self : Compiler, proto : Chunk) -> Int {
  let idx = self.protos.length()
  self.protos.push(proto)
  idx
}

///|
fn Compiler::emit(self : Compiler, instr : Instr) -> Int {
  let idx = self.code.length()
  self.code.push(instr)
  self.lines.push(self.current_line)
  self.call_info.push(None)
  idx
}

///|
fn Compiler::patch_jump(self : Compiler, idx : Int, target : Int) -> Unit {
  let offset = target - (idx + 1)
  match self.code[idx] {
    Instr::Jmp(_) => self.code[idx] = Instr::Jmp(offset)
    Instr::JmpIfFalse(reg, _) => self.code[idx] = Instr::JmpIfFalse(reg, offset)
    _ => ()
  }
}

///|
///|
fn Compiler::finish(self : Compiler) -> Chunk {
  let last_line_defined = if self.lines.length() > 0 {
    self.lines[self.lines.length() - 1]
  } else {
    self.line_defined
  }
  let last_line_defined =
    if self.end_line > 0 && self.end_line > last_line_defined {
      self.end_line
    } else {
      last_line_defined
    }
  let end_pc = self.code.length()
  for i in 0..<self.local_debugs.length() {
    if self.local_debugs[i].end_pc < 0 {
      self.local_debugs[i].end_pc = end_pc
    }
  }
  let local_names : Array[String?] = Array::make(self.max_reg, None)
  for reg, name in self.local_names {
    if reg >= 0 && reg < local_names.length() {
      local_names[reg] = Some(name)
    }
  }
  let boxed_locals : Array[Bool] = Array::make(self.max_reg, false)
  for reg, _ in self.boxed_locals {
    if reg >= 0 && reg < boxed_locals.length() {
      boxed_locals[reg] = true
    }
  }
  Chunk::{
    id: next_chunk_id(),
    code: self.code,
    lines: self.lines,
    consts: self.consts,
    max_regs: self.max_reg,
    protos: self.protos,
    upvalues: self.upvalue_descs,
    local_names,
    boxed_locals,
    locals: self.local_debugs,
    upvalue_names: self.upvalue_names,
    call_info: self.call_info,
    param_count: self.param_count,
    is_vararg: self.is_vararg,
    line_defined: self.line_defined,
    last_line_defined,
  }
}

///|
fn expr_is_multi(expr : @parser.Expr) -> Bool {
  match expr.kind {
    @parser.ExprKind::Call(_, _) => true
    @parser.ExprKind::MethodCall(_, _, _) => true
    @parser.ExprKind::Vararg => true
    _ => false
  }
}

///|
fn expr_has_vararg(expr : @parser.Expr) -> Bool {
  match expr.kind {
    @parser.ExprKind::Vararg => true
    @parser.ExprKind::Table(fields) => {
      for field in fields {
        match field {
          @parser.TableField::Array(value)
          | @parser.TableField::Named(_, value) => {
            if expr_has_vararg(value) {
              return true
            }
          }
          @parser.TableField::Indexed(key, value) => {
            if expr_has_vararg(key) || expr_has_vararg(value) {
              return true
            }
          }
        }
      }
      false
    }
    @parser.ExprKind::Function(_) => false
    @parser.ExprKind::Call(func, args) => {
      if expr_has_vararg(func) {
        return true
      }
      for arg in args {
        if expr_has_vararg(arg) {
          return true
        }
      }
      false
    }
    @parser.ExprKind::MethodCall(base, _, args) => {
      if expr_has_vararg(base) {
        return true
      }
      for arg in args {
        if expr_has_vararg(arg) {
          return true
        }
      }
      false
    }
    @parser.ExprKind::Paren(inner) => expr_has_vararg(inner)
    @parser.ExprKind::Index(base, key) => expr_has_vararg(base) || expr_has_vararg(key)
    @parser.ExprKind::Field(base, _) => expr_has_vararg(base)
    @parser.ExprKind::Binary(_, left, right) => expr_has_vararg(left) || expr_has_vararg(right)
    @parser.ExprKind::Unary(_, inner) => expr_has_vararg(inner)
    _ => false
  }
}

///|
fn stmt_has_vararg(stmt : @parser.Stmt) -> Bool {
  match stmt.kind {
    @parser.StmtKind::LocalAssign(_, exprs) | @parser.StmtKind::Return(exprs) => {
      for expr in exprs {
        if expr_has_vararg(expr) {
          return true
        }
      }
      false
    }
    @parser.StmtKind::Assign(_, exprs) => {
      for expr in exprs {
        if expr_has_vararg(expr) {
          return true
        }
      }
      false
    }
    @parser.StmtKind::While(cond, body) => expr_has_vararg(cond) || block_has_vararg(body)
    @parser.StmtKind::Repeat(body, cond) => block_has_vararg(body) || expr_has_vararg(cond)
    @parser.StmtKind::ForNum(_, start, limit, step, body) => {
      if expr_has_vararg(start) || expr_has_vararg(limit) {
        return true
      }
      match step {
        Some(expr) if expr_has_vararg(expr) => true
        _ => block_has_vararg(body)
      }
    }
    @parser.StmtKind::ForIn(_, exprs, body) => {
      for expr in exprs {
        if expr_has_vararg(expr) {
          return true
        }
      }
      block_has_vararg(body)
    }
    @parser.StmtKind::If(branches, else_body) => {
      for branch in branches {
        if expr_has_vararg(branch.cond) || block_has_vararg(branch.body) {
          return true
        }
      }
      block_has_vararg(else_body)
    }
    @parser.StmtKind::Expr(expr) => expr_has_vararg(expr)
    @parser.StmtKind::Block(stmts) => block_has_vararg(stmts)
    @parser.StmtKind::Break => false
  }
}

///|
fn block_has_vararg(stmts : Array[@parser.Stmt]) -> Bool {
  for stmt in stmts {
    if stmt_has_vararg(stmt) {
      return true
    }
  }
  false
}

///|
priv struct CaptureResult {
  free : Map[String, Bool]
  captured : Map[String, Bool]
}

///|
fn capture_empty() -> CaptureResult {
  { free: Map::new(), captured: Map::new() }
}

///|
fn set_add(set : Map[String, Bool], name : String) -> Unit {
  set.set(name, true)
}

///|
fn set_merge(dst : Map[String, Bool], src : Map[String, Bool]) -> Unit {
  for name, _ in src {
    dst.set(name, true)
  }
}

///|
fn locals_push(stack : Array[Map[String, Bool]]) -> Unit {
  stack.push(Map::new())
}

///|
fn locals_pop(stack : Array[Map[String, Bool]]) -> Unit {
  stack.pop() |> ignore
}

///|
fn locals_add(stack : Array[Map[String, Bool]], name : String) -> Unit {
  let idx = stack.length() - 1
  stack[idx].set(name, true)
}

///|
fn locals_has(stack : Array[Map[String, Bool]], name : String) -> Bool {
  let mut idx = stack.length()
  while idx > 0 {
    idx = idx - 1
    match stack[idx].get(name) {
      Some(_) => return true
      None => ()
    }
  }
  false
}

///|
fn analyze_expr(
  expr : @parser.Expr,
  locals : Array[Map[String, Bool]],
) -> CaptureResult {
  let result = capture_empty()
  match expr.kind {
    @parser.ExprKind::Var(name) => {
      if !locals_has(locals, name) {
        set_add(result.free, name)
      }
    }
    @parser.ExprKind::Function(func) => {
      let child = analyze_func(func)
      for name, _ in child.free {
        if locals_has(locals, name) {
          set_add(result.captured, name)
        } else {
          set_add(result.free, name)
        }
      }
    }
    @parser.ExprKind::Call(func, args) => {
      let sub = analyze_expr(func, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
      for arg in args {
        let arg_res = analyze_expr(arg, locals)
        set_merge(result.free, arg_res.free)
        set_merge(result.captured, arg_res.captured)
      }
    }
    @parser.ExprKind::MethodCall(base, _, args) => {
      let sub = analyze_expr(base, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
      for arg in args {
        let arg_res = analyze_expr(arg, locals)
        set_merge(result.free, arg_res.free)
        set_merge(result.captured, arg_res.captured)
      }
    }
    @parser.ExprKind::Table(fields) => {
      for field in fields {
        match field {
          @parser.TableField::Array(value)
          | @parser.TableField::Named(_, value) => {
            let sub = analyze_expr(value, locals)
            set_merge(result.free, sub.free)
            set_merge(result.captured, sub.captured)
          }
          @parser.TableField::Indexed(key, value) => {
            let sub_key = analyze_expr(key, locals)
            set_merge(result.free, sub_key.free)
            set_merge(result.captured, sub_key.captured)
            let sub_val = analyze_expr(value, locals)
            set_merge(result.free, sub_val.free)
            set_merge(result.captured, sub_val.captured)
          }
        }
      }
    }
    @parser.ExprKind::Index(base, key) => {
      let sub_base = analyze_expr(base, locals)
      set_merge(result.free, sub_base.free)
      set_merge(result.captured, sub_base.captured)
      let sub_key = analyze_expr(key, locals)
      set_merge(result.free, sub_key.free)
      set_merge(result.captured, sub_key.captured)
    }
    @parser.ExprKind::Field(base, _) => {
      let sub = analyze_expr(base, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
    }
    @parser.ExprKind::Binary(_, left, right) => {
      let sub_left = analyze_expr(left, locals)
      set_merge(result.free, sub_left.free)
      set_merge(result.captured, sub_left.captured)
      let sub_right = analyze_expr(right, locals)
      set_merge(result.free, sub_right.free)
      set_merge(result.captured, sub_right.captured)
    }
    @parser.ExprKind::Paren(inner) => {
      let sub = analyze_expr(inner, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
    }
    @parser.ExprKind::Unary(_, inner) => {
      let sub = analyze_expr(inner, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
    }
    _ => ()
  }
  result
}

///|
fn analyze_lvalue(
  lvalue : @parser.LValue,
  locals : Array[Map[String, Bool]],
) -> CaptureResult {
  let result = capture_empty()
  match lvalue {
    @parser.LValue::Name(name) => {
      if !locals_has(locals, name) {
        set_add(result.free, name)
      }
    }
    @parser.LValue::Field(base, _) => {
      let sub = analyze_expr(base, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
    }
    @parser.LValue::Index(base, key) => {
      let sub_base = analyze_expr(base, locals)
      set_merge(result.free, sub_base.free)
      set_merge(result.captured, sub_base.captured)
      let sub_key = analyze_expr(key, locals)
      set_merge(result.free, sub_key.free)
      set_merge(result.captured, sub_key.captured)
    }
  }
  result
}

///|
fn analyze_stmt(
  stmt : @parser.Stmt,
  locals : Array[Map[String, Bool]],
) -> CaptureResult {
  let result = capture_empty()
  match stmt.kind {
    @parser.StmtKind::LocalAssign(names, exprs) => {
      if names.length() == 1 && exprs.length() == 1 {
        match exprs[0].kind {
          @parser.ExprKind::Function(_) => {
            locals_add(locals, names[0])
            let sub = analyze_expr(exprs[0], locals)
            set_merge(result.free, sub.free)
            set_merge(result.captured, sub.captured)
            return result
          }
          _ => ()
        }
      }
      for expr in exprs {
        let sub = analyze_expr(expr, locals)
        set_merge(result.free, sub.free)
        set_merge(result.captured, sub.captured)
      }
      for name in names {
        locals_add(locals, name)
      }
    }
    @parser.StmtKind::Assign(lvalues, exprs) => {
      for expr in exprs {
        let sub = analyze_expr(expr, locals)
        set_merge(result.free, sub.free)
        set_merge(result.captured, sub.captured)
      }
      for lvalue in lvalues {
        let sub = analyze_lvalue(lvalue, locals)
        set_merge(result.free, sub.free)
        set_merge(result.captured, sub.captured)
      }
    }
    @parser.StmtKind::While(cond, body) => {
      let cond_res = analyze_expr(cond, locals)
      set_merge(result.free, cond_res.free)
      set_merge(result.captured, cond_res.captured)
      locals_push(locals)
      let body_res = analyze_stmts(body, locals)
      locals_pop(locals)
      set_merge(result.free, body_res.free)
      set_merge(result.captured, body_res.captured)
    }
    @parser.StmtKind::Repeat(body, cond) => {
      locals_push(locals)
      let body_res = analyze_stmts(body, locals)
      locals_pop(locals)
      set_merge(result.free, body_res.free)
      set_merge(result.captured, body_res.captured)
      let cond_res = analyze_expr(cond, locals)
      set_merge(result.free, cond_res.free)
      set_merge(result.captured, cond_res.captured)
    }
    @parser.StmtKind::ForNum(name, start, limit, step, body) => {
      let start_res = analyze_expr(start, locals)
      set_merge(result.free, start_res.free)
      set_merge(result.captured, start_res.captured)
      let limit_res = analyze_expr(limit, locals)
      set_merge(result.free, limit_res.free)
      set_merge(result.captured, limit_res.captured)
      match step {
        Some(expr) => {
          let step_res = analyze_expr(expr, locals)
          set_merge(result.free, step_res.free)
          set_merge(result.captured, step_res.captured)
        }
        None => ()
      }
      locals_push(locals)
      locals_add(locals, name)
      let body_res = analyze_stmts(body, locals)
      locals_pop(locals)
      set_merge(result.free, body_res.free)
      set_merge(result.captured, body_res.captured)
    }
    @parser.StmtKind::ForIn(names, exprs, body) => {
      for expr in exprs {
        let sub = analyze_expr(expr, locals)
        set_merge(result.free, sub.free)
        set_merge(result.captured, sub.captured)
      }
      locals_push(locals)
      for name in names {
        locals_add(locals, name)
      }
      let body_res = analyze_stmts(body, locals)
      locals_pop(locals)
      set_merge(result.free, body_res.free)
      set_merge(result.captured, body_res.captured)
    }
    @parser.StmtKind::If(branches, else_body) => {
      for branch in branches {
        let cond_res = analyze_expr(branch.cond, locals)
        set_merge(result.free, cond_res.free)
        set_merge(result.captured, cond_res.captured)
        locals_push(locals)
        let body_res = analyze_stmts(branch.body, locals)
        locals_pop(locals)
        set_merge(result.free, body_res.free)
        set_merge(result.captured, body_res.captured)
      }
      locals_push(locals)
      let else_res = analyze_stmts(else_body, locals)
      locals_pop(locals)
      set_merge(result.free, else_res.free)
      set_merge(result.captured, else_res.captured)
    }
    @parser.StmtKind::Return(exprs) => {
      for expr in exprs {
        let sub = analyze_expr(expr, locals)
        set_merge(result.free, sub.free)
        set_merge(result.captured, sub.captured)
      }
    }
    @parser.StmtKind::Expr(expr) => {
      let sub = analyze_expr(expr, locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
    }
    @parser.StmtKind::Block(stmts) => {
      locals_push(locals)
      let sub = analyze_stmts(stmts, locals)
      locals_pop(locals)
      set_merge(result.free, sub.free)
      set_merge(result.captured, sub.captured)
    }
    @parser.StmtKind::Break => ()
  }
  result
}

///|
fn analyze_stmts(
  stmts : Array[@parser.Stmt],
  locals : Array[Map[String, Bool]],
) -> CaptureResult {
  let result = capture_empty()
  for stmt in stmts {
    let sub = analyze_stmt(stmt, locals)
    set_merge(result.free, sub.free)
    set_merge(result.captured, sub.captured)
  }
  result
}

///|
fn analyze_func(func : @parser.FuncDef) -> CaptureResult {
  let locals : Array[Map[String, Bool]] = [Map::new()]
  for name in func.params {
    locals_add(locals, name)
  }
  if func.is_vararg && !block_has_vararg(func.body) {
    locals_add(locals, "arg")
  }
  analyze_stmts(func.body, locals)
}

///|
fn analyze_func_def(func : @parser.FuncDef) -> Map[String, Bool] {
  let result = analyze_func(func)
  result.captured
}

///|
fn analyze_chunk(stmts : Array[@parser.Stmt]) -> Map[String, Bool] {
  let locals : Array[Map[String, Bool]] = [Map::new()]
  let result = analyze_stmts(stmts, locals)
  result.captured
}

///|
fn Compiler::compile_expr(self : Compiler, expr : @parser.Expr) -> Int raise CompileError {
  let prev_line = self.current_line
  self.current_line = expr.line
  let result = match expr.kind {
    @parser.ExprKind::Number(n) => {
      let reg = self.alloc_reg()
      let idx = self.add_const(@types.Value::Number(n))
      self.emit(Instr::LoadK(reg, idx)) |> ignore
      reg
    }
    @parser.ExprKind::String(text) => {
      let reg = self.alloc_reg()
      let idx = self.add_const(@types.Value::String(text))
      self.emit(Instr::LoadK(reg, idx)) |> ignore
      reg
    }
    @parser.ExprKind::Bool(b) => {
      let reg = self.alloc_reg()
      let idx = self.add_const(@types.Value::Bool(b))
      self.emit(Instr::LoadK(reg, idx)) |> ignore
      reg
    }
    @parser.ExprKind::Nil => {
      let reg = self.alloc_reg()
      let idx = self.add_const(@types.Value::Nil)
      self.emit(Instr::LoadK(reg, idx)) |> ignore
      reg
    }
    @parser.ExprKind::Vararg => {
      let reg = self.alloc_reg()
      self.emit(Instr::Vararg(reg)) |> ignore
      reg
    }
    @parser.ExprKind::Var(name) => {
      match self.locals.get(name) {
        Some(_) => self.emit_get_local(name)
        None => {
          match self.resolve_upvalue(name) {
            Some(up_idx) => {
              let reg = self.alloc_reg()
              self.emit(Instr::GetUpvalue(reg, up_idx)) |> ignore
              reg
            }
            None => {
              let reg = self.alloc_reg()
              let idx = self.add_const(@types.Value::String(name))
              self.emit(Instr::GetGlobal(reg, idx)) |> ignore
              reg
            }
          }
        }
      }
    }
    @parser.ExprKind::Field(base, name) => {
      let base_reg = self.compile_expr(base)
      let dst = self.alloc_reg()
      let idx = self.add_const(@types.Value::String(name))
      self.emit(Instr::GetField(dst, base_reg, idx)) |> ignore
      dst
    }
    @parser.ExprKind::Index(base, key) => {
      let base_reg = self.compile_expr(base)
      let key_reg = self.compile_expr(key)
      let dst = self.alloc_reg()
      self.emit(Instr::GetIndex(dst, base_reg, key_reg)) |> ignore
      dst
    }
    @parser.ExprKind::Table(fields) => {
      let dst = self.alloc_reg()
      self.emit(Instr::NewTable(dst)) |> ignore
      let mut array_index = 1
      let last_idx = fields.length() - 1
      let mut idx = 0
      for field in fields {
        let is_last = idx == last_idx
        match field {
          @parser.TableField::Array(value) => {
            if is_last && expr_is_multi(value) {
              self.compile_expr(value) |> ignore
              let key_reg = self.alloc_reg()
              let key_idx = self.add_const(@types.Value::Number(array_index.to_double()))
              self.emit(Instr::LoadK(key_reg, key_idx)) |> ignore
              self.emit(Instr::AppendLast(dst, key_reg)) |> ignore
            } else {
              let key_reg = self.alloc_reg()
              let key_idx = self.add_const(@types.Value::Number(array_index.to_double()))
              self.emit(Instr::LoadK(key_reg, key_idx)) |> ignore
              let value_reg = self.compile_expr(value)
              self.emit(Instr::SetIndex(dst, key_reg, value_reg)) |> ignore
              array_index = array_index + 1
            }
          }
          @parser.TableField::Named(name, value) => {
            let value_reg = self.compile_expr(value)
            let key_idx = self.add_const(@types.Value::String(name))
            self.emit(Instr::SetField(dst, key_idx, value_reg)) |> ignore
          }
          @parser.TableField::Indexed(key, value) => {
            let key_reg = self.compile_expr(key)
            let value_reg = self.compile_expr(value)
            self.emit(Instr::SetIndex(dst, key_reg, value_reg)) |> ignore
          }
        }
        idx = idx + 1
      }
      dst
    }
    @parser.ExprKind::Function(func) => {
      let captures = analyze_func_def(func)
      let child =
        Compiler::new_with_params(func.params, func.is_vararg, captures, Some(self))
      child.line_defined = expr.line
      child.end_line = func.end_line
      let body_line = if func.body.length() > 0 {
        func.body[0].line
      } else {
        expr.line
      }
      child.current_line = body_line
      child.emit_boxed_params(func.params)
      if func.is_vararg && !block_has_vararg(func.body) {
        let arg_reg = child.declare_local("arg")
        let arg_table_reg =
          if child.is_boxed_local("arg") {
            child.emit(Instr::NewTable(arg_reg)) |> ignore
            let table_reg = child.alloc_reg()
            child.emit(Instr::NewTable(table_reg)) |> ignore
            child.emit_box_set(arg_reg, table_reg)
            table_reg
          } else {
            child.emit(Instr::NewTable(arg_reg)) |> ignore
            arg_reg
          }
        let vararg_reg = child.alloc_reg()
        child.emit(Instr::Vararg(vararg_reg)) |> ignore
        let key_reg = child.alloc_reg()
        let key_idx = child.add_const(@types.Value::Number(1.0))
        child.emit(Instr::LoadK(key_reg, key_idx)) |> ignore
        child.emit(Instr::AppendLast(arg_table_reg, key_reg)) |> ignore
        let len_reg = child.alloc_reg()
        child.emit(Instr::LastLen(len_reg)) |> ignore
        let name_idx = child.add_const(@types.Value::String("n"))
        child.emit(Instr::SetField(arg_table_reg, name_idx, len_reg)) |> ignore
      }
      for stmt in func.body {
        child.compile_stmt(stmt)
      }
      let needs_return = if child.code.length() == 0 {
        true
      } else {
        match child.code[child.code.length() - 1] {
          Instr::Return(_) => false
          Instr::ReturnMulti(_, _) => false
          Instr::ReturnLast(_, _) => false
          _ => true
        }
      }
      if needs_return {
        child.current_line = func.end_line
        let reg = child.alloc_reg()
        let idx = child.add_const(@types.Value::Nil)
        child.emit(Instr::LoadK(reg, idx)) |> ignore
        child.emit(Instr::ReturnMulti(0, 0)) |> ignore
      }
      let proto = child.finish()
      let proto_idx = self.add_proto(proto)
      let dst = self.alloc_reg()
      self.emit(Instr::Closure(dst, proto_idx)) |> ignore
      dst
    }
    @parser.ExprKind::MethodCall(base, name, args) => {
      let base_reg = self.compile_expr(base)
      let func_reg = self.alloc_reg()
      let name_idx = self.add_const(@types.Value::String(name))
      self.emit(Instr::GetField(func_reg, base_reg, name_idx)) |> ignore
      let arg_count = args.length()
      if arg_count == 0 {
        let arg_start = self.alloc_regs(1)
        if base_reg != arg_start {
          self.emit(Instr::Move(arg_start, base_reg)) |> ignore
        }
        let dst = self.alloc_reg()
        let call_pos = self.emit(Instr::Call(dst, func_reg, arg_start, 1))
        self.call_info[call_pos] = Some(CallInfo::Method(name))
        return dst
      }
      let last_idx = arg_count - 1
      let last_expr = args[last_idx]
      let last_multi = expr_is_multi(last_expr)
      let prefix_count = if last_multi { last_idx } else { arg_count }
      let arg_regs : Array[Int] = []
      for i in 0..<prefix_count {
        arg_regs.push(self.compile_expr(args[i]))
      }
      if last_multi {
        self.compile_expr(last_expr) |> ignore
      } else if prefix_count < arg_count {
        arg_regs.push(self.compile_expr(last_expr))
      }
      let total_prefix = prefix_count + 1
      let arg_start = self.alloc_regs(total_prefix)
      if base_reg != arg_start {
        self.emit(Instr::Move(arg_start, base_reg)) |> ignore
      }
      for i in 0..<prefix_count {
        let src = arg_regs[i]
        let dst = arg_start + 1 + i
        if src != dst {
          self.emit(Instr::Move(dst, src)) |> ignore
        }
      }
      let dst = self.alloc_reg()
      let call_pos = if last_multi {
        self.emit(Instr::CallVar(dst, func_reg, arg_start, total_prefix))
      } else {
        self.emit(Instr::Call(dst, func_reg, arg_start, total_prefix))
      }
      self.call_info[call_pos] = Some(CallInfo::Method(name))
      dst
    }
    @parser.ExprKind::Call(func, args) => {
      let func_reg = self.compile_expr(func)
      let arg_count = args.length()
      if arg_count == 0 {
        let dst = self.alloc_reg()
        let arg_start = self.alloc_regs(0)
        self.emit(Instr::Call(dst, func_reg, arg_start, 0)) |> ignore
        return dst
      }
      let last_idx = arg_count - 1
      let last_expr = args[last_idx]
      let last_multi = expr_is_multi(last_expr)
      let prefix_count = if last_multi { last_idx } else { arg_count }
      let arg_regs : Array[Int] = []
      for i in 0..<prefix_count {
        arg_regs.push(self.compile_expr(args[i]))
      }
      if last_multi {
        self.compile_expr(last_expr) |> ignore
      } else if prefix_count < arg_count {
        arg_regs.push(self.compile_expr(last_expr))
      }
      let arg_start = self.alloc_regs(prefix_count)
      for i in 0..<prefix_count {
        let src = arg_regs[i]
        let dst = arg_start + i
        if src != dst {
          self.emit(Instr::Move(dst, src)) |> ignore
        }
      }
      let dst = self.alloc_reg()
      if last_multi {
        self.emit(Instr::CallVar(dst, func_reg, arg_start, prefix_count)) |> ignore
      } else {
        self.emit(Instr::Call(dst, func_reg, arg_start, prefix_count)) |> ignore
      }
      dst
    }
    @parser.ExprKind::Paren(inner) => self.compile_expr(inner)
    @parser.ExprKind::Unary(@parser.UnOp::Neg, inner) => {
      let src = self.compile_expr(inner)
      let reg = self.alloc_reg()
      self.emit(Instr::Neg(reg, src)) |> ignore
      reg
    }
    @parser.ExprKind::Unary(@parser.UnOp::Not, inner) => {
      let src = self.compile_expr(inner)
      let reg = self.alloc_reg()
      self.emit(Instr::Not(reg, src)) |> ignore
      reg
    }
    @parser.ExprKind::Unary(@parser.UnOp::Len, inner) => {
      let src = self.compile_expr(inner)
      let reg = self.alloc_reg()
      self.emit(Instr::Len(reg, src)) |> ignore
      reg
    }
    @parser.ExprKind::Binary(@parser.BinOp::And, left, right) => {
      let lreg = self.compile_expr(left)
      let result = self.alloc_reg()
      self.emit(Instr::Move(result, lreg)) |> ignore
      let jmp_false = self.emit(Instr::JmpIfFalse(lreg, 0))
      let rreg = self.compile_expr(right)
      self.emit(Instr::Move(result, rreg)) |> ignore
      let end_pos = self.code.length()
      self.patch_jump(jmp_false, end_pos)
      result
    }
    @parser.ExprKind::Binary(@parser.BinOp::Or, left, right) => {
      let lreg = self.compile_expr(left)
      let result = self.alloc_reg()
      self.emit(Instr::Move(result, lreg)) |> ignore
      let jmp_false = self.emit(Instr::JmpIfFalse(lreg, 0))
      let jmp_end = self.emit(Instr::Jmp(0))
      let after_true = self.code.length()
      self.patch_jump(jmp_false, after_true)
      let rreg = self.compile_expr(right)
      self.emit(Instr::Move(result, rreg)) |> ignore
      let end_pos = self.code.length()
      self.patch_jump(jmp_end, end_pos)
      result
    }
    @parser.ExprKind::Binary(op, left, right) => {
      let lreg = self.compile_expr(left)
      let rreg = self.compile_expr(right)
      let dst = self.alloc_reg()
      let instr = match op {
        @parser.BinOp::Add => Instr::Add(dst, lreg, rreg)
        @parser.BinOp::Sub => Instr::Sub(dst, lreg, rreg)
        @parser.BinOp::Mul => Instr::Mul(dst, lreg, rreg)
        @parser.BinOp::Div => Instr::Div(dst, lreg, rreg)
        @parser.BinOp::Mod => Instr::Mod(dst, lreg, rreg)
        @parser.BinOp::Pow => Instr::Pow(dst, lreg, rreg)
        @parser.BinOp::Concat => Instr::Concat(dst, lreg, rreg)
        @parser.BinOp::And => Instr::Move(dst, lreg)
        @parser.BinOp::Or => Instr::Move(dst, lreg)
        @parser.BinOp::Eq => Instr::Eq(dst, lreg, rreg)
        @parser.BinOp::Ne => Instr::Ne(dst, lreg, rreg)
        @parser.BinOp::Lt => Instr::Lt(dst, lreg, rreg)
        @parser.BinOp::Le => Instr::Le(dst, lreg, rreg)
        @parser.BinOp::Gt => Instr::Gt(dst, lreg, rreg)
        @parser.BinOp::Ge => Instr::Ge(dst, lreg, rreg)
      }
      self.emit(instr) |> ignore
      dst
    }
  }
  self.current_line = prev_line
  result
}

///|
fn Compiler::compile_exprs_to_regs(
  self : Compiler,
  exprs : Array[@parser.Expr],
) -> (Int, Int) raise CompileError {
  let count = exprs.length()
  let start = self.alloc_regs(count)
  for i in 0..<count {
    let src = self.compile_expr(exprs[i])
    let dst = start + i
    if src != dst {
      self.emit(Instr::Move(dst, src)) |> ignore
    }
  }
  (start, count)
}

///|
fn Compiler::compile_stmt(self : Compiler, stmt : @parser.Stmt) -> Unit raise CompileError {
  let reg_start = self.next_reg
  self.compile_stmt_inner(stmt)
  self.clear_temp_regs(reg_start)
}

///|
fn Compiler::compile_stmt_inner(
  self : Compiler,
  stmt : @parser.Stmt,
) -> Unit raise CompileError {
  self.current_line = stmt.line
  match stmt.kind {
    @parser.StmtKind::LocalAssign(names, exprs) => {
      let mut handled = false
      if names.length() == 1 && exprs.length() == 1 {
        match exprs[0].kind {
          @parser.ExprKind::Function(_) => {
            let name = names[0]
            let reg = self.declare_local(name)
            if self.is_boxed_local(name) {
              self.emit(Instr::NewTable(reg)) |> ignore
            }
            let value_reg = self.compile_expr(exprs[0])
            self.emit_set_local(name, value_reg)
            handled = true
          }
          _ => ()
        }
      }
      if handled {
        ()
      } else {
      let expr_count = exprs.length()
      let multi_last = expr_count > 0 && expr_is_multi(exprs[expr_count - 1])
      let prefix_count = if multi_last { expr_count - 1 } else { expr_count }
      let expr_regs : Array[Int] = []
      for i in 0..<prefix_count {
        expr_regs.push(self.compile_expr(exprs[i]))
      }
      if multi_last {
        self.compile_expr(exprs[expr_count - 1]) |> ignore
      }
      let mut idx = 0
      for name in names {
        let reg = self.declare_local(name)
        if self.is_boxed_local(name) {
          self.emit(Instr::NewTable(reg)) |> ignore
        }
        if idx >= prefix_count && !multi_last && idx >= expr_regs.length() {
          let nil_idx = self.add_const(@types.Value::Nil)
          let temp = self.alloc_reg()
          let prev_line = self.current_line
          self.current_line = -1
          self.emit(Instr::LoadK(temp, nil_idx)) |> ignore
          self.emit_set_local(name, temp)
          self.current_line = prev_line
        } else {
          let src = if idx < prefix_count {
            expr_regs[idx]
          } else if multi_last {
            let temp = self.alloc_reg()
            self.emit(Instr::GetLast(temp, idx - prefix_count)) |> ignore
            temp
          } else {
            expr_regs[idx]
          }
          self.emit_set_local(name, src)
        }
        idx = idx + 1
      }
      }
    }
    @parser.StmtKind::Assign(lvalues, exprs) => {
      for lvalue in lvalues {
        match lvalue {
          @parser.LValue::Name(name) => {
            match self.locals.get(name) {
              Some(_) => ()
              None => {
                self.resolve_upvalue(name) |> ignore
              }
            }
          }
          _ => ()
        }
      }
      let expr_count = exprs.length()
      let multi_last = expr_count > 0 && expr_is_multi(exprs[expr_count - 1])
      let prefix_count = if multi_last { expr_count - 1 } else { expr_count }
      let expr_regs : Array[Int] = []
      for i in 0..<prefix_count {
        expr_regs.push(self.compile_expr(exprs[i]))
      }
      if multi_last {
        self.compile_expr(exprs[expr_count - 1]) |> ignore
      }
      let lvalue_count = lvalues.length()
      let value_regs : Array[Int?] = []
      for idx in 0..<lvalue_count {
        if idx < prefix_count {
          value_regs.push(Some(expr_regs[idx]))
        } else if multi_last {
          let temp = self.alloc_reg()
          self.emit(Instr::GetLast(temp, idx - prefix_count)) |> ignore
          value_regs.push(Some(temp))
        } else if idx < expr_regs.length() {
          value_regs.push(Some(expr_regs[idx]))
        } else {
          value_regs.push(None)
        }
      }
      let lrefs : Array[LValueRef] = []
      for lvalue in lvalues {
        match lvalue {
          @parser.LValue::Name(name) => {
            match self.locals.get(name) {
              Some(_) => lrefs.push(LValueRef::Local(name))
              None => {
                match self.resolve_upvalue(name) {
                  Some(up_idx) => lrefs.push(LValueRef::Upvalue(up_idx))
                  None => {
                    let name_idx = self.add_const(@types.Value::String(name))
                    lrefs.push(LValueRef::Global(name_idx))
                  }
                }
              }
            }
          }
          @parser.LValue::Field(base, name) => {
            let base_reg = self.compile_expr(base)
            let name_idx = self.add_const(@types.Value::String(name))
            lrefs.push(LValueRef::Field(base_reg, name_idx))
          }
          @parser.LValue::Index(base, key) => {
            let base_reg = self.compile_expr(base)
            let key_reg = self.compile_expr(key)
            lrefs.push(LValueRef::Index(base_reg, key_reg))
          }
        }
      }
      let mut nil_reg : Int? = None
      for i in 0..<lrefs.length() {
        let src = match value_regs[i] {
          Some(reg) => reg
          None => {
            match nil_reg {
              Some(reg) => reg
              None => {
                let reg = self.alloc_reg()
                let nil_idx = self.add_const(@types.Value::Nil)
                self.emit(Instr::LoadK(reg, nil_idx)) |> ignore
                nil_reg = Some(reg)
                reg
              }
            }
          }
        }
        match lrefs[i] {
          LValueRef::Local(name) => self.emit_set_local(name, src)
          LValueRef::Upvalue(up_idx) => {
            self.emit(Instr::SetUpvalue(src, up_idx)) |> ignore
          }
          LValueRef::Global(name_idx) => {
            self.emit(Instr::SetGlobal(src, name_idx)) |> ignore
          }
          LValueRef::Field(base_reg, name_idx) => {
            self.emit(Instr::SetField(base_reg, name_idx, src)) |> ignore
          }
          LValueRef::Index(base_reg, key_reg) => {
            self.emit(Instr::SetIndex(base_reg, key_reg, src)) |> ignore
          }
        }
      }
    }
    @parser.StmtKind::While(cond, body) => {
      self.break_stack.push([])
      let loop_start = self.code.length()
      let cond_reg = self.compile_expr(cond)
      let stmt_line = self.current_line
      self.current_line = cond.line
      let jmp_false = self.emit(Instr::JmpIfFalse(cond_reg, 0))
      self.current_line = stmt_line
      self.begin_scope()
      for stmt in body {
        self.compile_stmt(stmt)
      }
      self.end_scope()
      let jmp_back = self.emit(Instr::Jmp(0))
      self.patch_jump(jmp_back, loop_start)
      let loop_end = self.code.length()
      self.patch_jump(jmp_false, loop_end)
      let breaks = self.break_stack.unsafe_pop()
      for idx in breaks {
        self.patch_jump(idx, loop_end)
      }
    }
    @parser.StmtKind::Repeat(body, cond) => {
      self.break_stack.push([])
      let loop_start = self.code.length()
      self.begin_scope()
      for stmt in body {
        self.compile_stmt(stmt)
      }
      let cond_reg = self.compile_expr(cond)
      self.end_scope()
      let stmt_line = self.current_line
      self.current_line = cond.line
      let jmp_false = self.emit(Instr::JmpIfFalse(cond_reg, 0))
      self.current_line = stmt_line
      self.patch_jump(jmp_false, loop_start)
      let loop_end = self.code.length()
      let breaks = self.break_stack.unsafe_pop()
      for idx in breaks {
        self.patch_jump(idx, loop_end)
      }
    }
    @parser.StmtKind::ForNum(name, start, limit, step, body) => {
      let stmt_line = self.current_line
      let start_reg = self.compile_expr(start)
      let limit_reg = self.compile_expr(limit)
      let step_reg = match step {
        Some(expr) => self.compile_expr(expr)
        None => {
          let reg = self.alloc_reg()
          let idx = self.add_const(@types.Value::Number(1.0))
          self.emit(Instr::LoadK(reg, idx)) |> ignore
          reg
        }
      }
      self.current_line = start.line
      self.emit(Instr::ToNumber(start_reg, start_reg)) |> ignore
      self.current_line = limit.line
      self.emit(Instr::ToNumber(limit_reg, limit_reg)) |> ignore
      self.current_line = match step {
        Some(expr) => expr.line
        None => stmt_line
      }
      self.emit(Instr::ToNumber(step_reg, step_reg)) |> ignore
      self.current_line = stmt_line
      let control_reg = self.alloc_reg()
      self.emit(Instr::Move(control_reg, start_reg)) |> ignore

      self.begin_scope()
      let loop_reg = self.declare_local(name)
      self.break_stack.push([])

      let zero_reg = self.alloc_reg()
      let zero_idx = self.add_const(@types.Value::Number(0.0))
      self.emit(Instr::LoadK(zero_reg, zero_idx)) |> ignore
      let step_pos_reg = self.alloc_reg()
      let cond_reg = self.alloc_reg()

      let loop_start = self.code.length()
      self.emit(Instr::Ge(step_pos_reg, step_reg, zero_reg)) |> ignore
      let jmp_neg = self.emit(Instr::JmpIfFalse(step_pos_reg, 0))
      let cond_pos = self.alloc_reg()
      self.emit(Instr::Le(cond_pos, control_reg, limit_reg)) |> ignore
      self.emit(Instr::Move(cond_reg, cond_pos)) |> ignore
      let jmp_after = self.emit(Instr::Jmp(0))
      let neg_pos = self.code.length()
      self.patch_jump(jmp_neg, neg_pos)
      let cond_neg = self.alloc_reg()
      self.emit(Instr::Ge(cond_neg, control_reg, limit_reg)) |> ignore
      self.emit(Instr::Move(cond_reg, cond_neg)) |> ignore
      let after_cond = self.code.length()
      self.patch_jump(jmp_after, after_cond)

      let jmp_out = self.emit(Instr::JmpIfFalse(cond_reg, 0))
      if self.is_boxed_local(name) {
        self.emit(Instr::NewTable(loop_reg)) |> ignore
      }
      self.emit_set_local(name, control_reg)
      for stmt in body {
        self.compile_stmt(stmt)
      }
      self.emit(Instr::Add(control_reg, control_reg, step_reg)) |> ignore
      let jmp_back = self.emit(Instr::Jmp(0))
      self.patch_jump(jmp_back, loop_start)
      let loop_end = self.code.length()
      self.patch_jump(jmp_out, loop_end)
      let breaks = self.break_stack.unsafe_pop()
      for idx in breaks {
        self.patch_jump(idx, loop_end)
      }
      self.end_scope()
    }
    @parser.StmtKind::ForIn(names, iter_exprs, body) => {
      let stmt_line = self.current_line
      let iter_reg = self.alloc_reg()
      let state_reg = self.alloc_reg()
      let control_reg = self.alloc_reg()
      let target_regs : Array[Int] = [iter_reg, state_reg, control_reg]
      let mut filled = 0
      let expr_count = iter_exprs.length()
      for i in 0..<expr_count {
        let expr = iter_exprs[i]
        let is_last = i == expr_count - 1
        if is_last && expr_is_multi(expr) {
          let first_reg = self.compile_expr(expr)
          if filled < 3 {
            self.emit(Instr::Move(target_regs[filled], first_reg)) |> ignore
            filled = filled + 1
          }
          let mut last_idx = 1
          while filled < 3 {
            let temp = self.alloc_reg()
            self.emit(Instr::GetLast(temp, last_idx)) |> ignore
            self.emit(Instr::Move(target_regs[filled], temp)) |> ignore
            filled = filled + 1
            last_idx = last_idx + 1
          }
        } else {
          let reg = self.compile_expr(expr)
          if filled < 3 {
            self.emit(Instr::Move(target_regs[filled], reg)) |> ignore
            filled = filled + 1
          }
        }
      }
      while filled < 3 {
        let nil_idx = self.add_const(@types.Value::Nil)
        self.emit(Instr::LoadK(target_regs[filled], nil_idx)) |> ignore
        filled = filled + 1
      }

      self.begin_scope()
      let loop_regs : Array[Int] = []
      for name in names {
        let reg = self.declare_local(name)
        loop_regs.push(reg)
      }
      self.break_stack.push([])

      let nil_reg = self.alloc_reg()
      let nil_idx = self.add_const(@types.Value::Nil)
      self.emit(Instr::LoadK(nil_reg, nil_idx)) |> ignore
      let arg_start = self.alloc_regs(2)
      let result_reg = self.alloc_reg()
      let is_nil_reg = self.alloc_reg()

      let loop_start = self.code.length()
      self.emit(Instr::Move(arg_start, state_reg)) |> ignore
      self.emit(Instr::Move(arg_start + 1, control_reg)) |> ignore
      if iter_exprs.length() > 0 {
        self.current_line = iter_exprs[0].line
      }
      self.emit(Instr::Call(result_reg, iter_reg, arg_start, 2)) |> ignore
      self.current_line = stmt_line
      self.emit(Instr::Eq(is_nil_reg, result_reg, nil_reg)) |> ignore
      let jmp_body = self.emit(Instr::JmpIfFalse(is_nil_reg, 0))
      let jmp_end = self.emit(Instr::Jmp(0))
      let body_start = self.code.length()
      self.patch_jump(jmp_body, body_start)

      if loop_regs.length() > 0 {
        if self.is_boxed_local(names[0]) {
          self.emit(Instr::NewTable(loop_regs[0])) |> ignore
        }
        self.emit_set_local(names[0], result_reg)
        for i in 1..<loop_regs.length() {
          let temp = self.alloc_reg()
          self.emit(Instr::GetLast(temp, i)) |> ignore
          if self.is_boxed_local(names[i]) {
            self.emit(Instr::NewTable(loop_regs[i])) |> ignore
          }
          self.emit_set_local(names[i], temp)
        }
      }
      for stmt in body {
        self.compile_stmt(stmt)
      }
      self.emit(Instr::Move(control_reg, result_reg)) |> ignore
      let jmp_back = self.emit(Instr::Jmp(0))
      self.patch_jump(jmp_back, loop_start)
      let loop_end = self.code.length()
      self.patch_jump(jmp_end, loop_end)
      let breaks = self.break_stack.unsafe_pop()
      for idx in breaks {
        self.patch_jump(idx, loop_end)
      }
      self.end_scope()
    }
    @parser.StmtKind::If(branches, else_body) => {
      let end_jumps : Array[Int] = []
      for branch in branches {
        let cond_reg = self.compile_expr(branch.cond)
        let stmt_line = self.current_line
        self.current_line = branch.cond.line
        let jmp_false = self.emit(Instr::JmpIfFalse(cond_reg, 0))
        self.current_line = stmt_line
        self.begin_scope()
        for stmt in branch.body {
          self.compile_stmt(stmt)
        }
        self.end_scope()
        let jmp_line = if branch.body.length() > 0 {
          branch.body[branch.body.length() - 1].line
        } else {
          branch.cond.line
        }
        self.current_line = jmp_line
        let jmp_end = self.emit(Instr::Jmp(0))
        end_jumps.push(jmp_end)
        let after_branch = self.code.length()
        self.patch_jump(jmp_false, after_branch)
      }
      self.begin_scope()
      for stmt in else_body {
        self.compile_stmt(stmt)
      }
      self.end_scope()
      let end_pos = self.code.length()
      for jmp in end_jumps {
        self.patch_jump(jmp, end_pos)
      }
    }
    @parser.StmtKind::Return(exprs) => {
      let expr_count = exprs.length()
      if expr_count == 0 {
        self.emit(Instr::ReturnMulti(0, 0)) |> ignore
      } else if expr_is_multi(exprs[expr_count - 1]) {
        if expr_count > 1 {
          let prefix_exprs = exprs.sub(start=0, end=expr_count - 1).to_array()
          let (start, count) = self.compile_exprs_to_regs(prefix_exprs)
          self.compile_expr(exprs[expr_count - 1]) |> ignore
          self.emit(Instr::ReturnLast(start, count)) |> ignore
        } else {
          self.compile_expr(exprs[0]) |> ignore
          self.emit(Instr::ReturnLast(0, 0)) |> ignore
        }
      } else {
        let (start, count) = self.compile_exprs_to_regs(exprs)
        if count == 1 {
          self.emit(Instr::Return(start)) |> ignore
        } else {
          self.emit(Instr::ReturnMulti(start, count)) |> ignore
        }
      }
    }
    @parser.StmtKind::Break => {
      if self.break_stack.length() == 0 {
        raise CompileError::InvalidBreak("break outside loop")
      }
      let jmp = self.emit(Instr::Jmp(0))
      let current = self.break_stack[self.break_stack.length() - 1]
      current.push(jmp)
    }
    @parser.StmtKind::Expr(expr) => {
      self.compile_expr(expr) |> ignore
    }
    @parser.StmtKind::Block(stmts) => {
      self.begin_scope()
      for stmt in stmts {
        self.compile_stmt(stmt)
      }
      self.end_scope()
    }
  }
}

///|
pub fn compile_ast(ast : @parser.Chunk) -> Chunk raise CompileError {
  let captures = analyze_chunk(ast.stmts)
  let compiler = Compiler::new(captures, None)
  compiler.is_vararg = true
  for stmt in ast.stmts {
    compiler.compile_stmt(stmt)
  }
  let needs_return = if compiler.code.length() == 0 {
    true
  } else {
    match compiler.code[compiler.code.length() - 1] {
      Instr::Return(_) => false
      Instr::ReturnMulti(_, _) => false
      Instr::ReturnLast(_, _) => false
      _ => true
    }
  }
  if needs_return {
    compiler.current_line = ast.line_count
    compiler.emit(Instr::ReturnMulti(0, 0)) |> ignore
  }
  compiler.finish()
}

///|
fn line_of_pos(source : String, pos : Int) -> Int {
  let len = source.length()
  let limit = if pos < len { pos } else { len }
  let mut line = 1
  let mut i = 0
  while i < limit {
    let code = source.code_unit_at(i).to_int()
    if code == 10 || code == 13 {
      line = line + 1
      let mut next = i + 1
      if next < limit {
        let next_code = source.code_unit_at(next).to_int()
        if (code == 10 && next_code == 13) || (code == 13 && next_code == 10) {
          next = next + 1
        }
      }
      i = next
    } else {
      i = i + 1
    }
  }
  line
}

///|
fn token_span_text(source : String, span : @lexer.TokenSpan) -> String {
  match span.token {
    @lexer.Token::Eof => "<eof>"
    _ => {
      let view : Result[StringView, Error] = try? source[span.start:span.end]
      match view {
        Ok(text) => text.to_string()
        Err(_) => "<eof>"
      }
    }
  }
}

///|
fn token_text_at(source : String, pos : Int) -> String {
  let tokens_result : Result[Array[@lexer.TokenSpan], @lexer.LexError] =
    try? @lexer.lex(source)
  let tokens : Array[@lexer.TokenSpan] = match tokens_result {
    Ok(list) => list
    Err(_) => []
  }
  for span in tokens {
    if span.start == pos {
      return token_span_text(source, span)
    }
  }
  if pos >= source.length() {
    return "<eof>"
  }
  let view : Result[StringView, Error] = try? source[pos:pos + 1]
  match view {
    Ok(text) => text.to_string()
    Err(_) => "<eof>"
  }
}

///|
fn format_parse_error(source : String, err : @parser.ParseError) -> String {
  match err {
    @parser.ParseError::SyntaxLimit(pos) => {
      let line = line_of_pos(source, pos)
      "[string \"chunk\"]:\{line}: syntax levels"
    }
    @parser.ParseError::Limit(message, pos) => {
      let line = line_of_pos(source, pos)
      "[string \"chunk\"]: \{message} (line \{line})"
    }
    _ => {
      let pos = match err {
        @parser.ParseError::UnexpectedToken(_, pos) => pos
        @parser.ParseError::ExpectedToken(_, pos) => pos
        @parser.ParseError::SyntaxLimit(pos) => pos
        @parser.ParseError::Limit(_, pos) => pos
      }
      let line = line_of_pos(source, pos)
      let token = token_text_at(source, pos)
      "[string \"chunk\"]:\{line}: syntax error near '\{token}'"
    }
  }
}

///|
pub fn compile(source : String) -> Chunk raise CompileError {
  let ast = @parser.parse(source) catch {
    e => raise CompileError::Parse(format_parse_error(source, e))
  }
  compile_ast(ast)
}
