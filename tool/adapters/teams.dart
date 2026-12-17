import 'package:ghost_messaging/inbox/teams.dart';
import 'run.dart';

Future<void> main() => runAdapter((args) => Teams(clientId: args['clientId'], folder: args['folder']));
