///|
/// AST nodes for a minimal Lua 5.1 subset.
pub enum BinOp {
  Add
  Sub
  Mul
  Div
  Mod
  Pow
  Concat
  And
  Or
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
}

///|
pub enum UnOp {
  Neg
  Not
  Len
}

///|
pub struct Expr {
  line : Int
  kind : ExprKind
}

///|
pub enum ExprKind {
  Number(Double)
  Bool(Bool)
  String(String)
  Nil
  Var(String)
  Vararg
  Table(Array[TableField])
  Function(FuncDef)
  Call(Expr, Array[Expr])
  MethodCall(Expr, String, Array[Expr])
  Paren(Expr)
  Index(Expr, Expr)
  Field(Expr, String)
  Binary(BinOp, Expr, Expr)
  Unary(UnOp, Expr)
}

///|
pub enum TableField {
  Array(Expr)
  Named(String, Expr)
  Indexed(Expr, Expr)
}

///|
pub struct FuncDef {
  params : Array[String]
  is_vararg : Bool
  body : Array[Stmt]
  end_line : Int
}

///|
pub enum LValue {
  Name(String)
  Field(Expr, String)
  Index(Expr, Expr)
}

///|
pub struct Stmt {
  line : Int
  kind : StmtKind
}

///|
pub enum StmtKind {
  LocalAssign(Array[String], Array[Expr])
  Assign(Array[LValue], Array[Expr])
  While(Expr, Array[Stmt])
  Repeat(Array[Stmt], Expr)
  ForNum(String, Expr, Expr, Expr?, Array[Stmt])
  ForIn(Array[String], Array[Expr], Array[Stmt])
  If(Array[IfBranch], Array[Stmt])
  Return(Array[Expr])
  Expr(Expr)
  Block(Array[Stmt])
  Break
}

///|
pub struct IfBranch {
  cond : Expr
  body : Array[Stmt]
}

///|
pub struct Chunk {
  stmts : Array[Stmt]
  line_count : Int
}
