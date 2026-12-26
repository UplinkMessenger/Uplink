//! Hashes, and sealing with a key both sides have. A seal is the bytes and then a tag of 16, and opens under the same
//! key and nonce, bound to the same words, or not at all.
use crate::{calls, wire};
use aes_gcm::aead::{Aead, Payload};
use aes_gcm::{Aes256Gcm, KeyInit};
use chacha20poly1305::ChaCha20Poly1305;
use hkdf::Hkdf;
use hmac::{Hmac, Mac};
use sha2::{Digest, Sha256, Sha512};
use sha3::Keccak256;

wire! {
    /// Something `seal` sealed, with what opens it.
    pub struct Sealed<'a> {
        pub key: &'a [u8],
        pub bound: &'a [u8],
        pub sealed: &'a [u8],
    }
}

calls! {
    now {
        /// SHA-256: 32 bytes.
        pub fn sha256(bytes: &[u8]) -> Vec<u8> {
            Sha256::digest(bytes).to_vec()
        }
        /// Keccak-256, as Ethereum has it: not the SHA-3 it became.
        pub fn keccak256(bytes: &[u8]) -> Vec<u8> {
            Keccak256::digest(bytes).to_vec()
        }
        /// HMAC-SHA256: 32 bytes.
        pub fn hmac(key: &[u8], bytes: &[u8]) -> Vec<u8> {
            Hmac::<Sha256>::new_from_slice(key).expect("a key of any length").chain_update(bytes).finalize().into_bytes().to_vec()
        }
        /// HKDF-SHA256 (RFC 5869): `length` bytes for one purpose, `info`, out of a secret that is no key yet.
        pub fn hkdf(secret: &[u8], salt: &[u8], info: &[u8], length: u32) -> Vec<u8> {
            let mut key = vec![0; length as usize];
            Hkdf::<Sha256>::new(Some(salt), secret).expand(info, &mut key).expect("no more than HKDF gives");
            key
        }
        /// Random bytes for a key, a name or a salt.
        pub fn random_bytes(count: u32) -> Vec<u8> {
            let mut bytes = vec![0; count as usize];
            crate::door::random(&mut bytes);
            bytes
        }
        /// `clear` sealed with AES-256-GCM and bound to some words, which have to be said again to open it: a nonce of
        /// 12 random bytes, what was sealed, and a tag of 16.
        pub fn seal(key: &[u8], bound: &[u8], clear: &[u8]) -> Vec<u8> {
            let nonce = super::random::<12>();
            [&nonce[..], &seal_at(key, &nonce, bound, clear)].concat()
        }
        /// What `seal` sealed; none where any of it is not what it was sealed with.
        pub fn unseal(key: &[u8], bound: &[u8], sealed: &[u8]) -> Option<Vec<u8>> {
            let (nonce, sealed) = sealed.split_at_checked(12)?;
            unseal_at(key, nonce, bound, sealed)
        }
        /// `seal` for the two ends that count a nonce of their own and so need not send it. It must never be the same
        /// twice for one key.
        pub fn seal_at(key: &[u8], nonce: &[u8], bound: &[u8], clear: &[u8]) -> Vec<u8> {
            shut(&aes(key).expect("a key of 32 bytes"), nonce, bound, clear)
        }
        pub fn unseal_at(key: &[u8], nonce: &[u8], bound: &[u8], sealed: &[u8]) -> Option<Vec<u8>> {
            opened(&aes(key)?, nonce, bound, sealed)
        }
        /// `seal_at`, with ChaCha20-Poly1305 (RFC 8439).
        pub fn chacha_seal(key: &[u8], nonce: &[u8], bound: &[u8], clear: &[u8]) -> Vec<u8> {
            shut(&ChaCha20Poly1305::new_from_slice(key).expect("a key of 32 bytes"), nonce, bound, clear)
        }
        pub fn chacha_unseal(key: &[u8], nonce: &[u8], bound: &[u8], sealed: &[u8]) -> Option<Vec<u8>> {
            opened(&ChaCha20Poly1305::new_from_slice(key).ok()?, nonce, bound, sealed)
        }
    }
    aside {
        /// `sha256`, for what is large.
        pub fn sha256_large(bytes: &[u8]) -> Vec<u8> {
            sha256(bytes)
        }
        /// `unseal`, for many; none for one there is none of, too.
        pub fn unseal_all(all: Vec<Option<Sealed>>) -> Vec<Option<Vec<u8>>> {
            all.into_iter().map(|one| one.and_then(|one| unseal(one.key, one.bound, one.sealed))).collect()
        }
    }
}

fn aes(key: &[u8]) -> Option<Aes256Gcm> {
    Aes256Gcm::new_from_slice(key).ok()
}

fn shut(cipher: &impl Aead, nonce: &[u8], bound: &[u8], clear: &[u8]) -> Vec<u8> {
    let nonce = nonce.try_into().expect("a nonce of 12 bytes");
    cipher.encrypt(nonce, Payload { msg: clear, aad: bound }).expect("no more than the cipher takes")
}

fn opened(cipher: &impl Aead, nonce: &[u8], bound: &[u8], sealed: &[u8]) -> Option<Vec<u8>> {
    cipher.decrypt(nonce.try_into().ok()?, Payload { msg: sealed, aad: bound }).ok()
}

/// HMAC-SHA512 of `parts`, one after another.
pub(super) fn hmac512(key: &[u8], parts: &[&[u8]]) -> [u8; 64] {
    let mut mac = Hmac::<Sha512>::new_from_slice(key).expect("a key of any length");
    parts.iter().for_each(|part| mac.update(part));
    mac.finalize().into_bytes().into()
}

#[cfg(test)]
pub(super) fn unhex(text: &str) -> Vec<u8> {
    crate::files::unhex(text).unwrap()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn hashes_are_the_standards() {
        assert_eq!(sha256(b"abc"), unhex("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"));
        assert_eq!(keccak256(b""), unhex("c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"));
        // RFC 4231, case 2, and RFC 5869, case 1.
        assert_eq!(hmac(b"Jefe", b"what do ya want for nothing?")[..8], unhex("5bdcc146bf60754e"));
        assert_eq!(
            hkdf(&[0x0b; 22], &unhex("000102030405060708090a0b0c"), &unhex("f0f1f2f3f4f5f6f7f8f9"), 42),
            unhex("3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")
        );
    }

    #[test]
    fn a_seal_opens_only_as_it_was_made() {
        let key = [7; 32];
        let mut sealed = seal(&key, b"with", b"words");
        assert_eq!(sealed.len(), 12 + 5 + 16);
        assert_ne!(sealed, seal(&key, b"with", b"words"));
        assert_eq!(unseal(&key, b"with", &sealed).as_deref(), Some(&b"words"[..]));
        assert_eq!(unseal(&key, b"", &sealed), None);
        assert_eq!(unseal(&[8; 32], b"with", &sealed), None);
        assert_eq!(unseal(&key[1..], b"with", &sealed), None);
        for short in [0, 11, 12, 27, 32] {
            assert_eq!(unseal(&key, b"with", &sealed[..short]), None);
        }
        for at in [0, 12, 32] {
            sealed[at] ^= 1;
            assert_eq!(unseal(&key, b"with", &sealed), None);
            sealed[at] ^= 1;
        }
    }

    #[test]
    fn many_are_opened_each_for_itself() {
        let (key, sealed) = ([7; 32], [seal(&[7; 32], b"a", b"one"), seal(&[7; 32], b"b", b"two")]);
        let one = |bound, sealed| Some(Sealed { key: &key, bound, sealed });
        let all = unseal_all(vec![one(b"a", &sealed[0]), None, one(b"a", &sealed[1]), one(b"b", &sealed[1])]);
        assert_eq!(all, [Some(b"one".to_vec()), None, None, Some(b"two".to_vec())]);
    }

    #[test]
    fn seals_are_the_standards() {
        // The GCM paper's cases 14 and 16, and RFC 8439's 2.8.2.
        assert_eq!(seal_at(&[0; 32], &[0; 12], b"", &[0; 16]), unhex("cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919"));
        let (key, nonce) = (unhex(&"feffe9928665731c6d6a8f9467308308".repeat(2)), unhex("cafebabefacedbaddecaf888"));
        let clear = unhex("d9313225f88406e5a55909c5aff5269a86a7a9531534f7da2e4c303d8a318a721c3c0c95956809532fcf0e2449a6b525b16aedf5aa0de657ba637b39");
        let bound = unhex("feedfacedeadbeeffeedfacedeadbeefabaddad2");
        let sealed = seal_at(&key, &nonce, &bound, &clear);
        assert_eq!(sealed[clear.len()..], unhex("76fc6ece0f4e1768cddf8853bb2d551b"));
        assert_eq!(unseal_at(&key, &nonce, &bound, &sealed), Some(clear));

        let key: Vec<u8> = (0x80..0xa0).collect();
        let (nonce, bound) = (unhex("070000004041424344454647"), unhex("50515253c0c1c2c3c4c5c6c7"));
        let clear = b"Ladies and Gentlemen of the class of '99: If I could offer you only one tip for the future, sunscreen would be it.";
        let sealed = chacha_seal(&key, &nonce, &bound, clear);
        assert_eq!(sealed[clear.len()..], unhex("1ae10b594f09e26a7e902ecbd0600691"));
        assert_eq!(chacha_unseal(&key, &nonce, &bound, &sealed).as_deref(), Some(&clear[..]));
        assert_eq!(chacha_unseal(&key, &nonce, b"", &sealed), None);
    }

    #[test]
    fn random_bytes_are_never_the_same() {
        assert_eq!(random_bytes(33).len(), 33);
        assert_ne!(random_bytes(16), random_bytes(16));
    }
}
