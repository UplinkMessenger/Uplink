use super::*;
use crate::metadata::{Manifest, leaf};
use tempfile::TempDir;

fn isolated() -> (TempDir, Worker) {
    let root = tempfile::tempdir().unwrap();
    let state = root.path().join("state");
    fs::create_dir(&state).unwrap();
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        fs::set_permissions(&state, fs::Permissions::from_mode(0o700)).unwrap();
    }
    let worker = Worker::open(&state).unwrap();
    (root, worker)
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn export_is_offline_and_stable_and_start_requires_consent() {
    let (root, mut worker) = isolated();
    let path = root.path().join("original.bin");
    fs::write(&path, b"three").unwrap();
    let saved = root.path().join("object.torrent");
    let preview = worker
        .request(json!({"op":"export","source":path,"name":"notes.txt"}))
        .await
        .unwrap();
    fs::write(&path, b"modified").unwrap();
    let a = worker
        .request(json!({"op":"export","token":preview["token"],"path":saved}))
        .await
        .unwrap();
    assert_eq!(a["magnet"], preview["magnet"]);
    assert_eq!(
        worker
            .request(json!({"op":"export","token":preview["token"],"path":saved}))
            .await,
        Err(Failure("conflict"))
    );
    let b = worker
        .request(json!({"op":"inspect","path":saved}))
        .await
        .unwrap();
    assert_eq!(b["bytes"], 5);
    assert_eq!(b["files"][0]["path"], "notes.txt");
    assert_eq!(b["magnet"], a["magnet"]);
    assert_eq!(
        worker
            .request(json!({"op":"inspect","magnet":b["magnet"]}))
            .await,
        Err(Failure("consent"))
    );
    assert_eq!(
        worker
            .request(json!({"op":"start","token":b["token"],"selected":[0]}))
            .await,
        Err(Failure("consent"))
    );
    assert_eq!(
        worker
            .request(json!({"op":"export","token":a["token"],"seedSeconds":30}))
            .await,
        Err(Failure("consent"))
    );
    assert!(worker.active.is_empty());
    assert!(worker.queue.is_empty());
    worker
        .request(json!({"op":"discard","token":a["token"]}))
        .await
        .unwrap();
    assert_eq!(worker.root.join("reviews").read_dir().unwrap().count(), 0);
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn folder_components_and_selection_stay_within_destination() {
    let (root, mut worker) = isolated();
    let path = root.path().join("cache");
    fs::write(&path, b"abc").unwrap();
    let preview=worker.request(json!({"op":"export","sources":[{"components":["day","map.txt"],"path":path}],"name":"Trip"})).await.unwrap();
    assert_eq!(preview["files"][0]["path"], "day/map.txt");
    let meta = worker.reviews.back().unwrap().1.raw.clone();
    let token = worker.remember(Review::inspect(meta).unwrap());
    for selected in [json!([]), json!([0, 0]), json!([1])] {
        assert_eq!(
            worker
                .request(json!({"op":"preflight","token":token,"selected":selected}))
                .await,
            Err(Failure("invalid"))
        );
    }
    for name in [
        "..",
        "/root",
        "C:\\temp",
        "x.exe:notes",
        "../../notes",
        "a\nb",
        "NUL",
        "con.txt",
        "com3.ogg",
        "name ",
        ".",
    ] {
        assert!(leaf(name).is_err());
        assert_eq!(
            worker
                .request(json!({"op":"preflight","token":token,"selected":[0],"saveAs":name}))
                .await,
            Err(Failure("unsafePath"))
        );
    }
    let mut req = json!({"op":"preflight","token":token,"selected":[0],"saveAs":"result.txt","directory":root.path()});
    assert_eq!(
        worker.request(req.clone()).await.unwrap()["conflicts"],
        json!([])
    );
    let existing = root.path().join("result.txt");
    fs::write(&existing, "existing").unwrap();
    assert_eq!(
        worker.request(req.clone()).await.unwrap()["conflicts"],
        json!(["result.txt"])
    );
    req["op"] = json!("start");
    assert_eq!(worker.request(req).await, Err(Failure("conflict")));
    assert_eq!(fs::read(existing).unwrap(), b"existing");
}

#[test]
fn rejects_dangerous_or_private_metainfo_and_bad_piece_counts() {
    let info = |name: &str, fields: &str| {
        format!(
            "d4:infod6:lengthi3e4:name{}:{}12:piece lengthi16384e6:pieces20:00000000000000000000{}ee",
            name.len(),
            name,
            fields
        )
    };
    assert!(Manifest::parse(info("ok", "").as_bytes()).is_ok());
    assert!(Manifest::parse(info("../item", "").as_bytes()).is_err());
    assert!(Manifest::parse(info("ok", "7:privatei1e").as_bytes()).is_err());
    assert!(Manifest::parse(info("ok", "").replace("i3e", "i99999e").as_bytes()).is_err());
    assert!(Manifest::parse(b"d6:broken").is_err());
    assert!(
        Limits {
            seed_seconds: 604801,
            ..Default::default()
        }
        .validate()
        .is_err()
    );
    assert!(
        Limits {
            download_limit: 1,
            ..Default::default()
        }
        .validate()
        .is_err()
    );
}

#[cfg(unix)]
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn excludes_hidden_and_rejects_symlinks() {
    let (root, mut worker) = isolated();
    let folder = root.path().join("folder");
    fs::create_dir(&folder).unwrap();
    fs::write(folder.join(".secret"), "hidden").unwrap();
    fs::write(folder.join("public"), "ok").unwrap();
    let a = worker
        .request(json!({"op":"export","source":folder}))
        .await
        .unwrap();
    assert_eq!(a["files"].as_array().unwrap().len(), 1);
    assert_eq!(a["bytes"], 2);
    std::os::unix::fs::symlink(root.path(), folder.join("jump")).unwrap();
    assert_eq!(
        worker.request(json!({"op":"export","source":folder})).await,
        Err(Failure("unsafePath"))
    );
}

#[tokio::test]
async fn restart_is_paused_and_removal_preserves_published_files() {
    let (root, worker) = isolated();
    let state = worker.root.clone();
    assert!(Worker::open(&state).is_err());
    let abandoned = state.join("reviews").join("uplink-snapshot-abandoned");
    fs::create_dir(&abandoned).unwrap();
    fs::write(abandoned.join("private"), "unshared").unwrap();
    let dir = state.join("jobs").join(Uuid::new_v4().to_string());
    fs::create_dir(&dir).unwrap();
    let output = root.path().join("result.txt");
    fs::write(&output, b"keep").unwrap();
    let id = dir.file_name().unwrap().to_str().unwrap().to_owned();
    Job {
        id: id.clone(),
        name: "result.txt".into(),
        state: "seeding".into(),
        bytes: 4,
        done: 4,
        uploaded: 0,
        staged: false,
        paths: vec![output.clone()],
        error: None,
        limits: Limits::default(),
        deadline: None,
        destination: Default::default(),
        export: false,
        activity: None,
    }
    .save(&dir)
    .unwrap();
    drop(worker);
    let mut worker = Worker::open(&state).unwrap();
    assert!(!abandoned.exists());
    assert_eq!(
        worker.request(json!({"op":"jobs"})).await.unwrap()["jobs"][0]["state"],
        "paused"
    );
    assert!(worker.active.is_empty());
    worker
        .request(json!({"op":"remove","job":id}))
        .await
        .unwrap();
    assert!(!dir.exists());
    assert_eq!(fs::read(output).unwrap(), b"keep");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn exact_piece_boundaries_and_empty_final_entries() {
    let (root, worker) = isolated();
    let folder = root.path().join("folder");
    fs::create_dir(&folder).unwrap();
    let sample = folder.join("a");
    let file = fs::File::create_new(&sample).unwrap();
    fs::File::create_new(folder.join("z")).unwrap();
    for len in [2_097_151u64, 2_097_152, 2_097_153, 8_388_608] {
        file.set_len(len).unwrap();
        for source in [&sample, &folder] {
            let review = Review::snapshot(
                worker.root.clone(),
                source.to_path_buf(),
                None,
                watch::channel(false).1,
            )
            .await
            .unwrap();
            let info = librqbit::torrent_from_bytes(&review.raw).unwrap().info.data;
            assert_eq!(info.pieces.0.len() as u64, 20 * len.div_ceil(2_097_152));
            assert_eq!(review.manifest.bytes, len);
        }
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn seed_uses_the_reviewed_copy_and_pause_survives_a_restart() {
    let (root, mut worker) = isolated();
    let state = worker.root.clone();
    let path = root.path().join("source.txt");
    fs::write(&path, b"before").unwrap();
    let review = worker
        .request(json!({"op":"export","source":path}))
        .await
        .unwrap();
    fs::write(&path, b"after").unwrap();
    let started=worker.request(json!({"op":"export","token":review["token"],"consent":true,"seedSeconds":300,"uploadLimit":262144})).await.unwrap();
    let id = started["job"]["id"].as_str().unwrap();
    let copy = state
        .join("jobs")
        .join(id)
        .join("payload/content/source.txt");
    assert_eq!(fs::read(&copy).unwrap(), b"before");
    let mut deadline = None;
    for round in 0..2 {
        let job = tokio::time::timeout(std::time::Duration::from_secs(20), async {
            loop {
                let reply = worker.request(json!({"op":"jobs"})).await.unwrap();
                let job = &reply["jobs"][0];
                assert_ne!(job["state"], "failed", "{job}");
                if job["state"] == "seeding" {
                    break job.clone();
                }
                tokio::time::sleep(std::time::Duration::from_millis(50)).await;
            }
        })
        .await
        .unwrap();
        assert_eq!(job["uploadLimit"], 262144);
        assert_eq!(job["activity"]["downloadBps"], 0);
        assert!(job["activity"]["uploadBps"].is_u64());
        assert_eq!(job["activity"]["peers"], 0);
        assert_eq!(job["activity"]["seeders"], 0);
        assert!((1..=300).contains(&job["activity"]["remainingSeconds"].as_u64().unwrap()));
        assert_eq!(job["done"], 6);
        if let Some(when) = deadline {
            assert_eq!(job["deadline"], when)
        }
        deadline = Some(job["deadline"].clone());
        worker
            .request(json!({"op":"pause","job":id}))
            .await
            .unwrap();
        drop(worker);
        worker = Worker::open(&state).unwrap();
        assert!(worker.active.is_empty());
        assert!(
            worker.request(json!({"op":"jobs"})).await.unwrap()["jobs"][0]["activity"].is_null()
        );
        assert_eq!(
            worker.request(json!({"op":"jobs"})).await.unwrap()["jobs"][0]["state"],
            "paused"
        );
        if round == 0 {
            worker
                .request(json!({"op":"resume","job":id}))
                .await
                .unwrap();
        }
    }
    worker
        .request(json!({"op":"remove","job":id}))
        .await
        .unwrap();
    assert!(!copy.exists());
    assert_eq!(fs::read(path).unwrap(), b"after");
}

#[tokio::test]
async fn relative_names_survive_a_restart_and_local_retry_keeps_old_files() {
    let (base, worker) = isolated();
    let state = worker.root.clone();
    let id = Uuid::new_v4().to_string();
    let dir = state.join("jobs").join(&id);
    let staged = dir.join("payload/content");
    let paths = vec![staged.join("a/notes.txt"), staged.join("b/notes.txt")];
    for path in &paths {
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, b"note").unwrap();
    }
    let mut job = Job {
        id: id.clone(),
        name: "Workshop".into(),
        state: "complete".into(),
        bytes: 8,
        done: 8,
        uploaded: 0,
        staged: true,
        paths,
        error: None,
        limits: Limits::default(),
        deadline: None,
        destination: Default::default(),
        export: false,
        activity: None,
    };
    job.save(&dir).unwrap();
    drop(worker);
    let mut worker = Worker::open(&state).unwrap();
    let jobs = worker.request(json!({"op": "jobs"})).await.unwrap();
    assert_eq!(
        jobs["jobs"][0]["relativePaths"],
        json!(["a/notes.txt", "b/notes.txt"])
    );
    job.paths[1] = base.path().join("other.txt");
    assert_eq!(job.view(&state), Err(Failure("unsafePath")));

    let source = base.path().join("notes.txt");
    fs::write(&source, b"original").unwrap();
    let review = Review::snapshot(state.clone(), source.clone(), None, watch::channel(false).1)
        .await
        .unwrap();
    fs::write(dir.join("meta.torrent"), review.raw).unwrap();
    let new = base.path().join("new");
    fs::create_dir(&new).unwrap();
    job.state = "failed".into();
    job.error = Some("conflict".into());
    job.destination.selected = vec![0];
    job.paths.clear();
    job.staged = false;
    worker.queue.insert(id.clone(), job);
    assert_eq!(
        worker
            .request(json!({"op":"relocate","job":id,"directory":base.path()}))
            .await,
        Err(Failure("conflict"))
    );
    worker
        .request(json!({"op":"relocate","job":id,"directory":new}))
        .await
        .unwrap();
    drop(worker);
    let worker = Worker::open(&state).unwrap();
    let job = worker.queue.get(&id).unwrap();
    assert_eq!(job.state, "paused");
    assert!(job.error.is_none());
    assert_eq!(job.destination.directory, Some(new.canonicalize().unwrap()));
    assert!(worker.active.is_empty());
    assert_eq!(fs::read(source).unwrap(), b"original");
}
