use crate::{
    Failure, Result,
    metadata::{Entry, Manifest, checked_path, leaf},
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::BTreeSet,
    fs,
    io::Write,
    path::{Path, PathBuf},
};
use tempfile::NamedTempFile;

// Like Files' markFromInternet, label the verified copy before it becomes
// visible. A download never inherits executable bits from the sender.
#[cfg(target_os = "macos")]
fn mark_download(file: &NamedTempFile) -> Result<()> {
    use xattr::FileExt;
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    file.as_file().set_xattr(
        "com.apple.quarantine",
        format!("0081;{secs:x};Uplink;").as_bytes(),
    )?;
    Ok(())
}

#[cfg(windows)]
fn mark_download(file: &NamedTempFile) -> Result<()> {
    let mut zone = file.path().as_os_str().to_owned();
    zone.push(":Zone.Identifier");
    fs::write(zone, b"[ZoneTransfer]\r\nZoneId=3\r\n")?;
    Ok(())
}

#[derive(Clone, Serialize, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct Destination {
    pub directory: Option<PathBuf>,
    pub save_as: Option<String>,
    #[serde(default)]
    pub selected: Vec<usize>,
}

pub fn write_new(path: &Path, data: &[u8]) -> Result<()> {
    let parent = path.parent().ok_or(Failure("invalid"))?;
    if !parent.is_absolute() {
        return Err(Failure("unsafePath"));
    }
    let mut scratch = NamedTempFile::new_in(checked_path(parent)?)?;
    scratch.write_all(data)?;
    scratch.as_file().sync_all()?;
    scratch
        .persist_noclobber(path)
        .map_err(|err| Failure::from(err.error))?;
    Ok(())
}

impl Destination {
    pub fn prepare(&mut self, root: &Path, manifest: &Manifest) -> Result<()> {
        if self.selected.is_empty()
            || self.selected.len() > manifest.files.len()
            || self.selected.iter().copied().collect::<BTreeSet<_>>().len() != self.selected.len()
            || self.selected.iter().any(|&i| i >= manifest.files.len())
        {
            return Err(Failure("invalid"));
        }
        if let Some(name) = &self.save_as {
            if self.selected.len() != 1 {
                return Err(Failure("invalid"));
            }
            leaf(name)?;
        }
        if let Some(dir) = &mut self.directory {
            *dir = checked_path(dir)?;
            if !dir.is_dir() || dir.starts_with(root) {
                return Err(Failure("unsafePath"));
            }
        }
        Ok(())
    }

    fn relative(&self, entry: &Entry) -> PathBuf {
        self.save_as.as_deref().unwrap_or(&entry.path).into()
    }

    pub fn preflight(&self, root: &Path, manifest: &Manifest) -> Result<Value> {
        let private_free = fs2::available_space(root)?;
        let mut conflicts = vec![];
        let mut bytes = 0;
        for i in &self.selected {
            let entry = &manifest.files[*i];
            bytes += entry.bytes;
            if let Some(dir) = &self.directory {
                let rel = self.relative(entry);
                let target = dir.join(&rel);
                for parent in target
                    .parent()
                    .into_iter()
                    .flat_map(Path::ancestors)
                    .take_while(|p| *p != dir)
                {
                    if let Ok(md) = parent.symlink_metadata()
                        && !md.is_dir()
                    {
                        return Err(Failure("unsafePath"));
                    }
                }
                if target.symlink_metadata().is_ok() {
                    conflicts.push(rel)
                }
            }
        }
        // The piece store and the destination may be on the same volume.
        // Reserve both copies there, and account for boundary pieces retained
        // from unselected files.
        let margin = manifest
            .bytes
            .saturating_sub(bytes)
            .min(32 * 1024 * 1024 * self.selected.len() as u64);
        let mut free = private_free.saturating_sub(margin);
        if let Some(dir) = &self.directory {
            let destination_free = fs2::available_space(dir)?;
            if same_volume(root, dir)? {
                free /= 2
            }
            free = free.min(destination_free);
        }
        Ok(json!({"bytes":bytes,"free":free,"conflicts":conflicts}))
    }

    /// Called only once the engine has checked every selected piece. An
    /// existing destination always wins, including files created after review.
    pub fn publish(&self, payload: &Path, manifest: &Manifest) -> Result<Vec<PathBuf>> {
        if let Some(dir) = &self.directory {
            for &i in &self.selected {
                let to = dir.join(self.relative(&manifest.files[i]));
                if to.symlink_metadata().is_ok() {
                    return Err(Failure("conflict"));
                }
            }
        }
        let mut paths = vec![];
        for i in &self.selected {
            let entry = &manifest.files[*i];
            let source = payload.join("content").join(&entry.path);
            let md = source.symlink_metadata()?;
            if !md.is_file() || md.len() != entry.bytes || source.canonicalize()? != source {
                return Err(Failure("storage"));
            }
            if let Some(dir) = &self.directory {
                if dir.canonicalize()? != *dir {
                    return Err(Failure("unsafePath"));
                }
                let output = dir.join(self.relative(entry));
                let parent = output.parent().ok_or(Failure("unsafePath"))?;
                let mut part = dir.clone();
                for name in parent
                    .strip_prefix(dir)
                    .map_err(|_| Failure("unsafePath"))?
                    .components()
                {
                    part.push(name);
                    if !part.try_exists()? {
                        fs::create_dir(&part)?
                    }
                    if !part.symlink_metadata()?.is_dir() || part.canonicalize()? != part {
                        return Err(Failure("unsafePath"));
                    }
                }
                let mut scratch = NamedTempFile::new_in(parent)?;
                let copied = std::io::copy(&mut fs::File::open(source)?, &mut scratch)?;
                if copied != entry.bytes {
                    return Err(Failure("storage"));
                }
                #[cfg(any(windows, target_os = "macos"))]
                mark_download(&scratch)?;
                scratch.as_file().sync_all()?;
                scratch
                    .persist_noclobber(&output)
                    .map_err(|e| Failure::from(e.error))?;
                paths.push(output);
            } else if let Some(name) = &self.save_as {
                let names = payload.join("renamed");
                fs::create_dir_all(&names)?;
                let output = names.join(name);
                fs::hard_link(source, &output)?;
                paths.push(output);
            } else {
                paths.push(source)
            }
        }
        Ok(paths)
    }
}

#[cfg(unix)]
fn same_volume(a: &Path, b: &Path) -> Result<bool> {
    use std::os::unix::fs::MetadataExt;
    Ok(a.metadata()?.dev() == b.metadata()?.dev())
}

#[cfg(not(unix))]
fn same_volume(a: &Path, b: &Path) -> Result<bool> {
    Ok(a.components().next() == b.components().next())
}
