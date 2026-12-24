// The Android start with no screen, as when a message wakes the app. The test itself is in test/phone_launch_test.dart;
// this file gives it a process of its own.
import 'phone_launch_test.dart' show phoneBoot;

void main() => phoneBoot(screenless: true);
