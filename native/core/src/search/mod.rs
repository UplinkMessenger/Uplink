//! Finds what someone types: among rows handed over with the question, or among messages kept from one letter to the
//! next.
mod kept;
mod rows;

pub use kept::CALLS as KEPT;
pub use rows::CALLS as ROWS;

pub use kept::{SearchMessage, search_add, search_close, search_find, search_open};
pub use rows::SearchFound;
