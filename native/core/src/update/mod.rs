//! An update put together from the package already here, of which only the changed pieces are fetched. A map (UCMAP01)
//! says what pieces a package has. The face reads the feed, fetches, and checks the whole package before it is used.
use crate::calls;
use crate::calls::Refusal;
use sha2::{Digest, Sha256};
use std::collections::{HashMap, HashSet};
use std::fs::File;
use std::io::{self, ErrorKind, Read, Seek, SeekFrom, Write};
use std::path::Path;
use std::sync::LazyLock;

const MAGIC: &[u8; 8] = b"UCMAP01\n";
const HEADER: usize = 64;
const ENTRY: usize = 36;
const MAX_FILE: u64 = 500 << 20;
const MAX_MAP: usize = 4 << 20;
type Hash = [u8; 32];

calls! {
    aside {
        /// Writes to a new file at `out` the pieces of `map` that are in the packages at `bases`. Says of each piece
        /// whether it is there: 1, or 0.
        pub fn stage_update(map: &[u8], out: &str, bases: Vec<&str>) -> Result<Vec<u8>, Refusal> {
            let bases: Vec<_> = bases.into_iter().map(Path::new).collect();
            Ok(stage(map, Path::new(out), &bases)?)
        }

        /// The map of the package at `path`, as a release publishes it.
        pub fn update_map(path: &str) -> Result<Vec<u8>, Refusal> {
            Ok(generate(Path::new(path))?)
        }
    }
}

static GEAR: LazyLock<[u32; 256]> = LazyLock::new(|| {
    let mut gear = [0; 256];
    for (block, slots) in gear.chunks_exact_mut(8).enumerate() {
        let digest = Sha256::digest(format!("uplink-cdc-gear-v1:{block}"));
        for (slot, word) in slots.iter_mut().zip(digest.chunks_exact(4)) {
            *slot = u32::from_le_bytes(word.try_into().unwrap());
        }
    }
    gear
});

#[derive(Clone, Copy)]
struct Params {
    min: usize,
    bits: u8,
    max: usize,
}

const DEFAULT: Params = Params { min: 16384, bits: 16, max: 262144 };

fn invalid() -> io::Error {
    io::Error::new(ErrorKind::InvalidData, "invalid update data")
}

impl Params {
    fn cut(self, data: &[u8]) -> usize {
        let limit = data.len().min(self.max);
        if limit <= self.min {
            return limit;
        }
        let gear = &*GEAR;
        let mut h = 0u32;
        // Only the last 32 inputs can affect a 32-bit left-shifting Gear hash.
        let mut i = self.min - 32;
        let mut advance = |byte: u8| {
            h = (h << 1).wrapping_add(gear[byte as usize]);
            h
        };
        while i < self.min - 1 {
            advance(data[i]);
            i += 1;
        }
        for (end, bits) in [(limit.min(1 << self.bits), self.bits + 1), (limit, self.bits - 1)] {
            let mask = u32::MAX << (32 - bits);
            while i < end {
                let value = advance(data[i]);
                i += 1;
                if value & mask == 0 {
                    return i;
                }
            }
        }
        limit
    }

    // Always give cut() a full window except at EOF, independent of OS read boundaries.
    fn scan(self, mut file: File, mut visit: impl FnMut(&[u8]) -> io::Result<bool>) -> io::Result<()> {
        let mut buf = vec![0; self.max * 2];
        let (mut pos, mut end) = (0, 0);
        let mut left = file.metadata()?.len();
        if left > MAX_FILE {
            return Err(invalid());
        }
        while left > 0 || pos < end {
            if end - pos < self.max && left > 0 {
                buf.copy_within(pos..end, 0);
                end -= pos;
                pos = 0;
                let n = (buf.len() - end).min(left as usize);
                file.read_exact(&mut buf[end..end + n])?;
                end += n;
                left -= n as u64;
            }
            let len = self.cut(&buf[pos..end]);
            if !visit(&buf[pos..pos + len])? {
                break;
            }
            pos += len;
        }
        Ok(())
    }
}

/// Generate a map and the whole-package hash in the same pass.
pub fn generate(path: &Path) -> io::Result<Vec<u8>> {
    let mut map = vec![0; HEADER];
    let mut size = 0u64;
    // The full digest is sequential, but independent of boundary detection
    // and per-chunk hashes. Keep at most two chunks queued and read only once.
    let digest = std::thread::scope(|scope| -> io::Result<_> {
        let (send, receive) = std::sync::mpsc::sync_channel::<Vec<u8>>(2);
        let whole = scope.spawn(move || {
            let mut digest = Sha256::new();
            for chunk in receive {
                digest.update(chunk);
            }
            digest.finalize()
        });
        DEFAULT.scan(File::open(path)?, |chunk| {
            send.send(chunk.to_vec()).map_err(|_| io::Error::other("hash worker stopped"))?;
            size += chunk.len() as u64;
            map.extend_from_slice(&(chunk.len() as u32).to_be_bytes());
            map.extend_from_slice(&Sha256::digest(chunk));
            Ok(true)
        })?;
        drop(send);
        whole.join().map_err(|_| io::Error::other("hash worker panicked"))
    })?;
    let count = ((map.len() - HEADER) / ENTRY) as u32;
    map[..8].copy_from_slice(MAGIC);
    map[8..12].copy_from_slice(&[1, 1, DEFAULT.bits, 0]);
    map[12..16].copy_from_slice(&(DEFAULT.min as u32).to_be_bytes());
    map[16..20].copy_from_slice(&(DEFAULT.max as u32).to_be_bytes());
    map[20..28].copy_from_slice(&size.to_be_bytes());
    map[28..32].copy_from_slice(&count.to_be_bytes());
    map[32..64].copy_from_slice(&digest);
    Ok(map)
}

fn word(bytes: &[u8]) -> usize {
    u32::from_be_bytes(bytes[..4].try_into().unwrap()) as usize
}

fn parse(map: &[u8]) -> io::Result<Params> {
    if !(HEADER..=MAX_MAP).contains(&map.len()) || &map[..8] != MAGIC || map[8..10] != [1, 1] || map[11] != 0 {
        return Err(invalid());
    }
    let params = Params { min: word(&map[12..]), bits: map[10], max: word(&map[16..]) };
    let size = u64::from_be_bytes(map[20..28].try_into().unwrap());
    if !(12..=20).contains(&params.bits)
        || !(4096..=1 << params.bits).contains(&params.min)
        || !(1 << params.bits..=MAX_MAP).contains(&params.max)
        || size > MAX_FILE
        || !(map.len() - HEADER).is_multiple_of(ENTRY)
        || word(&map[28..]) != (map.len() - HEADER) / ENTRY
    {
        return Err(invalid());
    }
    let mut total = 0u64;
    for entry in map[HEADER..].chunks_exact(ENTRY) {
        let n = word(entry);
        if n == 0 || n > params.max {
            return Err(invalid());
        }
        total += n as u64;
    }
    if total != size {
        return Err(invalid());
    }
    Ok(params)
}

/// Stage matching bytes into a fresh partial file. One flag per target chunk
/// lets the caller retain its existing range coalescing and retry policy.
fn stage(map: &[u8], output: &Path, bases: &[&Path]) -> io::Result<Vec<u8>> {
    let params = parse(map)?;
    let mut wanted: HashMap<(usize, Hash), Vec<(usize, u64)>> = HashMap::new();
    let mut lengths = HashSet::new();
    let mut offset = 0u64;
    for (index, entry) in map[HEADER..].chunks_exact(ENTRY).enumerate() {
        let len = word(entry);
        lengths.insert(len);
        wanted.entry((len, entry[4..].try_into().unwrap())).or_default().push((index, offset));
        offset += len as u64;
    }
    let mut filled = vec![0; word(&map[28..])];
    let mut out = File::create_new(output)?;
    for base in bases {
        if wanted.is_empty() {
            break;
        }
        let Ok(meta) = base.metadata() else { continue };
        if !meta.is_file() || meta.len() > MAX_FILE {
            continue;
        }
        let Ok(file) = File::open(base) else { continue };
        params.scan(file, |chunk| {
            if lengths.contains(&chunk.len()) {
                let key = (chunk.len(), Sha256::digest(chunk).into());
                if let Some(matches) = wanted.remove(&key) {
                    for (index, at) in matches {
                        out.seek(SeekFrom::Start(at))?;
                        out.write_all(chunk)?;
                        filled[index] = 1;
                    }
                }
            }
            Ok(!wanted.is_empty())
        })?;
    }
    Ok(filled)
}

#[cfg(test)]
mod tests;
