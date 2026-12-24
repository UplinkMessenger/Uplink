// Microsoft Teams as a program of its own, which the app runs beside itself on a computer: lib/inbox/teams.dart on the
// loop in tool/adapters/run.dart.
import 'package:ghost_messaging/inbox/teams.dart';
import 'run.dart';

Future<void> main() => runAdapter((args) => Teams(clientId: args['clientId'], folder: args['folder']));
