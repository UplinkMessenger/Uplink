//! Private, line-delimited desktop IPC. No listener is opened by startup,
//! offline inspection, preflight, creation or queue restoration.
mod destination;
mod engine;
mod metadata;

use destination::{Destination, write_new};
use engine::{Active, Job, Limits};
use metadata::{Review, checked_path, read_metadata};
use serde_json::{Value, json};
use std::{
    collections::{BTreeMap, VecDeque},
    fs,
    path::{Path, PathBuf},
};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::sync::watch;
use uuid::Uuid;

#[derive(Debug, PartialEq)]
struct Failure(&'static str);
type Result<T> = std::result::Result<T, Failure>;

impl From<std::io::Error> for Failure {
    fn from(error: std::io::Error) -> Self {
        use std::io::ErrorKind::*;
        Self(match error.kind() {
            NotFound => "missing",
            AlreadyExists => "conflict",
            StorageFull => "noSpace",
            _ => "storage",
        })
    }
}
fn string<'a>(v: &'a Value, key: &str) -> Result<&'a str> {
    v[key].as_str().ok_or(Failure("invalid"))
}
fn consent(input: &Value) -> Result<()> {
    if input["consent"] == true {
        Ok(())
    } else {
        Err(Failure("consent"))
    }
}

struct Worker {
    _lock: fs::File,
    root: PathBuf,
    reviews: VecDeque<(String, Review)>,
    queue: BTreeMap<String, Job>,
    active: BTreeMap<String, Active>,
}
impl Worker {
    fn open(root: &Path) -> Result<Self> {
        let root = checked_path(root)?;
        if !root.is_dir() || root.parent().is_none() {
            return Err(Failure("unsafePath"));
        }
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            if root.metadata()?.permissions().mode() & 0o077 != 0 {
                return Err(Failure("storage"));
            }
        }
        let lock = fs::File::options()
            .read(true)
            .write(true)
            .create(true)
            .truncate(false)
            .open(root.join("worker.lock"))?;
        fs2::FileExt::try_lock_exclusive(&lock).map_err(|_| Failure("busy"))?;
        let mut queue = BTreeMap::new();
        for name in ["jobs", "reviews"] {
            let path = root.join(name);
            if !path.try_exists()? {
                fs::create_dir(&path)?
            }
            if !path.symlink_metadata()?.is_dir() {
                return Err(Failure("unsafePath"));
            }
        }
        // A forced exit (for example, disabling the plugin during review)
        // bypasses TempDir's destructor. Only reap this worker's snapshots,
        // after proving there is no live owner of this profile.
        for entry in fs::read_dir(root.join("reviews"))? {
            let entry = entry?;
            if entry
                .file_name()
                .to_string_lossy()
                .starts_with(metadata::REVIEW_PREFIX)
                && entry.file_type()?.is_dir()
            {
                fs::remove_dir_all(entry.path())?;
            }
        }
        for entry in fs::read_dir(root.join("jobs"))?.flatten() {
            if Uuid::parse_str(&entry.file_name().to_string_lossy()).is_ok()
                && entry.file_type()?.is_dir()
                && let Ok(job) = Job::restore(&entry.path())
            {
                queue.insert(job.id.clone(), job);
            }
        }
        Ok(Self {
            _lock: lock,
            root,
            reviews: VecDeque::new(),
            queue,
            active: BTreeMap::new(),
        })
    }

    fn remember(&mut self, review: Review) -> String {
        let token = Uuid::new_v4().to_string();
        while self.reviews.len() >= 4 {
            self.reviews.pop_front();
        }
        self.reviews.push_back((token.clone(), review));
        token
    }

    async fn refresh(&mut self) {
        let finished: Vec<_> = self
            .active
            .iter()
            .filter(|(_, a)| a.finished())
            .map(|(id, _)| id.clone())
            .collect();
        for id in finished {
            if let Some(a) = self.active.remove(&id) {
                self.queue.insert(id, a.pause().await);
            }
        }
    }

    async fn control(&mut self, op: &str, input: &Value) -> Result<Value> {
        let id = string(input, "job")?;
        let mut job = self.queue.get(id).ok_or(Failure("missing"))?.clone();
        let dir = self.root.join("jobs").join(id);
        if op == "relocate" {
            // Changing a failed local destination neither restarts the
            // network nor moves or overwrites any file already published.
            if job.staged
                || job.export
                || job.deadline.is_some()
                || !job.paths.is_empty()
                || self.active.contains_key(id)
                || !matches!(job.state.as_str(), "paused" | "failed")
            {
                return Err(Failure("busy"));
            }
            let manifest = metadata::Manifest::parse(&read_metadata(&dir.join("meta.torrent"))?)?;
            job.destination.directory = Some(string(input, "directory")?.into());
            job.destination.prepare(&self.root, &manifest)?;
            let check = job.destination.preflight(&self.root, &manifest)?;
            if check["conflicts"] != json!([]) {
                return Err(Failure("conflict"));
            }
            if check["free"].as_u64() < check["bytes"].as_u64() {
                return Err(Failure("noSpace"));
            }
            job.state = "paused".into();
            job.error = None;
            job.save(&dir)?;
            self.queue.insert(id.into(), job);
        } else if matches!(op, "resume" | "retry") {
            if self.active.len() >= 4
                || self.active.contains_key(id)
                || !matches!(job.state.as_str(), "paused" | "failed")
            {
                return Err(Failure("busy"));
            }
            self.active.insert(id.into(), Active::start(dir, job)?);
        } else {
            if let Some(active) = self.active.remove(id) {
                self.queue.insert(id.into(), active.pause().await);
            }
            if op == "remove" {
                fs::remove_dir_all(dir)?;
                self.queue.remove(id);
            }
        }
        Ok(json!({}))
    }

    fn reviewing(input: &Value) -> bool {
        input["op"] == "inspect"
            || (input["op"] == "export"
                && (input["source"].is_string() || input["sources"].is_array()))
    }

    async fn prepare(root: PathBuf, input: Value, stop: watch::Receiver<bool>) -> Result<Review> {
        if *stop.borrow() {
            return Err(Failure("canceled"));
        }
        match string(&input, "op")? {
            "inspect" => {
                let raw = if let Some(magnet) = input["magnet"].as_str() {
                    consent(&input)?;
                    engine::lookup(&root, magnet, stop).await?
                } else {
                    read_metadata(Path::new(string(&input, "path")?))?
                };
                Review::inspect(raw)
            }
            "export" if input["sources"].is_array() => {
                let sources = serde_json::from_value(input["sources"].clone())
                    .map_err(|_| Failure("invalid"))?;
                Review::folder(root, sources, string(&input, "name")?.into(), stop).await
            }
            "export" => {
                Review::snapshot(
                    root,
                    string(&input, "source")?.into(),
                    input["name"].as_str().map(String::from),
                    stop,
                )
                .await
            }
            _ => Err(Failure("invalid")),
        }
    }

    fn preview(&mut self, review: Review) -> Result<Value> {
        let mut reply = serde_json::to_value(&review.manifest).map_err(|_| Failure("invalid"))?;
        reply["token"] = json!(self.remember(review));
        Ok(reply)
    }

    async fn request(&mut self, input: Value) -> Result<Value> {
        if Self::reviewing(&input) {
            let (_tx, stop) = watch::channel(false);
            let review = Self::prepare(self.root.clone(), input, stop).await?;
            return self.preview(review);
        }
        self.refresh().await;
        let op = string(&input, "op")?;
        let token = match op {
            "jobs" => {
                let jobs = self
                    .queue
                    .iter()
                    .map(|(id, job)| match self.active.get(id) {
                        Some(active) => active.job().view(&self.root),
                        None => job.view(&self.root),
                    })
                    .collect::<Result<Vec<_>>>()?;
                return Ok(json!({"jobs":jobs}));
            }
            "pause" | "remove" | "retry" | "resume" | "relocate" => {
                return self.control(op, &input).await;
            }
            "discard" => {
                let token = string(&input, "token")?;
                self.reviews.retain(|(id, _)| id != token);
                return Ok(json!({}));
            }
            "export" | "preflight" | "start" => string(&input, "token")?.to_owned(),
            _ => return Err(Failure("invalid")),
        };
        let review = &mut self
            .reviews
            .iter_mut()
            .find(|(id, _)| id == &token)
            .ok_or(Failure("missing"))?
            .1;
        let mut reply = serde_json::to_value(&review.manifest).map_err(|_| Failure("invalid"))?;
        reply["token"] = json!(token);
        let export = op == "export";
        if export != review.snapshot.is_some() {
            return Err(Failure("invalid"));
        }
        let limits: Limits =
            serde_json::from_value(input.clone()).map_err(|_| Failure("invalid"))?;
        limits.validate()?;
        let (destination, bytes) = if export {
            if let Some(path) = input["path"].as_str() {
                let path = Path::new(path);
                if !path
                    .extension()
                    .is_some_and(|ext| ext.eq_ignore_ascii_case("torrent"))
                {
                    return Err(Failure("invalid"));
                }
                if checked_path(path.parent().ok_or(Failure("unsafePath"))?)?
                    .starts_with(&self.root)
                {
                    return Err(Failure("unsafePath"));
                }
                write_new(path, &review.raw)?;
            }
            if limits.seed_seconds == 0 {
                return Ok(reply);
            }
            (
                Destination {
                    selected: (0..review.manifest.files.len()).collect(),
                    ..Default::default()
                },
                review.manifest.bytes,
            )
        } else {
            let mut target: Destination =
                serde_json::from_value(input.clone()).map_err(|_| Failure("invalid"))?;
            target.prepare(&self.root, &review.manifest)?;
            let check = target.preflight(&self.root, &review.manifest)?;
            if op == "preflight" {
                return Ok(check);
            }
            if check["conflicts"] != json!([]) {
                return Err(Failure("conflict"));
            }
            if check["free"].as_u64() < check["bytes"].as_u64() {
                return Err(Failure("noSpace"));
            }
            (target, check["bytes"].as_u64().ok_or(Failure("invalid"))?)
        };
        consent(&input)?;
        if self.active.len() >= 4 || self.queue.len() >= 128 {
            return Err(Failure("busy"));
        }
        let id = Uuid::new_v4().to_string();
        let dir = self.root.join("jobs").join(&id);
        let job = Job {
            id: id.clone(),
            name: review.manifest.name.clone(),
            bytes,
            state: "checking".into(),
            done: 0,
            uploaded: 0,
            staged: !export && destination.directory.is_none(),
            paths: vec![],
            error: None,
            limits,
            deadline: None,
            destination,
            export,
            activity: None,
        };
        fs::create_dir(&dir)?;
        let content = dir.join("payload/content");
        let launch = (|| -> Result<Active> {
            fs::create_dir(dir.join("payload"))?;
            fs::write(dir.join("meta.torrent"), &review.raw)?;
            if let Some(snapshot) = &review.snapshot {
                fs::rename(snapshot.path(), &content)?;
            } else {
                fs::create_dir(&content)?
            }
            Active::start(dir.clone(), job.clone())
        })();
        let active = match launch {
            Ok(active) => active,
            Err(error) => {
                // A failed handoff cannot strand a partial job, or consume
                // the reviewed snapshot before the user can retry.
                if let Some(snapshot) = &review.snapshot
                    && content.exists()
                {
                    fs::rename(&content, snapshot.path())?;
                }
                fs::remove_dir_all(dir)?;
                return Err(error);
            }
        };
        self.reviews.retain(|(t, _)| t != &token);
        self.active.insert(id.clone(), active);
        reply["job"] = json!(job);
        self.queue.insert(id, job);
        Ok(reply)
    }
}

#[tokio::main(worker_threads = 2)]
async fn main() {
    let args: Vec<_> = std::env::args_os().collect();
    if args.len() != 3 || args[1] != "--state" {
        return;
    }
    let Ok(mut worker) = Worker::open(Path::new(&args[2])) else {
        return;
    };
    let mut input = BufReader::new(tokio::io::stdin());
    let mut stdout = tokio::io::stdout();
    let mut buf = Vec::new();
    // A large folder snapshot or a slow magnet lookup must not block Pause
    // or Stop. Requests can finish out of order, identified by their IDs.
    let mut pending = tokio::task::JoinSet::new();
    let mut reviewing: Option<(Option<u64>, watch::Sender<bool>)> = None;
    loop {
        let left = (8 * 1024 * 1024usize).saturating_sub(buf.len());
        let mut bounded = (&mut input).take(left as u64);
        let (id, result) = tokio::select! {
            read=bounded.read_until(b'\n',&mut buf)=>{
                if !matches!(read,Ok(n) if n>0) || buf.last()!=Some(&b'\n') {break}
                let payload:Value=serde_json::from_slice(&buf).unwrap_or_default();
                buf.clear();
                let id=payload["id"].as_u64();
                if payload["op"] == "cancelReview" {
                    if let Some((Some(tag), tx)) = &reviewing
                        && Some(*tag) == payload["reviewId"].as_u64() {
                        tx.send_replace(true);
                    }
                    (id, Ok(json!({})))
                } else if Worker::reviewing(&payload) && pending.is_empty(){
                    let root=worker.root.clone();
                    let (tx, stop) = watch::channel(false);
                    reviewing = Some((payload["reviewId"].as_u64(), tx));
                    pending.spawn(async move{(id,Worker::prepare(root,payload,stop).await)});
                    continue
                }else if Worker::reviewing(&payload){
                    (id,Err(Failure("busy")))
                }else{
                    (id,worker.request(payload).await)
                }
            }
            result=pending.join_next(),if !pending.is_empty()=>{
                let Some(Ok((id,review)))=result else{break};
                if reviewing.take().is_some_and(|(_,tx)| *tx.borrow()) {
                    (id,Err(Failure("canceled")))
                } else {
                    (id,review.and_then(|item|worker.preview(item)))
                }
            }
        };
        let mut response = match result {
            Ok(mut data) => {
                data["ok"] = json!(true);
                data
            }
            Err(Failure(code)) => json!({"ok":false,"error":code}),
        };
        response["id"] = json!(id);
        let Ok(mut answer) = serde_json::to_vec(&response) else {
            break;
        };
        answer.push(b'\n');
        if stdout.write_all(&answer).await.is_err() || stdout.flush().await.is_err() {
            break;
        }
    }
    if let Some((_, tx)) = reviewing {
        tx.send_replace(true);
    }
    pending.shutdown().await;
    for (_, active) in worker.active {
        active.pause().await;
    }
}

#[cfg(test)]
mod tests;
