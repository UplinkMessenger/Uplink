/// Thrown instead of returning null where null already means something else: this copy of the app has no such function
/// in its Rust library, so the caller does the work in Dart.
class NativeMissing implements Exception {
  const NativeMissing();
  @override
  String toString() => 'The native library is missing or out of date.';
}
