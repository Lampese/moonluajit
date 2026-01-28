///|
/// Lexical tokens for a small Lua 5.1 subset.
pub(all) enum Keyword {
  Local
  While
  Do
  End
  Return
  If
  Then
  Else
  ElseIf
  True
  False
  Nil
  Not
  And
  Or
  Function
  For
  Repeat
  Until
  Break
  In
} derive(Eq)

///|
pub(all) enum Symbol {
  Plus
  Minus
  Star
  Slash
  Percent
  Caret
  Comma
  Dot
  Dot2
  Dot3
  Colon
  Hash
  LParen
  RParen
  LBracket
  RBracket
  LBrace
  RBrace
  Assign
  Eq
  Ne
  Lt
  Le
  Gt
  Ge
  Semicolon
} derive(Eq)

///|
pub enum Token {
  Eof
  Number(Double)
  String(String)
  Ident(String)
  Keyword(Keyword)
  Symbol(Symbol)
}

///|
pub struct TokenSpan {
  token : Token
  start : Int
  end : Int
}

///|
pub suberror LexError {
  UnexpectedChar(Char, Int)
  InvalidNumber(String, Int)
  UnterminatedString(Int)
  UnterminatedLongString(Int)
} derive(Show)

///|
fn is_whitespace(code : Int) -> Bool {
  code == 32 || code == 9 || code == 10 || code == 13
}

///|
fn is_newline(code : Int) -> Bool {
  code == 10 || code == 13
}

///|
fn is_digit(code : Int) -> Bool {
  code >= 48 && code <= 57
}

///|
fn is_alpha(code : Int) -> Bool {
  (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || code == 95
}

///|
fn is_alnum(code : Int) -> Bool {
  is_alpha(code) || is_digit(code)
}

///|
fn code_unit_int(source : String, index : Int) -> Int {
  source.code_unit_at(index).to_int()
}

///|
fn slice_string(source : String, start : Int, end : Int) -> String raise LexError {
  let view = try source[start:end] catch {
    _ => raise LexError::UnexpectedChar(source.code_unit_at(start).unsafe_to_char(), start)
  }
  view.to_string()
}

///|
fn has_exp(text : String) -> Bool {
  let len = text.length()
  for i in 0..<len {
    let code = text.code_unit_at(i).to_int()
    if code == 69 || code == 101 {
      return true
    }
  }
  false
}

///|
fn latin1_bytes_to_string(bytes : Array[Byte]) -> String {
  let len = bytes.length()
  if len == 0 {
    ""
  } else {
    let out = FixedArray::make(len * 2, (0).to_byte())
    let mut j = 0
    for i in 0..<len {
      let b = bytes[i]
      out[j] = b
      out[j + 1] = 0
      j = j + 2
    }
    Bytes::from_array(out[:]).to_unchecked_string()
  }
}

///|
fn skip_line_end(source : String, start : Int) -> Int {
  let len = source.length()
  if start >= len {
    return start
  }
  let code = code_unit_int(source, start)
  if code != 10 && code != 13 {
    return start
  }
  let mut next = start + 1
  if next < len {
    let next_code = code_unit_int(source, next)
    if (code == 10 && next_code == 13) || (code == 13 && next_code == 10) {
      next = next + 1
    }
  }
  next
}

///|
fn normalize_newlines(text : String) -> String {
  let bytes : Array[Byte] = []
  let len = text.length()
  let mut i = 0
  while i < len {
    let code = code_unit_int(text, i)
    if code == 10 || code == 13 {
      bytes.push((10).to_byte())
      i = i + 1
      if i < len {
        let next = code_unit_int(text, i)
        if (code == 10 && next == 13) || (code == 13 && next == 10) {
          i = i + 1
        }
      }
      continue
    }
    bytes.push(code.to_byte())
    i = i + 1
  }
  latin1_bytes_to_string(bytes)
}

///|
fn scan_short_string(
  source : String,
  start : Int,
  quote : Int,
) -> (String, Int) raise LexError {
  let len = source.length()
  let bytes : Array[Byte] = []
  let mut i = start + 1
  while i < len {
    let code = code_unit_int(source, i)
    if code == quote {
      return (latin1_bytes_to_string(bytes), i + 1)
    }
    if is_newline(code) {
      raise LexError::UnterminatedString(start)
    }
    if code == 92 {
      if i + 1 >= len {
        raise LexError::UnterminatedString(start)
      }
      let next = code_unit_int(source, i + 1)
      match next {
        97 => { bytes.push((7).to_byte()); i = i + 2 } // \a
        98 => { bytes.push((8).to_byte()); i = i + 2 } // \b
        102 => { bytes.push((12).to_byte()); i = i + 2 } // \f
        110 => { bytes.push((10).to_byte()); i = i + 2 } // \n
        114 => { bytes.push((13).to_byte()); i = i + 2 } // \r
        116 => { bytes.push((9).to_byte()); i = i + 2 } // \t
        118 => { bytes.push((11).to_byte()); i = i + 2 } // \v
        92 => { bytes.push((92).to_byte()); i = i + 2 } // \\
        39 => { bytes.push((39).to_byte()); i = i + 2 } // \'
        34 => { bytes.push((34).to_byte()); i = i + 2 } // \"
        10 => {
          bytes.push((10).to_byte())
          i = i + 2
          if i < len && code_unit_int(source, i) == 13 {
            i = i + 1
          }
        } // line continuation (\n)
        13 => {
          bytes.push((10).to_byte())
          i = i + 2
          if i < len && code_unit_int(source, i) == 10 {
            i = i + 1
          }
        }
        _ => {
          if is_digit(next) {
            let mut j = i + 1
            let mut value = 0
            let mut digits = 0
            while j < len && digits < 3 && is_digit(code_unit_int(source, j)) {
              value = value * 10 + (code_unit_int(source, j) - 48)
              j = j + 1
              digits = digits + 1
            }
            bytes.push((value & 255).to_byte())
            i = j
          } else {
            bytes.push(next.to_byte())
            i = i + 2
          }
        }
      }
      continue
    }
    bytes.push(code.to_byte())
    i = i + 1
  }
  raise LexError::UnterminatedString(start)
}

///|
fn long_bracket_level(source : String, start : Int) -> Int? {
  let len = source.length()
  if code_unit_int(source, start) != 91 {
    return None
  }
  let mut i = start + 1
  let mut level = 0
  while i < len && code_unit_int(source, i) == 61 {
    level = level + 1
    i = i + 1
  }
  if i < len && code_unit_int(source, i) == 91 {
    Some(level)
  } else {
    None
  }
}

///|
fn scan_long_bracket(source : String, start : Int) -> (String, Int) raise LexError {
  let len = source.length()
  let level = match long_bracket_level(source, start) {
    Some(level) => level
    None => raise LexError::UnexpectedChar('[', start)
  }
  let mut i = start + 1 + level + 1
  if i < len && is_newline(code_unit_int(source, i)) {
    i = skip_line_end(source, i)
  }
  let content_start = i
  while i < len {
    if code_unit_int(source, i) == 93 {
      let mut j = i + 1
      let mut eq = 0
      while j < len && eq < level && code_unit_int(source, j) == 61 {
        eq = eq + 1
        j = j + 1
      }
      if eq == level && j < len && code_unit_int(source, j) == 93 {
        let text = slice_string(source, content_start, i)
        return (normalize_newlines(text), j + 1)
      }
    }
    i = i + 1
  }
  raise LexError::UnterminatedLongString(start)
}

///|
fn keyword_from_ident(ident : String) -> Keyword? {
  match ident {
    "local" => Some(Keyword::Local)
    "while" => Some(Keyword::While)
    "do" => Some(Keyword::Do)
    "end" => Some(Keyword::End)
    "return" => Some(Keyword::Return)
    "if" => Some(Keyword::If)
    "then" => Some(Keyword::Then)
    "else" => Some(Keyword::Else)
    "elseif" => Some(Keyword::ElseIf)
    "true" => Some(Keyword::True)
    "false" => Some(Keyword::False)
    "nil" => Some(Keyword::Nil)
    "not" => Some(Keyword::Not)
    "and" => Some(Keyword::And)
    "or" => Some(Keyword::Or)
    "function" => Some(Keyword::Function)
    "for" => Some(Keyword::For)
    "repeat" => Some(Keyword::Repeat)
    "until" => Some(Keyword::Until)
    "break" => Some(Keyword::Break)
    "in" => Some(Keyword::In)
    _ => None
  }
}

///|
pub fn lex(source : String) -> Array[TokenSpan] raise LexError {
  let tokens : Array[TokenSpan] = []
  let mut i = 0
  let len = source.length()

  while i < len {
    let code_unit = source.code_unit_at(i)
    let code = code_unit.to_int()
    if is_whitespace(code) {
      i = i + 1
      continue
    }

    if i == 0 && code == 35 {
      i = i + 1
      while i < len && !is_newline(code_unit_int(source, i)) {
        i = i + 1
      }
      continue
    }

    if code == 45 && i + 1 < len && code_unit_int(source, i + 1) == 45 {
      i = i + 2
      if i < len && code_unit_int(source, i) == 91 {
        match long_bracket_level(source, i) {
          Some(_) => {
            let (_, next) = scan_long_bracket(source, i)
            i = next
            continue
          }
          None => ()
        }
      }
      while i < len && !is_newline(code_unit_int(source, i)) {
        i = i + 1
      }
      continue
    }

    if code == 39 || code == 34 {
      let (text, next) = scan_short_string(source, i, code)
      tokens.push({ token: Token::String(text), start: i, end: next })
      i = next
      continue
    }

    if code == 91 {
      match long_bracket_level(source, i) {
        Some(_) => {
          let (text, next) = scan_long_bracket(source, i)
          tokens.push({ token: Token::String(text), start: i, end: next })
          i = next
          continue
        }
        None => ()
      }
    }

    if is_digit(code) || (code == 46 && i + 1 < len && is_digit(code_unit_int(source, i + 1))) {
      let start = i
      while i < len && is_digit(code_unit_int(source, i)) {
        i = i + 1
      }
      if i < len && code_unit_int(source, i) == 46 {
        if i + 1 == len || code_unit_int(source, i + 1) != 46 {
          i = i + 1
          while i < len && is_digit(code_unit_int(source, i)) {
            i = i + 1
          }
        }
      }
      if i < len {
        let exp_code = code_unit_int(source, i)
        if exp_code == 69 || exp_code == 101 {
          let mut j = i + 1
          if j < len {
            let sign_code = code_unit_int(source, j)
            if sign_code == 43 || sign_code == 45 {
              j = j + 1
            }
          }
          if j < len && is_digit(code_unit_int(source, j)) {
            i = j
            while i < len && is_digit(code_unit_int(source, i)) {
              i = i + 1
            }
          }
        }
      }
      let text = slice_string(source, start, i)
      let num = @strconv.parse_double(text) catch {
        _ => {
          if has_exp(text) {
            @double.infinity
          } else {
            raise LexError::InvalidNumber(text, start)
          }
        }
      }
      tokens.push({ token: Token::Number(num), start, end: i })
      continue
    }

    if is_alpha(code) {
      let start = i
      i = i + 1
      while i < len && is_alnum(code_unit_int(source, i)) {
        i = i + 1
      }
      let text = slice_string(source, start, i)
      match keyword_from_ident(text) {
        Some(kw) => tokens.push({ token: Token::Keyword(kw), start, end: i })
        None => tokens.push({ token: Token::Ident(text), start, end: i })
      }
      continue
    }

    let ch = code_unit.unsafe_to_char()
    match ch {
      '+' => { tokens.push({ token: Token::Symbol(Symbol::Plus), start: i, end: i + 1 }); i = i + 1 }
      '-' => { tokens.push({ token: Token::Symbol(Symbol::Minus), start: i, end: i + 1 }); i = i + 1 }
      '*' => { tokens.push({ token: Token::Symbol(Symbol::Star), start: i, end: i + 1 }); i = i + 1 }
      '/' => { tokens.push({ token: Token::Symbol(Symbol::Slash), start: i, end: i + 1 }); i = i + 1 }
      '%' => { tokens.push({ token: Token::Symbol(Symbol::Percent), start: i, end: i + 1 }); i = i + 1 }
      '^' => { tokens.push({ token: Token::Symbol(Symbol::Caret), start: i, end: i + 1 }); i = i + 1 }
      ',' => { tokens.push({ token: Token::Symbol(Symbol::Comma), start: i, end: i + 1 }); i = i + 1 }
      ':' => { tokens.push({ token: Token::Symbol(Symbol::Colon), start: i, end: i + 1 }); i = i + 1 }
      '#' => { tokens.push({ token: Token::Symbol(Symbol::Hash), start: i, end: i + 1 }); i = i + 1 }
      '(' => { tokens.push({ token: Token::Symbol(Symbol::LParen), start: i, end: i + 1 }); i = i + 1 }
      ')' => { tokens.push({ token: Token::Symbol(Symbol::RParen), start: i, end: i + 1 }); i = i + 1 }
      '[' => { tokens.push({ token: Token::Symbol(Symbol::LBracket), start: i, end: i + 1 }); i = i + 1 }
      ']' => { tokens.push({ token: Token::Symbol(Symbol::RBracket), start: i, end: i + 1 }); i = i + 1 }
      '{' => { tokens.push({ token: Token::Symbol(Symbol::LBrace), start: i, end: i + 1 }); i = i + 1 }
      '}' => { tokens.push({ token: Token::Symbol(Symbol::RBrace), start: i, end: i + 1 }); i = i + 1 }
      ';' => { tokens.push({ token: Token::Symbol(Symbol::Semicolon), start: i, end: i + 1 }); i = i + 1 }
      '.' => {
        if i + 1 < len && code_unit_int(source, i + 1) == 46 {
          if i + 2 < len && code_unit_int(source, i + 2) == 46 {
            tokens.push({ token: Token::Symbol(Symbol::Dot3), start: i, end: i + 3 })
            i = i + 3
          } else {
            tokens.push({ token: Token::Symbol(Symbol::Dot2), start: i, end: i + 2 })
            i = i + 2
          }
        } else {
          tokens.push({ token: Token::Symbol(Symbol::Dot), start: i, end: i + 1 })
          i = i + 1
        }
      }
      '=' => {
        if i + 1 < len && code_unit_int(source, i + 1) == 61 {
          tokens.push({ token: Token::Symbol(Symbol::Eq), start: i, end: i + 2 })
          i = i + 2
        } else {
          tokens.push({ token: Token::Symbol(Symbol::Assign), start: i, end: i + 1 })
          i = i + 1
        }
      }
      '~' => {
        if i + 1 < len && code_unit_int(source, i + 1) == 61 {
          tokens.push({ token: Token::Symbol(Symbol::Ne), start: i, end: i + 2 })
          i = i + 2
        } else {
          raise LexError::UnexpectedChar(ch, i)
        }
      }
      '<' => {
        if i + 1 < len && code_unit_int(source, i + 1) == 61 {
          tokens.push({ token: Token::Symbol(Symbol::Le), start: i, end: i + 2 })
          i = i + 2
        } else {
          tokens.push({ token: Token::Symbol(Symbol::Lt), start: i, end: i + 1 })
          i = i + 1
        }
      }
      '>' => {
        if i + 1 < len && code_unit_int(source, i + 1) == 61 {
          tokens.push({ token: Token::Symbol(Symbol::Ge), start: i, end: i + 2 })
          i = i + 2
        } else {
          tokens.push({ token: Token::Symbol(Symbol::Gt), start: i, end: i + 1 })
          i = i + 1
        }
      }
      _ => raise LexError::UnexpectedChar(ch, i)
    }
  }

  tokens.push({ token: Token::Eof, start: len, end: len })
  tokens
}
