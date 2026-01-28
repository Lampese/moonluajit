///|
fn usage() -> Unit {
  println("usage: moonluajit [--jit] [--jit-stats] [--strict] [--file path] '<lua code>'")
}

///|
fn main {
  let args = @env.args()
  let mut enable_jit = false
  let mut jit_stats = false
  let mut strict = false
  let mut code = ""
  let mut file_path : String? = None
  let mut i = 1
  while i < args.length() {
    let arg = args[i]
    if arg == "--jit" {
      enable_jit = true
      i = i + 1
      continue
    }
    if arg == "--jit-stats" {
      enable_jit = true
      jit_stats = true
      i = i + 1
      continue
    }
    if arg == "--strict" {
      strict = true
      i = i + 1
      continue
    }
    if arg == "--file" {
      if i + 1 >= args.length() {
        usage()
        return
      }
      file_path = Some(args[i + 1])
      i = i + 2
      continue
    }
    code = arg
    i = i + 1
  }

  match file_path {
    Some(path) => {
      code = @host.read_file_string(path) catch {
        e => {
          if strict {
            @abort.abort(e.to_string())
          }
          println(e)
          return
        }
      }
    }
    None => ()
  }

  if code == "" {
    usage()
    return
  }

  let neg_tokens : Array[String] = ["lua"]
  if jit_stats {
    let (result, engine) = @moonluajit.eval_with_jit_args_with_engine(
      code,
      enable_jit,
      neg_tokens,
      file_path,
      [],
      true,
    ) catch {
      e => {
        if strict {
          @abort.abort(e.to_string())
        }
        println(e)
        return
      }
    }
    println(result)
    println(@jit.JitEngine::stats_report(engine, 10))
  } else {
    let result = @moonluajit.eval_with_jit_args(
      code,
      enable_jit,
      neg_tokens,
      file_path,
      [],
    ) catch {
      e => {
        if strict {
          @abort.abort(e.to_string())
        }
        println(e)
        return
      }
    }
    println(result)
  }
}
