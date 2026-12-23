import 'dart:typed_data';

import 'thumbnails_types.dart';

ThumbnailAttempt nativeThumbnail(int most, {Uint8List? bytes, String? path}) => platformThumbnail;
