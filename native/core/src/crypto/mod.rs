//! Every key, signature, hash and seal the app uses. Plain functions: bytes in, bytes out, and nothing kept. Random
//! bytes are the system's.
mod boxes;
mod chain;
#[allow(unsafe_code)]
mod kem;
mod p256;
mod packets;
mod seals;
mod stretch;

pub use boxes::CALLS as BOXES;
pub use chain::CALLS as CHAIN;
pub use kem::CALLS as KEM;
pub use p256::CALLS as P256;
pub use packets::CALLS as PACKETS;
pub use seals::CALLS as SEALS;
pub use stretch::CALLS as STRETCH;

/// Random bytes that were never anyone else's.
fn random<const N: usize>() -> [u8; N] {
    let mut bytes = [0; N];
    crate::door::random(&mut bytes);
    bytes
}
