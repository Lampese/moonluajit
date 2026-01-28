///|
pub enum TableKey {
  Str(String)
  Num(Double)
  Bool(Bool)
  Table(Table)
  Function(FunctionRef)
  Userdata(Userdata)
}

///|
pub impl Eq for TableKey with equal(self, other) -> Bool {
  match (self, other) {
    (TableKey::Str(a), TableKey::Str(b)) => a == b
    (TableKey::Num(a), TableKey::Num(b)) => a == b
    (TableKey::Bool(a), TableKey::Bool(b)) => a == b
    (TableKey::Table(a), TableKey::Table(b)) => a.id() == b.id()
    (TableKey::Function(a), TableKey::Function(b)) => a.id == b.id
    (TableKey::Userdata(a), TableKey::Userdata(b)) => a.id() == b.id()
    _ => false
  }
}

///|
pub impl Eq for TableKey with not_equal(self, other) -> Bool {
  !self.equal(other)
}

///|
pub impl Hash for TableKey with hash_combine(self, hasher) {
  match self {
    TableKey::Str(text) => {
      Hash::hash_combine(1, hasher)
      Hash::hash_combine(text, hasher)
    }
    TableKey::Num(value) => {
      Hash::hash_combine(2, hasher)
      Hash::hash_combine(value, hasher)
    }
    TableKey::Bool(value) => {
      Hash::hash_combine(3, hasher)
      Hash::hash_combine(value, hasher)
    }
    TableKey::Table(value) => {
      Hash::hash_combine(4, hasher)
      Hash::hash_combine(value.id(), hasher)
    }
    TableKey::Function(value) => {
      Hash::hash_combine(5, hasher)
      Hash::hash_combine(value.id, hasher)
    }
    TableKey::Userdata(value) => {
      Hash::hash_combine(6, hasher)
      Hash::hash_combine(value.id(), hasher)
    }
  }
}

///|
pub impl Show for TableKey with output(self, logger) {
  match self {
    TableKey::Str(text) => {
      logger.write_string("Str(")
      Show::output(text, logger)
      logger.write_string(")")
    }
    TableKey::Num(value) => {
      logger.write_string("Num(")
      Show::output(value, logger)
      logger.write_string(")")
    }
    TableKey::Bool(value) => {
      logger.write_string("Bool(")
      Show::output(value, logger)
      logger.write_string(")")
    }
    TableKey::Table(_) => logger.write_string("Table(<table>)")
    TableKey::Function(_) => logger.write_string("Function(<function>)")
    TableKey::Userdata(_) => logger.write_string("Userdata(<userdata>)")
  }
}

///|
pub struct Table {
  array : Array[Value]
  map : Map[TableKey, Value]
  mut metatable : Table?
  id : Int
}

///|
priv struct TableIdGen {
  mut next : Int
}

let table_id_gen : TableIdGen = TableIdGen::{ next: 1 }

///|
pub fn Table::new() -> Table {
  let id = table_id_gen.next
  table_id_gen.next = id + 1
  let table = { array: [], map: Map::new(), metatable: None, id }
  gc_register_table(table)
  table
}

///|
pub fn Table::get_metatable(self : Table) -> Table? {
  self.metatable
}

///|
pub fn Table::set_metatable(self : Table, metatable : Table?) -> Unit {
  self.metatable = metatable
}

///|
pub fn Table::id(self : Table) -> Int {
  self.id
}

///|
pub fn Table::len(self : Table) -> Int {
  let mut idx = self.array.length()
  while idx > 0 {
    if self.array[idx - 1] is Value::Nil {
      idx = idx - 1
      continue
    }
    return idx
  }
  0
}

///|
let max_array_index = 1000000

///|
fn array_index(value : Double) -> Int? {
  let truncated = value.trunc()
  if truncated == value {
    if truncated < 1.0 || truncated > max_array_index.to_double() {
      return None
    }
    let idx = truncated.to_int()
    if idx >= 1 {
      Some(idx)
    } else {
      None
    }
  } else {
    None
  }
}

///|
fn key_from_value(value : Value) -> TableKey? {
  match value {
    Value::String(text) => Some(TableKey::Str(text))
    Value::Number(n) => Some(TableKey::Num(n))
    Value::Bool(b) => Some(TableKey::Bool(b))
    Value::Table(table) => Some(TableKey::Table(table))
    Value::Function(func) => Some(TableKey::Function(func))
    Value::Userdata(userdata) => Some(TableKey::Userdata(userdata))
    _ => None
  }
}

///|
fn key_to_value(key : TableKey) -> Value {
  match key {
    TableKey::Str(text) => Value::String(text)
    TableKey::Num(n) => Value::Number(n)
    TableKey::Bool(b) => Value::Bool(b)
    TableKey::Table(table) => Value::Table(table)
    TableKey::Function(func) => Value::Function(func)
    TableKey::Userdata(userdata) => Value::Userdata(userdata)
  }
}

///|
pub fn Table::next_pair(self : Table, key : Value) -> (Value, Value)? {
  if key is Value::Nil {
    let mut idx = 0
    while idx < self.array.length() {
      let value = self.array[idx]
      if value is Value::Nil {
        idx = idx + 1
        continue
      }
      return Some((Value::Number((idx + 1).to_double()), value))
    }
    for k, v in self.map {
      return Some((key_to_value(k), v))
    }
    return None
  }

  match key {
    Value::Number(n) => {
      match array_index(n) {
        Some(idx) => {
          let mut pos = idx
          while pos < self.array.length() {
            let value = self.array[pos]
            if value is Value::Nil {
              pos = pos + 1
              continue
            }
            return Some((Value::Number((pos + 1).to_double()), value))
          }
          for k, v in self.map {
            return Some((key_to_value(k), v))
          }
          None
        }
        None => {
          let key_opt = key_from_value(key)
          match key_opt {
            Some(table_key) => next_map_pair(self.map, table_key)
            None => None
          }
        }
      }
    }
    _ => {
      let key_opt = key_from_value(key)
      match key_opt {
        Some(table_key) => next_map_pair(self.map, table_key)
        None => None
      }
    }
  }
}

///|
fn next_map_pair(
  map : Map[TableKey, Value],
  key : TableKey,
) -> (Value, Value)? {
  let mut found = false
  let mut first : (Value, Value)? = None
  for k, v in map {
    if first is None {
      first = Some((key_to_value(k), v))
    }
    if found {
      return Some((key_to_value(k), v))
    }
    if k == key {
      found = true
    }
  }
  match found {
    true => None
    false => first
  }
}

///|
pub fn Table::get(self : Table, key : Value) -> Value {
  match key {
    Value::Number(n) => {
      match array_index(n) {
        Some(idx) => {
          let pos = idx - 1
          if pos >= 0 && pos < self.array.length() {
            return self.array[pos]
          }
        }
        None => ()
      }
      match self.map.get(TableKey::Num(n)) {
        Some(value) => value
        None => Value::Nil
      }
    }
    Value::String(text) => {
      match self.map.get(TableKey::Str(text)) {
        Some(value) => value
        None => Value::Nil
      }
    }
    Value::Bool(b) => {
      match self.map.get(TableKey::Bool(b)) {
        Some(value) => value
        None => Value::Nil
      }
    }
    _ => {
      match key_from_value(key) {
        Some(table_key) => {
          match self.map.get(table_key) {
            Some(value) => value
            None => Value::Nil
          }
        }
        None => Value::Nil
      }
    }
  }
}

///|
pub fn Table::set(self : Table, key : Value, value : Value) -> Unit {
  match key {
    Value::Number(n) => {
      match array_index(n) {
        Some(idx) => {
          let pos = idx - 1
          if value is Value::Nil {
            if pos >= 0 && pos < self.array.length() {
              self.array[pos] = Value::Nil
            }
            return
          }
          if pos < self.array.length() {
            self.array[pos] = value
          } else {
            while self.array.length() < pos {
              self.array.push(Value::Nil)
            }
            self.array.push(value)
          }
          return
        }
        None => ()
      }
      let key = TableKey::Num(n)
      if value is Value::Nil {
        self.map.remove(key)
      } else {
        self.map.set(key, value)
      }
    }
    _ => {
      match key_from_value(key) {
        Some(table_key) => {
          if value is Value::Nil {
            self.map.remove(table_key)
          } else {
            self.map.set(table_key, value)
          }
        }
        None => ()
      }
    }
  }
}

///|
pub fn Table::all_pairs(self : Table) -> Array[(Value, Value)] {
  let out : Array[(Value, Value)] = []
  let mut idx = 0
  while idx < self.array.length() {
    let value = self.array[idx]
    if !(value is Value::Nil) {
      out.push((Value::Number((idx + 1).to_double()), value))
    }
    idx = idx + 1
  }
  for k, v in self.map {
    out.push((key_to_value(k), v))
  }
  out
}
