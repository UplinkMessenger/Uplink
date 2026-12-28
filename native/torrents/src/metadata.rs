//! Everything on the review page is derived from a local immutable snapshot.
//! No URL handlers, trackers, peer sockets or HTTP servers are started here.
use crate::{Failure, Result};
use librqbit::{ByteBufOwned, torrent_from_bytes};
use librqbit_bencode::bencode_serialize_to_writer;
use librqbit_sha1_wrapper::{ISha1, Sha1};
use serde::Serialize;
use std::{
    collections::BTreeSet,
    fs,
    io::{Read, Write},
    path::{Path, PathBuf},
};
use tempfile::TempDir;
use tokio::sync::watch;

const MAX_METADATA: u64 = 8 * 1024 * 1024;
const MAX_FILES: usize = 4096;
pub const REVIEW_PREFIX: &str = "uplink-snapshot-";
const MAX_BYTES: u64 = 1 << 40;

#[derive(Clone, Serialize, Debug, PartialEq)]
pub struct Entry {
    pub index: usize,
    pub path: String,
    pub bytes: u64,
}

#[derive(Serialize, Debug)]
pub struct Manifest {
    pub name: String,
    pub bytes: u64,
    pub files: Vec<Entry>,
    pub magnet: String,
}

pub struct Review {
    pub manifest: Manifest,
    pub raw: Vec<u8>,
    pub snapshot: Option<TempDir>,
}

pub fn leaf(name: &str) -> Result<&str> {
    let stem = name
        .split('.')
        .next()
        .unwrap_or("")
        .trim_end()
        .to_ascii_uppercase();
    if name.is_empty()
        || name.len() > 240
        || name.trim() != name
        || name.ends_with('.')
        || name.starts_with('.')
        || matches!(
            name.to_ascii_lowercase().as_str(),
            "desktop.ini" | "autorun.inf"
        )
        || name.contains(['/', '\\', ':', '*', '?', '"', '<', '>', '|'])
        || name
            .chars()
            .any(|c| c.is_control() || matches!(c,'\u{202a}'..='\u{202e}'|'\u{2066}'..='\u{2069}'))
        || matches!(
            stem.as_str(),
            "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
        )
        || (stem.starts_with("COM") || stem.starts_with("LPT"))
            && matches!(
                &stem[3..],
                "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "¹" | "²" | "³"
            )
    {
        return Err(Failure("unsafePath"));
    }
    Ok(name)
}

pub fn checked_path(path: &Path) -> Result<PathBuf> {
    if !path.is_absolute() || path.symlink_metadata()?.is_symlink() {
        return Err(Failure("unsafePath"));
    }
    Ok(path.canonicalize()?)
}

pub fn read_metadata(path: &Path) -> Result<Vec<u8>> {
    let path = checked_path(path)?;
    if !path.is_file() {
        return Err(Failure("invalid"));
    }
    let mut raw = Vec::new();
    fs::File::open(path)?
        .take(MAX_METADATA + 1)
        .read_to_end(&mut raw)?;
    if raw.len() as u64 > MAX_METADATA {
        return Err(Failure("tooLarge"));
    }
    Ok(raw)
}

impl Manifest {
    pub fn parse(raw: &[u8]) -> Result<Self> {
        if raw.len() as u64 > MAX_METADATA {
            return Err(Failure("tooLarge"));
        }
        let torrent = torrent_from_bytes(raw).map_err(|_| Failure("invalid"))?;
        let magnet = format!("magnet:?xt=urn:btih:{}", torrent.info_hash.as_string());
        let info = torrent.info.data;
        let multi = info.files.is_some();
        if info.private
            || info.symlink_path.is_some()
            || !(16384..=16 * 1024 * 1024).contains(&info.piece_length)
            || multi == info.length.is_some()
        {
            return Err(Failure("unsupported"));
        }
        let mut bytes = info.length.unwrap_or(0);
        if let Some(files) = &info.files {
            if files.len() > MAX_FILES {
                return Err(Failure("tooLarge"));
            }
            for entry in files {
                if entry.path.len() > 32 || entry.symlink_path.is_some() {
                    return Err(Failure("unsafePath"));
                }
                bytes = bytes.checked_add(entry.length).ok_or(Failure("tooLarge"))?;
            }
        }
        if bytes == 0
            || bytes > MAX_BYTES
            || bytes.div_ceil(info.piece_length.into()) * 20 != info.pieces.0.len() as u64
        {
            return Err(Failure("invalid"));
        }
        let validated = info.validate().map_err(|_| Failure("unsafePath"))?;
        let name = validated.name().ok_or(Failure("unsafePath"))?.into_owned();
        leaf(&name)?;
        let mut paths = BTreeSet::new();
        let mut files = Vec::new();
        for (index, entry) in validated.iter_file_details().enumerate() {
            if entry.attrs().symlink || entry.attrs().padding || entry.symlink_path.is_some() {
                return Err(Failure("unsupported"));
            }
            let mut path = String::new();
            for (raw, decoded) in entry
                .filename
                .iter_components_bytes()
                .zip(entry.filename.iter_components())
            {
                if decoded.as_bytes() != raw {
                    return Err(Failure("unsafePath"));
                }
                if !path.is_empty() {
                    path.push('/')
                }
                path.push_str(leaf(&decoded)?);
            }
            if path.is_empty() || path.len() > 1024 || !paths.insert(path.to_lowercase()) {
                return Err(Failure("unsafePath"));
            }
            files.push(Entry {
                index,
                path,
                bytes: entry.len,
            });
        }
        for path in &paths {
            if path
                .match_indices('/')
                .any(|(at, _)| paths.contains(&path[..at]))
            {
                return Err(Failure("unsafePath"));
            }
        }
        Ok(Self {
            name,
            bytes,
            files,
            magnet,
        })
    }
}

#[derive(PartialEq, Eq)]
struct Version {
    len: u64,
    modified: std::time::SystemTime,
    #[cfg(unix)]
    identity: (u64, u64, i64, i64),
}

impl Version {
    fn read(md: &fs::Metadata) -> Result<Self> {
        if !md.is_file() {
            return Err(Failure("unsafePath"));
        }
        #[cfg(unix)]
        use std::os::unix::fs::MetadataExt;
        Ok(Self {
            len: md.len(),
            modified: md.modified()?,
            #[cfg(unix)]
            identity: (md.dev(), md.ino(), md.ctime(), md.ctime_nsec()),
        })
    }

    fn check(&self, md: &fs::Metadata) -> Result<()> {
        if *self != Self::read(md)? {
            return Err(Failure("changed"));
        }
        Ok(())
    }
}

fn continuing(stop: &watch::Receiver<bool>) -> Result<()> {
    if *stop.borrow() {
        return Err(Failure("canceled"));
    }
    Ok(())
}

fn collect(
    path: &Path,
    relative: &Path,
    depth: u8,
    files: &mut Vec<(PathBuf, Version)>,
    stop: &watch::Receiver<bool>,
) -> Result<()> {
    continuing(stop)?;
    let md = path.symlink_metadata()?;
    if depth > 32 || md.is_symlink() {
        return Err(Failure("unsafePath"));
    }
    if md.is_dir() {
        for entry in fs::read_dir(path)? {
            let entry = entry?;
            let file_name = entry.file_name();
            let part = file_name.to_str().ok_or(Failure("unsafePath"))?;
            // Hidden files (credentials, OS metadata, VCS history) are never
            // implicitly included by a folder selection.
            if part.starts_with('.') {
                continue;
            }
            leaf(part)?;
            collect(&entry.path(), &relative.join(part), depth + 1, files, stop)?;
        }
    } else if md.is_file() {
        if files.len() >= MAX_FILES {
            return Err(Failure("tooLarge"));
        }
        files.push((relative.to_owned(), Version::read(&md)?));
    } else {
        return Err(Failure("unsafePath"));
    }
    Ok(())
}

fn freeze(
    root: &Path,
    source: &Path,
    alias: Option<&str>,
    stop: &watch::Receiver<bool>,
) -> Result<Review> {
    let source = checked_path(source)?;
    if root.starts_with(&source) || source.starts_with(root) {
        return Err(Failure("unsafePath"));
    }
    let name = leaf(
        alias
            .or_else(|| source.file_name()?.to_str())
            .ok_or(Failure("unsafePath"))?,
    )?;
    let multi = source.is_dir();
    let mut files = Vec::new();
    collect(&source, Path::new(""), 0, &mut files, stop)?;
    let inputs = files
        .into_iter()
        .map(|(rel, len)| {
            if multi {
                (source.join(&rel), rel, len)
            } else {
                (source.clone(), PathBuf::from(name), len)
            }
        })
        .collect();
    freeze_files(root, inputs, name, multi, stop)
}

#[derive(serde::Deserialize)]
pub struct Source {
    path: PathBuf,
    components: Vec<String>,
}

// Serialize the v1 info dictionary in bytewise key order. Hash the same bytes
// we copy, across file boundaries, including a partial final piece exactly once.
// A trailing empty file must not drop that partial piece and an exact multiple
// must not add a digest for an empty piece.
#[derive(Serialize)]
struct Torrent<'a> {
    info: Info<'a>,
}
#[derive(Serialize)]
struct Info<'a> {
    #[serde(skip_serializing_if = "Option::is_none")]
    files: Option<Vec<Output>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    length: Option<u64>,
    name: &'a str,
    #[serde(rename = "piece length")]
    piece_length: u64,
    pieces: ByteBufOwned,
}
#[derive(Serialize)]
struct Output {
    length: u64,
    path: Vec<String>,
}

fn freeze_files(
    root: &Path,
    mut files: Vec<(PathBuf, PathBuf, Version)>,
    name: &str,
    multi: bool,
    stop: &watch::Receiver<bool>,
) -> Result<Review> {
    let total = files
        .iter()
        .try_fold(0u64, |n, (_, _, version)| n.checked_add(version.len))
        .ok_or(Failure("tooLarge"))?;
    if total == 0 || total > MAX_BYTES {
        return Err(Failure("tooLarge"));
    }
    if total > fs2::available_space(root)? {
        return Err(Failure("noSpace"));
    }
    let snapshot = tempfile::Builder::new()
        .prefix(REVIEW_PREFIX)
        .tempdir_in(root.join("reviews"))?;
    files.sort_by(|a, b| a.1.cmp(&b.1));
    let piece_length = if total > 512 * 1024 * 1024 * 1024 {
        4 * 1024 * 1024
    } else {
        2 * 1024 * 1024
    };
    let mut pieces = Vec::<u8>::new();
    let mut piece = Sha1::new();
    let mut left = piece_length;
    let mut buffer = vec![0u8; 256 * 1024];
    let mut entries = Vec::with_capacity(files.len());
    for (input, rel, version) in &files {
        continuing(stop)?;
        let output = snapshot.path().join(rel);
        if input.canonicalize()? != *input || !input.symlink_metadata()?.is_file() {
            return Err(Failure("unsafePath"));
        }
        fs::create_dir_all(output.parent().ok_or(Failure("unsafePath"))?)?;
        let mut target = fs::File::create_new(output)?;
        let mut reader = fs::File::open(input)?;
        version.check(&reader.metadata()?)?;
        let size = version.len;
        let mut remaining = size;
        while remaining > 0 {
            continuing(stop)?;
            let n = remaining.min(left).min(buffer.len() as u64);
            let bytes = &mut buffer[..n as usize];
            reader.read_exact(bytes)?;
            target.write_all(bytes)?;
            piece.update(bytes);
            left -= n;
            remaining -= n;
            if left == 0 {
                pieces.extend_from_slice(&piece.finish());
                piece = Sha1::new();
                left = piece_length;
            }
        }
        if reader.read(&mut buffer[..1])? != 0 {
            return Err(Failure("changed"));
        }
        version.check(&reader.metadata()?)?;
        let path = rel
            .iter()
            .map(|part| part.to_str().map(String::from).ok_or(Failure("unsafePath")))
            .collect::<Result<Vec<_>>>()?;
        entries.push(Output { length: size, path });
    }
    if left != piece_length {
        pieces.extend_from_slice(&piece.finish())
    }
    // A file copied early may have been replaced while later files were
    // being read. Never offer a review mixing versions of the selection.
    for (input, _, version) in files {
        continuing(stop)?;
        version.check(&input.symlink_metadata()?)?;
    }
    let info = Info {
        files: multi.then_some(entries),
        length: (!multi).then_some(total),
        name,
        piece_length,
        pieces: pieces.into(),
    };
    let mut raw = Vec::new();
    bencode_serialize_to_writer(&Torrent { info }, &mut raw).map_err(|_| Failure("invalid"))?;
    let manifest = Manifest::parse(&raw)?;
    if manifest.bytes != total {
        return Err(Failure("storage"));
    }
    Ok(Review {
        manifest,
        raw,
        snapshot: Some(snapshot),
    })
}

impl Review {
    pub async fn folder(
        root: PathBuf,
        sources: Vec<Source>,
        name: String,
        stop: watch::Receiver<bool>,
    ) -> Result<Self> {
        tokio::task::spawn_blocking(move || {
            leaf(&name)?;
            if sources.len() > MAX_FILES {
                return Err(Failure("tooLarge"));
            }
            let mut files = Vec::new();
            for source in sources {
                continuing(&stop)?;
                if source.components.is_empty() || source.components.len() > 32 {
                    return Err(Failure("unsafePath"));
                }
                if source
                    .components
                    .iter()
                    .any(|part| part.starts_with('.') && part != ".." && part != ".")
                {
                    continue;
                }
                let input = checked_path(&source.path)?;
                if input.starts_with(&root) || !input.is_file() {
                    return Err(Failure("unsafePath"));
                }
                let mut rel = PathBuf::new();
                for part in source.components {
                    rel.push(leaf(&part)?)
                }
                let version = Version::read(&input.metadata()?)?;
                files.push((input, rel, version));
            }
            freeze_files(&root, files, &name, true, &stop)
        })
        .await
        .map_err(|_| Failure("storage"))?
    }
    pub fn inspect(raw: Vec<u8>) -> Result<Self> {
        Ok(Self {
            manifest: Manifest::parse(&raw)?,
            raw,
            snapshot: None,
        })
    }
    pub async fn snapshot(
        root: PathBuf,
        source: PathBuf,
        name: Option<String>,
        stop: watch::Receiver<bool>,
    ) -> Result<Self> {
        tokio::task::spawn_blocking(move || freeze(&root, &source, name.as_deref(), &stop))
            .await
            .map_err(|_| Failure("storage"))?
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn changed_source_and_cancellation_discard_all_snapshot_bytes() {
        let temp = tempfile::tempdir().unwrap();
        let root = temp.path().canonicalize().unwrap();
        let reviews = root.join("reviews");
        fs::create_dir(&reviews).unwrap();
        let path = root.join("readme");
        fs::write(&path, b"before").unwrap();
        let version = Version::read(&path.metadata().unwrap()).unwrap();
        let inputs = vec![(path.clone(), PathBuf::from("readme"), version)];
        fs::write(&path, b"after").unwrap();
        let (tx, stop) = watch::channel(false);
        assert_eq!(
            freeze_files(&root, inputs, "readme", false, &stop).err(),
            Some(Failure("changed"))
        );
        tx.send_replace(true);
        let version = Version::read(&path.metadata().unwrap()).unwrap();
        let inputs = vec![(path, PathBuf::from("readme"), version)];
        assert_eq!(
            freeze_files(&root, inputs, "readme", false, &stop).err(),
            Some(Failure("canceled"))
        );
        assert_eq!(reviews.read_dir().unwrap().count(), 0);
    }
}
