///|
/// Minimal AArch64 emitter for returning a 64-bit constant.
pub struct CodeBuffer {
  bytes : FixedArray[Byte]
  size : Int
}

///|
fn emit_u32(instrs : Array[Int], value : Int) -> Unit {
  instrs.push(value)
}

///|
fn encode_movz(rd : Int, imm16 : Int, shift : Int) -> Int {
  let hw = (shift / 16) & 0x3
  0xd2800000 | (imm16 << 5) | (hw << 21) | (rd & 0x1f)
}

///|
fn encode_movk(rd : Int, imm16 : Int, shift : Int) -> Int {
  let hw = (shift / 16) & 0x3
  0xf2800000 | (imm16 << 5) | (hw << 21) | (rd & 0x1f)
}

///|
fn encode_fmov_x_to_d(rd : Int, rn : Int) -> Int {
  let b0 = (rd & 31) | ((rn & 7) << 5)
  let b1 = (rn >> 3) & 3
  let b2 = 103
  let b3 = 158
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_ldr_d_imm(rt : Int, rn : Int, imm12 : Int) -> Int {
  let scaled = (imm12 / 8) & 0xFFF
  let b0 = (rt & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | ((scaled & 63) << 2)
  let b2 = ((scaled >> 6) & 63) | 64
  let b3 = 253
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_str_d_imm(rt : Int, rn : Int, imm12 : Int) -> Int {
  let scaled = (imm12 / 8) & 0xFFF
  let b0 = (rt & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | ((scaled & 63) << 2)
  let b2 = (scaled >> 6) & 63
  let b3 = 253
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_fadd_d(rd : Int, rn : Int, rm : Int) -> Int {
  let b0 = (rd & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | 0x28
  let b2 = 0x60 | (rm & 31)
  let b3 = 0x1E
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_fsub_d(rd : Int, rn : Int, rm : Int) -> Int {
  let b0 = (rd & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | 0x38
  let b2 = 0x60 | (rm & 31)
  let b3 = 0x1E
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_fmul_d(rd : Int, rn : Int, rm : Int) -> Int {
  let b0 = (rd & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | 0x08
  let b2 = 0x60 | (rm & 31)
  let b3 = 0x1E
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_fdiv_d(rd : Int, rn : Int, rm : Int) -> Int {
  let b0 = (rd & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | 0x18
  let b2 = 0x60 | (rm & 31)
  let b3 = 0x1E
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_fneg_d(rd : Int, rn : Int) -> Int {
  let b0 = (rd & 31) | ((rn & 7) << 5)
  let b1 = ((rn >> 3) & 3) | 64
  let b2 = 97
  let b3 = 30
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_fcmp_d(rn : Int, rm : Int) -> Int {
  let b0 = (rn & 7) << 5
  let b1 = ((rn >> 3) & 3) | 0x20
  let b2 = 0x60 | (rm & 31)
  let b3 = 0x1E
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn encode_ret() -> Int {
  0xd65f03c0
}

///|
fn encode_b_cond_offset(cond : Int, offset_bytes : Int) -> Int {
  let imm19 = offset_bytes / 4
  0x54000000 | ((imm19 & 0x7FFFF) << 5) | (cond & 0xF)
}

///|
fn encode_b_offset(offset_bytes : Int) -> Int {
  let imm26 = offset_bytes / 4
  0x14000000 | (imm26 & 0x3FFFFFF)
}

///|
fn build_mov_imm64(instrs : Array[Int], rd : Int, value : Int64) -> Unit {
  let part0 = (value & 0xffffL).to_int()
  let part1 = ((value >> 16) & 0xffffL).to_int()
  let part2 = ((value >> 32) & 0xffffL).to_int()
  let part3 = ((value >> 48) & 0xffffL).to_int()

  emit_u32(instrs, encode_movz(rd, part0, 0))
  if part1 != 0 {
    emit_u32(instrs, encode_movk(rd, part1, 16))
  }
  if part2 != 0 {
    emit_u32(instrs, encode_movk(rd, part2, 32))
  }
  if part3 != 0 {
    emit_u32(instrs, encode_movk(rd, part3, 48))
  }
}

///|
fn write_u32_le(bytes : FixedArray[Byte], offset : Int, value : Int) -> Unit {
  bytes[offset] = (value & 0xff).to_byte()
  bytes[offset + 1] = ((value >> 8) & 0xff).to_byte()
  bytes[offset + 2] = ((value >> 16) & 0xff).to_byte()
  bytes[offset + 3] = ((value >> 24) & 0xff).to_byte()
}

///|
pub fn emit_return_bits(value : Int64) -> CodeBuffer {
  let instrs : Array[Int] = []
  build_mov_imm64(instrs, 0, value)
  emit_u32(instrs, encode_ret())

  let size = instrs.length() * 4
  let bytes = FixedArray::make(size, b'\x00')
  for i in 0..<instrs.length() {
    write_u32_le(bytes, i * 4, instrs[i])
  }
  { bytes, size }
}

///|
fn write_code(instrs : Array[Int]) -> CodeBuffer {
  let size = instrs.length() * 4
  let bytes = FixedArray::make(size, b'\x00')
  for i in 0..<instrs.length() {
    write_u32_le(bytes, i * 4, instrs[i])
  }
  { bytes, size }
}

///|
fn cond_for_cmp_false(kind : Int) -> Int {
  match kind {
    0 => 1 // Eq -> Ne
    1 => 0 // Ne -> Eq
    2 => 10 // Lt -> Ge
    3 => 12 // Le -> Gt
    4 => 13 // Gt -> Le
    5 => 11 // Ge -> Lt
    _ => 1
  }
}

///|
pub fn emit_trace_loop(
  trace : Trace,
  chunk : @bytecode.Chunk,
  cmp_kind : Array[Int],
  cmp_left : Array[Int],
  cmp_right : Array[Int],
) -> CodeBuffer? {
  let instrs : Array[Int] = []
  let loop_start = instrs.length()
  let exit_fixups : Array[(Int, Int, Int)] = []
  let exit_jumps : Array[(Int, Int)] = []
  let mut call_index = 0

  for ins in trace.ir {
    match ins.op {
      IROp::LoadK => {
        let idx = ins.b
        if idx < 0 || idx >= chunk.consts.length() {
          return None
        }
        match chunk.consts[idx] {
          @types.Value::Number(n) => {
            build_mov_imm64(instrs, 1, n.reinterpret_as_int64())
            emit_u32(instrs, encode_fmov_x_to_d(0, 1))
            emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
          }
          _ => return None
        }
      }
      IROp::Move => {
        emit_u32(instrs, encode_ldr_d_imm(0, 0, ins.b * 8))
        emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
      }
      IROp::Add => {
        emit_u32(instrs, encode_ldr_d_imm(0, 0, ins.b * 8))
        emit_u32(instrs, encode_ldr_d_imm(1, 0, ins.c * 8))
        emit_u32(instrs, encode_fadd_d(0, 0, 1))
        emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
      }
      IROp::Sub => {
        emit_u32(instrs, encode_ldr_d_imm(0, 0, ins.b * 8))
        emit_u32(instrs, encode_ldr_d_imm(1, 0, ins.c * 8))
        emit_u32(instrs, encode_fsub_d(0, 0, 1))
        emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
      }
      IROp::Mul => {
        emit_u32(instrs, encode_ldr_d_imm(0, 0, ins.b * 8))
        emit_u32(instrs, encode_ldr_d_imm(1, 0, ins.c * 8))
        emit_u32(instrs, encode_fmul_d(0, 0, 1))
        emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
      }
      IROp::Div => {
        emit_u32(instrs, encode_ldr_d_imm(0, 0, ins.b * 8))
        emit_u32(instrs, encode_ldr_d_imm(1, 0, ins.c * 8))
        emit_u32(instrs, encode_fdiv_d(0, 0, 1))
        emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
      }
      IROp::Neg => {
        emit_u32(instrs, encode_ldr_d_imm(0, 0, ins.b * 8))
        emit_u32(instrs, encode_fneg_d(0, 0))
        emit_u32(instrs, encode_str_d_imm(0, 0, ins.a * 8))
      }
      IROp::Eq | IROp::Ne | IROp::Lt | IROp::Le | IROp::Gt | IROp::Ge => ()
      IROp::GuardFalse => {
        let kind = if ins.a >= 0 && ins.a < cmp_kind.length() {
          cmp_kind[ins.a]
        } else {
          -1
        }
        if kind < 0 {
          return None
        }
        let left = cmp_left[ins.a]
        let right = cmp_right[ins.a]
        emit_u32(instrs, encode_ldr_d_imm(0, 0, left * 8))
        emit_u32(instrs, encode_ldr_d_imm(1, 0, right * 8))
        emit_u32(instrs, encode_fcmp_d(0, 1))
        let branch_index = instrs.length()
        emit_u32(instrs, 0)
        exit_fixups.push((branch_index, kind, ins.b))
      }
      IROp::Exit | IROp::Call | IROp::CallVar => {
        let branch_index = instrs.length()
        emit_u32(instrs, 0)
        let target = match ins.op {
          IROp::Exit => ins.b
          IROp::Call | IROp::CallVar => {
            let idx = call_index
            call_index = call_index + 1
            -(idx + 1)
          }
          _ => ins.b
        }
        exit_jumps.push((branch_index, target))
      }
      _ => return None
    }
  }

  let back_offset = loop_start * 4 - instrs.length() * 4
  emit_u32(instrs, encode_b_offset(back_offset))
  let exit_labels : Map[Int, Int] = Map::new()
  for item in exit_fixups {
    let (_, _, target) = item
    if !exit_labels.contains(target) {
      exit_labels.set(target, instrs.length())
      build_mov_imm64(instrs, 0, target.to_int64())
      emit_u32(instrs, encode_ret())
    }
  }
  for item in exit_jumps {
    let (_, target) = item
    if !exit_labels.contains(target) {
      exit_labels.set(target, instrs.length())
      build_mov_imm64(instrs, 0, target.to_int64())
      emit_u32(instrs, encode_ret())
    }
  }

  for item in exit_fixups {
    let (idx, kind, target) = item
    match exit_labels.get(target) {
      Some(label) => {
        let offset_bytes = label * 4 - idx * 4
        let cond = cond_for_cmp_false(kind)
        instrs[idx] = encode_b_cond_offset(cond, offset_bytes)
      }
      None => return None
    }
  }
  for item in exit_jumps {
    let (idx, target) = item
    match exit_labels.get(target) {
      Some(label) => {
        let offset_bytes = label * 4 - idx * 4
        instrs[idx] = encode_b_offset(offset_bytes)
      }
      None => return None
    }
  }

  Some(write_code(instrs))
}
