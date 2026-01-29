# MoonLuaJIT

MoonBit Lua interpreter inspired by LuaJIT. This starts with a small Lua 5.1 subset and a minimal AArch64 JIT path for constant returns.

## Examples

```mbt check
///|
test "eval arithmetic" {
  let result = @moonluajit.eval("return 1 + 2") catch {
    e => fail(e.to_string())
  }
  match result {
    @types.Value::Number(n) => inspect(n, content="3")
    _ => fail("unexpected result")
  }
}
```

```mbt check
///|
test "eval while loop" {
  let src =
    #|local x = 0
    #|while x < 3 do
    #|  x = x + 1
    #|end
    #|return x
  let result = @moonluajit.eval(src) catch {
    e => fail(e.to_string())
  }
  match result {
    @types.Value::Number(n) => inspect(n, content="3")
    _ => fail("unexpected result")
  }
}
```

```mbt check
///|
test "eval if elseif else" {
  let src =
    #|local x = 2
    #|if x == 1 then
    #|  x = 10
    #|elseif x == 2 then
    #|  x = 20
    #|else
    #|  x = 30
    #|end
    #|return x
  let result = @moonluajit.eval(src) catch {
    e => fail(e.to_string())
  }
  match result {
    @types.Value::Number(n) => inspect(n, content="20")
    _ => fail("unexpected result")
  }
}
```

```mbt check
///|
test "jit records hot loop trace" {
  let src =
    #|local x = 0
    #|while x < 2 do
    #|  x = x + 1
    #|end
    #|return x
  let chunk = @bytecode.compile(src) catch {
    e => fail(e.to_string())
  }
  let engine = @jit.JitEngine::new_with_threshold(true, 1)
  let result = @vm.exec_with_jit(chunk, engine) catch {
    e => fail(e.to_string())
  }
  match result {
    @types.Value::Number(n) => inspect(n, content="2")
    _ => fail("unexpected result")
  }
  inspect(@jit.JitEngine::trace_count(engine), content="1")
}
```

```mbt check
///|
test "jit compiled trace guard exit" {
  let src =
    #|local x = 0
    #|while x < 3 do
    #|  x = x + 1
    #|end
    #|local y = x + 4
    #|return y
  let chunk = @bytecode.compile(src) catch {
    e => fail(e.to_string())
  }
  let engine = @jit.JitEngine::new_with_threshold(true, 1)
  let result = @vm.exec_with_jit(chunk, engine) catch {
    e => fail(e.to_string())
  }
  match result {
    @types.Value::Number(n) => inspect(n, content="7")
    _ => fail("unexpected result")
  }
  inspect(@jit.JitEngine::compiled_count(engine), content="1")
}
```

```mbt check
///|
test "jit matches interpreter" {
  let src =
    #|local x = 1
    #|while x < 4 do
    #|  x = x + 1
    #|end
    #|return x
  let chunk = @bytecode.compile(src) catch {
    e => fail(e.to_string())
  }
  let engine = @jit.JitEngine::new_with_threshold(true, 1)
  let jit_result = @vm.exec_with_jit(chunk, engine) catch {
    e => fail(e.to_string())
  }
  let interp_result = @vm.exec(chunk) catch {
    e => fail(e.to_string())
  }
  match (jit_result, interp_result) {
    (@types.Value::Number(a), @types.Value::Number(b)) => {
      guard a == b else {
        fail("jit mismatch")
      }
      inspect(a, content="4")
    }
    _ => fail("unexpected result")
  }
}
```

```mbt check
///|
test "jit constant return" {
  let result = @moonluajit.eval_with_jit("return 42", true) catch {
    e => fail(e.to_string())
  }
  match result {
    @types.Value::Number(n) => inspect(n, content="42")
    _ => fail("unexpected result")
  }
}
```
