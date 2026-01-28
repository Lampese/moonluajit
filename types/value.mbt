///|
/// Basic Lua value representation for the interpreter.
pub(all) enum Value {
  Nil
  Bool(Bool)
  Number(Double)
  String(String)
  Table(Table)
  Function(FunctionRef)
  Userdata(Userdata)
}

///|
/// Lua truthiness: only false and nil are false.
pub fn Value::is_truthy(self : Value) -> Bool {
  match self {
    Nil => false
    Bool(b) => b
    Number(_) => true
    String(_) => true
    Table(_) => true
    Function(_) => true
    Userdata(_) => true
  }
}

///|
pub fn Value::type_name(self : Value) -> String {
  match self {
    Nil => "nil"
    Bool(_) => "boolean"
    Number(_) => "number"
    String(_) => "string"
    Table(_) => "table"
    Function(_) => "function"
    Userdata(_) => "userdata"
  }
}

///|
pub impl Show for Value with output(self, logger) {
  match self {
    Nil => logger.write_string("nil")
    Bool(true) => logger.write_string("true")
    Bool(false) => logger.write_string("false")
    Number(n) => Show::output(n, logger)
    String(text) => Show::output(text, logger)
    Table(_) => logger.write_string("<table>")
    Function(_) => logger.write_string("<function>")
    Userdata(_) => logger.write_string("<userdata>")
  }
}
