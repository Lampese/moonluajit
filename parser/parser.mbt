///|
pub suberror ParseError {
  UnexpectedToken(String, Int)
  ExpectedToken(String, Int)
  SyntaxLimit(Int)
  Limit(String, Int)
} derive(Show)

///|
priv struct Parser {
  tokens : Array[@lexer.TokenSpan]
  line_starts : Array[Int]
  mut idx : Int
  mut line_idx : Int
  mut last_end : Int
  mut depth : Int
  local_counts : Array[Int]
  function_positions : Array[Int]
}

///|
fn Parser::new(tokens : Array[@lexer.TokenSpan], line_starts : Array[Int]) -> Parser {
  {
    tokens,
    line_starts,
    idx: 0,
    line_idx: 0,
    last_end: 0,
    depth: 0,
    local_counts: [0],
    function_positions: [0],
  }
}

///|
let max_syntax_depth : Int = 200
let max_locals : Int = 200
let max_upvalues : Int = 60

///|
fn Parser::enter_level(self : Parser, pos : Int) -> Unit raise ParseError {
  self.depth = self.depth + 1
  if self.depth > max_syntax_depth {
    raise ParseError::SyntaxLimit(pos)
  }
}

///|
fn Parser::leave_level(self : Parser) -> Unit {
  self.depth = self.depth - 1
}

///|
fn Parser::enter_function(self : Parser, pos : Int) -> Unit {
  self.local_counts.push(0)
  self.function_positions.push(pos)
}

///|
fn Parser::leave_function(self : Parser) -> Unit {
  self.local_counts.pop() |> ignore
  self.function_positions.pop() |> ignore
}

///|
fn Parser::add_locals(self : Parser, count : Int, pos : Int) -> Unit raise ParseError {
  if self.local_counts.length() == 0 {
    return
  }
  let idx = self.local_counts.length() - 1
  let next = self.local_counts[idx] + count
  if next > max_locals {
    let func_pos = if idx < self.function_positions.length() {
      self.function_positions[idx]
    } else {
      pos
    }
    raise ParseError::Limit("too many local variables", func_pos)
  }
  self.local_counts[idx] = next
}

///|
fn Parser::check_upvalue_limit(self : Parser, pos : Int) -> Unit raise ParseError {
  if self.local_counts.length() == 0 {
    return
  }
  if self.function_positions.length() <= 1 {
    return
  }
  let idx = self.local_counts.length() - 1
  if self.local_counts[idx] > max_upvalues {
    raise ParseError::Limit("too many upvalues", pos)
  }
}

///|
fn Parser::peek(self : Parser) -> @lexer.TokenSpan {
  self.tokens[self.idx]
}

///|
fn Parser::advance(self : Parser) -> @lexer.TokenSpan {
  let tok = self.tokens[self.idx]
  self.idx = self.idx + 1
  self.last_end = tok.end
  tok
}

///|
fn build_line_starts(source : String) -> Array[Int] {
  let starts : Array[Int] = [0]
  let len = source.length()
  let mut i = 0
  while i < len {
    let code = source.code_unit_at(i).to_int()
    if code == 10 || code == 13 {
      let mut next = i + 1
      if next < len {
        let next_code = source.code_unit_at(next).to_int()
        if (code == 10 && next_code == 13) || (code == 13 && next_code == 10) {
          next = next + 1
        }
      }
      starts.push(next)
      i = next
    } else {
      i = i + 1
    }
  }
  starts
}

///|
fn Parser::line_of(self : Parser, pos : Int) -> Int {
  let mut idx = self.line_idx
  while idx + 1 < self.line_starts.length() && self.line_starts[idx + 1] <= pos {
    idx = idx + 1
  }
  self.line_idx = idx
  idx + 1
}

///|
fn Parser::has_line_break_to_next(self : Parser) -> Bool {
  let last_line = self.line_of(self.last_end)
  let next_line = self.line_of(self.peek().start)
  next_line > last_line
}

///|
fn Parser::match_symbol(self : Parser, sym : @lexer.Symbol) -> Bool {
  match self.peek().token {
    @lexer.Token::Symbol(s) if s == sym => {
      self.advance() |> ignore
      true
    }
    _ => false
  }
}

///|
fn Parser::match_keyword(self : Parser, kw : @lexer.Keyword) -> Bool {
  match self.peek().token {
    @lexer.Token::Keyword(k) if k == kw => {
      self.advance() |> ignore
      true
    }
    _ => false
  }
}

///|
fn Parser::expect_symbol(self : Parser, sym : @lexer.Symbol) -> Unit raise ParseError {
  if !self.match_symbol(sym) {
    let pos = self.peek().start
    raise ParseError::ExpectedToken("symbol", pos)
  }
}

///|
fn Parser::expect_keyword(self : Parser, kw : @lexer.Keyword) -> Unit raise ParseError {
  if !self.match_keyword(kw) {
    let pos = self.peek().start
    raise ParseError::ExpectedToken("keyword", pos)
  }
}

///|
fn is_stop_keyword(candidate : @lexer.Keyword, stop : Array[@lexer.Keyword]) -> Bool {
  for kw in stop {
    if kw == candidate {
      return true
    }
  }
  false
}

///|
fn Parser::parse_primary(self : Parser) -> Expr raise ParseError {
  let span = self.peek()
  let line = self.line_of(span.start)
  match span.token {
    @lexer.Token::Number(n) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::Number(n) }
    }
    @lexer.Token::String(text) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::String(text) }
    }
    @lexer.Token::Symbol(@lexer.Symbol::Dot3) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::Vararg }
    }
    @lexer.Token::Keyword(@lexer.Keyword::True) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::Bool(true) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::False) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::Bool(false) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Nil) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::Nil }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Function) => {
      self.advance() |> ignore
      let func = self.parse_function_body()
      Expr::{ line, kind: ExprKind::Function(func) }
    }
    @lexer.Token::Ident(name) => {
      self.advance() |> ignore
      Expr::{ line, kind: ExprKind::Var(name) }
    }
    @lexer.Token::Symbol(@lexer.Symbol::LParen) => {
      self.advance() |> ignore
      let expr = self.parse_expr()
      self.expect_symbol(@lexer.Symbol::RParen)
      Expr::{ line, kind: ExprKind::Paren(expr) }
    }
    @lexer.Token::Symbol(@lexer.Symbol::LBrace) => self.parse_table_constructor()
    _ => raise ParseError::UnexpectedToken("expression", span.start)
  }
}

///|
fn Parser::parse_call_args(self : Parser) -> Array[Expr] raise ParseError {
  if self.match_symbol(@lexer.Symbol::LParen) {
    if self.match_symbol(@lexer.Symbol::RParen) {
      []
    } else {
      let args = self.parse_expr_list()
      self.expect_symbol(@lexer.Symbol::RParen)
      args
    }
  } else {
    match self.peek().token {
      @lexer.Token::String(text) => {
        let span = self.peek()
        let line = self.line_of(span.start)
        self.advance() |> ignore
        [Expr::{ line, kind: ExprKind::String(text) }]
      }
      @lexer.Token::Symbol(@lexer.Symbol::LBrace) => {
        let table_expr = self.parse_table_constructor()
        [table_expr]
      }
      _ => raise ParseError::ExpectedToken("function arguments", self.peek().start)
    }
  }
}

///|
fn Parser::parse_prefix(self : Parser) -> Expr raise ParseError {
  let mut expr = self.parse_primary()
  while true {
    match self.peek().token {
      @lexer.Token::Symbol(@lexer.Symbol::Dot) => {
        self.advance() |> ignore
        match self.advance().token {
          @lexer.Token::Ident(name) => {
            let line = expr.line
            expr = Expr::{ line, kind: ExprKind::Field(expr, name) }
          }
          _ => raise ParseError::ExpectedToken("identifier", self.peek().start)
        }
      }
      @lexer.Token::Symbol(@lexer.Symbol::LBracket) => {
        self.advance() |> ignore
        let key = self.parse_expr()
        self.expect_symbol(@lexer.Symbol::RBracket)
        let line = expr.line
        expr = Expr::{ line, kind: ExprKind::Index(expr, key) }
      }
      @lexer.Token::Symbol(@lexer.Symbol::Colon) => {
        self.advance() |> ignore
        let method_name = match self.advance().token {
          @lexer.Token::Ident(name) => name
          _ => raise ParseError::ExpectedToken("identifier", self.peek().start)
        }
        let args = self.parse_call_args()
        expr = Expr::{ line: expr.line, kind: ExprKind::MethodCall(expr, method_name, args) }
      }
      @lexer.Token::Symbol(@lexer.Symbol::LParen)
      | @lexer.Token::Symbol(@lexer.Symbol::LBrace)
      | @lexer.Token::String(_) => {
        if self.has_line_break_to_next() {
          break
        }
        let args = self.parse_call_args()
        expr = Expr::{ line: expr.line, kind: ExprKind::Call(expr, args) }
      }
      _ => break
    }
  }
  expr
}

///|
fn Parser::parse_table_constructor(self : Parser) -> Expr raise ParseError {
  let line = self.line_of(self.peek().start)
  self.expect_symbol(@lexer.Symbol::LBrace)
  let fields : Array[TableField] = []
  if self.match_symbol(@lexer.Symbol::RBrace) {
    return Expr::{ line, kind: ExprKind::Table(fields) }
  }
  while true {
    match self.peek().token {
      @lexer.Token::Symbol(@lexer.Symbol::LBracket) => {
        self.advance() |> ignore
        let key = self.parse_expr()
        self.expect_symbol(@lexer.Symbol::RBracket)
        self.expect_symbol(@lexer.Symbol::Assign)
        let value = self.parse_expr()
        fields.push(TableField::Indexed(key, value))
      }
      @lexer.Token::Ident(name) => {
        if self.peek_next().token is @lexer.Token::Symbol(@lexer.Symbol::Assign) {
          self.advance() |> ignore
          self.expect_symbol(@lexer.Symbol::Assign)
          let value = self.parse_expr()
          fields.push(TableField::Named(name, value))
        } else {
          let value = self.parse_expr()
          fields.push(TableField::Array(value))
        }
      }
      _ => {
        let value = self.parse_expr()
        fields.push(TableField::Array(value))
      }
    }
    if self.match_symbol(@lexer.Symbol::Comma) || self.match_symbol(@lexer.Symbol::Semicolon) {
      if self.match_symbol(@lexer.Symbol::RBrace) {
        break
      }
      continue
    }
    self.expect_symbol(@lexer.Symbol::RBrace)
    break
  }
  Expr::{ line, kind: ExprKind::Table(fields) }
}

///|
fn Parser::peek_next(self : Parser) -> @lexer.TokenSpan {
  if self.idx + 1 < self.tokens.length() {
    self.tokens[self.idx + 1]
  } else {
    self.tokens[self.tokens.length() - 1]
  }
}

///|
fn Parser::parse_function_body(self : Parser) -> FuncDef raise ParseError {
  let func_pos = self.last_end
  self.check_upvalue_limit(func_pos)
  self.enter_function(func_pos)
  self.expect_symbol(@lexer.Symbol::LParen)
  let params : Array[String] = []
  let mut is_vararg = false
  if !self.match_symbol(@lexer.Symbol::RParen) {
    while true {
      match self.peek().token {
        @lexer.Token::Symbol(@lexer.Symbol::Dot3) => {
          self.advance() |> ignore
          is_vararg = true
          break
        }
        @lexer.Token::Ident(name) => {
          self.advance() |> ignore
          params.push(name)
        }
        _ => raise ParseError::ExpectedToken("parameter", self.peek().start)
      }
      if self.match_symbol(@lexer.Symbol::Comma) {
        continue
      }
      break
    }
    self.expect_symbol(@lexer.Symbol::RParen)
  }
  self.add_locals(params.length(), func_pos)
  let body = self.parse_block()
  let end_line = self.line_of(self.peek().start)
  self.expect_keyword(@lexer.Keyword::End)
  self.leave_function()
  FuncDef::{ params, is_vararg, body, end_line }
}
fn Parser::parse_unary(self : Parser) -> Expr raise ParseError {
  match self.peek().token {
    @lexer.Token::Symbol(@lexer.Symbol::Minus) => {
      let line = self.line_of(self.advance().start)
      let expr = self.parse_unary()
      Expr::{ line, kind: ExprKind::Unary(UnOp::Neg, expr) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Not) => {
      let line = self.line_of(self.advance().start)
      let expr = self.parse_unary()
      Expr::{ line, kind: ExprKind::Unary(UnOp::Not, expr) }
    }
    @lexer.Token::Symbol(@lexer.Symbol::Hash) => {
      let line = self.line_of(self.advance().start)
      let expr = self.parse_unary()
      Expr::{ line, kind: ExprKind::Unary(UnOp::Len, expr) }
    }
    _ => self.parse_pow()
  }
}

///|
fn Parser::parse_pow(self : Parser) -> Expr raise ParseError {
  let expr = self.parse_prefix()
  if self.match_symbol(@lexer.Symbol::Caret) {
    self.enter_level(self.peek().start)
    let rhs = self.parse_unary()
    self.leave_level()
    Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Pow, expr, rhs) }
  } else {
    expr
  }
}

///|
fn Parser::parse_mul(self : Parser) -> Expr raise ParseError {
  let mut expr = self.parse_unary()
  while true {
    if self.match_symbol(@lexer.Symbol::Star) {
      let rhs = self.parse_unary()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Mul, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Slash) {
      let rhs = self.parse_unary()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Div, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Percent) {
      let rhs = self.parse_unary()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Mod, expr, rhs) }
      continue
    }
    break
  }
  expr
}

///|
fn Parser::parse_add(self : Parser) -> Expr raise ParseError {
  let mut expr = self.parse_mul()
  while true {
    if self.match_symbol(@lexer.Symbol::Plus) {
      let rhs = self.parse_mul()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Add, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Minus) {
      let rhs = self.parse_mul()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Sub, expr, rhs) }
      continue
    }
    break
  }
  expr
}

///|
fn Parser::parse_concat(self : Parser) -> Expr raise ParseError {
  let expr = self.parse_add()
  if self.match_symbol(@lexer.Symbol::Dot2) {
    self.enter_level(self.peek().start)
    let rhs = self.parse_concat()
    self.leave_level()
    Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Concat, expr, rhs) }
  } else {
    expr
  }
}

///|
fn Parser::parse_compare(self : Parser) -> Expr raise ParseError {
  let mut expr = self.parse_concat()
  while true {
    if self.match_symbol(@lexer.Symbol::Eq) {
      let rhs = self.parse_concat()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Eq, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Ne) {
      let rhs = self.parse_concat()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Ne, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Lt) {
      let rhs = self.parse_concat()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Lt, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Le) {
      let rhs = self.parse_concat()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Le, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Gt) {
      let rhs = self.parse_concat()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Gt, expr, rhs) }
      continue
    }
    if self.match_symbol(@lexer.Symbol::Ge) {
      let rhs = self.parse_concat()
      expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Ge, expr, rhs) }
      continue
    }
    break
  }
  expr
}

///|
fn Parser::parse_and(self : Parser) -> Expr raise ParseError {
  let mut expr = self.parse_compare()
  while self.match_keyword(@lexer.Keyword::And) {
    let rhs = self.parse_compare()
    expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::And, expr, rhs) }
  }
  expr
}

///|
fn Parser::parse_or(self : Parser) -> Expr raise ParseError {
  let mut expr = self.parse_and()
  while self.match_keyword(@lexer.Keyword::Or) {
    let rhs = self.parse_and()
    expr = Expr::{ line: expr.line, kind: ExprKind::Binary(BinOp::Or, expr, rhs) }
  }
  expr
}

///|
fn Parser::parse_expr(self : Parser) -> Expr raise ParseError {
  self.enter_level(self.peek().start)
  let expr = self.parse_or()
  self.leave_level()
  expr
}

///|
fn Parser::parse_block_until(
  self : Parser,
  stop : Array[@lexer.Keyword],
) -> Array[Stmt] raise ParseError {
  self.enter_level(self.peek().start)
  let stmts : Array[Stmt] = []
  while true {
    match self.peek().token {
      @lexer.Token::Eof => break
      @lexer.Token::Keyword(k) if is_stop_keyword(k, stop) => break
      _ => {
        let stmt = self.parse_stmt()
        stmts.push(stmt)
        self.match_symbol(@lexer.Symbol::Semicolon) |> ignore
      }
    }
  }
  self.leave_level()
  stmts
}

///|
fn Parser::parse_block(self : Parser) -> Array[Stmt] raise ParseError {
  self.parse_block_until([@lexer.Keyword::End])
}

///|
fn Parser::peek_starts_expr(self : Parser) -> Bool {
  match self.peek().token {
    @lexer.Token::Number(_) => true
    @lexer.Token::String(_) => true
    @lexer.Token::Ident(_) => true
    @lexer.Token::Keyword(@lexer.Keyword::True) => true
    @lexer.Token::Keyword(@lexer.Keyword::False) => true
    @lexer.Token::Keyword(@lexer.Keyword::Nil) => true
    @lexer.Token::Keyword(@lexer.Keyword::Not) => true
    @lexer.Token::Keyword(@lexer.Keyword::Function) => true
    @lexer.Token::Symbol(@lexer.Symbol::Dot3) => true
    @lexer.Token::Symbol(@lexer.Symbol::Minus) => true
    @lexer.Token::Symbol(@lexer.Symbol::Hash) => true
    @lexer.Token::Symbol(@lexer.Symbol::LParen) => true
    @lexer.Token::Symbol(@lexer.Symbol::LBrace) => true
    _ => false
  }
}

///|
fn Parser::parse_expr_list(self : Parser) -> Array[Expr] raise ParseError {
  let exprs : Array[Expr] = []
  exprs.push(self.parse_expr())
  while self.match_symbol(@lexer.Symbol::Comma) {
    exprs.push(self.parse_expr())
  }
  exprs
}

///|
fn Parser::parse_name_list(self : Parser, first : String) -> Array[String] raise ParseError {
  let names : Array[String] = [first]
  while self.match_symbol(@lexer.Symbol::Comma) {
    match self.advance().token {
      @lexer.Token::Ident(name) => names.push(name)
      _ => raise ParseError::ExpectedToken("identifier", self.peek().start)
    }
  }
  names
}

///|
fn Parser::parse_stmt(self : Parser) -> Stmt raise ParseError {
  let span = self.peek()
  let line = self.line_of(span.start)
  match span.token {
    @lexer.Token::Keyword(@lexer.Keyword::Local) => {
      self.advance() |> ignore
      if self.match_keyword(@lexer.Keyword::Function) {
        let name = match self.advance().token {
          @lexer.Token::Ident(name) => name
          _ => raise ParseError::ExpectedToken("identifier", span.start)
        }
        self.add_locals(1, span.start)
        let func_def = self.parse_function_body()
        let func = Expr::{ line, kind: ExprKind::Function(func_def) }
        Stmt::{ line, kind: StmtKind::LocalAssign([name], [func]) }
      } else {
        match self.advance().token {
          @lexer.Token::Ident(name) => {
            let names = self.parse_name_list(name)
            let exprs = if self.match_symbol(@lexer.Symbol::Assign) {
              self.parse_expr_list()
            } else {
              []
            }
            self.add_locals(names.length(), span.start)
            Stmt::{ line, kind: StmtKind::LocalAssign(names, exprs) }
          }
          _ => raise ParseError::ExpectedToken("identifier", span.start)
        }
      }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Function) => {
      self.advance() |> ignore
      let names : Array[String] = []
      let first = match self.advance().token {
        @lexer.Token::Ident(name) => name
        _ => raise ParseError::ExpectedToken("identifier", span.start)
      }
      names.push(first)
      let mut method_name : String? = None
      while true {
        if self.match_symbol(@lexer.Symbol::Dot) {
          match self.advance().token {
            @lexer.Token::Ident(name) => names.push(name)
            _ => raise ParseError::ExpectedToken("identifier", self.peek().start)
          }
          continue
        }
        if self.match_symbol(@lexer.Symbol::Colon) {
          match self.advance().token {
            @lexer.Token::Ident(name) => method_name = Some(name)
            _ => raise ParseError::ExpectedToken("identifier", self.peek().start)
          }
        }
        break
      }
      let mut func_def = self.parse_function_body()
      match method_name {
        Some(name) => {
          let params : Array[String] = ["self"]
          for param in func_def.params {
            params.push(param)
          }
          func_def = FuncDef::{
            params,
            is_vararg: func_def.is_vararg,
            body: func_def.body,
            end_line: func_def.end_line,
          }
          let mut base = Expr::{ line, kind: ExprKind::Var(names[0]) }
          for i in 1..<names.length() {
            base = Expr::{ line, kind: ExprKind::Field(base, names[i]) }
          }
          let func = Expr::{ line, kind: ExprKind::Function(func_def) }
          Stmt::{ line, kind: StmtKind::Assign([LValue::Field(base, name)], [func]) }
        }
        None => {
          if names.length() == 1 {
            let func = Expr::{ line, kind: ExprKind::Function(func_def) }
            Stmt::{ line, kind: StmtKind::Assign([LValue::Name(names[0])], [func]) }
          } else {
            let mut base = Expr::{ line, kind: ExprKind::Var(names[0]) }
            for i in 1..<(names.length() - 1) {
              base = Expr::{ line, kind: ExprKind::Field(base, names[i]) }
            }
            let field_name = names[names.length() - 1]
            let func = Expr::{ line, kind: ExprKind::Function(func_def) }
            Stmt::{ line, kind: StmtKind::Assign([LValue::Field(base, field_name)], [func]) }
          }
        }
      }
    }
    @lexer.Token::Keyword(@lexer.Keyword::If) => {
      self.advance() |> ignore
      let branches : Array[IfBranch] = []
      let cond = self.parse_expr()
      self.expect_keyword(@lexer.Keyword::Then)
      let body = self.parse_block_until([
        @lexer.Keyword::ElseIf,
        @lexer.Keyword::Else,
        @lexer.Keyword::End,
      ])
      branches.push(IfBranch::{ cond, body })
      while self.match_keyword(@lexer.Keyword::ElseIf) {
        let elif_cond = self.parse_expr()
        self.expect_keyword(@lexer.Keyword::Then)
        let elif_body = self.parse_block_until([
          @lexer.Keyword::ElseIf,
          @lexer.Keyword::Else,
          @lexer.Keyword::End,
        ])
        branches.push(IfBranch::{ cond: elif_cond, body: elif_body })
      }
      let else_body : Array[Stmt] = if self.match_keyword(@lexer.Keyword::Else) {
        self.parse_block_until([@lexer.Keyword::End])
      } else {
        []
      }
      self.expect_keyword(@lexer.Keyword::End)
      Stmt::{ line, kind: StmtKind::If(branches, else_body) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::While) => {
      self.advance() |> ignore
      let cond = self.parse_expr()
      self.expect_keyword(@lexer.Keyword::Do)
      let body = self.parse_block()
      self.expect_keyword(@lexer.Keyword::End)
      Stmt::{ line, kind: StmtKind::While(cond, body) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Repeat) => {
      self.advance() |> ignore
      let body = self.parse_block_until([@lexer.Keyword::Until])
      self.expect_keyword(@lexer.Keyword::Until)
      let cond = self.parse_expr()
      Stmt::{ line, kind: StmtKind::Repeat(body, cond) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::For) => {
      self.advance() |> ignore
      let name = match self.advance().token {
        @lexer.Token::Ident(value) => value
        _ => raise ParseError::ExpectedToken("identifier", span.start)
      }
      if self.match_symbol(@lexer.Symbol::Assign) {
        let start_expr = self.parse_expr()
        self.expect_symbol(@lexer.Symbol::Comma)
        let end_expr = self.parse_expr()
        let step_expr = if self.match_symbol(@lexer.Symbol::Comma) {
          Some(self.parse_expr())
        } else {
          None
        }
        self.expect_keyword(@lexer.Keyword::Do)
        self.add_locals(1, span.start)
        let body = self.parse_block()
        self.expect_keyword(@lexer.Keyword::End)
        Stmt::{ line, kind: StmtKind::ForNum(name, start_expr, end_expr, step_expr, body) }
      } else {
        let names = self.parse_name_list(name)
        self.expect_keyword(@lexer.Keyword::In)
        let iter_exprs = self.parse_expr_list()
        self.expect_keyword(@lexer.Keyword::Do)
        self.add_locals(names.length(), span.start)
        let body = self.parse_block()
        self.expect_keyword(@lexer.Keyword::End)
        Stmt::{ line, kind: StmtKind::ForIn(names, iter_exprs, body) }
      }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Do) => {
      self.advance() |> ignore
      let body = self.parse_block()
      self.expect_keyword(@lexer.Keyword::End)
      Stmt::{ line, kind: StmtKind::Block(body) }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Break) => {
      self.advance() |> ignore
      Stmt::{ line, kind: StmtKind::Break }
    }
    @lexer.Token::Keyword(@lexer.Keyword::Return) => {
      self.advance() |> ignore
      let exprs = if self.peek_starts_expr() {
        self.parse_expr_list()
      } else {
        []
      }
      Stmt::{ line, kind: StmtKind::Return(exprs) }
    }
    _ => {
      let expr = self.parse_prefix()
      match self.peek().token {
        @lexer.Token::Symbol(@lexer.Symbol::Assign)
        | @lexer.Token::Symbol(@lexer.Symbol::Comma) => {
          let lvalues : Array[LValue] = []
          match expr_to_lvalue(expr) {
            Some(lv) => lvalues.push(lv)
            None => raise ParseError::ExpectedToken("lvalue", span.start)
          }
          while self.match_symbol(@lexer.Symbol::Comma) {
            let next_expr = self.parse_prefix()
            match expr_to_lvalue(next_expr) {
              Some(lv) => lvalues.push(lv)
              None => raise ParseError::ExpectedToken("lvalue", self.peek().start)
            }
          }
          self.expect_symbol(@lexer.Symbol::Assign)
          let exprs = self.parse_expr_list()
          Stmt::{ line, kind: StmtKind::Assign(lvalues, exprs) }
        }
        _ => {
          match expr.kind {
            ExprKind::Call(_, _) => Stmt::{ line, kind: StmtKind::Expr(expr) }
            ExprKind::MethodCall(_, _, _) => Stmt::{ line, kind: StmtKind::Expr(expr) }
            _ => {
              let err_pos = match self.peek().token {
                @lexer.Token::Eof => span.start
                _ => self.peek().start
              }
              raise ParseError::UnexpectedToken("statement", err_pos)
            }
          }
        }
      }
    }
  }
}

///|
fn expr_to_lvalue(expr : Expr) -> LValue? {
  match expr.kind {
    ExprKind::Var(name) => Some(LValue::Name(name))
    ExprKind::Field(base, name) => Some(LValue::Field(base, name))
    ExprKind::Index(base, key) => Some(LValue::Index(base, key))
    _ => None
  }
}

///|
fn is_newline_code(code : Int) -> Bool {
  code == 10 || code == 13
}

///|
fn line_count_for_source(source : String, line_starts : Array[Int]) -> Int {
  let len = source.length()
  if len == 0 {
    return 1
  }
  let mut pos = len - 1
  while pos >= 0 && is_newline_code(source.code_unit_at(pos).to_int()) {
    pos = pos - 1
  }
  if pos < 0 {
    return 1
  }
  let mut idx = 0
  while idx + 1 < line_starts.length() && line_starts[idx + 1] <= pos {
    idx = idx + 1
  }
  idx + 1
}

///|
pub fn parse(source : String) -> Chunk raise ParseError {
  let tokens = @lexer.lex(source) catch {
    e => {
      let pos = match e {
        @lexer.LexError::UnexpectedChar(_, pos) => pos
        @lexer.LexError::InvalidNumber(_, pos) => pos
        @lexer.LexError::UnterminatedString(pos) => pos
        @lexer.LexError::UnterminatedLongString(pos) => pos
      }
      raise ParseError::UnexpectedToken(e.to_string(), pos)
    }
  }
  let line_starts = build_line_starts(source)
  let parser = Parser::new(tokens, line_starts)
  let stmts : Array[Stmt] = []
  while true {
    match parser.peek().token {
      @lexer.Token::Eof => break
      _ => {
        let stmt = parser.parse_stmt()
        stmts.push(stmt)
        parser.match_symbol(@lexer.Symbol::Semicolon) |> ignore
      }
    }
  }
  let line_count = line_count_for_source(source, line_starts)
  Chunk::{ stmts, line_count }
}
