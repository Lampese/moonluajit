///|
let max_base : Int = 36

///|
fn digit_value(c : Char) -> Int? {
  if c.is_ascii_digit() {
    Some(c.to_int() - '0'.to_int())
  } else if c >= 'a' && c <= 'z' {
    Some(10 + c.to_int() - 'a'.to_int())
  } else if c >= 'A' && c <= 'Z' {
    Some(10 + c.to_int() - 'A'.to_int())
  } else {
    None
  }
}

///|
fn parse_lua_number(text : String) -> Double? {
  let trimmed = text.trim().to_string()
  if trimmed.length() == 0 {
    return None
  }
  let chars = trimmed.to_array()
  let len = chars.length()
  let mut idx = 0
  if idx < len {
    if chars[idx] == '-' {
      idx = idx + 1
    } else if chars[idx] == '+' {
      idx = idx + 1
    }
  }
  let mut has_digit = false
  let mut seen_dot = false
  while idx < len {
    let c = chars[idx]
    if c.is_ascii_digit() {
      has_digit = true
      idx = idx + 1
      continue
    }
    if c == '.' && !seen_dot {
      seen_dot = true
      idx = idx + 1
      continue
    }
    break
  }
  if !has_digit {
    return None
  }
  if idx < len && (chars[idx] == 'e' || chars[idx] == 'E') {
    idx = idx + 1
    if idx >= len {
      return None
    }
    if chars[idx] == '-' {
      idx = idx + 1
    } else if chars[idx] == '+' {
      idx = idx + 1
    }
    if idx >= len {
      return None
    }
    let mut exp_has_digit = false
    while idx < len && chars[idx].is_ascii_digit() {
      exp_has_digit = true
      idx = idx + 1
    }
    if !exp_has_digit {
      return None
    }
  }
  if idx != len {
    return None
  }
  let value = @strconv.parse_double(trimmed) catch {
    _ => return None
  }
  Some(value)
}

///|
fn parse_lua_int_base(text : String, base : Int) -> Double? {
  if base < 2 || base > max_base {
    return None
  }
  let trimmed = text.trim().to_string()
  if trimmed.length() == 0 {
    return None
  }
  let chars = trimmed.to_array()
  let len = chars.length()
  let mut idx = 0
  let mut sign = 1.0
  if idx < len {
    if chars[idx] == '-' {
      sign = -1.0
      idx = idx + 1
    } else if chars[idx] == '+' {
      idx = idx + 1
    }
  }
  let mut value = 0.0
  let mut has_digit = false
  while idx < len {
    let c = chars[idx]
    match digit_value(c) {
      Some(d) => {
        if d >= base {
          return None
        }
        value = value * base.to_double() + d.to_double()
        has_digit = true
      }
      None => return None
    }
    idx = idx + 1
  }
  if !has_digit {
    return None
  }
  Some(value * sign)
}

///|
fn parse_decimal_int(text : String) -> Int? {
  if text.length() == 0 {
    return None
  }
  let chars = text.to_array()
  let mut value = 0
  for c in chars {
    if !c.is_ascii_digit() {
      return None
    }
    value = value * 10 + (c.to_int() - '0'.to_int())
  }
  Some(value)
}
