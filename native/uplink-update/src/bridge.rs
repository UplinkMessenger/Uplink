//! Caller-owned buffers only. No handle or borrowed memory survives a call.
use super::{MAX_MAP, file_hash, invalid, stage};
use std::io;
use std::panic::catch_unwind;
use std::path::Path;
use std::ptr;

// Local paths come from the host, never from a map. UTF-8 separated by NUL
// works for both native Windows paths and Android (including non-BMP names).
fn run(paths: &[u8], map: &[u8]) -> io::Result<Vec<u8>> {
    let names = std::str::from_utf8(paths).map_err(|_| invalid())?;
    let paths: Vec<_> = names.split('\0').map(Path::new).collect();
    match paths.as_slice() {
        [file] if map.is_empty() => Ok(file_hash(file)?.to_vec()),
        [output, bases @ ..] if !bases.is_empty() => stage(map, output, bases),
        _ => Err(invalid()),
    }
}

/// With an empty map, return the SHA-256 of one file. Otherwise stage local
/// chunks and return one byte per entry. Return -1 on failure.
///
/// # Safety
/// Caller provides readable paths and map buffers of the indicated lengths,
/// and an exclusive writable result buffer of capacity bytes. The map pointer
/// may be null for a digest request.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_update_v1(
    paths: *const u8,
    paths_len: usize,
    map: *const u8,
    map_len: usize,
    result: *mut u8,
    capacity: usize,
) -> i32 {
    if paths.is_null()
        || paths_len > 1024 * 1024
        || result.is_null()
        || map_len > MAX_MAP
        || (map_len != 0 && map.is_null())
    {
        return -1;
    }
    let Ok(Ok(bytes)) = catch_unwind(|| {
        // SAFETY: the caller keeps the buffers alive and immutable for this call.
        let paths = unsafe { std::slice::from_raw_parts(paths, paths_len) };
        let map = if map_len == 0 {
            &[]
        } else {
            unsafe { std::slice::from_raw_parts(map, map_len) }
        };
        run(paths, map)
    }) else {
        return -1;
    };
    if bytes.len() > capacity {
        return -1;
    }
    // SAFETY: length checked above, bytes is a separate Rust allocation.
    unsafe {
        ptr::copy_nonoverlapping(bytes.as_ptr(), result, bytes.len());
    }
    bytes.len() as i32
}

#[cfg(feature = "android-jni")]
#[unsafe(no_mangle)]
pub extern "system" fn Java_com_infamousvague_ghostmessaging_UpdateChunks_nativeStage(
    env: jni::JNIEnv,
    _this: jni::objects::JObject,
    paths: jni::objects::JByteArray,
    map: jni::objects::JByteArray,
) -> jni::sys::jbyteArray {
    catch_unwind(std::panic::AssertUnwindSafe(|| {
        let paths = env.convert_byte_array(paths).ok()?;
        let map = env.convert_byte_array(map).ok()?;
        let flags = run(&paths, &map).ok()?;
        Some(env.byte_array_from_slice(&flags).ok()?.into_raw())
    }))
    .ok()
    .flatten()
    .unwrap_or(ptr::null_mut())
}
