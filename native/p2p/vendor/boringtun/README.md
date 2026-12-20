# BoringTun Noise module

Source from the crates.io release of Cloudflare BoringTun 0.7.1, upstream
commit 051c9d47dc9c5cb36e461b7d36dcd673820dc98b. See LICENSE.
Only the modules used by Uplink with default features disabled are included.
The dependency on x25519-dalek is updated to 3 with getrandom, using its
OS-backed random constructors. Keep this local copy until a published
BoringTun release supports the updated Dalek dependency.
