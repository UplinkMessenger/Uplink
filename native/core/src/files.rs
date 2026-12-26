//! Files: their checksums, and those of a Files space sealed and opened. A file is sealed in chunks, each with
//! AES-256-GCM, so that it can go up and come down a piece at a time and be read from the middle. A chunk's nonce is the
//! file's own eight bytes and its number; it is bound to the file, its number and whether it is the last, so none can be
//! moved or left out.
use crate::calls::Refusal;
use crate::{calls, wire};
use aes_gcm::aead::AeadInOut;
use aes_gcm::{Aes256Gcm, KeyInit};
use flate2::Compression;
use flate2::read::GzDecoder;
use flate2::write::GzEncoder;
use sha2::digest::common::hazmat::{SerializableState, SerializedState};
use sha2::{Digest, Sha256};
use std::fs::File;
use std::io::{ErrorKind, Read, Seek, SeekFrom, Write};
use std::ops::Range;

const TAG: usize = 16;

wire! {
    /// A file that is sealed, as what tells of it in the space says.
    pub struct SealedFile<'a> {
        pub key: &'a [u8],
        /// What each chunk's nonce begins with: eight bytes.
        pub prefix: &'a [u8],
        /// Its id, in hex.
        pub id: &'a str,
        /// How many bytes it has, unsealed.
        pub size: i64,
        /// And each chunk of it but the last.
        pub chunk: u32,
    }
    /// Some chunks as they are sent, and the SHA-256 of them all, in hex.
    pub struct SealedPiece {
        pub bytes: Vec<u8>,
        pub sha: String,
    }
    /// A file's checksum, or as far as it has got.
    pub struct Checksum {
        /// The SHA-256 in hex, once the file has been read to its end.
        pub sha: Option<String>,
        /// How many bytes have been read.
        pub read: i64,
        /// What to go on from.
        pub state: Vec<u8>,
    }
}

calls! {
    now {
        /// Goes on from `after` with `bytes`, of a file that comes a piece at a time; its last piece ends it.
        pub fn checksum_of(after: Option<Checksum>, bytes: &[u8], last: bool) -> Checksum {
            let (mut sum, read) = begun(after);
            sum.update(bytes);
            so_far(sum, read + bytes.len() as i64, last)
        }
        /// Bytes made smaller, as gzip has them.
        pub fn gzip(bytes: &[u8]) -> Vec<u8> {
            let mut packed = GzEncoder::new(Vec::new(), Compression::default());
            packed.write_all(bytes).and_then(|()| packed.finish()).expect("room in memory")
        }
        /// What `gzip` packed; none for what is not that, whole.
        pub fn gunzip(packed: &[u8]) -> Option<Vec<u8>> {
            let mut bytes = Vec::new();
            GzDecoder::new(packed).read_to_end(&mut bytes).ok()?;
            Some(bytes)
        }
    }
    aside {
        /// Seals `count` chunks of the file at `path`, from `first` on, or as many as there are. None where it has
        /// become shorter than it was said to be.
        pub fn seal_piece(file: SealedFile, path: &str, first: u32, count: u32) -> Result<Option<SealedPiece>, Refusal> {
            let whole = i64::from(file.chunk);
            let from = i64::from(first) * whole;
            let len = (file.size - from).clamp(0, i64::from(count) * whole) as usize;
            let chunks = file.chunks(first, len, 0).expect("chunks the file has");
            let mut plain = vec![0; len];
            let mut open = File::open(path)?;
            open.seek(SeekFrom::Start(from as u64))?;
            match open.read_exact(&mut plain) {
                Err(error) if error.kind() == ErrorKind::UnexpectedEof => return Ok(None),
                read => read?,
            }
            let bytes = file.sealed(&chunks, &plain);
            Ok(Some(SealedPiece { sha: hex(&Sha256::digest(&bytes)), bytes }))
        }

        /// Seals the chunks in `plain`, which begins with the `first` and ends where one does.
        pub fn seal_chunks(file: SealedFile, first: u32, plain: &[u8]) -> Vec<u8> {
            file.sealed(&file.chunks(first, plain.len(), 0).expect("whole chunks the file has"), plain)
        }

        /// Opens the sealed chunks in `sealed`, which begins with the `first`. None where one was changed, moved, cut
        /// short or sealed with another key.
        pub fn open_chunks(file: SealedFile, first: u32, sealed: &[u8]) -> Option<Vec<u8>> {
            file.opened(first, sealed)
        }

        /// Reads at most `most` bytes more of the file at `path` into its checksum, from where `after` left off (none
        /// at its start). A large file is asked for in parts, so that it can be told how far it is and never keeps a
        /// thread from the rest for long.
        pub fn checksum(path: &str, after: Option<Checksum>, most: i64) -> Result<Checksum, Refusal> {
            let (mut sum, mut read) = begun(after);
            let mut file = File::open(path)?;
            file.seek(SeekFrom::Start(read as u64))?;
            let end = read.saturating_add(most);
            let mut some = vec![0; 1 << 20];
            while read < end {
                let room = some.len().min((end - read) as usize);
                let n = file.read(&mut some[..room])?;
                if n == 0 {
                    return Ok(so_far(sum, read, true));
                }
                sum.update(&some[..n]);
                read += n as i64;
            }
            Ok(so_far(sum, read, false))
        }
    }
}

/// Chunks of a file, in the bytes of a piece: the number of each, whether it is the file's last, and where it is.
type Chunks = Vec<(u32, bool, Range<usize>)>;

impl SealedFile<'_> {
    /// The chunks that `len` bytes hold, from `first` on, each `more` bytes longer than it is plain. One at least, since
    /// an empty file is one empty chunk. None where the bytes end within one, or the file ends before them.
    fn chunks(&self, first: u32, len: usize, more: usize) -> Option<Chunks> {
        let (size, chunk) = (u64::try_from(self.size).ok()?, u64::from(self.chunk));
        let last = u32::try_from(size.saturating_sub(1).checked_div(chunk)?).ok()?;
        let mut chunks = Chunks::new();
        for number in first..=last {
            let from = chunks.last().map_or(0, |(_, _, at)| at.end);
            let plain = if number == last { size - u64::from(last) * chunk } else { chunk };
            let to = from + plain as usize + more;
            if to > len {
                return None;
            }
            chunks.push((number, number == last, from..to));
            if to == len {
                return Some(chunks);
            }
        }
        None
    }

    fn sealed(&self, chunks: &Chunks, plain: &[u8]) -> Vec<u8> {
        let (cipher, mut bound) = (Aes256Gcm::new_from_slice(self.key).expect("a key"), self.bound().expect("an id in hex"));
        let mut out = Vec::with_capacity(plain.len() + chunks.len() * TAG);
        for (number, last, at) in chunks {
            let nonce = self.bind(&mut bound, *number, *last).expect("eight bytes to begin a nonce");
            let from = out.len();
            out.extend(&plain[at.clone()]);
            let tag = cipher.encrypt_inout_detached(&nonce.into(), &bound, (&mut out[from..]).into());
            out.extend(tag.expect("a chunk far under the most AES-GCM seals"));
        }
        out
    }

    fn opened(&self, first: u32, sealed: &[u8]) -> Option<Vec<u8>> {
        if sealed.is_empty() {
            return Some(Vec::new());
        }
        let (cipher, mut bound) = (Aes256Gcm::new_from_slice(self.key).ok()?, self.bound()?);
        let mut out = Vec::with_capacity(sealed.len());
        for (number, last, at) in self.chunks(first, sealed.len(), TAG)? {
            let nonce = self.bind(&mut bound, number, last)?;
            let (from, (body, tag)) = (out.len(), sealed[at].split_last_chunk::<TAG>()?);
            out.extend(body);
            cipher.decrypt_inout_detached(&nonce.into(), &bound, (&mut out[from..]).into(), tag.into()).ok()?;
        }
        Some(out)
    }

    /// What every chunk is bound to, with five bytes at the end for what is each one's own.
    fn bound(&self) -> Option<Vec<u8>> {
        let mut bound = b"ghost-file v1".to_vec();
        bound.extend(unhex(self.id)?);
        bound.extend([0; 5]);
        Some(bound)
    }

    /// Puts a chunk's own bytes at the end of `bound`, and gives its nonce.
    fn bind(&self, bound: &mut [u8], number: u32, last: bool) -> Option<[u8; 12]> {
        let number = number.to_be_bytes();
        let own = bound.last_chunk_mut::<5>()?;
        own[..4].copy_from_slice(&number);
        own[4] = last.into();
        [self.prefix, &number].concat().try_into().ok()
    }
}

/// Where `after` left off, or a new one's start.
fn begun(after: Option<Checksum>) -> (Sha256, i64) {
    let Some(after) = after else { return (Sha256::new(), 0) };
    let state = <&SerializedState<Sha256>>::try_from(after.state.as_slice()).ok();
    (state.and_then(|state| Sha256::deserialize(state).ok()).expect("a state given here before"), after.read)
}

fn so_far(sum: Sha256, read: i64, ended: bool) -> Checksum {
    if ended {
        Checksum { sha: Some(hex(&sum.finalize())), read, state: Vec::new() }
    } else {
        Checksum { sha: None, read, state: sum.serialize().to_vec() }
    }
}

pub(crate) fn hex(bytes: &[u8]) -> String {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    bytes.iter().flat_map(|b| [b >> 4, b & 15]).map(|n| DIGITS[n as usize] as char).collect()
}

pub(crate) fn unhex(text: &str) -> Option<Vec<u8>> {
    let digit = |c: u8| (c as char).to_digit(16).map(|n| n as u8);
    let (pairs, rest) = text.as_bytes().as_chunks::<2>();
    rest.is_empty().then_some(())?;
    pairs.iter().map(|&[high, low]| Some(digit(high)? << 4 | digit(low)?)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sum(bytes: &[u8]) -> String {
        hex(&Sha256::digest(bytes))
    }

    fn here(name: &str) -> std::path::PathBuf {
        std::env::temp_dir().join(format!("uplink-core-{name}-{}", std::process::id()))
    }

    #[test]
    fn a_file_in_parts_has_the_checksum_of_the_whole() {
        let bytes: Vec<u8> = (0..300_000u32).map(|i| ((i * 7) >> 3) as u8).collect();
        let path = here("checksum");
        std::fs::write(&path, &bytes).unwrap();
        let name = path.to_str().unwrap();
        for most in [i64::MAX, 100_001, 300_000, 64] {
            let mut part = checksum(name, None, most).unwrap();
            let mut last = 0;
            while part.sha.is_none() {
                assert!(part.read > last);
                last = part.read;
                part = checksum(name, Some(part), most.max(50_000)).unwrap();
            }
            assert_eq!((part.sha.unwrap(), part.read), (sum(&bytes), 300_000));
        }
        let some = checksum_of(None, &bytes[..70], false);
        assert_eq!(checksum_of(Some(some), &bytes[70..], true).sha.unwrap(), sum(&bytes));
        std::fs::remove_file(&path).unwrap();
        assert!(checksum(name, None, 1).is_err());
        assert_eq!(sum(b"abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    }

    #[test]
    fn what_was_packed_comes_back_whole_or_not_at_all() {
        for bytes in [&b""[..], b"the same, the same, the same, the same"] {
            assert_eq!(gunzip(&gzip(bytes)).as_deref(), Some(bytes));
        }
        let packed = gzip(&[7; 5000]);
        assert!(packed.len() < 100);
        assert_eq!([gunzip(&packed[..packed.len() - 1]), gunzip(&packed[1..]), gunzip(b"plain")], [None, None, None]);
    }

    const FILE: SealedFile = SealedFile { key: &[7; 32], prefix: &[1, 2, 3, 4, 5, 6, 7, 8], id: "00ff10", size: 2500, chunk: 1000 };

    #[test]
    fn sealed_as_the_files_already_out_there() {
        // From FileSeal.sealRun, which every version so far has used.
        let sealed = SealedFile { size: 5, ..FILE }.sealed(&vec![(0, true, 0..5)], b"plain");
        assert_eq!(hex(&sealed), "8d9df7b39f9f6f2e8dc75eb648c4b958e2872ad7ba");
    }

    #[test]
    fn a_file_goes_up_in_pieces_and_opens_from_any_of_them() {
        let plain: Vec<u8> = (0..2500u32).map(|i| (i * 7) as u8).collect();
        let path = here("sealed");
        std::fs::write(&path, &plain).unwrap();
        let name = path.to_str().unwrap();
        let piece = |first, count| seal_piece(FILE, name, first, count).unwrap().unwrap();
        let all = piece(0, 9);
        assert_eq!((all.bytes.len(), &all.sha), (2500 + 3 * TAG, &sum(&all.bytes)));
        assert_eq!([piece(0, 1).bytes, piece(1, 2).bytes].concat(), all.bytes);
        assert_eq!([seal_chunks(FILE, 0, &plain[..1000]), seal_chunks(FILE, 1, &plain[1000..])].concat(), all.bytes);
        assert_eq!(open_chunks(FILE, 0, &all.bytes).unwrap(), plain);
        assert_eq!(open_chunks(FILE, 2, &all.bytes[2 * 1016..]).unwrap(), plain[2000..]);
        assert_eq!(open_chunks(FILE, 0, &all.bytes[..1016]).unwrap(), plain[..1000]);
        assert_eq!(open_chunks(FILE, 0, b"").unwrap(), b"");
        for (file, first, sealed) in [
            (FILE, 1, &all.bytes[..]),
            (FILE, 0, &all.bytes[..1017]),
            (FILE, 0, &all.bytes[1016..]),
            (FILE, 3, &all.bytes[..1016]),
            (SealedFile { id: "00ff11", ..FILE }, 0, &all.bytes),
            (SealedFile { id: "00f", ..FILE }, 0, &all.bytes),
            (SealedFile { size: 3500, ..FILE }, 2, &all.bytes[2 * 1016..]),
            (SealedFile { size: -1, ..FILE }, 0, &all.bytes),
            (SealedFile { chunk: 0, ..FILE }, 0, &all.bytes),
            (SealedFile { key: &[1; 32], ..FILE }, 0, &all.bytes),
            (SealedFile { key: &[7; 31], ..FILE }, 0, &all.bytes),
            (SealedFile { prefix: &[1], ..FILE }, 0, &all.bytes),
        ] {
            assert_eq!(open_chunks(file.clone(), first, sealed), None, "{file:?} from {first}");
        }
        let mut changed = all.bytes;
        changed[1500] ^= 1;
        assert_eq!(open_chunks(FILE, 0, &changed), None);
        // It was longer when it was added.
        assert_eq!(seal_piece(SealedFile { size: 2501, ..FILE }, name, 2, 1).unwrap(), None);
        std::fs::write(&path, b"").unwrap();
        let empty = SealedFile { size: 0, ..FILE };
        let sealed = seal_piece(empty.clone(), name, 0, 1).unwrap().unwrap().bytes;
        assert_eq!((sealed.len(), open_chunks(empty, 0, &sealed).unwrap().len()), (TAG, 0));
        std::fs::remove_file(&path).unwrap();
    }
}
