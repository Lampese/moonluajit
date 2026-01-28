///|
pub enum CaptureValue {
  Span(Int, Int)
  Pos(Int)
}

///|
pub struct MatchResult {
  start : Int
  end : Int
  captures : Array[CaptureValue]
}

///|
priv struct CaptureSlot {
  init : Int
  len : Int
}

///|
priv struct MatchState {
  src : Array[Char]
  pat : Array[Char]
  mut level : Int
  captures : Array[CaptureSlot]
}

///|
let cap_unfinished : Int = -1

///|
let cap_position : Int = -2

///|
let max_captures : Int = 32

///|
fn substring_range(subject : String, start : Int, end : Int) -> String {
  if end <= start {
    ""
  } else {
    subject.view(start_offset=start, end_offset=end).to_string()
  }
}

///|
fn capture_to_string(subject : String, capture : CaptureValue) -> String {
  match capture {
    CaptureValue::Span(start, len) => substring_range(subject, start, start + len)
    CaptureValue::Pos(pos) => pos.to_string()
  }
}

///|
fn capture_to_value(subject : String, capture : CaptureValue) -> @types.Value {
  match capture {
    CaptureValue::Span(start, len) =>
      @types.Value::String(substring_range(subject, start, start + len))
    CaptureValue::Pos(pos) => @types.Value::Number(pos.to_double())
  }
}

///|
fn build_result(ms : MatchState, start : Int, end : Int) -> MatchResult {
  let captures : Array[CaptureValue] = []
  for i in 0..<ms.level {
    let slot = ms.captures[i]
    if slot.len == cap_position {
      captures.push(CaptureValue::Pos(slot.init + 1))
    } else {
      captures.push(CaptureValue::Span(slot.init, slot.len))
    }
  }
  { start, end, captures }
}

///|
fn has_unfinished_capture(ms : MatchState) -> Bool {
  for i in 0..<ms.level {
    if ms.captures[i].len == cap_unfinished {
      return true
    }
  }
  false
}

///|
fn pattern_search(
  subject : String,
  pattern : String,
  init : Int,
) -> Result[MatchResult?, VmError] {
  let src = subject.to_array()
  let pat = pattern.to_array()
  let src_len = src.length()
  let mut start = init
  if start < 1 {
    start = 1
  }
  if start > src_len + 1 {
    start = src_len + 1
  }
  let mut pat_start = 0
  let anchored = pat.length() > 0 && pat[0] == '^'
  if anchored {
    pat_start = 1
  }
  let ms = MatchState::{
    src,
    pat,
    level: 0,
    captures: Array::make(
      max_captures,
      CaptureSlot::{ init: 0, len: 0 },
    ),
  }
  let start_idx = start - 1
  if pat.length() == pat_start {
    return Ok(Some(MatchResult::{ start: start_idx, end: start_idx, captures: [] }))
  }
  if anchored {
    let result = match_pattern(ms, start_idx, pat_start)
    match result {
      Ok(end_idx) => {
        match end_idx {
          Some(pos) => {
            if has_unfinished_capture(ms) {
              return Err(VmError::RuntimeError("invalid pattern"))
            }
            Ok(Some(build_result(ms, start_idx, pos)))
          }
          None => Ok(None)
        }
      }
      Err(err) => Err(err)
    }
  } else {
    let mut idx = start_idx
    while idx <= src_len {
      ms.level = 0
      let result = match_pattern(ms, idx, pat_start)
      match result {
        Ok(end_idx) => {
          if end_idx is Some(pos) {
            if has_unfinished_capture(ms) {
              return Err(VmError::RuntimeError("invalid pattern"))
            }
            return Ok(Some(build_result(ms, idx, pos)))
          }
        }
        Err(err) => return Err(err)
      }
      idx = idx + 1
    }
    Ok(None)
  }
}

///|
fn match_pattern(
  ms : MatchState,
  s_idx : Int,
  p_idx : Int,
) -> Result[Int?, VmError] {
  let mut si = s_idx
  let mut pi = p_idx
  let src_len = ms.src.length()
  let pat_len = ms.pat.length()
  while true {
    if pi == pat_len {
      return Ok(Some(si))
    }
    let pch = ms.pat[pi]
    match pch {
      '(' => {
        if pi + 1 < pat_len && ms.pat[pi + 1] == ')' {
          return start_capture(ms, si, pi + 2, true)
        }
        return start_capture(ms, si, pi + 1, false)
      }
      ')' => return end_capture(ms, si, pi + 1)
      '%' => {
        if pi + 1 >= pat_len {
          return Err(VmError::RuntimeError("invalid pattern"))
        }
        let next = ms.pat[pi + 1]
        if next == 'b' {
          if pi + 3 >= pat_len {
            return Err(VmError::RuntimeError("invalid pattern"))
          }
          match match_balance(ms, si, pi + 2) {
            Some(pos) => {
              si = pos
              pi = pi + 4
              continue
            }
            None => return Ok(None)
          }
        }
        if next == 'f' {
          if pi + 2 >= pat_len || ms.pat[pi + 2] != '[' {
            return Err(VmError::RuntimeError("invalid pattern"))
          }
          let class_end = match class_end(ms.pat, pi + 2) {
            Ok(value) => value
            Err(err) => return Err(err)
          }
          let sentinel = (0).unsafe_to_char()
          let current_char = if si < src_len { ms.src[si] } else { sentinel }
          let prev_char = if si == 0 { sentinel } else { ms.src[si - 1] }
          let current_ok =
            match_bracket_class(current_char, ms.pat, pi + 2, class_end)
          let prev_ok =
            match_bracket_class(prev_char, ms.pat, pi + 2, class_end)
          if current_ok && !prev_ok {
            pi = class_end
            continue
          }
          return Ok(None)
        }
        if next.is_ascii_digit() {
          let cap_index = next.to_int() - '0'.to_int()
          if cap_index == 0 {
            return Err(VmError::RuntimeError("invalid capture index"))
          }
          let res = match_capture(ms, si, cap_index)
          match res {
            Ok(Some(pos)) => {
              si = pos
              pi = pi + 2
              continue
            }
            Ok(None) => return Ok(None)
            Err(err) => return Err(err)
          }
        }
      }
      '$' => {
        if pi + 1 == pat_len {
          if si == src_len {
            return Ok(Some(si))
          }
          return Ok(None)
        }
      }
      _ => ()
    }
    let class_end = match class_end(ms.pat, pi) {
      Ok(value) => value
      Err(err) => return Err(err)
    }
    let has_char = si < src_len
    let matched =
      if has_char {
        single_match(ms.src[si], ms.pat, pi, class_end)
      } else {
        false
      }
    if class_end < pat_len {
      let suffix = ms.pat[class_end]
      match suffix {
        '?' => {
          if matched {
            let res = match_pattern(ms, si + 1, class_end + 1)
            match res {
              Ok(pos) => if pos is Some(_) { return Ok(pos) }
              Err(err) => return Err(err)
            }
          }
          return match_pattern(ms, si, class_end + 1)
        }
        '*' => return max_expand(ms, si, pi, class_end)
        '+' => {
          if matched {
            return max_expand(ms, si + 1, pi, class_end)
          }
          return Ok(None)
        }
        '-' => return min_expand(ms, si, pi, class_end)
        _ => ()
      }
    }
    if !matched {
      return Ok(None)
    }
    si = si + 1
    pi = class_end
  }
  Ok(None)
}

///|
fn start_capture(
  ms : MatchState,
  s_idx : Int,
  p_idx : Int,
  position : Bool,
) -> Result[Int?, VmError] {
  if ms.level >= max_captures {
    return Err(VmError::RuntimeError("too many captures"))
  }
  let level = ms.level
  let old = ms.captures[level]
  ms.level = level + 1
  if position {
    ms.captures[level] = CaptureSlot::{ init: s_idx, len: cap_position }
  } else {
    ms.captures[level] = CaptureSlot::{ init: s_idx, len: cap_unfinished }
  }
  let result = match_pattern(ms, s_idx, p_idx)
  match result {
    Ok(pos) => {
      if pos is None {
        ms.level = level
        ms.captures[level] = old
      }
      Ok(pos)
    }
    Err(err) => {
      ms.level = level
      ms.captures[level] = old
      Err(err)
    }
  }
}

///|
fn end_capture(
  ms : MatchState,
  s_idx : Int,
  p_idx : Int,
) -> Result[Int?, VmError] {
  let mut level = ms.level - 1
  while level >= 0 && ms.captures[level].len != cap_unfinished {
    level = level - 1
  }
  if level < 0 {
    return Err(VmError::RuntimeError("invalid pattern"))
  }
  let old = ms.captures[level]
  ms.captures[level] =
    CaptureSlot::{ init: old.init, len: s_idx - old.init }
  let result = match_pattern(ms, s_idx, p_idx)
  match result {
    Ok(pos) => {
      if pos is None {
        ms.captures[level] = old
      }
      Ok(pos)
    }
    Err(err) => {
      ms.captures[level] = old
      Err(err)
    }
  }
}

///|
fn match_capture(
  ms : MatchState,
  s_idx : Int,
  cap_index : Int,
) -> Result[Int?, VmError] {
  let idx = cap_index - 1
  if idx < 0 || idx >= ms.level {
    return Err(VmError::RuntimeError("invalid capture index"))
  }
  let slot = ms.captures[idx]
  if slot.len == cap_position || slot.len == cap_unfinished {
    return Err(VmError::RuntimeError("invalid capture"))
  }
  if s_idx + slot.len > ms.src.length() {
    return Ok(None)
  }
  let mut i = 0
  while i < slot.len {
    if ms.src[slot.init + i] != ms.src[s_idx + i] {
      return Ok(None)
    }
    i = i + 1
  }
  Ok(Some(s_idx + slot.len))
}

///|
fn class_end(pat : Array[Char], idx : Int) -> Result[Int, VmError] {
  let len = pat.length()
  if idx >= len {
    return Err(VmError::RuntimeError("invalid pattern"))
  }
  let c = pat[idx]
  if c == '%' {
    if idx + 1 >= len {
      return Err(VmError::RuntimeError("invalid pattern"))
    }
    return Ok(idx + 2)
  }
  if c != '[' {
    return Ok(idx + 1)
  }
  let mut i = idx + 1
  if i < len && pat[i] == '^' {
    i = i + 1
  }
  if i < len && pat[i] == ']' {
    i = i + 1
  }
  while i < len {
    if pat[i] == ']' {
      return Ok(i + 1)
    }
    if pat[i] == '%' {
      i = i + 1
      if i >= len {
        return Err(VmError::RuntimeError("invalid pattern"))
      }
    }
    i = i + 1
  }
  Err(VmError::RuntimeError("invalid pattern"))
}

///|
fn single_match(
  c : Char,
  pat : Array[Char],
  p_idx : Int,
  end_idx : Int,
) -> Bool {
  let pc = pat[p_idx]
  match pc {
    '.' => true
    '%' => {
      let esc = pat[p_idx + 1]
      match_escape(c, esc)
    }
    '[' => match_bracket_class(c, pat, p_idx, end_idx)
    _ => c == pc
  }
}

///|
fn match_escape(c : Char, esc : Char) -> Bool {
  match esc {
    'a' | 'A' | 'd' | 'D' | 's' | 'S' | 'w' | 'W' | 'p' | 'P' | 'c' | 'C'
    | 'l' | 'L' | 'u' | 'U' | 'x' | 'X' | 'z' | 'Z' | 'g' | 'G' =>
      match_class(c, esc)
    _ => c == esc
  }
}

///|
fn match_class(c : Char, cl : Char) -> Bool {
  let lower =
    if cl.is_ascii_uppercase() { cl.to_ascii_lowercase() } else { cl }
  let mut ok = false
  match lower {
    'a' => ok = c.is_ascii_alphabetic()
    'd' => ok = c.is_ascii_digit()
    's' => ok = c.is_ascii_whitespace()
    'w' =>
      ok = c.is_ascii_alphabetic() || c.is_ascii_digit()
    'p' => ok = c.is_ascii_punctuation()
    'c' => ok = c.is_ascii_control()
    'l' => ok = c.is_ascii_lowercase()
    'u' => ok = c.is_ascii_uppercase()
    'x' => ok = c.is_ascii_hexdigit()
    'z' => ok = c.to_int() == 0
    'g' => ok = c.is_ascii_graphic()
    _ => ok = c == lower
  }
  if cl.is_ascii_uppercase() { !ok } else { ok }
}

///|
fn match_bracket_class(
  c : Char,
  pat : Array[Char],
  idx : Int,
  end_idx : Int,
) -> Bool {
  let mut i = idx + 1
  let mut invert = false
  let end = end_idx - 1
  if i < end_idx && pat[i] == '^' {
    invert = true
    i = i + 1
  }
  let mut matched = false
  if i < end && pat[i] == ']' {
    if c == ']' {
      matched = true
    }
    i = i + 1
  }
  while i < end {
    let pc = pat[i]
    if pc == '%' && i + 1 < end_idx {
      if match_escape(c, pat[i + 1]) {
        matched = true
      }
      i = i + 2
      continue
    }
    if i + 2 < end_idx && pat[i + 1] == '-' && pat[i + 2] != ']' {
      let start = pat[i].to_int()
      let end = pat[i + 2].to_int()
      let v = c.to_int()
      if v >= start && v <= end {
        matched = true
      }
      i = i + 3
      continue
    }
    if c == pc {
      matched = true
    }
    i = i + 1
  }
  if invert { !matched } else { matched }
}

///|
fn match_balance(ms : MatchState, s_idx : Int, p_idx : Int) -> Int? {
  let src_len = ms.src.length()
  let open = ms.pat[p_idx]
  let close = ms.pat[p_idx + 1]
  if s_idx >= src_len || ms.src[s_idx] != open {
    return None
  }
  if open == close {
    let mut i = s_idx + 1
    while i < src_len {
      if ms.src[i] == close {
        return Some(i + 1)
      }
      i = i + 1
    }
    return None
  }
  let mut count = 1
  let mut i = s_idx + 1
  while i < src_len {
    let c = ms.src[i]
    if c == open {
      count = count + 1
    } else if c == close {
      count = count - 1
      if count == 0 {
        return Some(i + 1)
      }
    }
    i = i + 1
  }
  None
}

///|
fn max_expand(
  ms : MatchState,
  s_idx : Int,
  p_idx : Int,
  end_idx : Int,
) -> Result[Int?, VmError] {
  let mut i = 0
  while s_idx + i < ms.src.length() {
    if single_match(ms.src[s_idx + i], ms.pat, p_idx, end_idx) {
      i = i + 1
    } else {
      break
    }
  }
  while i >= 0 {
    let res = match_pattern(ms, s_idx + i, end_idx + 1)
    match res {
      Ok(pos) => if pos is Some(_) { return Ok(pos) }
      Err(err) => return Err(err)
    }
    i = i - 1
  }
  Ok(None)
}

///|
fn min_expand(
  ms : MatchState,
  s_idx : Int,
  p_idx : Int,
  end_idx : Int,
) -> Result[Int?, VmError] {
  let mut i = 0
  while true {
    let res = match_pattern(ms, s_idx + i, end_idx + 1)
    match res {
      Ok(pos) => if pos is Some(_) { return Ok(pos) }
      Err(err) => return Err(err)
    }
    if s_idx + i >= ms.src.length() {
      return Ok(None)
    }
    if !single_match(ms.src[s_idx + i], ms.pat, p_idx, end_idx) {
      return Ok(None)
    }
    i = i + 1
  }
  Ok(None)
}
