// What a file's thumbnail is, and the two ways of having none: keep the file's badge, or try Flutter's codec.
// Shared by lib/compute/images_bindings.dart and the browser's build, which cannot name the bindings.
import 'dart:typed_data';

typedef FileThumbnail = ({Uint8List png, int width, int height});

/// A malformed or over-budget image should keep its file badge. Only
/// platform-specific formats and large, scalable images need a second codec.
typedef ThumbnailAttempt = ({bool useCodec, FileThumbnail? image});

const noThumbnail = (useCodec: false, image: null);
const platformThumbnail = (useCodec: true, image: null);
const thumbnailSourceLimit = 40 << 20;

/// Large lossless WebP needs both a full RGBA scratch image and an RGB
/// destination. Identify the simple VP8L header before copying the file to a
/// worker. Extended containers still go through the native decoder limits.
bool largeLosslessWebP(Uint8List head) {
  if (head.length < 25 || head[20] != 0x2f) return false;
  final data = ByteData.sublistView(head);
  // RIFF ... WEBP VP8L, followed by the chunk size, signature and dimensions.
  if (data.getUint32(0) != 0x52494646 || data.getUint32(8) != 0x57454250 || data.getUint32(12) != 0x5650384c) return false;
  final wh = data.getUint32(21, Endian.little);
  final pixels = ((wh & 0x3fff) + 1) * (((wh >> 14) & 0x3fff) + 1);
  // The native decoder rejects implausible dimensions instead of retrying.
  return pixels > (8 << 20) && pixels <= 64000000;
}
