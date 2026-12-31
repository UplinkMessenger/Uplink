import 'package:flutter/widgets.dart';

/// The two overlapping chat bubbles in Connect and Settings.
class GoogleMessagesMark extends StatelessWidget {
  const GoogleMessagesMark({super.key, required this.size});
  final double size;
  static const _round = Radius.circular(12);
  static const _tail = Radius.circular(2);

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: const FittedBox(
      child: SizedBox.square(
        dimension: 32,
        child: Stack(children: [
          Positioned(
            left: 1, right: 5, top: 3, bottom: 7,
            child: DecoratedBox(decoration: BoxDecoration(
              color: Color(0xff87ceff),
              borderRadius: BorderRadius.only(topLeft: _round, topRight: _round, bottomLeft: _tail, bottomRight: _round),
            )),
          ),
          Positioned(
            left: 6, right: 1, top: 9, bottom: 3,
            child: DecoratedBox(decoration: BoxDecoration(
              color: Color(0xff3983f7),
              borderRadius: BorderRadius.only(topLeft: _round, topRight: _round, bottomLeft: _round, bottomRight: _tail),
            )),
          ),
        ]),
      ),
    ),
  );
}
