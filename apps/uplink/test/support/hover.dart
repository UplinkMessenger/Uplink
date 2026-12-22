import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glacier/glacier.dart';

/// Where the pointer's ground is over [of] (HoverGround, the one hover everything pressable has), on the screen; null
/// where there is none.
Rect? hoverGround(Finder of) {
  final here = find.descendant(of: of, matching: find.byType(HoverGround), matchRoot: true).evaluate();
  return here.map(HoverGround.shown).nonNulls.firstOrNull?.rect;
}
