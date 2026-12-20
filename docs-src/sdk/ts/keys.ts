import { Keys } from '@uplinkmessenger/uplink-sdk';

// #region make
const keys = Keys.generate();
console.log(keys.id); // its name: 32 hex digits, what everyone sees it as
// Store private keys in a secret store. Only share public identifiers.
// #endregion

// #region load
const mine = Keys.fromHex(process.env.UPLINK_KEY ?? '');
// #endregion

// #region public
console.log(mine.publicHex); // the public key, 66 hex digits: what a space's link names as its owner
// #endregion
