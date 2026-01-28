///|
test "lex short string escapes" {
  let tokens = lex("\"a\\n\\t\"") catch {
    e => fail(e.to_string())
  }
  if tokens.length() < 2 {
    fail("missing tokens")
  }
  match tokens[0].token {
    Token::String(text) => {
      if text != "a\n\t" {
        fail("unexpected string value")
      }
    }
    _ => fail("expected string token")
  }
}

///|
test "lex short string decimal escape" {
  let tokens = lex("\"\\65\"") catch {
    e => fail(e.to_string())
  }
  match tokens[0].token {
    Token::String(text) => {
      if text != "A" {
        fail("unexpected decimal escape")
      }
    }
    _ => fail("expected string token")
  }
}

///|
test "lex long string basic" {
  let tokens = lex("[[hello]]") catch {
    e => fail(e.to_string())
  }
  match tokens[0].token {
    Token::String(text) => {
      if text != "hello" {
        fail("unexpected long string")
      }
    }
    _ => fail("expected string token")
  }
}

///|
test "lex long string trims first newline" {
  let src =
    #|[[
    #|hello
    #|]]
  let tokens = lex(src) catch {
    e => fail(e.to_string())
  }
  match tokens[0].token {
    Token::String(text) => {
      if text != "hello\n" {
        fail("unexpected long string content")
      }
    }
    _ => fail("expected string token")
  }
}

///|
test "lex shebang is skipped" {
  let src =
    #|#!/usr/bin/env lua
    #|return 1
  let tokens = lex(src) catch {
    e => fail(e.to_string())
  }
  match tokens[0].token {
    Token::Keyword(Keyword::Return) => ()
    _ => fail("expected return token")
  }
}

///|
test "lex long comment is skipped" {
  let src =
    #|--[[
    #|comment
    #|]]
    #|local x = 1
  let tokens = lex(src) catch {
    e => fail(e.to_string())
  }
  match tokens[0].token {
    Token::Keyword(Keyword::Local) => ()
    _ => fail("expected local token")
  }
}

///|
test "lex dot variants" {
  let tokens = lex("a...b") catch {
    e => fail(e.to_string())
  }
  if tokens.length() < 4 {
    fail("missing tokens")
  }
  match tokens[0].token {
    Token::Ident("a") => ()
    _ => fail("expected ident a")
  }
  match tokens[1].token {
    Token::Symbol(Symbol::Dot3) => ()
    _ => fail("expected ... token")
  }
  match tokens[2].token {
    Token::Ident("b") => ()
    _ => fail("expected ident b")
  }
}
