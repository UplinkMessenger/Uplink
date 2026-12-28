import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

/// One matrix, independent of size and rounding. A caller that reopens the same
/// code can keep this with its owner. Other codes live only as long as the view.
class QrCache {
  ({String data, QrImage image})? _last;

  // Only explicit invite caches keep a recording. Other codes use their
  // normal paint path and retain no extra native drawing between visits.
  ui.Picture? _drawing;
  Size? _size;

  QrImage _for(String data) {
    final last = _last;
    if (last != null && last.data == data) return last.image;
    final image = QrImage(QrCode(payload: QrPayload.fromString(data), errorCorrectLevel: QrErrorCorrectLevel.medium));
    _drawing?.dispose();
    _drawing = null;
    _last = (data: data, image: image);
    return image;
  }
}

/// A QR code of [data]: black on white whatever the theme, with the quiet border a camera wants round it.
class QrView extends StatefulWidget {
  const QrView({super.key, required this.data, this.size = 260, this.radius = 14, this.label = 'The pairing code, as a QR code', this.cache});
  final String label;
  final String data;
  final double size;
  final QrCache? cache;

  /// Its corners' rounding: none in Dial-Up's square chrome.
  final double radius;

  @override
  State<QrView> createState() => _QrViewState();
}

class _QrViewState extends State<QrView> {
  late final _own = QrCache();

  @override
  Widget build(BuildContext context) {
    final image = (widget.cache ?? _own)._for(widget.data);
    return Semantics(
      label: widget.label,
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius),
          child: CustomPaint(size: Size.square(widget.size), painter: _QrPainter(image, widget.cache)),
        ),
      ),
    );
  }
}

/// Draws the code's dark squares on white, with the clear border round them.
class _QrPainter extends CustomPainter {
  _QrPainter(this.image, this.cache);
  final QrImage image;
  final QrCache? cache;

  /// The clear border, in modules: the standard asks for four.
  static const quiet = 4;

  @override
  void paint(Canvas canvas, Size size) {
    final owner = cache;
    if (owner == null || !identical(owner._last?.image, image)) {
      _draw(canvas, size);
      return;
    }
    if (owner._drawing == null || owner._size != size) {
      final recorder = ui.PictureRecorder();
      _draw(Canvas(recorder), size);
      owner._drawing?.dispose();
      owner._drawing = recorder.endRecording();
      owner._size = size;
    }
    canvas.drawPicture(owner._drawing!);
  }

  void _draw(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFFFFFFF));
    final n = image.moduleCount;
    final cell = size.width / (n + quiet * 2);
    final dark = Paint()
      ..color = const Color(0xFF000000)
      ..isAntiAlias = false;
    for (var row = 0; row < n; row++) {
      for (var col = 0; col < n; col++) {
        if (!image.isDark(row, col)) continue;
        // Adjacent modules form one rectangle. Keep the small overlap at
        // the outer edges so fractional sizes leave no light seams.
        final start = col;
        while (col + 1 < n && image.isDark(row, col + 1)) {
          col++;
        }
        canvas.drawRect(Rect.fromLTWH((start + quiet) * cell, (row + quiet) * cell, (col - start + 1) * cell + 0.3, cell + 0.3), dark);
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.image != image;
}
