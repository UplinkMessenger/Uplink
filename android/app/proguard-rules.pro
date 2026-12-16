# The release build's shrinker (R8). Flutter's own rules come first; these are only for what Uplink adds.

# Yubico's yubikit (the app lock's security key, SecurityKey.kt) marks a few methods with SpotBugs' @SuppressFBWarnings,
# an annotation for its own checks that is not shipped with it; R8 stops on the missing class without this.
-dontwarn edu.umd.cs.findbugs.annotations.SuppressFBWarnings
