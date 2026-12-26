//! secp256k1, Ethereum's curve: the key an account's words come to, and what a wallet signs. A public key here is the
//! whole point, 65 bytes; a signature is r, s and 27 or 28, 65 bytes, over 32 that are already a hash.
use super::seals::hmac512;
use crate::calls;
use k256::ecdsa::{RecoveryId, Signature, SigningKey, VerifyingKey};
use k256::elliptic_curve::PrimeField;
use k256::elliptic_curve::sec1::ToSec1Point;
use k256::{FieldBytes, Scalar, SecretKey};

/// From here on a step of a path is hardened: made from the private key, so no public one leads to it.
const HARD: u32 = 1 << 31;

calls! {
    now {
        /// The private key at the end of `path` from a seed (BIP-32). None where a step comes to no key, as one in
        /// 2^127 does.
        pub fn chain_key(seed: &[u8], path: Vec<u32>) -> Option<Vec<u8>> {
            let (mut key, mut code) = halves(hmac512(b"Bitcoin seed", &[seed]));
            for step in path {
                let own = SecretKey::from_bytes(&key).ok()?;
                let from = if step >= HARD { [&[0][..], &key].concat() } else { own.public_key().to_sec1_point(true).as_bytes().to_vec() };
                let (tweak, next) = halves(hmac512(&code, &[&from, &step.to_be_bytes()]));
                key = (Option::<Scalar>::from(Scalar::from_repr(tweak))? + *own.to_nonzero_scalar()).to_repr();
                code = next;
            }
            Some(SecretKey::from_bytes(&key).ok()?.to_bytes().to_vec())
        }
        /// The public key of a private one.
        pub fn chain_public(own: &[u8]) -> Option<Vec<u8>> {
            Some(whole(secret(own)?.verifying_key()))
        }
        /// A signature over `hash`, the same each time, with the lower s of the two there are, as chains ask.
        pub fn chain_sign(own: &[u8], hash: &[u8]) -> Option<Vec<u8>> {
            let hash: &[u8; 32] = hash.try_into().ok()?;
            let (signature, way) = secret(own)?.sign_prehash_recoverable(hash);
            Some([&signature.to_bytes()[..], &[27 + way.to_byte()]].concat())
        }
        /// Whose signature over `hash` it is: their public key. The last byte may be 0 or 1 too.
        pub fn chain_signer(hash: &[u8], signature: &[u8]) -> Option<Vec<u8>> {
            let (&way, both) = signature.split_last()?;
            let way = RecoveryId::from_byte(if way >= 27 { way - 27 } else { way }).filter(|way| !way.is_x_reduced())?;
            let signature = Signature::from_slice(both).ok()?;
            // Either s is somebody's signature. The library takes the lower one, which is the other way round.
            let low = signature.normalize_s();
            let way = if low == signature { way } else { RecoveryId::new(!way.is_y_odd(), false) };
            Some(whole(&VerifyingKey::recover_from_prehash(hash, &low, way).ok()?))
        }
    }
}

fn secret(own: &[u8]) -> Option<SigningKey> {
    SigningKey::from_bytes(own.try_into().ok()?).ok()
}

fn halves(both: [u8; 64]) -> (FieldBytes, [u8; 32]) {
    let (key, code) = both.split_at(32);
    (FieldBytes::try_from(key).expect("32 bytes"), code.try_into().expect("32 bytes"))
}

fn whole(key: &VerifyingKey) -> Vec<u8> {
    key.to_sec1_point(false).as_bytes().to_vec()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::seals::{keccak256, unhex};

    #[test]
    fn the_words_everyone_knows_come_to_the_address_everyone_knows() {
        let seed = crate::crypto::stretch::words_seed("test test test test test test test test test test test junk", "");
        let key = chain_key(&seed, vec![HARD + 44, HARD + 60, HARD, 0, 0]).unwrap();
        assert_eq!(key, unhex("ac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"));
        let public = chain_public(&key).unwrap();
        assert_eq!(keccak256(&public[1..])[12..], unhex("f39fd6e51aad88f6f4ce6ab8827279cfffb92266"));

        let hash = keccak256(b"words");
        let mut said = chain_sign(&key, &hash).unwrap();
        assert_eq!(chain_signer(&hash, &said).unwrap(), public);
        assert_ne!(chain_signer(&keccak256(b"others"), &said), Some(public.clone()));
        // The same signature with its other s, and its last byte as some write it.
        let s = Scalar::from_repr(FieldBytes::try_from(&said[32..64]).unwrap()).unwrap();
        said[32..64].copy_from_slice(&(-s).to_repr());
        said[64] = 28 - said[64];
        assert_eq!(chain_signer(&hash, &said).unwrap(), public);
        said[64] = 2;
        assert_eq!(chain_signer(&hash, &said), None);
        assert_eq!((chain_signer(&hash, &[]), chain_public(&[0; 32]), chain_sign(&key, &hash[1..])), (None, None, None));
    }
}
