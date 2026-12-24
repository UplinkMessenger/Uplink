// Prints the map of a package's pieces (.ucm), which a release publishes beside it. tool/lib/update_chunks.mjs runs it.
use std::io::{self, Write};
use std::path::Path;

fn main() -> io::Result<()> {
    let mut args = std::env::args_os().skip(1);
    let Some(path) = args.next().filter(|_| args.next().is_none()) else {
        return Err(io::Error::other(
            "usage: uplink-update PACKAGE > package.ucm",
        ));
    };
    io::stdout()
        .lock()
        .write_all(&uplink_update::generate(Path::new(&path))?)
}
