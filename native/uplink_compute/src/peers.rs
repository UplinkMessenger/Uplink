//! Prepare the existing NetCrypto.netKey(conversationKey(...)) results for
//! a bounded batch of uncached desktop routes. Device ID checks stay in Dart.
use hkdf::Hkdf;
use p256::{PublicKey, SecretKey, ecdh::diffie_hellman, elliptic_curve::sec1::ToSec1Point};
use sha2::Sha256;
use zeroize::{Zeroize, Zeroizing};

const RECORD: usize = 33;
const BATCH: usize = 512;

fn prepare(packet: &mut [u8]) -> Option<()> {
    let (key, rows) = packet.split_at_mut_checked(32)?;
    if rows.is_empty() || !rows.len().is_multiple_of(RECORD) || rows.len() > BATCH * RECORD {
        return None;
    }
    let own = SecretKey::from_slice(key).ok()?;
    let encoded = own.public_key().to_sec1_point(true);
    let local = encoded.as_bytes();
    if local.len() != RECORD {
        return None;
    }
    for item in rows.chunks_exact_mut(RECORD) {
        let Ok(peer) = PublicKey::from_sec1_bytes(item) else {
            item.zeroize();
            continue;
        };
        let mut salt = [0u8; RECORD * 2];
        let remote = &*item;
        let (a, b) = if local < remote {
            (local, remote)
        } else {
            (remote, local)
        };
        salt[..RECORD].copy_from_slice(a);
        salt[RECORD..].copy_from_slice(b);
        let shared = diffie_hellman(own.to_nonzero_scalar(), peer.as_affine());
        let mut pair = Zeroizing::new([0u8; 32]);
        Hkdf::<Sha256>::new(Some(&salt), shared.raw_secret_bytes())
            .expand(b"ghost-messaging e2e v1", pair.as_mut())
            .ok()?;
        // NetCrypto.derive uses a single HKDF expand step for this label.
        Hkdf::<Sha256>::from_prk(pair.as_ref())
            .ok()?
            .expand(b"ghost-net pair", &mut item[1..])
            .ok()?;
        item[0] = 1;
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
    /// # Safety
    /// Supply one exclusive allocation of len bytes. Each 33-byte record
    /// is replaced by a validity byte and a route key. Nothing is retained.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_peer_batch_v1(ptr: *mut u8, len: usize) -> i32 {
        if ptr.is_null() || !(32 + RECORD..=32 + BATCH * RECORD).contains(&len) {
            return 0;
        }
        // SAFETY: the caller supplied a bounded, exclusive packet.
        let packet = unsafe { slice::from_raw_parts_mut(ptr, len) };
        let done = matches!(
            catch_unwind(AssertUnwindSafe(|| prepare(packet))),
            Ok(Some(()))
        );
        packet[..32].zeroize();
        if !done {
            packet.zeroize();
        }
        i32::from(done)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn invalid_and_valid_rows_are_independent() {
        let mut packet = vec![0u8; 32 + RECORD * 2];
        packet[31] = 1;
        let public = SecretKey::from_slice(&packet[..32])
            .unwrap()
            .public_key()
            .to_sec1_point(true);
        packet[32 + RECORD..].copy_from_slice(public.as_bytes());
        prepare(&mut packet).unwrap();
        assert_eq!(packet[32], 0);
        assert_eq!(packet[32 + RECORD], 1);
        assert!(prepare(&mut packet[..42]).is_none());
    }
}
