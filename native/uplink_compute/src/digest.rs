//! Stream an already-open file without passing paths, retaining handles or
//! copying data between Dart and native buffers.
use sha2::{Digest, Sha256};

const CHUNK: usize = 4 << 20;

fn digest(mut read: impl FnMut(&mut [u8]) -> i32) -> Option<[u8; 32]> {
    let mut bytes = vec![0u8; CHUNK];
    let mut hash = Sha256::new();
    loop {
        let n = usize::try_from(read(&mut bytes)).ok()?;
        if n == 0 {
            return Some(hash.finalize().into());
        }
        hash.update(bytes.get(..n)?);
    }
}

#[allow(unsafe_code)]
mod ffi {
    use super::digest;
    use std::panic::catch_unwind;

    /// # Safety
    /// Out must point to 32 writable bytes. The reader is invoked synchronously
    /// on this thread, may fill at most len bytes and must not retain the buffer.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_digest_v1(
        read: Option<extern "C" fn(*mut u8, usize) -> i32>,
        out: *mut u8,
    ) -> i32 {
        let Some(read) = read else { return 0 };
        if out.is_null() {
            return 0;
        }
        match catch_unwind(|| digest(|b| read(b.as_mut_ptr(), b.len()))) {
            Ok(Some(value)) => {
                // SAFETY: the caller supplied a separate 32-byte output allocation.
                unsafe { out.copy_from_nonoverlapping(value.as_ptr(), value.len()) };
                1
            }
            _ => 0,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn partial_reads_and_errors() {
        let mut bytes = b"abc".iter();
        assert_eq!(
            digest(|dst| match bytes.next() {
                Some(b) => {
                    dst[0] = *b;
                    1
                }
                None => 0,
            }),
            Some(Sha256::digest(b"abc").into())
        );
        assert_eq!(digest(|_| -1), None);
        assert_eq!(digest(|dst| (dst.len() + 1) as i32), None);
    }
}
