///|
pub struct Userdata {
  id : Int
  mut metatable : Table?
}

///|
priv struct UserdataIdGen {
  mut next : Int
}

let userdata_id_gen : UserdataIdGen = UserdataIdGen::{ next: 1 }

///|
pub fn Userdata::new() -> Userdata {
  let id = userdata_id_gen.next
  userdata_id_gen.next = id + 1
  let userdata = { id, metatable: None }
  gc_register_userdata(userdata)
  userdata
}

///|
pub fn Userdata::new_with_metatable(mt : Table?) -> Userdata {
  let userdata = Userdata::new()
  userdata.metatable = mt
  userdata
}

///|
pub fn Userdata::get_metatable(self : Userdata) -> Table? {
  self.metatable
}

///|
pub fn Userdata::set_metatable(self : Userdata, mt : Table?) -> Unit {
  self.metatable = mt
}

///|
pub fn Userdata::id(self : Userdata) -> Int {
  self.id
}
