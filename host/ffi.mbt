///|
/// Host FFI bindings for file I/O using the MoonBit runtime.
#borrow(path, mode)
pub extern "c" fn c_fopen(path : FixedArray[Byte], mode : FixedArray[Byte]) -> Int64 = "moonbit_fopen_ffi"

///|
#borrow(buf)
pub extern "c" fn c_fread(
  buf : FixedArray[Byte],
  size : Int,
  nitems : Int,
  stream : Int64,
) -> Int = "moonbit_fread_ffi"

///|
pub extern "c" fn c_fseek(stream : Int64, offset : Int64, whence : Int) -> Int = "moonbit_fseek_ffi"

///|
pub extern "c" fn c_ftell(stream : Int64) -> Int64 = "moonbit_ftell_ffi"

///|
pub extern "c" fn c_fclose(stream : Int64) -> Int = "moonbit_fclose_ffi"
