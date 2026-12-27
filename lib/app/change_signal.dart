import 'package:flutter/foundation.dart';

/// A separate listenable for changes to one part of a larger model.
final class ChangeSignal extends ChangeNotifier {
  void say() => notifyListeners();
}
