//! Words and passwords made into keys, slowly on purpose, so that nobody can try many.
use crate::calls;
use argon2::{Algorithm, Argon2, Params, Version};
use sha2::{Sha256, Sha512};

calls! {
    now {
        /// The seed of an account's recovery words, written with one space between them (BIP-39): 64 bytes.
        pub fn words_seed(words: &str, passphrase: &str) -> Vec<u8> {
            pbkdf2::pbkdf2_hmac_array::<Sha512, 64>(words.as_bytes(), format!("mnemonic{passphrase}").as_bytes(), 2048).to_vec()
        }
    }
    aside {
        /// PBKDF2 with HMAC-SHA256: a key of 32 bytes.
        pub fn pbkdf2(words: &[u8], salt: &[u8], rounds: u32) -> Vec<u8> {
            pbkdf2::pbkdf2_hmac_array::<Sha256, 32>(words, salt, rounds).to_vec()
        }
        /// Argon2id (RFC 9106): a key of 32 bytes, in `memory` KiB gone over `passes` times.
        pub fn argon2id(password: &[u8], salt: &[u8], memory: u32, passes: u32, lanes: u32) -> Vec<u8> {
            let params = Params::new(memory, passes, lanes, Some(32)).expect("what Argon2 takes");
            let mut key = vec![0; 32];
            Argon2::new(Algorithm::Argon2id, Version::V0x13, params).hash_password_into(password, salt, &mut key).expect("a salt of 8 bytes or more");
            key
        }
        /// scrypt (RFC 7914) in blocks of 8: a key of 32 bytes, at a cost of 2 to the `cost`.
        pub fn scrypt(password: &[u8], salt: &[u8], cost: u8) -> Vec<u8> {
            let params = scrypt::Params::new(cost, 8, 1).expect("what scrypt takes");
            let mut key = vec![0; 32];
            scrypt::scrypt(password, salt, &params, &mut key).expect("a key of 32 bytes");
            key
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::seals::unhex;

    #[test]
    fn they_are_the_standards() {
        // BIP-39's first vector, then RFC 7914's.
        let words = "abandon ".repeat(11) + "about";
        assert_eq!(words_seed(&words, "TREZOR")[..16], unhex("c55257c360c07c72029aebc1b53c05ed"));
        assert_eq!(pbkdf2(b"passwd", b"salt", 1), unhex("55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc"));
        assert_eq!(scrypt(b"pleaseletmein", b"SodiumChloride", 14), unhex("7023bdcb3afd7348461c06cd81fd38ebfda8fbba904f8e3ea9b543f6545da1f2"));
    }

    #[test]
    fn argon2_is_the_reference_implementations() {
        let kept: serde_json::Value = serde_json::from_str(include_str!("../../../../test/vectors/argon2id.json")).unwrap();
        for one in kept["vectors"].as_array().unwrap() {
            let text = |name: &str| one[name].as_str().unwrap();
            let number = |name: &str| one[name].as_u64().unwrap() as u32;
            assert_eq!(argon2id(text("password").as_bytes(), &unhex(text("salt")), number("m"), number("t"), number("p")), unhex(text("key")));
        }
    }
}
