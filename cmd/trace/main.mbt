///|
fn main {
  let args = @env.args()
  let default_src = #|function g(a,b)
    #|  return (a+1) + f()
    #|end
    #|
  let src = if args.length() > 1 {
    args[1]
  } else {
    default_src
  }
  let chunk = @bytecode.compile(src) catch {
    e => {
      println(e.to_string())
      return
    }
  }
  if chunk.protos.length() == 0 {
    for i, line in chunk.lines {
      let instr = chunk.code[i]
      println("\{i}: \{line} \{instr}")
    }
    return
  }
  let proto = chunk.protos[0]
  for i, line in proto.lines {
    let instr = proto.code[i]
    println("\{i}: \{line} \{instr}")
  }
}
