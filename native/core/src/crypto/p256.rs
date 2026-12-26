//! P-256: who a device is, what it signs, and the keys it agrees on with others. A private key is 32 bytes and a public
//! one 33 (its point, compressed). Signatures are r then s, 64 bytes, over the message's SHA-256.
use super::seals::{hkdf, hmac};
use crate::{calls, wire};
use p256::ecdh::{SharedSecret, diffie_hellman};
use p256::ecdsa::signature::{Signer, Verifier};
use p256::ecdsa::{Signature, SigningKey, VerifyingKey};
use p256::elliptic_curve::sec1::ToSec1Point;
use p256::{PublicKey, SecretKey};
use zeroize::Zeroizing;

wire! {
    /// A signature to check: whose it says it is, and over what.
    pub struct Signed<'a> {
        /// The public key.
        pub by: &'a [u8],
        pub message: &'a [u8],
        pub signature: &'a [u8],
    }
}

calls! {
    now {
        /// A new private key.
        pub fn new_key() -> Vec<u8> {
            new_secret().to_bytes().to_vec()
        }
        /// Whether 32 bytes are a private key, as all but one in 2^32 are.
        pub fn key_fits(own: &[u8]) -> bool {
            secret(own).is_some()
        }
        /// The public key of a private one; none for 32 bytes that are no private key, as one in 2^32 is.
        pub fn public_key(own: &[u8]) -> Option<Vec<u8>> {
            Some(compressed(&secret(own)?))
        }
        /// The whole point a public key stands for: 4, then x and y, 65 bytes. None for one that is no public key.
        pub fn public_point(key: &[u8]) -> Option<Vec<u8>> {
            Some(public(key)?.to_sec1_point(false).as_bytes().to_vec())
        }
        /// What the holders of two keys both arrive at: the x of one's private times the other's public. Never a key
        /// by itself, always through `hkdf` first. None for a peer that is no public key.
        pub fn agree(own: &[u8], peer: &[u8]) -> Option<Vec<u8>> {
            Some(shared(&secret(own)?, peer)?.raw_secret_bytes().to_vec())
        }
        /// The key two people share for their conversation, by the private key of one and the public key of the other.
        /// None for a peer that is no public key.
        pub fn conversation_key(own: &[u8], peer: &[u8]) -> Option<Vec<u8>> {
            let own = secret(own)?;
            conversation(&own, &compressed(&own), peer)
        }
        /// A signature over `message`, the same each time.
        pub fn sign(own: &[u8], message: &[u8]) -> Option<Vec<u8>> {
            let signature: Signature = SigningKey::from(secret(own)?).sign(message);
            Some(signature.to_bytes().to_vec())
        }
        /// Whether `signature` is over `message` by the holder of `by`: a public key, or the whole point of one.
        pub fn verify(by: &[u8], message: &[u8], signature: &[u8]) -> bool {
            let whole = by.len() == 65 && by[0] == 4;
            let key = if whole { PublicKey::from_sec1_bytes(by).ok() } else { public(by) };
            key.zip(Signature::from_slice(signature).ok())
                .is_some_and(|(key, signature)| VerifyingKey::from(key).verify(message, &signature).is_ok())
        }
    }
    aside {
        /// `verify`, for many.
        pub fn verify_all(signed: Vec<Signed>) -> Vec<bool> {
            signed.iter().map(|one| verify(one.by, one.message, one.signature)).collect()
        }
        /// The key for what goes by a route between this device, whose private key is `own`, and each of `peers`, by
        /// their public keys. None for one that is no public key.
        pub fn route_keys(own: &[u8], peers: Vec<&[u8]>) -> Vec<Option<Vec<u8>>> {
            let own = secret(own).expect("a private key");
            let mine = compressed(&own);
            peers.iter().map(|peer| route_key(&own, &mine, peer)).collect()
        }
    }
}

pub(super) fn new_secret() -> SecretKey {
    // One draw in 2^32 is no key.
    std::iter::repeat_with(|| secret(&super::random::<32>())).flatten().next().expect("a key")
}

/// What `own` and the holder of `peer` both arrive at.
pub(super) fn shared(own: &SecretKey, peer: &[u8]) -> Option<SharedSecret> {
    Some(diffie_hellman(own.to_nonzero_scalar(), public(peer)?.as_affine()))
}

pub(super) fn secret(own: &[u8]) -> Option<SecretKey> {
    SecretKey::from_bytes(own.try_into().ok()?).ok()
}

/// Only the one way of writing a key is one: the same device under two names would be two to the rest of the app.
fn public(key: &[u8]) -> Option<PublicKey> {
    (key.len() == 33 && matches!(key[0], 2 | 3)).then(|| PublicKey::from_sec1_bytes(key).ok())?
}

pub(super) fn compressed(own: &SecretKey) -> Vec<u8> {
    own.public_key().to_sec1_point(true).as_bytes().to_vec()
}

fn conversation(own: &SecretKey, mine: &[u8], peer: &[u8]) -> Option<Vec<u8>> {
    let shared = shared(own, peer)?;
    // Both sides have to come to the same salt: the two public keys, the lower one first.
    let salt = if mine < peer { [mine, peer] } else { [peer, mine] }.concat();
    Some(hkdf(shared.raw_secret_bytes(), &salt, b"ghost-messaging e2e v1", 32))
}

/// What goes by a route is sealed with a key made from the conversation's, never with that one.
fn route_key(own: &SecretKey, mine: &[u8], peer: &[u8]) -> Option<Vec<u8>> {
    Some(hmac(&Zeroizing::new(conversation(own, mine, peer)?), b"ghost-net pair\x01"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::seals::unhex;

    fn own(n: u8) -> Vec<u8> {
        [&[0; 31][..], &[n]].concat()
    }

    #[test]
    fn both_sides_come_to_one_key_and_a_bad_peer_spoils_no_other() {
        let theirs = |n| public_key(&own(n)).unwrap();
        let mine = route_keys(&own(1), vec![&[9; 33], &theirs(2)]);
        assert_eq!(mine[0], None);
        assert_eq!(mine[1], route_keys(&own(2), vec![&theirs(1)])[0]);
        assert_eq!(mine[1].as_ref().unwrap().len(), 32);
        assert_eq!(agree(&own(1), &theirs(2)), agree(&own(2), &theirs(1)));
        assert_eq!(agree(&own(1), &[9; 33]), None);
    }

    /// RFC 6979, A.2.5: P-256 with SHA-256.
    #[test]
    fn it_signs_as_the_standard_says() {
        let own = unhex("c9afa9d845ba75166b5c215767b1d6934e50c3db36e89b127b8a622b120f6721");
        let said = sign(&own, b"sample").unwrap();
        assert_eq!(
            said,
            unhex("efd48b2aacb6a8fd1140dd9cd45e81d69d2c877b56aaf991c34d0ea84eaf3716f7cb1c942d657c41d436c7a1b6e29f65f3e900dbb9aff4064dc4ab2f843acda8")
        );
        let key = public_key(&own).unwrap();
        assert!(verify(&key, b"sample", &said) && verify(&public_point(&key).unwrap(), b"sample", &said));
        assert!(!verify(&key, b"simple", &said) && !verify(&key, b"sample", &said[1..]) && !verify(&key[1..], b"sample", &said));
        let signed = |message| Signed { by: &key, message, signature: &said };
        assert_eq!(verify_all(vec![signed(b"sample"), signed(b"simple")]), [true, false]);
    }

    #[test]
    fn what_is_no_key_is_none() {
        let key = public_key(&own(1)).unwrap();
        // x of a point that is on no side of the curve, the tag of a compact point, and a whole one where a short one goes.
        assert_eq!(public_point(&[&[2][..], &[0xff; 32]].concat()), None);
        assert_eq!(public_point(&[&[5][..], &key[1..]].concat()), None);
        assert_eq!(public_point(&public_point(&key).unwrap()), None);
        assert_eq!((public_key(&[0; 32]), public_key(&[0xff; 32]), public_key(&own(1)[1..])), (None, None, None));
        assert_eq!(sign(&[0; 32], b""), None);
    }
}
