///|
pub suberror HostError {
  Io(String)
} derive(Show)

///|
fn c_bytes_from_string(value : String) -> FixedArray[Byte] {
  let encoded = @utf8.encode(value)
  let len = encoded.length()
  let out = FixedArray::make(len + 1, (0).to_byte())
  for i in 0..<len {
    out[i] = encoded[i]
  }
  out
}

///|
fn close_file(stream : Int64) -> Unit {
  if stream != 0L {
    c_fclose(stream) |> ignore
  }
}

///|
fn latin1_bytes_to_string(bytes : Bytes) -> String {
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
pub fn read_file_bytes(path : String) -> Bytes raise HostError {
  let path_bytes = c_bytes_from_string(path)
  let mode_bytes = c_bytes_from_string("rb")
  let stream = c_fopen(path_bytes, mode_bytes)
  if stream == 0L {
    raise HostError::Io("open failed: \{path}")
  }
  if c_fseek(stream, 0L, 2) != 0 {
    close_file(stream)
    raise HostError::Io("seek failed: \{path}")
  }
  let size = c_ftell(stream)
  if size < 0L {
    close_file(stream)
    raise HostError::Io("size failed: \{path}")
  }
  if c_fseek(stream, 0L, 0) != 0 {
    close_file(stream)
    raise HostError::Io("seek failed: \{path}")
  }
  let len = size.to_int()
  let buf = FixedArray::make(len, (0).to_byte())
  let read = c_fread(buf, 1, len, stream)
  close_file(stream)
  if read != len {
    raise HostError::Io("short read: \{path}")
  }
  Bytes::from_array(buf[:])
}

///|
pub fn read_file_string(path : String) -> String raise HostError {
  let bytes = read_file_bytes(path)
  latin1_bytes_to_string(bytes)
}
