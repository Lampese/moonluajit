///|
pub struct FunctionRef {
  id : Int
} derive(Eq, Hash, Show)

///|
pub fn FunctionRef::new(id : Int) -> FunctionRef {
  { id, }
}
