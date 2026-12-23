//! One AES-GCM operation for a Files chunk. The caller uses FileSeal's
//! existing chunk boundaries, nonce, associated data and tag placement.
use aes_gcm::{Aes256Gcm, KeyInit, aead::AeadInOut};

const KEY: usize = 32;
const NONCE: usize = 12;
const TAG: usize = 16;
const MAX_AAD: usize = 1024;
const MAX_CHUNK: usize = 4 << 20;

fn process(packet: &mut [u8], aad_len: usize, seal: bool) -> Option<()> {
    if aad_len > MAX_AAD {
        return None;
    }
    let (key, rest) = packet.split_at_mut_checked(KEY)?;
    let (nonce, rest) = rest.split_at_mut_checked(NONCE)?;
    let (aad, rest) = rest.split_at_mut_checked(aad_len)?;
    let len = rest.len().checked_sub(TAG)?;
    if len > MAX_CHUNK {
        return None;
    }
    let (data, tag) = rest.split_at_mut(len);
    let cipher = Aes256Gcm::new_from_slice(key).ok()?;
    let nonce = (&*nonce).try_into().ok()?;
    if seal {
        let result = cipher
            .encrypt_inout_detached(nonce, aad, data.into())
            .ok()?;
        tag.copy_from_slice(&result);
    } else {
        cipher
            .decrypt_inout_detached(nonce, aad, data.into(), (&*tag).try_into().ok()?)
            .ok()?;
    }
    Some(())
}

#[allow(unsafe_code)]
mod ffi {
    use super::*;
    use std::{
        panic::{AssertUnwindSafe, catch_unwind},
        slice,
    };
    use zeroize::Zeroize;

    /// # Safety
    /// The packet is one exclusive writable allocation of len bytes including
    /// the tag (reserved on seal). No pointer is retained after return.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_file_chunk_v1(
        ptr: *mut u8,
        len: usize,
        aad_len: usize,
        seal: u32,
    ) -> i32 {
        if ptr.is_null()
            || !(KEY + NONCE + TAG..=KEY + NONCE + MAX_AAD + MAX_CHUNK + TAG).contains(&len)
        {
            return 0;
        }
        // SAFETY: bounded length, exclusive allocation provided by the caller.
        let packet = unsafe { slice::from_raw_parts_mut(ptr, len) };
        let ok = seal <= 1
            && matches!(
                catch_unwind(AssertUnwindSafe(|| process(packet, aad_len, seal == 1))),
                Ok(Some(()))
            );
        packet[..KEY].zeroize();
        if !ok {
            packet.zeroize();
        }
        i32::from(ok)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn standard_empty_message_and_wrong_tag() {
        let mut packet = [0u8; KEY + NONCE + TAG];
        assert!(process(&mut packet, 0, true).is_some());
        assert_eq!(
            &packet[KEY + NONCE..],
            &[
                0x53, 0x0f, 0x8a, 0xfb, 0xc7, 0x45, 0x36, 0xb9, 0xa9, 0x63, 0xb4, 0xf1, 0xc4, 0xcb,
                0x73, 0x8b
            ]
        );
        assert!(process(&mut packet, 0, false).is_some());
        packet[KEY + NONCE] ^= 1;
        assert!(process(&mut packet, 0, false).is_none());
        assert!(process(&mut packet, 1, false).is_none());
    }
}
