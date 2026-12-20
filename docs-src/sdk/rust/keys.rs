use uplink_core::Keys;

fn main() -> Result<(), uplink_core::Error> {
    // #region make
    let keys = Keys::generate();
    println!("{}", keys.id()); // its name: 32 hex digits, what everyone sees it as
    // Store private keys in a secret store. Only share public identifiers.
    // #endregion

    // #region load
    let mine = Keys::from_hex(&std::env::var("UPLINK_KEY").unwrap_or_default())?;
    // #endregion

    // #region public
    println!("{}", mine.public_hex()); // the public key, 66 hex digits: what a space's link names as its owner
    // #endregion
    Ok(())
}
