import 'package:ghost_messaging/inbox/google_chat.dart';
import 'run.dart';

Future<void> main() => runAdapter((args) => GoogleChat(clientId: args['clientId'], clientSecret: args['clientSecret']));
