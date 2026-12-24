// Google Chat as a program of its own, which the app runs beside itself on a computer: lib/inbox/google_chat.dart on
// the loop in tool/adapters/run.dart.
import 'package:ghost_messaging/inbox/google_chat.dart';
import 'run.dart';

Future<void> main() => runAdapter((args) => GoogleChat(clientId: args['clientId'], clientSecret: args['clientSecret']));
