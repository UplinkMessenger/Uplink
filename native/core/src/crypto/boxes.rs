//! A box: a circle's new key, sealed to the inbox of one member's device by a key made for that box alone. What the
//! circle does with them is lib/circles/circle_keys.dart; docs/security/forward-secrecy.md is the design.
use super::kem::{kem_unwrap, kem_wrap};
use super::p256::{compressed, new_secret, secret, shared};
use super::seals::{hkdf, seal, sha256, unseal};
use crate::files::hex;
use crate::{calls, wire};
use zeroize::Zeroizing;

const BOUND: &[u8] = b"ghost-net-v1";

wire! {
    /// Where a device takes boxes.
    pub struct Inbox<'a> {
        pub key: &'a [u8],
        /// Its ML-KEM key, for a post-quantum box.
        pub kem: Option<&'a [u8]>,
        /// What is in the box and who it is for, in words both ends have.
        pub about: &'a str,
    }

    /// What goes to an inbox.
    pub struct Boxed {
        /// The key made for this box.
        pub once: Vec<u8>,
        /// What tells the holder of the ML-KEM key of the second secret.
        pub sent: Option<Vec<u8>>,
        pub sealed: Vec<u8>,
    }
}

calls! {
    now {
        /// `key` for one inbox, from someone who has `circle` too. None where a key of the inbox's is none.
        pub fn box_for(circle: &[u8], key: &[u8], inbox: Inbox) -> Option<Boxed> {
            let own = new_secret();
            let first = shared(&own, inbox.key)?;
            let second = match inbox.kem {
                Some(kem) => Some(kem_wrap(kem)?),
                None => None,
            };
            let (sent, second) = second.map(|wrapped| (wrapped.sent, Zeroizing::new(wrapped.secret))).unzip();
            let under = under(circle, inbox.about, first.raw_secret_bytes(), second.as_ref().map(|second| &second[..]), sent.as_deref());
            Some(Boxed { once: compressed(&own), sent, sealed: seal(&under, BOUND, key) })
        }
        /// What is in a box, to the holder of the inbox's private key `own` and the seed of its ML-KEM key.
        pub fn unbox(circle: &[u8], about: &str, own: &[u8], seed: Option<&[u8]>, once: &[u8], sent: Option<&[u8]>, sealed: &[u8]) -> Option<Vec<u8>> {
            let first = shared(&secret(own)?, once)?;
            let second = match sent {
                Some(sent) => Some(Zeroizing::new(kem_unwrap(seed?, sent)?)),
                None => None,
            };
            unseal(&under(circle, about, first.raw_secret_bytes(), second.as_ref().map(|second| &second[..]), sent), BOUND, sealed)
        }
    }
    aside {
        /// `box_for`, for each of many.
        pub fn box_all(circle: &[u8], key: &[u8], inboxes: Vec<Inbox>) -> Vec<Option<Boxed>> {
            inboxes.into_iter().map(|inbox| box_for(circle, key, inbox)).collect()
        }
    }
}

/// The key a box is sealed under: of both secrets, where there are two, so that whoever breaks one still can't open it.
fn under(circle: &[u8], about: &str, first: &[u8], second: Option<&[u8]>, sent: Option<&[u8]>) -> Zeroizing<Vec<u8>> {
    let info = match sent {
        Some(sent) => format!("ghost-circle box pq1|{about}|{}", hex(&sha256(sent))),
        None => format!("ghost-circle box v1|{about}"),
    };
    let secrets = Zeroizing::new([first, second.unwrap_or_default()].concat());
    Zeroizing::new(hkdf(&secrets, circle, info.as_bytes(), 32))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::kem::kem_public;
    use crate::crypto::p256::public_key;

    #[test]
    fn a_box_opens_for_the_inbox_it_is_for_and_no_other() {
        let (circle, key, own, seed) = ([1; 32], [2; 32], [3; 32], [4; 64]);
        let (public, kem) = (public_key(&own).unwrap(), kem_public(&seed));
        for kem in [None, Some(&kem[..])] {
            let Boxed { once, sent, mut sealed } = box_for(&circle, &key, Inbox { key: &public, kem, about: "the third key" }).unwrap();
            assert_eq!(sent.is_some(), kem.is_some());
            let sent = sent.as_deref();
            assert_eq!(unbox(&circle, "the third key", &own, Some(&seed), &once, sent, &sealed).as_deref(), Some(&key[..]));
            assert_eq!(unbox(&circle, "the fourth key", &own, Some(&seed), &once, sent, &sealed), None);
            assert_eq!(unbox(&[9; 32], "the third key", &own, Some(&seed), &once, sent, &sealed), None);
            assert_eq!(unbox(&circle, "the third key", &[5; 32], Some(&seed), &once, sent, &sealed), None);
            assert_eq!(unbox(&circle, "the third key", &own, Some(&[5; 64]), &once, sent, &sealed).is_none(), kem.is_some());
            assert_eq!(unbox(&circle, "the third key", &own, None, &once, sent, &sealed).is_none(), kem.is_some());
            sealed[20] ^= 1;
            assert_eq!(unbox(&circle, "the third key", &own, Some(&seed), &once, sent, &sealed), None);
        }
    }

    #[test]
    fn an_inbox_with_no_key_gets_no_box() {
        let inbox = |key, kem| Inbox { key, kem, about: "" };
        let public = public_key(&[3; 32]).unwrap();
        let boxes = box_all(&[1; 32], &[2; 32], vec![inbox(&[9; 33], None), inbox(&public, None), inbox(&public, Some(&[0; 9]))]);
        assert_eq!(boxes.iter().map(Option::is_some).collect::<Vec<_>>(), [false, true, false]);
    }
}
