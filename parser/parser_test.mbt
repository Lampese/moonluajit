///|
test "parse return string" {
  let chunk = parse("return \"hi\"") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Return(exprs) => {
          match exprs {
            [expr, ..] => {
              match expr.kind {
                ExprKind::String(text) => {
                  if text != "hi" {
                    fail("unexpected string")
                  }
                }
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse return nil" {
  let chunk = parse("return nil") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Return(exprs) => {
          match exprs {
            [expr, ..] => {
              match expr.kind {
                ExprKind::Nil => ()
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse local string assignment" {
  let chunk = parse("local x = 'ok'") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::LocalAssign(names, exprs) => {
          match names {
            ["x", ..] => {
              match exprs {
                [expr, ..] => {
                  match expr.kind {
                    ExprKind::String(text) => {
                      if text != "ok" {
                        fail("unexpected string")
                      }
                    }
                    _ => fail("unexpected ast")
                  }
                }
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse long string literal" {
  let src =
    #|return [[hello]]
  let chunk = parse(src) catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Return(exprs) => {
          match exprs {
            [expr, ..] => {
              match expr.kind {
                ExprKind::String(text) => {
                  if text != "hello" {
                    fail("unexpected long string")
                  }
                }
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse concat right associative" {
  let chunk = parse("return \"a\" .. \"b\" .. \"c\"") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Return(exprs) => {
          match exprs {
            [expr, ..] => {
              match expr.kind {
                ExprKind::Binary(BinOp::Concat, left, right) => {
                  match left.kind {
                    ExprKind::String("a") => ()
                    _ => fail("unexpected ast")
                  }
                  match right.kind {
                    ExprKind::Binary(BinOp::Concat, rleft, rright) => {
                      match rleft.kind {
                        ExprKind::String("b") => ()
                        _ => fail("unexpected ast")
                      }
                      match rright.kind {
                        ExprKind::String("c") => ()
                        _ => fail("unexpected ast")
                      }
                    }
                    _ => fail("unexpected ast")
                  }
                }
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse pow right associative" {
  let chunk = parse("return 2 ^ 3 ^ 2") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Return(exprs) => {
          match exprs {
            [expr, ..] => {
              match expr.kind {
                ExprKind::Binary(BinOp::Pow, left, right) => {
                  match left.kind {
                    ExprKind::Number(2.0) => ()
                    _ => fail("unexpected ast")
                  }
                  match right.kind {
                    ExprKind::Binary(BinOp::Pow, rleft, rright) => {
                      match rleft.kind {
                        ExprKind::Number(3.0) => ()
                        _ => fail("unexpected ast")
                      }
                      match rright.kind {
                        ExprKind::Number(2.0) => ()
                        _ => fail("unexpected ast")
                      }
                    }
                    _ => fail("unexpected ast")
                  }
                }
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse length unary" {
  let chunk = parse("return #\"a\"") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Return(exprs) => {
          match exprs {
            [expr, ..] => {
              match expr.kind {
                ExprKind::Unary(UnOp::Len, inner) => {
                  match inner.kind {
                    ExprKind::String("a") => ()
                    _ => fail("unexpected ast")
                  }
                }
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse numeric for" {
  let chunk = parse("for i = 1, 3 do i = i + 1 end") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::ForNum(name, start, limit, step, _) => {
          if name != "i" || step is Some(_) {
            fail("unexpected ast")
          }
          match start.kind {
            ExprKind::Number(1.0) => ()
            _ => fail("unexpected ast")
          }
          match limit.kind {
            ExprKind::Number(3.0) => ()
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse repeat until" {
  let chunk = parse("repeat x = x + 1 until x > 10") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::Repeat(_, cond) => {
          match cond.kind {
            ExprKind::Binary(BinOp::Gt, left, right) => {
              match left.kind {
                ExprKind::Var("x") => ()
                _ => fail("unexpected ast")
              }
              match right.kind {
                ExprKind::Number(10.0) => ()
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse break in while" {
  let chunk = parse("while true do break end") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::While(cond, body) => {
          match cond.kind {
            ExprKind::Bool(true) => ()
            _ => fail("unexpected ast")
          }
          match body {
            [inner, ..] => {
              match inner.kind {
                StmtKind::Break => ()
                _ => fail("unexpected ast")
              }
            }
            _ => fail("unexpected ast")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}

///|
test "parse generic for" {
  let chunk = parse("for k, v in pairs(t) do print(k, v) end") catch {
    e => fail(e.to_string())
  }
  match chunk.stmts {
    [stmt, ..] => {
      match stmt.kind {
        StmtKind::ForIn(names, _, _) => {
          if names.length() != 2 || names[0] != "k" || names[1] != "v" {
            fail("unexpected names")
          }
        }
        _ => fail("unexpected ast")
      }
    }
    _ => fail("unexpected ast")
  }
}
