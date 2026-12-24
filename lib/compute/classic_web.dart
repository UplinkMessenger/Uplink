// The browser's half of lib/compute/classic.dart: the UI kit's own matcher, since there is no Rust library there.
import 'package:glacier/glacier.dart' show CommandDescriptor, matchCommands;

const classicMatches = matchCommands<CommandDescriptor>;
