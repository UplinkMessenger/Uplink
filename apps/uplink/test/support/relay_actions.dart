import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ghost_messaging/net/hub_link.dart';
import 'package:ghost_messaging/net/net.dart';
import 'package:ghost_messaging/net/relay_choice.dart';

/// Records choices at the network boundary. No socket is opened, even when
/// the user accepts both the address check and the subsequent move.
class RelayChoices extends Fake with ChangeNotifier implements Net {
  @override
  String hubUrl = Net.defaultHub;
  @override
  bool masked = false;
  final requested = <String>[];
  final checked = <String>[];
  String? problem;
  String? pass;
  RelayCheck? answer;
  @override
  Future<({String? problem, bool declined})> useRelay(
    String typed, {
    HubDial? connect,
    Duration? timeout,
    Future<bool> Function(String url)? confirm,
    Future<({bool yes, String? pass})> Function(String url, RelayCheck check)? decide,
    Future<bool> Function(String url)? askFirst,
  }) async {
    requested.add(typed);
    if (askFirst != null && !await askFirst(typed)) return (problem: null, declined: true);
    checked.add(typed);
    if (problem != null) return (problem: problem, declined: false);
    if (answer != null && decide != null) {
      final choice = await decide(typed, answer!);
      if (!choice.yes) return (problem: null, declined: true);
      pass = choice.pass;
    }
    hubUrl = typed.isEmpty ? Net.defaultHub : typed;
    notifyListeners();
    return (problem: null, declined: false);
  }
}
