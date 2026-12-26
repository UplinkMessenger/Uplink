//! ML-KEM-768 (FIPS 203): the half of a key exchange that a quantum computer would not undo. By Cryspen's libcrux,
//! whose ML-KEM is formally verified and never branches on a secret. A private key is kept as its seed, 64 random
//! bytes, and made anew from it each time, which takes a few microseconds.
use crate::{calls, wire};
use libcrux_ml_kem::mlkem768::{self, MlKem768Ciphertext, MlKem768KeyPair, MlKem768PublicKey};
use zeroize::{Zeroize, Zeroizing};

wire! {
    /// A secret for the holder of a key, and what tells them of it.
    pub struct Wrapped {
        /// What goes to them: 1,088 bytes.
        pub sent: Vec<u8>,
        /// The secret, 32 bytes, which both have then.
        pub secret: Vec<u8>,
    }
}

calls! {
    now {
        /// The public key of a private one, by its seed: 1,184 bytes.
        pub fn kem_public(seed: &[u8]) -> Vec<u8> {
            Pair::of(seed).0.pk().to_vec()
        }
        /// Whether it is a public key: of the right length, and each number in it below the most there is.
        pub fn kem_fits(key: &[u8]) -> bool {
            public(key).is_some()
        }
        /// A new secret for the holder of `key`. None for what is no such key.
        pub fn kem_wrap(key: &[u8]) -> Option<Wrapped> {
            wrap(key, super::random())
        }
        /// The secret `sent` tells of. One that was changed on the way comes to another secret, and nothing says so.
        /// None for what is not as long as one.
        pub fn kem_unwrap(seed: &[u8], sent: &[u8]) -> Option<Vec<u8>> {
            let sent = MlKem768Ciphertext::from(<[u8; 1088]>::try_from(sent).ok()?);
            Some(Zeroizing::new(mlkem768::decapsulate(Pair::of(seed).0.private_key(), &sent)).to_vec())
        }
    }
}

fn public(key: &[u8]) -> Option<MlKem768PublicKey> {
    let key = MlKem768PublicKey::from(<[u8; 1184]>::try_from(key).ok()?);
    mlkem768::validate_public_key(&key).then_some(key)
}

fn wrap(key: &[u8], random: [u8; 32]) -> Option<Wrapped> {
    let (sent, mut secret) = mlkem768::encapsulate(&public(key)?, random);
    let wrapped = Wrapped { sent: sent.as_slice().to_vec(), secret: secret.to_vec() };
    secret.zeroize();
    Some(wrapped)
}

/// A key pair, wiped where it lies as it goes. Its library does not.
struct Pair(MlKem768KeyPair);

impl Pair {
    fn of(seed: &[u8]) -> Self {
        Self(mlkem768::generate_key_pair(seed.try_into().expect("a seed of 64 bytes")))
    }
}

impl Drop for Pair {
    fn drop(&mut self) {
        // SAFETY: the pair is two arrays of bytes with no pointer in them, any byte of which may be zero, and nothing
        // else can see it while it is dropped.
        unsafe { zeroize::zeroize_flat_type(&raw mut self.0) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::seals::unhex;

    /// Go's standard library made the vectors (tool/ml_kem_vectors.go).
    #[test]
    fn it_is_the_standards() {
        let kept: serde_json::Value = serde_json::from_str(include_str!("../../../../test/vectors/ml_kem_768.json")).unwrap();
        let bytes = |from: &serde_json::Value, name: &str| unhex(from[name].as_str().unwrap());
        let wraps = |key: &[u8], one: &serde_json::Value| {
            assert_eq!(wrap(key, bytes(one, "m").try_into().unwrap()), Some(Wrapped { sent: bytes(one, "c"), secret: bytes(one, "k") }));
        };
        for pair in kept["keys"].as_array().unwrap() {
            let seed = bytes(pair, "seed");
            let key = kem_public(&seed);
            assert_eq!(key, bytes(pair, "ek"));
            for one in pair["encapsulations"].as_array().unwrap() {
                wraps(&key, one);
                assert_eq!(kem_unwrap(&seed, &bytes(one, "c")), Some(bytes(one, "k")));
            }
            for one in pair["tampered"].as_array().unwrap() {
                assert_eq!(kem_unwrap(&seed, &bytes(one, "c")), Some(bytes(one, "k")));
            }
            assert_eq!(kem_unwrap(&seed, &[0; 1087]), None);
        }
        let edge = &kept["edge_encapsulation"];
        wraps(&bytes(edge, "ek"), edge);
        for one in kept["refused_encapsulation_keys"].as_array().unwrap() {
            assert!(!kem_fits(&bytes(one, "ek")));
            assert_eq!(kem_wrap(&bytes(one, "ek")), None);
        }
        assert_eq!(kem_wrap(&[]), None);
        let seed = [1; 64];
        let wrapped = kem_wrap(&kem_public(&seed)).unwrap();
        assert_eq!(kem_unwrap(&seed, &wrapped.sent), Some(wrapped.secret));
    }
}
