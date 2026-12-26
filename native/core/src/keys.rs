//! Keys agreed between devices: NetCrypto's `netKey(conversationKey(…))` in packages/uplink_crypto, for many at once.
use crate::calls;
use hkdf::Hkdf;
use p256::ecdh::diffie_hellman;
use p256::elliptic_curve::sec1::ToSec1Point;
use p256::{PublicKey, SecretKey};
use sha2::Sha256;
use zeroize::Zeroizing;

calls! {
    aside {
        /// The key for what goes by a route between this device, whose private key is `own`, and each of `peers`, by
        /// their compressed public keys. None for one that is no public key.
        pub fn route_keys(own: &[u8], peers: Vec<&[u8]>) -> Vec<Option<Vec<u8>>> {
            let own = SecretKey::from_slice(own).expect("a private key");
            let public = own.public_key().to_sec1_point(true);
            peers.iter().map(|peer| route_key(&own, public.as_bytes(), peer)).collect()
        }
    }
}

fn route_key(own: &SecretKey, public: &[u8], peer: &[u8]) -> Option<Vec<u8>> {
    let theirs = PublicKey::from_sec1_bytes(peer).ok()?;
    let shared = diffie_hellman(own.to_nonzero_scalar(), theirs.as_affine());
    // Both sides have to come to the same salt: the two public keys, the lower one first.
    let salt = if public < peer { [public, peer] } else { [peer, public] }.concat();
    let mut pair = Zeroizing::new([0; 32]);
    Hkdf::<Sha256>::new(Some(&salt), shared.raw_secret_bytes()).expand(b"ghost-messaging e2e v1", pair.as_mut()).ok()?;
    let mut key = vec![0; 32];
    Hkdf::<Sha256>::from_prk(pair.as_ref()).ok()?.expand(b"ghost-net pair", &mut key).ok()?;
    Some(key)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn both_sides_come_to_one_key_and_a_bad_peer_spoils_no_other() {
        let secret = |n: u8| [&[0; 31][..], &[n]].concat();
        let public = |n| SecretKey::from_slice(&secret(n)).unwrap().public_key().to_sec1_point(true).as_bytes().to_vec();
        let mine = route_keys(&secret(1), vec![&[9; 33], &public(2)]);
        assert_eq!(mine[0], None);
        assert_eq!(mine[1], route_keys(&secret(2), vec![&public(1)])[0]);
        assert_eq!(mine[1].as_ref().unwrap().len(), 32);
    }
}
