// The map of a file's pieces, and a new file put together from an old one. The 200,000 bytes and their hash are also in
// test/desktop/desk_update_chunks_test.dart, UpdateChunksTest.kt and tool/ci/update_chunks.test.mjs: all must agree.
use super::*;
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicUsize, Ordering};

struct Temp(PathBuf);
impl Temp {
    fn new() -> Self {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let path = std::env::temp_dir().join(format!(
            "uplink-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir(&path).unwrap();
        Self(path)
    }
}
impl Drop for Temp {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.0);
    }
}

fn data(n: usize) -> Vec<u8> {
    let mut state = 0x12345678u32;
    (0..n)
        .map(|_| {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            (state >> 24) as u8
        })
        .collect()
}

#[test]
fn shared_wire_vector() {
    let dir = Temp::new();
    let path = dir.0.join("package");
    fs::write(&path, data(200000)).unwrap();
    let map = generate(&path).unwrap();
    assert_eq!(map.len(), 208);
    assert_eq!(&map[32..64], &file_hash(&path).unwrap());
    assert_eq!(
        map[HEADER..]
            .chunks_exact(ENTRY)
            .map(word)
            .collect::<Vec<_>>(),
        [72931, 39793, 68919, 18357]
    );
    assert_eq!(
        Sha256::digest(map)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect::<String>(),
        "1c3ec3f7479a8838d7ad41d960a4558c365d6ee06f29243449dbe5df53e119db"
    );
}

#[test]
fn shifted_and_duplicate_chunks_across_buffers() {
    let dir = Temp::new();
    let base = dir.0.join("old");
    let new = dir.0.join("new");
    let out = dir.0.join("new.part");
    let bytes = data(2 << 20);
    fs::write(&base, &bytes).unwrap();
    let target = [&[7u8; 100000][..], &bytes, &bytes].concat();
    fs::write(&new, &target).unwrap();
    let map = generate(&new).unwrap();
    let flags = stage(&map, &out, &[&dir.0.join("absent"), &base]).unwrap();
    let staged = fs::read(&out).unwrap();
    let mut offset = 0;
    let mut copied = 0;
    for (flag, entry) in flags.iter().zip(map[HEADER..].chunks_exact(ENTRY)) {
        let end = offset + word(entry);
        if *flag == 1 {
            assert_eq!(&staged[offset..end], &target[offset..end]);
            copied += word(entry);
        }
        offset = end;
    }
    assert!(copied > target.len() * 8 / 10 && copied < target.len());
    assert!(stage(&map, &base, &[&base]).is_err());
    assert_eq!(fs::read(base).unwrap(), bytes);
}

#[test]
fn malformed_maps_fail_before_creating_output() {
    let dir = Temp::new();
    let base = dir.0.join("base");
    let out = dir.0.join("out");
    fs::write(&base, data(200000)).unwrap();
    let map = generate(&base).unwrap();
    for index in [0, 8, 9, 10, 11, 12, 16, 20, 27, 28, 31, 64] {
        let mut bad = map.clone();
        bad[index] ^= 0xff;
        assert!(stage(&bad, &out, &[&base]).is_err(), "offset {index}");
    }
    for end in 0..map.len() {
        assert!(stage(&map[..end], &out, &[&base]).is_err());
    }
    assert!(!out.exists());
}
