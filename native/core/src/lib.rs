//! Uplink's core: what the app does that is not drawing, on its way into one library (docs/development/rust-core.md).
//! There is one way in ([`door`], a few C functions that carry bytes), one form for what goes through it ([`wire`]) and
//! one list of what can be asked ([`calls`]), from which `make core` writes the Dart side. Everything else here is plain
//! Rust that knows of none of the three but the `calls!` it is listed in.
#![deny(unsafe_code)]

pub mod bindings;
pub mod calls;
mod crypto;
#[allow(unsafe_code)]
mod door;
pub mod wire;

mod files;
mod history;
mod pictures;
mod recording;
pub mod search;
mod strangers;
mod text;
pub mod update;

/// Every part's calls. A new part is added here, and nowhere else.
static PARTS: &[&[&[calls::Call]]] = &[
    search::ROWS,
    search::KEPT,
    history::CALLS,
    history::RESTORE,
    text::TOPICS,
    text::RECAP,
    strangers::CALLS,
    pictures::THUMBNAIL,
    pictures::ENCODED,
    pictures::STICKER,
    pictures::ASSISTANT,
    recording::CALLS,
    files::CALLS,
    crypto::P256,
    crypto::PACKETS,
    crypto::SEALS,
    crypto::STRETCH,
    crypto::CHAIN,
    crypto::KEM,
    crypto::BOXES,
    update::CALLS,
];
