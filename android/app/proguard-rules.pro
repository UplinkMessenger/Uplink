# The release build's shrinker (R8). Flutter's own rules come first; these are only for what Uplink adds.

# Yubico's yubikit (the app lock's security key, SecurityKey.kt) marks a few methods with SpotBugs' @SuppressFBWarnings,
# an annotation for its own checks that is not shipped with it; R8 stops on the missing class without this.
-dontwarn edu.umd.cs.findbugs.annotations.SuppressFBWarnings

# ML Kit (translation, the language of a text, suggested replies) finds its parts by name and makes each with its empty
# constructor. Its own rules keep the classes only, and R8 takes the constructors out: all three then never start.
-keep class * implements com.google.firebase.components.ComponentRegistrar { void <init>(); }
