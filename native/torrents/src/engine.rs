//! One session per active transfer. No global listener or DHT lives past
//! the job. Restoring a queue from disk never re-opens a network session.
use crate::{
    Failure, Result,
    destination::Destination,
    metadata::{Manifest, read_metadata},
};
use librqbit::{
    AddTorrent, AddTorrentOptions, AddTorrentResponse, DhtSessionConfig, ListenerOptions, Magnet,
    Session, SessionOptions, TorrentStatsState, limits::LimitsConfig,
};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    net::SocketAddr,
    num::NonZeroU32,
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use tokio::{
    sync::{oneshot, watch},
    task::JoinHandle,
    time::{interval, timeout},
};

#[derive(Clone, Default, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Limits {
    pub upload_limit: u32,
    pub download_limit: u32,
    pub seed_seconds: u64,
}

impl Limits {
    pub fn validate(&self) -> Result<()> {
        if self.seed_seconds > 604800
            || [self.upload_limit, self.download_limit]
                .iter()
                .any(|&n| n != 0 && !(16384..=1073741824).contains(&n))
        {
            return Err(Failure("invalid"));
        }
        Ok(())
    }
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Activity {
    download_bps: u64,
    upload_bps: u64,
    peers: u32,
    seeders: u32,
    remaining_seconds: Option<u64>,
}

fn remaining(bytes: u64, done: u64, rate: u64, deadline: Option<u64>) -> Option<u64> {
    if let Some(deadline) = deadline {
        return Some(deadline.saturating_sub(now()));
    }
    (done < bytes && rate > 0).then(|| (bytes - done).div_ceil(rate))
}

#[derive(Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Job {
    pub id: String,
    pub name: String,
    pub bytes: u64,
    pub state: String,
    pub done: u64,
    pub uploaded: u64,
    pub staged: bool,
    pub paths: Vec<PathBuf>,
    pub error: Option<String>,
    #[serde(flatten)]
    pub limits: Limits,
    pub deadline: Option<u64>,
    pub destination: Destination,
    pub export: bool,
    #[serde(skip_deserializing, skip_serializing_if = "Option::is_none")]
    pub activity: Option<Activity>,
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs()
}
impl Job {
    /// Expose only manifest-relative names to the Files destination planner.
    /// Derive these from the verified paths so jobs saved by older workers
    /// preserve their structure as well.
    pub fn view(&self, root: &Path) -> Result<serde_json::Value> {
        let mut out = serde_json::to_value(self).map_err(|_| Failure("storage"))?;
        if self.staged && !self.paths.is_empty() {
            let payload = root.join("jobs").join(&self.id).join("payload");
            let mut names = Vec::new();
            for path in &self.paths {
                let relative = if let Some(name) = &self.destination.save_as {
                    if path != &payload.join("renamed").join(name) && path != &payload.join(name) {
                        return Err(Failure("unsafePath"));
                    }
                    crate::metadata::leaf(name)?.to_owned()
                } else {
                    let tail = path
                        .strip_prefix(payload.join("content"))
                        .map_err(|_| Failure("unsafePath"))?;
                    let parts = tail
                        .iter()
                        .map(|part| {
                            crate::metadata::leaf(part.to_str().ok_or(Failure("unsafePath"))?)
                        })
                        .collect::<Result<Vec<_>>>()?;
                    if parts.is_empty() {
                        return Err(Failure("unsafePath"));
                    }
                    parts.join("/")
                };
                names.push(relative);
            }
            out["relativePaths"] = serde_json::json!(names);
        }
        Ok(out)
    }

    pub fn save(&self, dir: &Path) -> Result<()> {
        let mut tmp = tempfile::NamedTempFile::new_in(dir)?;
        serde_json::to_writer(&mut tmp, self).map_err(|_| Failure("storage"))?;
        tmp.as_file().sync_all()?;
        tmp.persist(dir.join("job.json"))
            .map_err(|e| Failure::from(e.error))?;
        Ok(())
    }

    pub fn restore(dir: &Path) -> Result<Job> {
        let mut job: Job = serde_json::from_reader(fs::File::open(dir.join("job.json"))?)
            .map_err(|_| Failure("storage"))?;
        if dir.file_name().and_then(|s| s.to_str()) != Some(&job.id) {
            return Err(Failure("invalid"));
        }
        if job.staged {
            let root = dir
                .parent()
                .and_then(Path::parent)
                .ok_or(Failure("unsafePath"))?;
            job.view(root)?;
        }
        if job.deadline.is_some_and(|d| d <= now()) && (job.export || !job.paths.is_empty()) {
            job.state = "complete".into()
        } else if !matches!(job.state.as_str(), "complete" | "failed") {
            job.state = "paused".into()
        }
        Ok(job)
    }
}

async fn session(root: &Path, local: bool) -> Result<Arc<Session>> {
    // Unit tests never join a public swarm, including control-path tests.
    let local = local || cfg!(test);
    let mut listener = ListenerOptions::default();
    if local {
        listener.listen_addr = ([127, 0, 0, 1], 0).into();
        listener.ipv4_only = true
    }
    Session::new_with_opts(
        root.to_owned(),
        SessionOptions {
            listen: Some(listener),
            dht: (!local).then_some(DhtSessionConfig {
                persistence: None,
                ..Default::default()
            }),
            disable_local_service_discovery: true,
            disable_trackers: true,
            peer_limit: Some(65),
            ipv4_only: local,
            ..Default::default()
        },
    )
    .await
    .map_err(|_| Failure("network"))
}

pub async fn lookup(root: &Path, magnet: &str, mut stop: watch::Receiver<bool>) -> Result<Vec<u8>> {
    if magnet.len() > 8192 || !magnet.starts_with("magnet:?") {
        return Err(Failure("invalid"));
    }
    let hash = Magnet::parse(magnet)
        .ok()
        .and_then(|m| m.as_id20())
        .ok_or(Failure("unsupported"))?;
    // Discard URLs, display names, peer hints and trackers supplied by strangers.
    let link = format!("magnet:?xt=urn:btih:{}", hash.as_string());
    let session = session(root, false).await?;
    let transfer = timeout(
        Duration::from_secs(75),
        session.add_torrent(
            AddTorrent::Url(link.into()),
            Some(AddTorrentOptions {
                list_only: true,
                disable_trackers: true,
                ..Default::default()
            }),
        ),
    );
    let result = tokio::select! {
        _ = stop.wait_for(|value| *value) => Err(Failure("canceled")),
        reply = transfer => match reply {
            Ok(Ok(AddTorrentResponse::ListOnly(item))) if item.info_hash == hash => {
                Ok(item.torrent_bytes.to_vec())
            }
            _ => Err(Failure("network")),
        },
    };
    session.stop().await;
    result
}

pub struct Active {
    latest: watch::Receiver<Job>,
    stop: oneshot::Sender<()>,
    task: JoinHandle<()>,
}

impl Active {
    pub fn job(&self) -> Job {
        self.latest.borrow().clone()
    }
    pub fn finished(&self) -> bool {
        self.task.is_finished()
    }
    pub async fn pause(self) -> Job {
        let _ = self.stop.send(());
        let _ = self.task.await;
        let mut job = self.latest.borrow().clone();
        job.activity = None;
        if !matches!(job.state.as_str(), "complete" | "failed" | "paused") {
            job.state = "paused".into()
        }
        job
    }
    pub fn start(dir: PathBuf, mut job: Job) -> Result<Self> {
        job.limits.validate()?;
        let raw = read_metadata(&dir.join("meta.torrent"))?;
        let manifest = Manifest::parse(&raw)?;
        let root = dir
            .parent()
            .and_then(Path::parent)
            .ok_or(Failure("invalid"))?;
        job.destination.prepare(root, &manifest)?;
        let stage = dir.join("payload/content");
        if stage.canonicalize()? != stage {
            return Err(Failure("unsafePath"));
        }
        if job.deadline.is_some_and(|d| d <= now()) {
            return Err(Failure("invalid"));
        }
        job.state = "checking".into();
        job.error = None;
        job.activity = None;
        job.save(&dir)?;
        let (tx, latest) = watch::channel(job.clone());
        let (stop, mut canceled) = oneshot::channel();
        let task = tokio::spawn(async move {
            let run = async {
                let s = session(&stage, false).await?;
                let mut transfer = Transfer {
                    dir: &dir,
                    manifest,
                    job: &mut job,
                    tx: &tx,
                };
                let result = tokio::select! {
                    result=transfer.run(&s,raw,None)=>result,
                    _=&mut canceled=>Ok("paused")
                };
                s.stop().await;
                result
            }
            .await;
            job.activity = None;
            match run {
                Ok(state) => job.state = state.into(),
                Err(e) => {
                    job.state = "failed".into();
                    job.error = Some(e.0.into())
                }
            }
            if job.save(&dir).is_err() {
                job.state = "failed".into();
                job.error = Some("storage".into())
            }
            tx.send_replace(job);
        });
        Ok(Self { latest, stop, task })
    }
}

struct Transfer<'a> {
    dir: &'a Path,
    manifest: Manifest,
    job: &'a mut Job,
    tx: &'a watch::Sender<Job>,
}

impl Transfer<'_> {
    async fn run(
        &mut self,
        s: &Arc<Session>,
        raw: Vec<u8>,
        peers: Option<Vec<SocketAddr>>,
    ) -> Result<&'static str> {
        let payload = self.dir.join("payload");
        let job = &mut self.job;
        let options = AddTorrentOptions {
            output_folder: Some(
                payload
                    .join("content")
                    .to_str()
                    .ok_or(Failure("unsafePath"))?
                    .into(),
            ),
            overwrite: true,
            disable_trackers: true,
            only_files: Some(job.destination.selected.clone()),
            initial_peers: peers,
            ratelimits: LimitsConfig {
                upload_bps: NonZeroU32::new(job.limits.upload_limit),
                download_bps: NonZeroU32::new(job.limits.download_limit),
            },
            ..Default::default()
        };
        let handle = s
            .add_torrent(AddTorrent::TorrentFileBytes(raw.into()), Some(options))
            .await
            .map_err(|_| Failure("network"))?
            .into_handle()
            .ok_or(Failure("network"))?;
        let mut tick = interval(Duration::from_millis(300));
        let uploaded = job.uploaded;
        loop {
            tick.tick().await;
            job.activity = None;
            let stats = handle.stats();
            job.uploaded = uploaded.saturating_add(stats.uploaded_bytes);
            if job.deadline.is_some_and(|d| now() >= d) {
                return Ok("complete");
            }
            match stats.state {
                TorrentStatsState::Error => return Err(Failure("failed")),
                TorrentStatsState::Initializing { .. } => continue,
                TorrentStatsState::Paused => return Ok("paused"),
                TorrentStatsState::Live => {}
            }
            job.done = stats.progress_bytes.min(job.bytes);
            if stats.finished {
                job.done = job.bytes;
                if job.deadline.is_none() {
                    if !job.export {
                        // Copying a large verified selection can outlast a short seed timer.
                        // Keep the network paused for the whole publication step.
                        s.pause(&handle).await.map_err(|_| Failure("failed"))?
                    }
                    if !job.export {
                        // Never expose a partial file or link the live seed to a user's editable copy.
                        job.paths = tokio::task::block_in_place(|| {
                            job.destination.publish(&payload, &self.manifest)
                        })?;
                    }
                    job.deadline = Some(now() + job.limits.seed_seconds);
                    job.save(self.dir)?;
                    if !job.export && job.limits.seed_seconds > 0 {
                        s.unpause(&handle).await.map_err(|_| Failure("network"))?;
                    }
                }
                if job.deadline.is_some_and(|d| now() >= d) {
                    return Ok("complete");
                }
                job.state = "seeding".into();
            } else {
                if job.export || job.deadline.is_some() {
                    return Err(Failure("storage"));
                }
                job.state = "downloading".into();
            }
            if let Some(live) = stats.live {
                let down = if stats.finished {
                    0
                } else {
                    live.download_speed.as_bytes()
                };
                job.activity = Some(Activity {
                    download_bps: down,
                    upload_bps: live.upload_speed.as_bytes(),
                    peers: live.snapshot.peer_stats.live,
                    seeders: live.snapshot.peer_stats.live_seeders,
                    remaining_seconds: remaining(job.bytes, job.done, down, job.deadline),
                });
            }
            self.tx.send_replace((*job).clone());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::metadata::Review;

    #[test]
    fn eta_needs_a_live_rate_or_a_seed_deadline() {
        assert_eq!(remaining(100, 0, 0, None), None);
        assert_eq!(remaining(100, 100, 100, None), None);
        assert_eq!(remaining(100, 18, 40, None), Some(3));
        assert_eq!(remaining(100, 100, 0, Some(1)), Some(0));
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn loopback_selects_one_file_verifies_it_and_stops() {
        let base = tempfile::tempdir().unwrap();
        let state = base.path().join("state");
        let dir = state.join("job");
        let source = base.path().join("source");
        let output = base.path().join("destination");
        for path in [
            &state.join("reviews"),
            &source,
            &dir.join("payload/content"),
            &output,
        ] {
            fs::create_dir_all(path).unwrap()
        }
        let state = state.canonicalize().unwrap();
        let dir = dir.canonicalize().unwrap();
        let bytes: Vec<u8> = (0..2_500_000).map(|i| (i % 251) as u8).collect();
        fs::write(source.join("picked.bin"), &bytes).unwrap();
        fs::write(source.join("other.bin"), b"excluded").unwrap();
        let review = Review::snapshot(state.clone(), source, None, watch::channel(false).1)
            .await
            .unwrap();
        let root = review.snapshot.as_ref().unwrap().path();
        let seed = session(root, true).await.unwrap();
        let peer = seed.listen_addr().unwrap();
        assert!(peer.ip().is_loopback());
        let seed_handle = seed
            .add_torrent(
                AddTorrent::TorrentFileBytes(review.raw.clone().into()),
                Some(AddTorrentOptions {
                    output_folder: Some(root.to_str().unwrap().into()),
                    overwrite: true,
                    disable_trackers: true,
                    ..Default::default()
                }),
            )
            .await
            .unwrap()
            .into_handle()
            .unwrap();
        timeout(Duration::from_secs(20), seed_handle.wait_until_completed())
            .await
            .unwrap()
            .unwrap();
        let downloader = session(&dir, true).await.unwrap();
        let index = review
            .manifest
            .files
            .iter()
            .find(|e| e.path == "picked.bin")
            .unwrap()
            .index;
        let mut destination = Destination {
            selected: vec![index],
            directory: Some(output.clone()),
            save_as: Some("mine.txt".into()),
        };
        destination.prepare(&state, &review.manifest).unwrap();
        let mut job = Job {
            id: "job".into(),
            name: "source".into(),
            bytes: bytes.len() as u64,
            done: 0,
            uploaded: 0,
            paths: vec![],
            staged: false,
            limits: Limits::default(),
            state: "checking".into(),
            deadline: None,
            destination,
            export: false,
            error: None,
            activity: None,
        };
        let (tx, _rx) = watch::channel(job.clone());
        let mut transfer = Transfer {
            dir: &dir,
            manifest: review.manifest,
            job: &mut job,
            tx: &tx,
        };
        let result = timeout(
            Duration::from_secs(45),
            transfer.run(&downloader, review.raw, Some(vec![peer])),
        )
        .await
        .unwrap()
        .unwrap();
        assert_eq!(result, "complete");
        assert_eq!(job.done, bytes.len() as u64);
        assert_eq!(job.paths.len(), 1);
        assert_eq!(fs::read(output.join("mine.txt")).unwrap(), bytes);
        #[cfg(target_os = "macos")]
        assert!(
            xattr::get(output.join("mine.txt"), "com.apple.quarantine")
                .unwrap()
                .unwrap()
                .starts_with(b"0081;")
        );
        assert!(!output.join("other.bin").exists());
        assert!(seed_handle.stats().uploaded_bytes > 0);
        seed.stop().await;
        downloader.stop().await;
    }
}
