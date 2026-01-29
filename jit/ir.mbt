///|
/// Minimal IR scaffolding for future trace compilation.
pub enum IROp {
  LoadK
  Move
  Add
  Sub
  Mul
  Div
  Neg
  Not
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
  Call
  CallVar
  GuardFalse
  Exit
  Return
}

///|
pub struct IRIns {
  op : IROp
  a : Int
  b : Int
  c : Int
  d : Int
  pc : Int
}
