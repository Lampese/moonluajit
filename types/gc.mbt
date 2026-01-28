///|
pub struct GcRegistry {
  tables : Map[Int, Table]
  userdatas : Map[Int, Userdata]
  mut alloc_count : Int
}

let registry : GcRegistry = GcRegistry::{
  tables: Map::new(),
  userdatas: Map::new(),
  alloc_count: 0,
}

///|
pub fn gc_register_table(table : Table) -> Unit {
  registry.tables.set(table.id(), table)
  registry.alloc_count = registry.alloc_count + 1
}

///|
pub fn gc_register_userdata(userdata : Userdata) -> Unit {
  registry.userdatas.set(userdata.id(), userdata)
  registry.alloc_count = registry.alloc_count + 1
}

///|
pub fn gc_all_tables() -> Array[Table] {
  let out : Array[Table] = []
  for _, table in registry.tables {
    out.push(table)
  }
  out
}

///|
pub fn gc_all_userdatas() -> Array[Userdata] {
  let out : Array[Userdata] = []
  for _, userdata in registry.userdatas {
    out.push(userdata)
  }
  out
}

///|
pub fn gc_take_allocations() -> Int {
  let count = registry.alloc_count
  registry.alloc_count = 0
  count
}
