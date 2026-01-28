///|
fn main {
  let src = #|function g(a,b)
    #|  return (a+1) + f()
    #|end
    #|
  let chunk = @bytecode.compile(src) catch {
    e => {
      println(e.to_string())
      return
    }
  }
  if chunk.protos.length() == 0 {
    println("no proto")
    return
  }
  let proto = chunk.protos[0]
  for i, line in proto.lines {
    let instr = proto.code[i]
    println("\{i}: \{line} \{instr}")
  }
}
