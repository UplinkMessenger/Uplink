//! A forward-secret packet: sealed to keys its readers will soon have deleted, by one that was never kept, so that
//! whoever has it and later learns everybody's lasting keys still can't open it. How the short-lived keys are made,
//! offered and deleted is packages/crypto/lib/forward_secrecy.dart; docs/security/forward-secrecy.md is the design.
//!
//! ```text
//! [n: for how many devices][33: the key made for this packet]
//! n times [16: the device][4: which of its keys][60: the content key, sealed]
//! [what was said, sealed with the content key and bound to all before it]
//! ```
//!
//! A post-quantum one begins with 0 and its scheme, before the n, and each entry has the ciphertext for the device's
//! ML-KEM key (1,088) before its content key. Either way each content key is sealed under HKDF of what the packet's key
//! and the device's agree on, and in the second also of the ML-KEM secret, salted with the key the two people share:
//! that is what says who it is from. Scheme 2 says in the HKDF's info which two keys of the device's it was made for.
use super::p256::{compressed, new_secret, secret, shared};
use super::seals::{hkdf, seal, sha256, unseal};
use super::{kem, random};
use crate::{calls, wire};
use zeroize::Zeroizing;

const KEY: usize = 33;
const KEM: usize = 1088;
const SEALED: usize = 12 + 32 + 16;

wire! {
    /// A device a packet is for, and the short-lived keys it offered.
    pub struct Reader<'a> {
        /// Its name, 16 bytes.
        pub device: &'a [u8],
        /// The name of its keys, 4 bytes.
        pub prekey: &'a [u8],
        pub key: &'a [u8],
        /// Its ML-KEM key, for a post-quantum packet.
        pub kem: Option<&'a [u8]>,
    }

    /// What can be seen of a packet without opening it.
    pub struct Outside<'a> {
        /// The key made for it, which no other packet has.
        pub once: &'a [u8],
        pub post_quantum: bool,
        pub entries: Vec<Entry<'a>>,
    }

    /// One of the devices a packet is for, and which of its keys opens it.
    pub struct Entry<'a> {
        pub device: &'a [u8],
        pub prekey: &'a [u8],
    }
}

calls! {
    now {
        /// `clear` from one name to another (16 bytes each), who share the key `pair`, for each of `readers`. It is
        /// post-quantum where all of them have an ML-KEM key here, `bound` in the way older builds can't read. None
        /// where a key is none.
        pub fn packet_seal(from: &[u8], to: &[u8], pair: &[u8], clear: &[u8], readers: Vec<Reader>, bound: bool) -> Option<Vec<u8>> {
            let ends = Ends { from, to, pair };
            let own = new_secret();
            let content = Zeroizing::new(random::<32>());
            let scheme = match readers.iter().all(|reader| reader.kem.is_some()) {
                false => Scheme::Plain,
                true if bound => Scheme::Bound,
                true => Scheme::PostQuantum,
            };
            let mut packet = scheme.mark().to_vec();
            packet.push(u8::try_from(readers.len()).ok().filter(|&count| count > 0)?);
            packet.extend(compressed(&own));
            let once = &packet[packet.len() - KEY..].to_vec();
            for Reader { device, prekey, key, kem } in readers {
                let mut secret = Zeroizing::new(shared(&own, key)?.raw_secret_bytes().to_vec());
                let mut sent = vec![];
                if let Some(kem) = kem.filter(|_| scheme != Scheme::Plain) {
                    let wrapped = kem::kem_wrap(kem)?;
                    secret.extend(Zeroizing::new(wrapped.secret).iter());
                    sent = wrapped.sent;
                }
                let content_key = ends.key(scheme, &secret, &[device, prekey, once], &sent, || [key.to_vec(), kem.unwrap_or_default().to_vec()]);
                packet.extend([device, prekey, &sent, &seal(&content_key, scheme.key_words(), &content[..])].concat());
            }
            let body = seal(&content[..], &ends.words(scheme, &packet), clear);
            packet.extend(body);
            Some(packet)
        }
        /// What was said in a packet, to the holder of the private key `own` and the seed of an ML-KEM key, which are
        /// those its entry for `device` names. None where anything does not fit.
        pub fn packet_open(from: &[u8], to: &[u8], pair: &[u8], packet: &[u8], device: &[u8], own: &[u8], seed: Option<&[u8]>) -> Option<Vec<u8>> {
            let ends = Ends { from, to, pair };
            let packet = Packet::of(packet)?;
            let (scheme, once) = (packet.scheme, packet.once);
            let (entry, rest) = packet.entries().find(|(entry, _)| entry.device == device)?;
            let own = secret(own)?;
            let mut secret = Zeroizing::new(shared(&own, once)?.raw_secret_bytes().to_vec());
            let (sent, sealed) = rest.split_at(rest.len() - SEALED);
            if scheme != Scheme::Plain {
                secret.extend(Zeroizing::new(kem::kem_unwrap(seed?, sent)?).iter());
            }
            let keys = || [compressed(&own), seed.map(kem::kem_public).unwrap_or_default()];
            let content_key = ends.key(scheme, &secret, &[device, entry.prekey, once], sent, keys);
            let content = Zeroizing::new(unseal(&content_key, scheme.key_words(), sealed)?);
            unseal(&content, &ends.words(scheme, packet.head), packet.body)
        }
        /// A packet's outside; none for what is no packet, or of a scheme from after this build.
        pub fn packet_outside(packet: &[u8]) -> Option<Outside<'_>> {
            let packet = Packet::of(packet)?;
            let entries = packet.entries().map(|(entry, _)| entry).collect();
            Some(Outside { once: packet.once, post_quantum: packet.scheme != Scheme::Plain, entries })
        }
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Scheme {
    Plain,
    PostQuantum,
    Bound,
}

impl Scheme {
    fn mark(self) -> &'static [u8] {
        match self {
            Self::Plain => &[],
            Self::PostQuantum => &[0, 1],
            Self::Bound => &[0, 2],
        }
    }

    /// What the key of a content key is for.
    fn info(self) -> &'static [u8] {
        match self {
            Self::Plain => b"ghost fs v1 wrap",
            Self::PostQuantum => b"ghost fs pq1 wrap",
            Self::Bound => b"ghost fs pq2 wrap",
        }
    }

    fn key_words(self) -> &'static [u8] {
        if self == Self::Plain { b"ghost fs v1 key" } else { b"ghost fs pq1 key" }
    }

    fn body_words(self) -> &'static [u8] {
        if self == Self::Plain { b"ghost fs v1" } else { b"ghost fs pq1" }
    }
}

/// Who a packet is from and to, and the key the two of them share.
struct Ends<'a> {
    from: &'a [u8],
    to: &'a [u8],
    pair: &'a [u8],
}

impl Ends<'_> {
    /// The key one device's content key is sealed under. `keys` are the two of the device's.
    fn key(&self, scheme: Scheme, secret: &[u8], entry: &[&[u8]], sent: &[u8], keys: impl FnOnce() -> [Vec<u8>; 2]) -> Zeroizing<Vec<u8>> {
        let mut info = [&[scheme.info(), self.from, self.to], entry].concat().concat();
        if scheme != Scheme::Plain {
            info.extend(sha256(sent));
        }
        if scheme == Scheme::Bound {
            info.extend(keys().iter().flat_map(|key| sha256(key)));
        }
        Zeroizing::new(hkdf(secret, self.pair, &info, 32))
    }

    /// What was said is bound to all that comes before it.
    fn words(&self, scheme: Scheme, head: &[u8]) -> Vec<u8> {
        [scheme.body_words(), self.from, self.to, head].concat()
    }
}

struct Packet<'a> {
    scheme: Scheme,
    once: &'a [u8],
    /// All before what was said.
    head: &'a [u8],
    entries: &'a [u8],
    body: &'a [u8],
}

impl<'a> Packet<'a> {
    fn of(packet: &'a [u8]) -> Option<Self> {
        let scheme = match packet {
            [0, 1, ..] => Scheme::PostQuantum,
            [0, 2, ..] => Scheme::Bound,
            [0, ..] => return None,
            _ => Scheme::Plain,
        };
        let count = scheme.mark().len();
        let entries = count + 1 + KEY;
        let head = entries + *packet.get(count).filter(|&&count| count > 0)? as usize * Self::entry(scheme);
        (packet.len() >= head + 12 + 16).then(|| Self {
            scheme,
            once: &packet[count + 1..entries],
            head: &packet[..head],
            entries: &packet[entries..head],
            body: &packet[head..],
        })
    }

    fn entry(scheme: Scheme) -> usize {
        16 + 4 + if scheme == Scheme::Plain { 0 } else { KEM } + SEALED
    }

    /// Each device, and what is there for it.
    fn entries(&self) -> impl Iterator<Item = (Entry<'a>, &'a [u8])> + use<'a> {
        self.entries.chunks_exact(Self::entry(self.scheme)).map(|entry| {
            let (device, rest) = entry.split_at(16);
            let (prekey, rest) = rest.split_at(4);
            (Entry { device, prekey }, rest)
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::crypto::kem::kem_public;
    use crate::crypto::p256::public_key;
    use crate::crypto::seals::unhex;

    const FROM: [u8; 16] = [1; 16];
    const TO: [u8; 16] = [2; 16];
    const PAIR: [u8; 32] = [3; 32];

    /// The nth device: its name, its private key and the seed of its ML-KEM key.
    fn device(n: u8) -> ([u8; 16], [u8; 32], [u8; 64]) {
        ([n; 16], [n; 32], [n; 64])
    }

    fn sealed(devices: u8, kem: bool, bound: bool) -> Vec<u8> {
        let keys: Vec<_> = (1..=devices)
            .map(|n| {
                let (name, own, seed) = device(n);
                (name, public_key(&own).unwrap(), kem_public(&seed))
            })
            .collect();
        let readers = keys.iter().map(|(device, key, seed)| Reader { device, prekey: &device[..4], key, kem: kem.then_some(seed) }).collect();
        packet_seal(&FROM, &TO, &PAIR, b"see you at 7", readers, bound).unwrap()
    }

    fn opened(packet: &[u8], n: u8) -> Option<Vec<u8>> {
        let (name, own, seed) = device(n);
        packet_open(&FROM, &TO, &PAIR, packet, &name, &own, Some(&seed))
    }

    #[test]
    fn every_device_it_is_for_opens_it_and_no_other() {
        for (kem, bound, mark) in [(false, false, &[2][..]), (false, true, &[2]), (true, false, &[0, 1, 2]), (true, true, &[0, 2, 2])] {
            let packet = sealed(2, kem, bound);
            assert!(packet.starts_with(mark));
            for n in [1, 2] {
                assert_eq!(opened(&packet, n).as_deref(), Some(&b"see you at 7"[..]));
            }
            assert_eq!(opened(&packet, 3), None);
            let outside = packet_outside(&packet).unwrap();
            assert_eq!((outside.post_quantum, outside.entries.len(), outside.entries[1].device), (kem, 2, &[2; 16][..]));
            assert_ne!(outside.once, packet_outside(&sealed(2, kem, bound)).unwrap().once);

            let (name, own, seed) = device(1);
            assert_eq!(packet_open(&TO, &FROM, &PAIR, &packet, &name, &own, Some(&seed)), None);
            assert_eq!(packet_open(&FROM, &TO, &[4; 32], &packet, &name, &own, Some(&seed)), None);
            assert_eq!(packet_open(&FROM, &TO, &PAIR, &packet, &name, &own, None).is_none(), kem);
        }
    }

    #[test]
    fn a_changed_byte_or_a_missing_one_opens_nothing() {
        for (kem, bound) in [(false, false), (true, false), (true, true)] {
            let mut packet = sealed(2, kem, bound);
            let entry = Packet::entry(if kem { Scheme::PostQuantum } else { Scheme::Plain });
            // One byte of each part, the other device's among them: it is all bound to what was said.
            let first = if kem { 36 } else { 34 };
            for at in [0, 1, first - 1, first, first + 17, first + 30, first + entry - 1, first + entry + 40, first + 2 * entry + 3, packet.len() - 1]
            {
                packet[at] ^= 1;
                assert_eq!(opened(&packet, 1), None, "byte {at}");
                packet[at] ^= 1;
            }
            for length in 0..packet.len() {
                assert_eq!(opened(&packet[..length], 1), None);
            }
        }
        assert!(packet_outside(&[0, 3, 1]).is_none() && packet_outside(&[]).is_none() && packet_outside(&[0; 200]).is_none());
    }

    #[test]
    fn a_key_that_is_none_is_sealed_to_by_nobody() {
        let key = public_key(&[1; 32]).unwrap();
        let reader = |key, kem| vec![Reader { device: &[1; 16], prekey: &[1; 4], key, kem }];
        assert_eq!(packet_seal(&FROM, &TO, &PAIR, b"", reader(&[2; 32], None), false), None);
        assert_eq!(packet_seal(&FROM, &TO, &PAIR, b"", reader(&key, Some(&[0xff; 1184])), false), None);
        assert_eq!(packet_seal(&FROM, &TO, &PAIR, b"", vec![], false), None);
    }

    /// What 0.16.6 sealed, when this was Dart.
    #[test]
    fn it_opens_what_was_sealed_before() {
        let kept: serde_json::Value = serde_json::from_str(include_str!("../../../../test/vectors/seals_v1.json")).unwrap();
        let own = |name: &str| sha256(format!("sealed forms: {name}").as_bytes());
        let (from, to) = (public_key(&own("me")).unwrap(), public_key(&own("them")).unwrap());
        let salt = if from < to { [&from[..], &to] } else { [&to[..], &from] }.concat();
        let pair = hkdf(&crate::crypto::p256::agree(&own("me"), &to).unwrap(), &salt, b"ghost-messaging e2e v1", 32);
        let packets = kept["packets"].as_object().unwrap();
        assert_eq!(packets.len(), 4);
        for (device, prekeys) in kept["prekeys"].as_object().unwrap() {
            let prekeys: serde_json::Value = serde_json::from_str(prekeys.as_str().unwrap()).unwrap();
            let part = |name: &str| unhex(prekeys[0][name].as_str().unwrap());
            for (name, packet) in packets {
                let packet = unhex(packet.as_str().unwrap());
                let opened = packet_open(&sha256(&from)[..16], &sha256(&to)[..16], &pair, &packet, &unhex(device), &part("s"), Some(&part("q")));
                let ours = packet_outside(&packet).unwrap().entries.iter().any(|entry| entry.device == unhex(device));
                assert_eq!(opened.is_some_and(|clear| clear.starts_with(b"Tea at four?")), ours, "{name}");
            }
        }
    }
}
